// SPDX-License-Identifier: AGPL-3.0
import Foundation
import SwiftUI

enum SavedReachability:String,Sendable {
    case unknown="Not checked", checking="Checking…", available="Available", busy="In use", locked="Locked", unreachable="Unreachable", localDevice="This Mac", localBusy="This Mac · In use"
    var isLocal:Bool {self == .localDevice || self == .localBusy}
    var blocksConnection:Bool {isLocal || self == .busy || self == .locked}
    var verified:Bool {self == .available || blocksConnection}
    var symbol:String {switch self {case .available:return "checkmark.circle.fill";case .busy:return "person.fill";case .locked:return "lock.fill";case .localDevice,.localBusy:return "laptopcomputer";case .checking:return "clock";case .unknown,.unreachable:return "questionmark.circle"}}
    var tint:Color {
        switch self {
        case .available:return .green
        case .busy,.locked,.localBusy:return .orange
        case .unreachable:return .red
        case .checking,.unknown,.localDevice:return .secondary
        }
    }
    var explanation:String {
        switch self {
        case .available:return "Verified TailRemote host responded."
        case .busy:return "Verified TailRemote host reports a connection in use."
        case .locked:return "The verified TailRemote host is locked. Unlock it on the host, then refresh."
        case .unreachable:return "Couldn’t verify this TailRemote host. It may be offline, unavailable, or disconnected from Tailscale."
        case .checking:return "Checking the saved host’s private HTTPS status."
        case .unknown:return "No recent verified response."
        case .localDevice:return HostOfferConflict.localDevice.message
        case .localBusy:return HostOfferConflict.localDevice.message+" An incoming session is active."
        }
    }
}

extension HostStatus {
    func savedReachability(viewing:Bool=false)->SavedReachability {
        if sameDevice {return busy || viewing ? .localBusy : .localDevice}
        return sessionLocked ? .locked : busy || viewing ? .busy : .available
    }
}

struct SavedStatusTarget:Hashable,Sendable {
    let id:UUID
    let endpoint:DiscoveryEndpoint
    init?(_ device:Device) {
        guard let endpoint=DiscoveryEndpoint(device.origin) else{return nil}
        self.id=device.id;self.endpoint=endpoint
    }
}
protocol SavedStatusTransport:AnyObject,Sendable {
    func probeSaved(_ endpoint:DiscoveryEndpoint) async throws -> SavedReachability
    func close()
}

/// Shared visible-hub/status-menu metadata poll. One bounded round at a time; no Bonjour browser,
/// /api/peers, session creation, input, credentials or background wake. A
/// normalized saved endpoint is the only permitted target. Active session
/// origins are excluded and their locally known phase is rendered instead.
@MainActor final class SavedDeviceStatusMonitor:ObservableObject {
    private struct Entry {
        let target:SavedStatusTarget
        let status:SavedReachability
        let time:TimeInterval
    }
    @Published private var entries:[UUID:Entry]=[:]
    @Published private(set) var checking=false
    @Published private(set) var visible=false
    private var targets:[SavedStatusTarget]=[]
    private var cursor=0
    private var generation=UUID()
    private var round:Task<Void,Never>?,timer:Task<Void,Never>?,deadline:Task<Void,Never>?
    private var transport:(any SavedStatusTransport)?
    private let makeTransport:()->any SavedStatusTransport
    private let cadence:UInt64,limit:UInt64,debounce:UInt64
    private let freshness:TimeInterval
    static let batchSize=6,concurrency=3
    init(makeTransport:@escaping ()->any SavedStatusTransport={DiscoveryClient()},
         cadence:UInt64=30_000_000_000, limit:UInt64=18_000_000_000,
         debounce:UInt64=250_000_000, freshness:TimeInterval=90) {
        self.makeTransport=makeTransport;self.cadence=cadence;self.limit=limit;self.debounce=debounce;self.freshness=freshness
    }
    var hasTargets:Bool {!targets.isEmpty}
    var onVerifiedStatus:((SavedStatusTarget,SavedReachability)->Void)?
    func observation(_ device:Device)->(status:SavedReachability,time:TimeInterval)? {
        guard let target=SavedStatusTarget(device),let entry=entries[device.id],entry.target==target,
              entry.status == .checking || ProcessInfo.processInfo.systemUptime-entry.time <= freshness else{return nil}
        return (entry.status,entry.time)
    }
    func state(_ device:Device)->SavedReachability {observation(device)?.status ?? .unknown}
    func configure(saved:[Device], excluding:Set<String>) {
        let next=saved.compactMap(SavedStatusTarget.init).filter{!excluding.contains($0.endpoint.host)}
        guard next != targets else{return}
        halt()
        targets=next;cursor=0
        let admitted=Set(next)
        entries=entries.filter{admitted.contains($0.value.target)}
        if visible {schedule(after:debounce)}
    }
    func setVisible(_ on:Bool) {
        guard on != visible else{return}
        visible=on
        if on {schedule(after:debounce)}
        else {halt()}
    }
    func refresh() {
        guard visible,!checking,!targets.isEmpty else{return}
        timer?.cancel();timer=nil
        begin()
    }
    private func schedule(after delay:UInt64) {
        timer?.cancel();timer=nil
        guard visible,!targets.isEmpty else{return}
        let token=generation
        timer=Task { [weak self] in
            try? await Task.sleep(nanoseconds:delay)
            guard let self,!Task.isCancelled,self.visible,self.generation==token else{return}
            self.timer=nil;self.begin()
        }
    }
    private func active(_ token:UUID)->Bool {visible && generation==token && !Task.isCancelled}
    private func write(_ status:SavedReachability,target:SavedStatusTarget) {
        guard targets.contains(target) else{return}
        entries[target.id]=Entry(target:target,status:status,time:ProcessInfo.processInfo.systemUptime)
        if status.verified {onVerifiedStatus?(target,status)}
    }
    private func halt(markTimeout:Bool=false) {
        generation=UUID();round?.cancel();round=nil;timer?.cancel();timer=nil;deadline?.cancel();deadline=nil
        transport?.close();transport=nil
        let incomplete=entries.values.filter{$0.status == .checking}.map(\.target)
        for t in incomplete {
            if markTimeout {write(.unreachable,target:t)}
            else {entries[t.id]=nil}
        }
        checking=false
    }
    private func finish(_ token:UUID,timedOut:Bool) {
        guard generation==token,visible else{return}
        halt(markTimeout:timedOut)
        schedule(after:cadence)
    }
    private func begin() {
        guard visible,!checking,!targets.isEmpty else{return}
        // Rotate through longer libraries; at most 6 known hosts per round,
        // checked in groups of 3. Other rows retain recent status only.
        let count=min(Self.batchSize,targets.count)
        let batch=(0..<count).map{targets[(cursor+$0)%targets.count]}
        cursor=(cursor+count)%targets.count
        generation=UUID();let token=generation
        let client=makeTransport();transport=client;checking=true
        deadline=Task { [weak self] in
            guard let self else{return}
            try? await Task.sleep(nanoseconds:self.limit)
            guard self.active(token) else{return}
            self.finish(token,timedOut:true)
        }
        round=Task { [weak self] in
            guard let self else{return}
            for offset in stride(from:0,to:batch.count,by:Self.concurrency) {
                guard self.active(token) else{return}
                let slice=Array(batch[offset..<min(batch.count,offset+Self.concurrency)])
                for t in slice {self.write(.checking,target:t)}
                await withTaskGroup(of:(SavedStatusTarget,SavedReachability).self) { group in
                    for target in slice {
                        group.addTask {
                            do {
                                try Task.checkCancellation()
                                let result=try await client.probeSaved(target.endpoint)
                                try Task.checkCancellation()
                                return (target,result.verified ? result : .unreachable)
                            } catch {return (target,.unreachable)}
                        }
                    }
                    for await (target,status) in group {
                        guard self.active(token) else{group.cancelAll();continue}
                        self.write(status,target:target)
                    }
                }
            }
            guard self.active(token) else{return}
            self.finish(token,timedOut:false)
        }
    }

    /// Synthetic data can only be installed by the isolated shipping-app fixture.
    func fixtureState(_ values:[(Device,SavedReachability)]) {
        precondition(CommandLine.arguments.contains("--fixture"),"Saved-device status fixture only")
        configure(saved:values.map(\.0),excluding:[])
        for (device,status) in values {if let target=SavedStatusTarget(device){write(status,target:target)}}
    }
}
