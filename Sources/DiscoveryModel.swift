// SPDX-License-Identifier: AGPL-3.0
import Foundation
import Network
import SwiftUI

/// One bounded, user-started discovery run. Known saved origins may bootstrap
/// their own tailnet; a new local advertisement or typed address must be
/// explicitly confirmed. Never fetch a different suffix from peer JSON.
@MainActor final class DiscoveryModel:ObservableObject {
    @Published private(set) var devices:[DiscoveredDevice]=[]
    @Published private(set) var nearby:[DiscoveryCandidate]=[]
    @Published private(set) var searching=false
    @Published private(set) var localUnavailable=false
    @Published private(set) var notice:String?
    private var browser:NWBrowser?,job:Task<Void,Never>?,browseTimer:Task<Void,Never>?,deadline:Task<Void,Never>?
    private var client:DiscoveryClient?
    private var generation=UUID(),checked=Set<String>(),approvedSuffixes=Set<String>()
    private var searchDeadline:TimeInterval=0
    private var demo=false
    private let queue=DispatchQueue(label:"TailRemote.BonjourDiscovery")

    func start(saved:[Device],demo:Bool=false) {
        stop();devices=[];nearby=[];notice=nil;localUnavailable=false;checked=[];self.demo=demo
        let seedEndpoints=saved.compactMap{DiscoveryEndpoint($0.origin)}
        approvedSuffixes=Set(seedEndpoints.map(\.suffix))
#if os(macOS) || (DEBUG && targetEnvironment(simulator))
        if demo {
#if os(macOS)
            precondition(CommandLine.arguments.contains("--fixture"),"Synthetic discovery is fixture-only")
#endif
            let examples=[("https://linux.example.ts.net:7443","Linux Desktop","linux","desktop"),("https://studio.example.ts.net:7443","Studio Workstation","macos","desktop"),("https://workshop.example.ts.net:7443","Workshop PC","windows","desktop")]
            devices=examples.compactMap { url,name,platform,type in
                guard let e=DiscoveryEndpoint(url) else{return nil}
                return DiscoveredDevice(endpoint:e,name:name,platform:platform,deviceType:type,viewing:false)
            }
            if let e=DiscoveryEndpoint("https://nearby.anothertail.ts.net:7443"){nearby=[DiscoveryCandidate(endpoint:e,advertisedName:"Nearby computer")]}
            notice="Example results only. No network requests."
            return
        }
#endif
        searching=true;let token=generation
        let transport=DiscoveryClient();client=transport
        beginBonjour(token:token)
        armDeadline(token:token)
        // Bounded seeds; they were saved by the user, and only their verified
        // /api/peers responses can automatically suggest same-tailnet hosts.
        let seeds=DiscoveryPolicy.unique(seedEndpoints.map{DiscoveryCandidate(endpoint:$0,advertisedName:nil)}).prefix(DiscoveryPolicy.maximumSeeds)
        job=Task { [weak self] in
            guard let self else{return}
            let started=ProcessInfo.processInfo.systemUptime
            let verified=await self.verify(Array(seeds),token:token,transport:transport)
            var candidates=[DiscoveryCandidate]()
            // No recursion or automatic traversal from newly listed peers.
            for seed in verified {
                guard self.isActive(token) else{return}
                if let peers=try? await transport.peers(seed,deadline:self.searchDeadline){candidates += peers}
            }
            let remaining=4-(ProcessInfo.processInfo.systemUptime-started)
            if remaining>0 {try? await Task.sleep(nanoseconds:UInt64(remaining*1_000_000_000))}
            guard self.isActive(token) else{return}
            self.finishBonjour()
            candidates += self.nearby.filter{self.approvedSuffixes.contains($0.endpoint.suffix)}
            _=await self.verify(candidates,token:token,transport:transport)
            guard self.isActive(token) else{return}
            self.finish(token,notice:self.devices.isEmpty ? "No verified computers found. Check a nearby suggestion, enter a known host, or add manually.":nil)
        }
    }

    /// The caller has shown the exact advertised/typed address and received
    /// an explicit user's Check confirmation. Only this endpoint is attempted.
    func check(_ candidate:DiscoveryCandidate) {
        stop();notice=nil;checked.remove(candidate.id)
#if os(macOS) || (DEBUG && targetEnvironment(simulator))
        if demo {notice="This is an offline demonstration. No host is contacted.";return}
#endif
        // The newly introduced suffix is not trusted until this exact host's
        // HTTPS service and OS are verified successfully.
        searching=true;let token=generation;let transport=DiscoveryClient();client=transport;armDeadline(token:token)
        job=Task { [weak self] in
            guard let self else{return}
            do {
                self.checked.insert(candidate.id)
                let item=try await transport.verify(candidate.endpoint)
                guard self.isActive(token) else{return}
                self.insert(item);self.approvedSuffixes.insert(item.endpoint.suffix)
                let peers=(try? await transport.peers(item,deadline:self.searchDeadline)) ?? []
                guard self.isActive(token) else{return}
                let sameTailnet=self.nearby.filter{$0.endpoint.suffix==item.endpoint.suffix}
                _=await self.verify(peers+sameTailnet,token:token,transport:transport)
                guard self.isActive(token) else{return};self.finish(token,notice:nil)
            } catch {
                guard self.isActive(token) else{return}
                self.finish(token,notice:"Could not verify this TailRemote host. Check its HTTPS address and Tailscale connection. You can still add it manually.")
            }
        }
    }

    func stop() {
        generation=UUID();job?.cancel();job=nil;deadline?.cancel();deadline=nil;finishBonjour();client?.close();client=nil
        searching=false
    }
    private func isActive(_ token:UUID)->Bool {token==generation && !Task.isCancelled}
    private func finish(_ token:UUID,notice:String?) {
        guard token==generation else{return}
        self.notice=notice;stop()
    }
    private func armDeadline(token:UUID) {
        searchDeadline=ProcessInfo.processInfo.systemUptime+22
        deadline=Task { [weak self] in
            try? await Task.sleep(nanoseconds:22_000_000_000)
            guard let self,self.isActive(token) else{return}
            self.finish(token,notice:"Search finished. Check Tailscale or add a known address if a computer is missing.")
        }
    }
    private func beginBonjour(token:UUID) {
        let p=NWParameters();p.includePeerToPeer=false
        let b=NWBrowser(for:.bonjourWithTXTRecord(type:DiscoveryPolicy.serviceType,domain:"local."),using:p)
        browser=b
        b.browseResultsChangedHandler={ [weak self] results,_ in
            let candidates=results.prefix(DiscoveryPolicy.maximumPeers).compactMap { result -> DiscoveryCandidate? in
                guard case .bonjour(let record)=result.metadata else{return nil}
                return DiscoveryPolicy.bonjour(record.dictionary)
            }.sorted{$0.id<$1.id}
            Task { @MainActor in
                guard let self,self.generation==token,self.browser != nil else{return}
                self.nearby=DiscoveryPolicy.unique(candidates)
            }
        }
        b.stateUpdateHandler={ [weak self] state in
            switch state {case .waiting,.failed:
                Task { @MainActor in if let self,self.generation==token,self.browser != nil {self.localUnavailable=true} }
            default:break}
        }
        b.start(queue:queue)
        browseTimer=Task { [weak self] in
            try? await Task.sleep(nanoseconds:4_000_000_000)
            guard let self,self.isActive(token) else{return};self.finishBonjour()
        }
    }
    private func finishBonjour() {browseTimer?.cancel();browseTimer=nil;browser?.cancel();browser=nil}
    private func insert(_ item:DiscoveredDevice) {
        devices.removeAll{$0.id==item.id};devices.append(item)
        devices.sort{($0.name.lowercased(),$0.id)<($1.name.lowercased(),$1.id)}
    }
    private func verify(_ candidates:[DiscoveryCandidate],token:UUID,transport:DiscoveryClient) async->[DiscoveredDevice] {
        guard isActive(token) else{return []}
        let batch=DiscoveryPolicy.automaticCandidates(candidates,approvedSuffixes:approvedSuffixes,checked:checked)
        checked.formUnion(batch.map(\.id))
        var verified=[DiscoveredDevice]()
        // Limit 4 simultaneous TLS requests, 16 endpoints per search, 22s
        // visible deadline. DNS callbacks may complete late but cannot cause
        // any subsequent HTTP or UI update after cancel/generation change.
        for start in stride(from:0,to:batch.count,by:4) {
            guard isActive(token) else{return verified}
            let slice=Array(batch[start..<min(start+4,batch.count)])
            await withTaskGroup(of:DiscoveredDevice?.self) { group in
                for item in slice{group.addTask{try? await transport.verify(item.endpoint)}}
                for await result in group {
                    guard isActive(token) else{group.cancelAll();continue}
                    if let result {insert(result);verified.append(result)}
                }
            }
        }
        return verified
    }
}
