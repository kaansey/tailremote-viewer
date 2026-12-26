// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Foundation

private final class FakeSavedStatusTransport:SavedStatusTransport,@unchecked Sendable {
    private let lock=NSLock()
    private var requests:[String]=[],active=0,peak=0,closedCount=0
    private let result:@Sendable(DiscoveryEndpoint) throws -> SavedReachability
    private let nanos:UInt64
    init(nanos:UInt64=70_000_000,result:@escaping @Sendable(DiscoveryEndpoint) throws -> SavedReachability) {self.nanos=nanos;self.result=result}
    func probeSaved(_ endpoint:DiscoveryEndpoint) async throws->SavedReachability {
        lock.withLock {requests.append(endpoint.host);active+=1;peak=max(peak,active)}
        defer {lock.withLock{active-=1}}
        // Ignore cancellation deliberately to exercise late-result gating.
        try? await Task.sleep(nanoseconds:nanos)
        return try result(endpoint)
    }
    func close(){lock.withLock{closedCount+=1}}
    var captured:[String]{lock.withLock{requests}}
    var maximum:Int{lock.withLock{peak}}
    var closed:Bool{lock.withLock{closedCount>0}}
}

/// No real sockets: the existing strict DiscoveryClient makes its real request
/// construction/response checks against this URLProtocol in --fixture only.
private final class SavedStatusURLProtocol:URLProtocol,@unchecked Sendable {
    private static let lock=NSLock()
    private static var responses:[String:(Int,Data)]=[:],seen:[String]=[]
    static func plan(_ items:[String:(Int,[String:Any])]) {
        lock.withLock {
            responses=items.mapValues{($0.0,try! JSONSerialization.data(withJSONObject:$0.1))}
            seen=[]
        }
    }
    static var requests:[String]{lock.withLock{seen}}
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading() {
        let path=request.url!.path
        let response=Self.lock.withLock {Self.seen.append(path);return Self.responses[path]}
        precondition(request.httpMethod=="GET" && request.url?.host=="seed.example.ts.net")
        precondition(request.value(forHTTPHeaderField:"Authorization")==nil && request.value(forHTTPHeaderField:"Cookie")==nil)
        guard let (code,data)=response else {client?.urlProtocol(self,didFailWithError:ViewerError("unexpected fixture request"));return}
        let headers=code==302 ? ["Location":"https://unrelated.example.com/private"] : ["Content-Type":"application/json"]
        let http=HTTPURLResponse(url:request.url!,statusCode:code,httpVersion:"HTTP/1.1",headerFields:headers)!
        client?.urlProtocol(self,didReceive:http,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}

extension App {
    private func waitStatus(_ predicate:()->Bool) async {
        for _ in 0..<120 {if predicate(){return};try? await Task.sleep(nanoseconds:10_000_000)}
        precondition(predicate(),"Timed out in offline saved-status fixture")
    }
    func savedStatusFixture() async {
        let a=Device(name:"Linux Desktop",origin:"https://linux.example.ts.net:7443")
        let b=Device(name:"Workstation",origin:"https://work.example.ts.net:7443")
        let c=Device(name:"Busy PC",origin:"https://busy.example.ts.net:7443")
        let locked=Device(name:"Locked PC",origin:"https://locked.example.ts.net:7443")
        let excluded=Device(name:"Active session",origin:"https://active.example.ts.net:7443")
        let invalid=Device(name:"Invalid",origin:"http://unsafe.example.com:7443")
        let fake=FakeSavedStatusTransport {
            if $0.host.hasPrefix("work.") {throw ViewerError("fixture timeout")}
            return $0.host.hasPrefix("busy.") ? .busy : $0.host.hasPrefix("locked.") ? .locked : .available
        }
        let monitor=SavedDeviceStatusMonitor(makeTransport:{fake},debounce:10_000_000)
        monitor.configure(saved:[a,b,c,locked,excluded,invalid],excluding:["active.example.ts.net"])
        precondition(monitor.state(a) == .unknown && fake.captured.isEmpty)
        monitor.setVisible(true)
        await waitStatus{monitor.state(a) == .checking}
        precondition(monitor.state(b) == .checking && monitor.state(c) == .checking)
        await waitStatus{!monitor.checking}
        precondition(monitor.state(a) == .available && monitor.state(b) == .unreachable && monitor.state(c) == .busy && monitor.state(locked) == .locked)
        precondition(Set(fake.captured)==Set(["linux.example.ts.net","work.example.ts.net","busy.example.ts.net","locked.example.ts.net"]) && fake.maximum<=3)
        precondition(monitor.state(excluded) == .unknown && monitor.state(invalid) == .unknown && fake.closed)
        let firstCount=fake.captured.count
        monitor.refresh()
        await waitStatus{monitor.checking}
        await waitStatus{!monitor.checking}
        precondition(fake.captured.count==firstCount+4)
        monitor.setVisible(false)
        let before=fake.captured.count;monitor.refresh()
        try? await Task.sleep(nanoseconds:80_000_000)
        precondition(fake.captured.count==before  && !monitor.checking)
        precondition(Home.statusAccessibilityValue(badge:"Available",selected:true)=="Selected, Available")
        precondition(Home.statusAccessibilityValue(badge:"Unreachable",selected:false)=="Unreachable")
        precondition(SavedReachability.unreachable.explanation.contains("may be offline"))
        precondition(Home.bundleVersion()==Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)

        // Same saved UUID at another address must not inherit stale metadata.
        var edited=a;edited.origin="https://replacement.example.ts.net:7443"
        let delayed=FakeSavedStatusTransport(nanos:160_000_000){$0.host.hasPrefix("replacement.") ? .busy : .available}
        let stale=SavedDeviceStatusMonitor(makeTransport:{delayed},debounce:10_000_000)
        stale.configure(saved:[a],excluding:[]);stale.setVisible(true)
        await waitStatus{stale.state(a) == .checking}
        stale.configure(saved:[edited],excluding:[])
        precondition(stale.state(a) == .unknown)
        await waitStatus{stale.state(edited) == .busy}
        precondition(stale.state(a) == .unknown)
        stale.refresh();await waitStatus{stale.checking}
        stale.setVisible(false)
        try? await Task.sleep(nanoseconds:200_000_000)
        precondition(stale.state(edited) != .checking  && !stale.checking)
        let timeoutFake=FakeSavedStatusTransport(nanos:150_000_000){_ in .available}
        let timeout=SavedDeviceStatusMonitor(makeTransport:{timeoutFake},limit:30_000_000,debounce:1_000_000)
        timeout.configure(saved:[a],excluding:[]);timeout.setVisible(true)
        await waitStatus{timeout.state(a) == .unreachable  && !timeout.checking}
        try? await Task.sleep(nanoseconds:160_000_000)
        precondition(timeout.state(a) == .unreachable && timeoutFake.closed)
        timeout.setVisible(false)
        // Bounded rounds rotate long libraries rather than scanning all hosts
        // concurrently or starving the final saved entries.
        let many=(0..<9).map{Device(name:"Fixture \($0)",origin:"https://fixture\($0).example.ts.net:7443")}
        let rotatingFake=FakeSavedStatusTransport(nanos:15_000_000){_ in .available}
        let rotating=SavedDeviceStatusMonitor(makeTransport:{rotatingFake},cadence:120_000_000,debounce:1_000_000)
        rotating.configure(saved:many,excluding:[]);rotating.setVisible(true)
        await waitStatus{!rotating.checking && rotatingFake.captured.count==6}
        precondition(rotatingFake.maximum<=3)
        await waitStatus{Set(rotatingFake.captured).count==9}
        rotating.setVisible(false)
        precondition(rotatingFake.maximum<=3)
        for mask in 0..<512 {
            let bit:(Int)->Bool={mask & (1<<$0) != 0}
            let actual=App.savedStatusVisible(isHub:bit(0),normal:bit(1),visible:bit(2),key:bit(3),foreground:bit(4),
                minimized:bit(5),occluded:bit(6),welcome:bit(7),terminating:bit(8))
            precondition(actual == (bit(0)&&bit(1)&&bit(2)&&bit(3)&&bit(4) && !bit(5) && !bit(6)&&bit(7) && !bit(8)))
        }
        print("PASS saved-device sidebar: checking/available/busy/locked/unreachable, saved-only/excluded-session, concurrency, refresh visibility, stale origin/cancel/timeout, accessible label and bundle-derived version")

        let endpoint=DiscoveryEndpoint("https://seed.example.ts.net:7443")!
        let identity:[String:Any]=["service":"tailremote","name":"Fixture","deviceType":"desktop","viewing":false]
        let reply:[String:Any]=["platform":"linux","connections":0,"displays":[["id":"fixture"]]]
        func client(_ routes:Set<String> = ["100.64.5.10"])->DiscoveryClient {
            DiscoveryClient(fixtureResolver:{_ in routes},protocols:[SavedStatusURLProtocol.self])
        }
        SavedStatusURLProtocol.plan(["/api/device":(200,identity),"/api/status":(200,reply)])
        let ok=client();let online=try! await ok.probeSaved(endpoint);ok.close()
        precondition(online == .available && SavedStatusURLProtocol.requests==["/api/device","/api/status"])
        var used=reply;used["connections"]=1
        SavedStatusURLProtocol.plan(["/api/device":(200,identity),"/api/status":(200,used)])
        let busyClient=client();let busy=try! await busyClient.probeSaved(endpoint);busyClient.close()
        precondition(busy == .busy)
        var same=reply;same["sameDevice"]=true
        SavedStatusURLProtocol.plan(["/api/device":(200,identity),"/api/status":(200,same)])
        let sameClient=client();let localState=try! await sameClient.probeSaved(endpoint);sameClient.close()
        precondition(localState == .localDevice)
        same["connections"]=1
        SavedStatusURLProtocol.plan(["/api/device":(200,identity),"/api/status":(200,same)])
        let incomingClient=client();let incomingState=try! await incomingClient.probeSaved(endpoint);incomingClient.close()
        precondition(incomingState == .localBusy)
        same["sameDevice"]=1
        SavedStatusURLProtocol.plan(["/api/device":(200,identity),"/api/status":(200,same)])
        let malformedClient=client();let malformedState=try? await malformedClient.probeSaved(endpoint);malformedClient.close()
        precondition(malformedState==nil)
        var wrong=identity;wrong["service"]="unrelated"
        SavedStatusURLProtocol.plan(["/api/device":(200,wrong),"/api/status":(200,reply)])
        let wrongClient=client();let wrongResult=try? await wrongClient.probeSaved(endpoint);wrongClient.close()
        precondition(wrongResult==nil && SavedStatusURLProtocol.requests==["/api/device"])
        SavedStatusURLProtocol.plan(["/api/device":(302,identity),"/api/status":(200,reply)])
        let redirected=client();let redirectResult=try? await redirected.probeSaved(endpoint)
        precondition(redirectResult==nil && SavedStatusURLProtocol.requests==["/api/device"])
        let url=URL(string:endpoint.origin+"/api/device")!
        let http=HTTPURLResponse(url:url,statusCode:302,httpVersion:nil,headerFields:["Location":"https://outside.example.com"])!
        let temp=URLSession(configuration:.ephemeral),task=temp.dataTask(with:url)
        var returned:URLRequest?=URLRequest(url:url)
        redirected.urlSession(temp,task:task,willPerformHTTPRedirection:http,newRequest:URLRequest(url:URL(string:"https://outside.example.com")!)){returned=$0}
        precondition(returned==nil)
        temp.invalidateAndCancel();redirected.close()
        SavedStatusURLProtocol.plan(["/api/device":(200,identity)])
        let publicClient=client(["100.64.5.10","8.8.8.8"]);let badRoute=try? await publicClient.probeSaved(endpoint);publicClient.close()
        precondition(badRoute==nil && SavedStatusURLProtocol.requests.isEmpty)
        print("PASS actual saved-host metadata transport: GET device/status only, verified identity/busy, wrong service rejected before status, redirects refused, public DNS veto, no cookies/credentials")
    }

    func savedStatusProof(folder:URL) async throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let a=try Device(name:"Linux Desktop",origin:"linux.example.ts.net:7443").normalized(),
            b=try Device(name:"Mac Workstation",origin:"mac.example.ts.net:7443").normalized(),
            c=try Device(name:"Workshop PC",origin:"workshop.example.ts.net:7443").normalized(),
            d=try Device(name:"Studio",origin:"studio.example.ts.net:7443").normalized()
        dashboard.cancelLookup();dashboard.library=Library(devices:[a,b,c,d],selected:a.id);dashboard.editing=nil
        dashboard.info=try HostStatus(["platform":"linux","connections":0,"sessionLocked":true,"canUnlock":true,"displays":[["id":"demo","name":"Example display","width":1920,"height":1080,"primary":true]]])
        dashboard.savedStatus.fixtureState([(a,.locked),(b,.unreachable),(c,.checking),(d,.busy)])
        showWelcome(true)
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
        precondition(peer==nil && children.isEmpty && version?.isEmpty == false && Home.bundleVersion()==version)
        for (name,width,height,appearance) in [
            ("Saved-Status-Dark",940.0,620.0,NSAppearance.Name.darkAqua),
            ("Saved-Status-Light",940.0,620.0,NSAppearance.Name.aqua),
            ("Saved-Status-Compact",680.0,400.0,NSAppearance.Name.darkAqua)
        ] {
            NSApp.appearance=NSAppearance(named:appearance);win.appearance=NSAppearance(named:appearance)
            win.setContentSize(NSSize(width:width,height:height))
            let view=win.contentView!
            for _ in 0..<6 {view.layoutSubtreeIfNeeded();try await Task.sleep(nanoseconds:60_000_000)}
            view.displayIfNeeded()
            precondition(view.bounds.width==width && welcome.frame.width==width)
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        print("PASS actual native saved-status and bundle version dark/light/compact layout proofs, synthetic only")
    }
}
