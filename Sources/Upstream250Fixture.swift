// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Foundation
import WebRTC

/// The real DiscoveryClient URLSession path, no DNS/HTTP sockets. All replies
/// and names are synthetic; never inspect a user's host or profile.
private final class Upstream250Protocol:URLProtocol,@unchecked Sendable {
    struct Reply {
    let code:Int,headers:[String:String],data:Data
    static func json(_ data:Any,header:String?=nil,code:Int=200)->Reply {
        var headers=["Content-Type":"application/json"]
        if let header {headers["x-discovery-complete"]=header}
        return Reply(code:code,headers:headers,data:try! JSONSerialization.data(withJSONObject:data))
    }
    }
    private static let lock=NSLock()
    private static var responses:[String:[Reply]]=[:],seen:[String]=[]
    static func plan(_ items:[String:[Reply]]) {lock.withLock{responses=items;seen=[]}}
    static var requests:[String]{lock.withLock{seen}}
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading() {
        let path=request.url!.path
        precondition(request.httpMethod=="GET" && request.url?.host=="seed.example.ts.net")
        precondition(request.url?.port==7443 && request.value(forHTTPHeaderField:"Authorization")==nil && request.value(forHTTPHeaderField:"Cookie")==nil)
        let reply=Self.lock.withLock {()->Reply? in
            Self.seen.append(path)
            guard var list=Self.responses[path],!list.isEmpty else{return nil}
            let item=list.removeFirst();Self.responses[path]=list;return item
        }
        guard let reply else{client?.urlProtocol(self,didFailWithError:ViewerError("Unexpected fixture request"));return}
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:reply.code,httpVersion:"HTTP/1.1",headerFields:reply.headers)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:reply.data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
private final class RetryRoutes:@unchecked Sendable {
    private let lock=NSLock()
    private var count=0
    func next()->Set<String> {lock.withLock{count+=1;return count==1 ? ["100.64.5.10"] : ["8.8.8.8"]}}
}

extension App {
    func upstream250Fixture() async {
        precondition(CommandLine.arguments.contains("--fixture"))
        let seed=DiscoveryEndpoint("https://seed.example.ts.net:7443")!
        let identity:[String:Any]=["service":"tailremote","name":"Fixture","deviceType":"desktop","viewing":false]
        let ordinary:[String:Any]=["platform":"linux","connections":0,"displays":[["id":"demo","width":1920,"height":1080,"primary":true]],"codecs":["H264"]]
        var locked=ordinary;locked["sessionLocked"]=true;locked["canUnlock"]=true
        let prior=try! HostStatus(ordinary),now=try! HostStatus(locked)
        precondition(prior.connectable && !prior.sessionLocked && !prior.canUnlock && !now.connectable && now.sessionLocked && now.canUnlock)
        precondition((try? prior.select(seed.device!)) != nil)
        do { _=try now.select(seed.device!);preconditionFailure("Locked host should reject before offer") }
        catch {precondition(error.localizedDescription==HostSessionEnd.locked.message)}
        var malformed=locked;malformed["sessionLocked"]=1
        precondition((try? HostStatus(malformed))==nil)
        let client=DiscoveryClient(fixtureResolver:{_ in ["100.64.5.10"]},protocols:[Upstream250Protocol.self])
        Upstream250Protocol.plan(["/api/device":[.json(identity)],"/api/status":[.json(ordinary)]])
        let verified=try! await client.verify(seed)
        precondition(!verified.sessionLocked)
        Upstream250Protocol.plan(["/api/device":[.json(identity),.json(identity)],"/api/status":[.json(locked),.json(locked)]])
        let lockedItem=try! await client.verify(seed)
        let lockedBadge=try! await client.probeSaved(seed)
        precondition(lockedItem.sessionLocked && lockedBadge == .locked)

        func hint(_ name:String,_ suffix:String="example.ts.net")->[String:Any] {
            ["name":name,"dns":"\(name).\(suffix)","url":"https://\(name).\(suffix):7443","available":true]
        }
        let a=hint("alpha"),b=hint("beta"),bad=hint("wrong","foreign.ts.net")
        let deadline:()->TimeInterval={ProcessInfo.processInfo.systemUptime+2.4}
        // Missing and completed headers: exactly one fetch, as with 2.4.
        for header in [nil,"1","unexpected","0, 0"] as [String?] {
            Upstream250Protocol.plan(["/api/peers":[.json([a],header:header)]])
            let list=try! await client.peers(verified,deadline:deadline())
            precondition(list.map(\.endpoint.host)==["alpha.example.ts.net"] && Upstream250Protocol.requests.count==1)
        }
        Upstream250Protocol.plan(["/api/peers":[.json([],header:"0"),.json([a,bad],header:"0"),.json([a,b,bad],header:"1")]])
        let result=try! await client.peers(verified,deadline:deadline())
        precondition(result.map(\.endpoint.host)==["alpha.example.ts.net","beta.example.ts.net"] && Upstream250Protocol.requests==Array(repeating:"/api/peers",count:3))
        // Persistently cold cache stops at the attempt budget, preserving
        // only same-tailnet capped hints for subsequent independent checks.
        Upstream250Protocol.plan(["/api/peers":[.json([a],header:"0"),.json([b],header:"0"),.json([a],header:"0")]])
        let capped=try! await client.peers(verified,deadline:deadline())
        precondition(capped.count==2 && Upstream250Protocol.requests.count==3)
        Upstream250Protocol.plan(["/api/peers":[.json([a],header:"0")]])
        _=try! await client.peers(verified,deadline:ProcessInfo.processInfo.systemUptime+0.04)
        precondition(Upstream250Protocol.requests.count==1)
        Upstream250Protocol.plan(["/api/peers":[.json([a],header:"0")]])
        let cancelled=Task{try await client.peers(verified,deadline:deadline())}
        while Upstream250Protocol.requests.isEmpty {try? await Task.sleep(nanoseconds:5_000_000)}
        cancelled.cancel()
        let cancelledResult=try? await cancelled.value
        precondition(cancelledResult==nil && Upstream250Protocol.requests.count==1)
        for badReply in [Upstream250Protocol.Reply.json(["peers":[a]],header:"0"),.json(Array(repeating:a,count:65),header:"0"),.json([a],header:"0",code:503)] {
            Upstream250Protocol.plan(["/api/peers":[badReply]])
            let result=try? await client.peers(verified,deadline:deadline())
            precondition(result==nil && Upstream250Protocol.requests.count==1)
        }
        client.close()
        let routes=RetryRoutes();let untrusted=DiscoveryClient(fixtureResolver:{_ in routes.next()},protocols:[Upstream250Protocol.self])
        Upstream250Protocol.plan(["/api/peers":[.json([a],header:"0")]])
        let veto=try? await untrusted.peers(verified,deadline:deadline());untrusted.close()
        precondition(veto==nil && Upstream250Protocol.requests.count==1)
        print("PASS TailRemote 2.5 discovery retries: actual URLSession mock, partial cache merge, bounded attempts/deadline/cancel, missing and completed header, cap/schema/HTTP rejection, retry DNS veto, same seed only and locked badge")

        let error=try! JSONSerialization.data(withJSONObject:["code":"session-locked","error":"Untrusted text ignored"])
        precondition(HostSessionEnd.offerConflict(path:"/api/offer",method:"POST",code:409,sameURL:true,data:error) == .locked)
        for (path,method,code,same) in [("/api/status","POST",409,true),("/api/offer","GET",409,true),("/api/offer","POST",400,true),("/api/offer","POST",409,false)] {
            precondition(HostSessionEnd.offerConflict(path:path,method:method,code:code,sameURL:same,data:error)==nil)
        }
        precondition(HostSessionEnd.offerConflict(path:"/api/offer",method:"POST",code:409,sameURL:true,data:Data(repeating:32,count:16_385))==nil)
        for raw in ["session-locked ","SESSION-LOCKED","display-configuration-changed","\u{0}session-locked", "hello"] {precondition(HostSessionEnd.fromChannel(Data(raw.utf8),binary:false)==nil)}
        precondition(HostSessionEnd.fromChannel(Data("session-locked".utf8),binary:true)==nil)
        for terminal in [HostSessionEnd.locked,.replaced,.directionSwitched] {
            let session=App();session.dashboard.library=Library(devices:[seed.device!],selected:nil);session.configureWindow()
            // No offer or SDP, no ICE gathering or authenticated host call.
            let r=Receiver(sink:Mailbox(),device:seed.device!)
            let (reliable,lossy)=r.fixtureLifecycleChannels()
            session.peer=r
            var errors=[String](),sent=[Data]()
            r.onFailure={ [weak session,weak r] reason in
                guard let session,let r,session.peer === r else{return}
                errors.append(reason);session.stop(reason)
            }
            // Memory-only input, held synthetic key/button and pending initial
            // Control. Real stop/disarm must release and clear every state.
            session.screen.input.send={data,_ in sent.append(data);return true}
            session.screen.input.enabled=true;session.control.state = .on
            session.screen.input.key(0,down:true);session.screen.input.pointer(2,(10,10))
            session.initialControl.begin(optedIn:true,deliberateConnect:true)
            let packet=RTCDataBuffer(data:Data(terminal.rawValue.utf8),isBinary:false)
            r.dataChannel(lossy,didReceiveMessageWith:packet)
            r.dataChannel(reliable,didReceiveMessageWith:RTCDataBuffer(data:packet.data,isBinary:true))
            r.dataChannel(reliable,didReceiveMessageWith:RTCDataBuffer(data:Data("session-locked\n".utf8),isBinary:false))
            try? await Task.sleep(nanoseconds:40_000_000)
            precondition(errors.isEmpty && session.peer === r && session.screen.input.enabled)
            r.dataChannel(reliable,didReceiveMessageWith:packet)
            for _ in 0..<100 {if session.peer==nil && session.cleanup==nil {break};try? await Task.sleep(nanoseconds:10_000_000)}
            precondition(errors==[terminal.message] && session.peer==nil && r.closed && session.cleanup==nil)
            precondition(!session.screen.input.enabled && session.control.state == .off && !session.initialControl.pending && session.screen.input.keysDown.isEmpty && session.screen.input.buttons.isEmpty && sent.count>=4)
            precondition(session.dashboard.error==terminal.message && session.connect.title=="Reconnect" && session.screen.input.send==nil)
            r.dataChannel(reliable,didReceiveMessageWith:packet)
            try? await Task.sleep(nanoseconds:20_000_000)
            precondition(errors.count==1)
            session.win.delegate=nil;session.win.close()
        }
        print("PASS TailRemote 2.5 lock lifecycle: older status, strict new flags, preflight guard, specific authenticated offer conflict, exact reliable-channel events, real stop/disarm held input and pending Control, no reconnect, stale/lossy/binary/unknown messages ignored")
    }
}
