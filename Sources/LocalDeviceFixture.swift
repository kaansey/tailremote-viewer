// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Foundation

/// Test only: use the real Host URLSession request and exact /api/offer
/// response mapper without making any socket connection, SDP, or offer.
private final class LocalConflictProtocol:URLProtocol,@unchecked Sendable {
    private static let lock=NSLock()
    private static var payload=Data(),seen=0
    static func plan(_ object:[String:Any]){
        lock.withLock{payload=try! JSONSerialization.data(withJSONObject:object);seen=0}
    }
    static var count:Int {lock.withLock{seen}}
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading(){
        precondition(request.url?.host=="mac.example.ts.net" && request.url?.path == "/api/offer")
        precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"Authorization") == nil && request.value(forHTTPHeaderField:"Cookie") == nil)
        let data=Self.lock.withLock{Self.seen+=1;return Self.payload}
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:409,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
private final class LocalStatusFixtureTransport:SavedStatusTransport,@unchecked Sendable {
    func probeSaved(_ endpoint:DiscoveryEndpoint) async throws->SavedReachability {endpoint.host.hasPrefix("mac.") ? .localBusy : .available}
    func close(){}
}

extension App {
    func localDeviceFixture(folder:URL?) async throws {
        precondition(args.contains("--fixture"))
        let local=Device(name:"This MacBook",origin:"https://mac.example.ts.net:7443")
        let remote=Device(name:"Linux workstation",origin:"https://remote.example.ts.net:7443")
        let localKey=sessionHost(local)!,remoteKey=sessionHost(remote)!
        let raw:[String:Any]=["platform":"macos","connections":0,"sameDevice":true,"displays":[["id":"demo","width":1920,"height":1080,"primary":true,"refreshRate":60]],"codecs":["H264"]]
        let thisMac=try HostStatus(raw)
        var busy=raw;busy["connections"]=1
        let thisMacBusy=try HostStatus(busy)
        var other=raw;other["sameDevice"]=false
        let otherMac=try HostStatus(other)
        var old=other;old["sameDevice"]=nil
        let legacy=try HostStatus(old)
        precondition(thisMac.sameDevice && !thisMac.connectable && thisMac.savedReachability() == .localDevice)
        precondition(thisMacBusy.sameDevice && thisMacBusy.busy && !thisMacBusy.connectable && thisMacBusy.savedReachability() == .localBusy)
        precondition(otherMac.connectable && legacy.connectable && !legacy.sameDevice && otherMac.savedReachability() == .available)
        precondition((try? otherMac.select(remote)) != nil && (try? legacy.select(remote)) != nil)
        do {_=try thisMac.select(local);preconditionFailure("self-offer preflight accepted")}
        catch {precondition(error.localizedDescription==HostOfferConflict.localDevice.message)}
        for malformed:Any in [1,0,"true",NSNull()] {
            var bad=raw;bad["sameDevice"]=malformed;precondition((try? HostStatus(bad))==nil)
        }
        let endpoint=DiscoveryEndpoint(local.origin)!
        let identity:[String:Any]=["service":"tailremote","name":"Fixture Mac","deviceType":"laptop","viewing":false]
        precondition(DiscoveryPolicy.verified(endpoint:endpoint,device:identity,status:raw)?.sameDevice==true)
        precondition(DiscoveryPolicy.verified(endpoint:endpoint,device:identity,status:other)?.sameDevice==false)

        let messages:[([String:Any],String)]=[
            (["error":HostOfferConflict.officialLocalError],HostOfferConflict.localDevice.message),
            (["code":"reverse-control","error":"Do not display this arbitrary text"],HostOfferConflict.reverseControl.message),
            (["code":"session-locked","error":"Untrusted text"],HostSessionEnd.locked.message),
            (["error":HostOfferConflict.officialLocalError+" ","code":"unknown"],"TailRemote returned HTTP 409"),
            (["error":"Arbitrary error"],"TailRemote returned HTTP 409")]
        for (payload,expected) in messages {
            LocalConflictProtocol.plan(payload)
            let host=Host(fixtureProtocols:[LocalConflictProtocol.self])
            do {_=try await host.request(local,"/api/offer","POST",[:]);preconditionFailure("unexpected offer response")}
            catch {precondition(error.localizedDescription==expected)}
            precondition(LocalConflictProtocol.count==1)
        }
        let exact=try JSONSerialization.data(withJSONObject:["error":HostOfferConflict.officialLocalError])
        for (path,method,code,same) in [("/api/status","POST",409,true),("/api/offer","GET",409,true),("/api/offer","POST",400,true),("/api/offer","POST",409,false)] {
            precondition(HostOfferConflict.recognize(path:path,method:method,code:code,sameURL:same,data:exact)==nil)
        }
        precondition(HostOfferConflict.recognize(path:"/api/offer",method:"POST",code:409,sameURL:true,data:Data(repeating:32,count:16_385))==nil)

        let monitor=SavedDeviceStatusMonitor(makeTransport:{LocalStatusFixtureTransport()},debounce:10_000_000)
        let model=Dashboard(savedStatus:monitor)
        model.library=Library(devices:[local,remote],selected:local.id)
        // A selected remote detail previously said "In use". A fresh shared
        // status should clear that stale block without pretending a session
        // succeeded. Unrelated failures remain visible until retry/refresh.
        model.library.selected=remote.id
        var remoteBusy=other;remoteBusy["connections"]=1
        model.info=try HostStatus(remoteBusy)
        model.sessionErrors[remoteKey]=HostStatus.busyMessage
        precondition(model.connectionBlocked(remote))
        monitor.fixtureState([(remote,.available),(local,.localBusy)])
        precondition(model.deviceStatus(remote) == .available && !model.connectionBlocked(remote) && model.sessionErrors[remoteKey]==nil)
        model.sessionErrors[remoteKey]="No decoded video. Try another codec."
        monitor.fixtureState([(remote,.available),(local,.localDevice)])
        precondition(model.sessionError(remote)=="No decoded video. Try another codec.")
        model.sessionErrors[remoteKey]=HostOfferConflict.reverseControl.message
        monitor.fixtureState([(remote,.available),(local,.localDevice)])
        precondition(model.sessionError(remote)==HostOfferConflict.reverseControl.message)
        model.library.selected=local.id
        model.info=thisMacBusy
        model.sessionErrors[localKey]="TailRemote returned HTTP 409"
        monitor.fixtureState([(local,.localBusy),(remote,.available)])
        precondition(model.connectionBlocked(local) && model.deviceStatus(local) == .localBusy && model.menuStatus(local) == .localBusy && model.sessionError(local)==nil && model.sessionErrors[localKey]==nil)
        precondition(model.sessionError(remote)==HostOfferConflict.reverseControl.message)
        // A late result for the old address/port cannot clear another entry.
        var revised=model.library;var edited=local;edited.origin="https://replacement.example.ts.net:7443";revised.devices[0]=edited
        model.library=revised;model.sessionErrors[sessionHost(edited)!]="Independent error"
        model.reconcileStatus(target:SavedStatusTarget(local)!,status:.localDevice)
        precondition(model.sessionError(edited)=="Independent error")
        model.library=Library(devices:[local,remote],selected:local.id);model.info=thisMacBusy
        monitor.fixtureState([(local,.localBusy),(remote,.available)])
        model.sessionErrors[localKey]="TailRemote returned HTTP 409"
        let root=App(dashboard:model);root.configureWindow()
        defer {if let localMonitor=root.monitor {NSEvent.removeMonitor(localMonitor);root.monitor=nil};root.win.delegate=nil;root.win.close()}
        // Existing native app entry point refuses a known self device before
        // reserving a window or creating any receiver or data channel.
        root.openDevice(local)
        precondition(root.children.isEmpty && root.peer==nil && !root.screen.input.enabled)
        var intents:[UUID]=[]
        let bar=ViewerMenuBar(app:root,onConnect:{intents.append($0.id)})
        root.menuBar=bar
        defer {bar.shutdown();root.menuBar=nil}
        bar.menuWillOpen(bar.menu)
        let selfRow=bar.menu.items.first(where:{$0.title.contains(local.name)})!
        precondition(selfRow.title.contains("This Mac") && selfRow.title.contains("In use") && !selfRow.isEnabled)
        if let action=selfRow.action {NSApp.sendAction(action,to:selfRow.target,from:selfRow)}
        precondition(intents.isEmpty && root.children.isEmpty)
        let otherRow=bar.menu.items.first(where:{$0.title.contains(remote.name)})!
        precondition(otherRow.isEnabled && otherRow.title.contains("Available"))
        bar.menu.performActionForItem(at:bar.menu.index(of:otherRow))
        precondition(intents==[remote.id] && root.children.isEmpty)
        bar.menuDidClose(bar.menu)
        if let folder {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            model.info=thisMacBusy
            monitor.fixtureState([(local,.localBusy),(remote,.available)])
            root.showWelcome(true);root.win.appearance=NSAppearance(named:.darkAqua)
            root.win.setContentSize(NSSize(width:1120,height:690))
            let view=root.win.contentView!
            for _ in 0..<4 {view.layoutSubtreeIfNeeded();try await Task.sleep(nanoseconds:60_000_000)}
            view.displayIfNeeded()
            guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw ViewerError("Local status proof unavailable")}
            view.cacheDisplay(in:view.bounds,to:bitmap)
            guard let png=bitmap.representation(using:.png,properties:[:]) else{throw ViewerError("Local status PNG unavailable")}
            try png.write(to:folder.appendingPathComponent("Local-Device-Proof.png"))
        }
        print("PASS verified local-device guard: strict sameDevice, local/incoming status, legacy compatibility, actual HTTP conflict mapping, stale conflict reconciliation, detail/sidebar/menu availability, native launch and menu gates, remote still connectable, no offer/input")
    }
}
