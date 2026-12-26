// SPDX-License-Identifier: AGPL-3.0
import Foundation

/// Read-only, bounded GET requests. Reuse the production Tailnet DNS guard;
/// keep Apple's normal TLS trust and do not follow redirects or carry cookies.
final class DiscoveryClient:NSObject,URLSessionTaskDelegate,SavedStatusTransport,@unchecked Sendable {
    private let resolver:@Sendable(Device) async throws -> Set<String>
    private let fixtureProtocols:[AnyClass]?
    override init() {
        resolver={try await Tailnet.resolve($0)};fixtureProtocols=nil
        super.init()
    }
    init(fixtureResolver:@escaping @Sendable(Device) async throws -> Set<String>,protocols:[AnyClass]) {
        precondition(CommandLine.arguments.contains("--fixture"),"Offline discovery transport fixture only")
        resolver=fixtureResolver;fixtureProtocols=protocols;super.init()
    }
    private lazy var client:URLSession = {
        let configuration=URLSessionConfiguration.ephemeral
        configuration.urlCache=nil;configuration.urlCredentialStorage=nil;configuration.httpCookieStorage=nil
        configuration.httpShouldSetCookies=false;configuration.timeoutIntervalForRequest=4
        configuration.timeoutIntervalForResource=6;configuration.waitsForConnectivity=false
        if let fixtureProtocols {configuration.protocolClasses=fixtureProtocols}
        return URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
    }()
    private let lock=NSLock()
    private func session()->URLSession {lock.withLock{client}}
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
    func urlSession(_ session:URLSession,task:URLSessionTask,didReceive challenge:URLAuthenticationChallenge,completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void){
        // The default server-trust evaluation checks the genuine hostname/TLS
        // chain. Never send an HTTP auth credential to discovery candidates.
        if challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust {completionHandler(.performDefaultHandling,nil)}
        else {completionHandler(.cancelAuthenticationChallenge,nil)}
    }
    func close(){session().invalidateAndCancel()}
    private struct Reply {
        let payload:Any
        let discoveryIncomplete:Bool
    }
    private func get(_ endpoint:DiscoveryEndpoint,path:String) async throws->Reply {
        guard ["/api/device","/api/status","/api/peers"].contains(path),let device=endpoint.device,
              let url=URL(string:endpoint.origin+path) else{throw ViewerError("Invalid discovery request.")}
        try Task.checkCancellation()
        let routes=try await resolver(device) // every DNS answer must be a Tailscale IP
        guard !routes.isEmpty,routes.allSatisfy(Tailnet.allowed) else{throw ViewerError("Device resolved outside Tailscale.")}
        try Task.checkCancellation()
        var req=URLRequest(url:url);req.httpMethod="GET";req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(endpoint.origin,forHTTPHeaderField:"Origin");req.setValue("application/json",forHTTPHeaderField:"Accept")
        let (bytes,response)=try await session().bytes(for:req)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==url,
              http.expectedContentLength<=Int64(DiscoveryPolicy.maximumBytes) else{throw ViewerError("Host discovery response unavailable.")}
        var data=Data();data.reserveCapacity(min(8192,DiscoveryPolicy.maximumBytes))
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count<DiscoveryPolicy.maximumBytes else{throw ViewerError("Discovery response too large.")}
            data.append(byte)
        }
        return Reply(payload:try JSONSerialization.jsonObject(with:data),
                     discoveryIncomplete:path=="/api/peers" && http.value(forHTTPHeaderField:"X-Discovery-Complete")=="0")
    }
    private func verifiedPayload(_ endpoint:DiscoveryEndpoint) async throws->(DiscoveredDevice,[String:Any]) {
        let device=try await get(endpoint,path:"/api/device").payload
        // Reject unrelated online machines before even asking for /api/status.
        guard let identity=device as? [String:Any],identity["service"] as? String == "tailremote" else{throw ViewerError("The address does not identify a TailRemote host.")}
        let status=try await get(endpoint,path:"/api/status").payload
        guard let item=DiscoveryPolicy.verified(endpoint:endpoint,device:device,status:status),let payload=status as? [String:Any] else{throw ViewerError("The TailRemote identity or platform could not be verified.")}
        return (item,payload)
    }
    func verify(_ endpoint:DiscoveryEndpoint) async throws->DiscoveredDevice {
        try await verifiedPayload(endpoint).0
    }
    func probeSaved(_ endpoint:DiscoveryEndpoint) async throws->SavedReachability {
        let (device,payload)=try await verifiedPayload(endpoint)
        let status=try HostStatus(payload)
        guard status.platform != .unknown else{throw ViewerError("Unverified host status.")}
        return status.sessionLocked ? .locked : status.busy || device.viewing ? .busy : .available
    }
    func peers(_ verified:DiscoveredDevice,deadline:TimeInterval) async throws->[DiscoveryCandidate] {
        // TailRemote 2.5 populates the peer cache asynchronously. An exact
        // incomplete header on a verified seed permits two short follow-ups;
        // never follow newly listed peers or retry arbitrary errors. Each GET
        // repeats the same DNS, TLS, URL, payload and size validation. Keep
        // the search's existing 22-second cancellation/deadline and caps.
        let backoffs:[UInt64]=[150_000_000,400_000_000]
        let cutoff=min(deadline,ProcessInfo.processInfo.systemUptime+2.5)
        var candidates=[DiscoveryCandidate]()
        for attempt in 0...backoffs.count {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime<deadline,attempt==0 || ProcessInfo.processInfo.systemUptime<cutoff else{break}
            let reply=try await get(verified.endpoint,path:"/api/peers")
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime<deadline else{break}
            guard let rows=reply.payload as? [Any],rows.count<=DiscoveryPolicy.maximumPeers else{throw ViewerError("Invalid peer discovery response.")}
            candidates=DiscoveryPolicy.unique(candidates+DiscoveryPolicy.peers(rows,seed:verified.endpoint))
            guard reply.discoveryIncomplete,attempt<backoffs.count,candidates.count<DiscoveryPolicy.maximumCandidates else{break}
            let delay=backoffs[attempt]
            guard ProcessInfo.processInfo.systemUptime+Double(delay)/1_000_000_000<cutoff else{break}
            try await Task.sleep(nanoseconds:delay)
        }
        return candidates
    }
}
