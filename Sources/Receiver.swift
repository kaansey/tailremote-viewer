// SPDX-License-Identifier: AGPL-3.0
// Based on TailRemote v2.4.0 BlackBoxReceiverPeer.swift and web/session.js.
import Foundation
import WebRTC
import RTCAudioDeviceSupport

struct ViewerError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

final class Host: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = Host()
    private let fixtureProtocols:[AnyClass]?
    override init(){fixtureProtocols=nil;super.init()}
    init(fixtureProtocols:[AnyClass]) {
        precondition(CommandLine.arguments.contains("--fixture"))
        self.fixtureProtocols=fixtureProtocols;super.init()
    }
    private lazy var client: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.httpCookieStorage = nil
        c.timeoutIntervalForResource = 10
        if let fixtureProtocols {c.protocolClasses=fixtureProtocols}
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func makeRequest(_ device:Device, _ path:String, _ method:String, _ body:[String:Any]?) throws -> URLRequest {
        let origin = try device.normalized().origin
        guard let url = URL(string:origin+path) else { throw ViewerError("Invalid host") }
        var req = URLRequest(url:url)
        req.httpMethod = method
        req.setValue(origin, forHTTPHeaderField: "Origin")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @MainActor func request(_ device:Device, _ path: String, _ method: String = "GET", _ body: [String:Any]? = nil) async throws -> [String:Any] {
        let req=try Self.makeRequest(device,path,method,body)
        let (data, response) = try await client.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            if let conflict=HostOfferConflict.recognize(path:path,method:method,code:code,sameURL:response.url==req.url,data:data) {
                throw ViewerError(conflict.message)
            }
            throw ViewerError("TailRemote returned HTTP \(code)")
        }
        if data.isEmpty || method == "DELETE" { return [:] }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String:Any] else {
            throw ViewerError("Invalid host response")
        }
        return json
    }

    @MainActor static func inspect(_ device:Device) async throws -> (HostStatus,Set<String>) {
        let routes = try await Tailnet.resolve(device)
        try Task.checkCancellation()
        let info = try await shared.request(device,"/api/status")
        return (try HostStatus(info),routes)
    }

    // Pass only DNS-pinned UDP host candidates to WebRTC, including the
    // connection and RTCP defaults. An authenticated dual-stack host may
    // advertise a second address that MagicDNS did not resolve: exclude it.
    static func validatedAnswer(_ answer:String,routes:Set<String>) throws->String {
        let result=try PinnedICE.sanitize(answer,routes:routes)
        print("ICE route policy: retained \(result.retained) DNS-pinned candidate(s), discarded \(result.discarded) unmatched Tailnet alternate(s)")
        return result.sdp
    }
}

final class Receiver: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    static let playbackDevice = PlaybackOnlyAudioDevice()
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        RTCSetMinDebugLogLevel(.error)
        let f = RTCPeerConnectionFactory(encoderFactory:nil,decoderFactory:ReceiverVideoDecoderFactory(),audioDevice:playbackDevice)
        let options = RTCPeerConnectionFactoryOptions()
        options.ignoreVPNNetworkAdapter = false
        options.ignoreLoopbackNetworkAdapter = true
        f.setOptions(options)
        return f
    }()
    private var pc: RTCPeerConnection!
    private var audioTransceiver:RTCRtpTransceiver?
    private var audioTrack:RTCAudioTrack?
    private var audioNegotiated=false
    private var wantsAudio=false
    private(set) var audioState:RemoteAudioState = .muted
    private(set) var streamTarget:StreamTarget?
    var streamMode:StreamMode { streamTarget?.mode ?? device.mode }
    var onAudioState:((RemoteAudioState)->Void)?
    private var input: RTCDataChannel?
    private var mouse: RTCDataChannel?
    private var track: RTCVideoTrack?
    let sink: RTCVideoRenderer
    var closed = false
    var id: String?
    var onFailure: ((String) -> Void)?
    var onCursor: ((Bool?,String?) -> Void)?
    var onInputDrain: (() -> Void)?
    private let inputDrainLock = NSLock()
    private var inputDrainScheduled = false
    var inputCount = 0
    var ready: Bool { input?.readyState == .open }
    var state: RTCPeerConnectionState { pc.connectionState }

    let device:Device
    var currentDisplayID:String { streamTarget?.display.id ?? "" }
    private(set) var platform:RemoteOS = .unknown
    var targetFPS:Int { streamTarget?.fps ?? 60 }
    private var hostWindow = RateWindow()
    private var pendingMeasurement = false
    private var sampleFailures = 0

    // Read only this session’s cumulative frame count. A slow or unsupported
    // stats endpoint cannot block WebRTC callbacks or the window.
    @MainActor func pollHost() {
        guard !closed, !pendingMeasurement, sampleFailures < 3, let id else { return }
        pendingMeasurement = true
        Task {
            defer { pendingMeasurement = false }
            let start = ProcessInfo.processInfo.systemUptime
            let sample = try? await Host.shared.request(device,"/api/sessions/" + id + "/stats")
            guard !closed else { return }
            let finish = ProcessInfo.processInfo.systemUptime
            guard let count = (sample?["framesEncoded"] as? NSNumber)?.intValue else {
                sampleFailures += 1
                return
            }
            sampleFailures = 0
            hostWindow.observe(count,at:(start+finish)/2)
        }
    }

    @MainActor var hostFPS:String { hostWindow.read(at:ProcessInfo.processInfo.systemUptime) }
    private var routes = Set<String>()
    init(sink: RTCVideoRenderer, device:Device) {
        self.device = device
        self.sink = sink
        super.init()
    }

    @MainActor func connect(viewerHz:Int) async throws {
        let (status,addresses) = try await Host.inspect(device)
        guard !closed else { return }
        platform = status.platform
        print("Remote OS",platform.title)
        routes = addresses
        let (display,codec) = try status.select(device)
        let target = device.target(display, viewerHz:viewerHz)
        print("Selected",codec,"stream limit",device.size.title,"target fps",target.fps)
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = []
        config.tcpCandidatePolicy = .disabled
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self)
        else { throw ViewerError("Cannot create WebRTC peer") }
        pc = peer
        let v = RTCRtpTransceiverInit()
        v.direction = .recvOnly
        guard let transceiver = peer.addTransceiver(of: .video, init: v) else { throw ViewerError("No receiver") }
        let caps = Self.factory.rtpReceiverCapabilities(forKind: "video").codecs
        let selected = caps.filter { $0.name.uppercased() == codec }
        guard !selected.isEmpty else { throw ViewerError("\(codec) decoder unavailable") }
        try transceiver.setCodecPreferences(selected + caps.filter { $0.name.lowercased() == "rtx" }, error: ())
        let reliable = RTCDataChannelConfiguration()
        reliable.isOrdered = true
        input = peer.dataChannel(forLabel: "input", configuration: reliable)
        guard let input else { throw ViewerError("Cannot create input channel") }
        input.delegate = self
        let lossy = RTCDataChannelConfiguration()
        lossy.isOrdered = false
        lossy.maxRetransmits = 0
        mouse = peer.dataChannel(forLabel: "mouse", configuration: lossy)
        mouse?.delegate = self
        let offer = try await peer.offer(for: constraints)
        guard !closed else { return }
        try await peer.setLocalDescription(offer)
        // TailRTC is ICE-lite. As in the web client, send the initial SDP without
        // LAN candidates. Connectivity checks go to the authenticated answer.
        let sdp = offer.sdp.components(separatedBy: "\r\n").filter { !$0.hasPrefix("a=candidate:") }.joined(separator: "\r\n")
        guard !closed else { return }
        // A missing clientId keeps the Linux host from replacing a concurrent viewer.
        let answer = try await Host.shared.request(device,"/api/offer","POST",
                                                    device.offer(sdp,target:target,codec:codec))
        guard let sid = answer["sessionID"] as? String, sid.range(of: "^[A-Za-z0-9_-]{1,64}$",options:.regularExpression) != nil
        else { throw ViewerError("Missing session ID") }
        id = sid
        guard !closed else { await deleteSession(); return }
        guard let remote = answer["sdp"] as? String else { throw ViewerError("Missing answer") }
        let pinned=try Host.validatedAnswer(remote,routes:routes)
        streamTarget = target
        try await peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: pinned))
    }

    @MainActor func didSwitchDisplay(_ target:StreamTarget) {
        guard !closed else { return }
        streamTarget = target
        _ = control("request-keyframe")
    }

    @MainActor func updateStreamMode(_ mode:StreamMode, viewerHz:Int, forceFPS:Bool = false) async throws {
        guard !closed, ready, let id, let current=streamTarget else { throw ViewerError("Session not ready") }
        let selected=current.display.id
        // The live display selector may have changed refresh capabilities.
        // Refresh the actual selected monitor, not the original saved display.
        let raw=try await Host.shared.request(device,"/api/status")
        let display=try StreamMode.currentDisplay(raw,id:selected)
        guard !closed, self.id == id, selected == currentDisplayID, !Task.isCancelled else { throw CancellationError() }
        let target=device.target(display,viewerHz:viewerHz,mode:mode)
        // A window moving between local screens only changes FPS. Leave
        // automatic bitrate, saved preferences and the current mode intact.
        if let body=target.updateRequest(from:current,forceFPS:forceFPS) {
            _ = try await Host.shared.request(device,"/api/sessions/"+id+"/stream","POST",body)
            guard !closed, self.id == id, selected == currentDisplayID, !Task.isCancelled else { throw CancellationError() }
        }
        streamTarget=target
    }

    @MainActor private func publishAudio(_ value:RemoteAudioState) {
        audioState=value
        onAudioState?(value)
    }
    private func localMute(_ track:RTCAudioTrack?) {
        track?.source.volume=0
        track?.isEnabled=false
    }
    @MainActor private func unmuteTrack() {
        guard !closed,wantsAudio,audioNegotiated,let audioTrack else { return }
        guard !Self.playbackDevice.hasOutputFailure else {
            wantsAudio=false
            localMute(audioTrack)
            publishAudio(.unavailable("Local audio output could not start"))
            return
        }
        audioTrack.source.volume=1
        audioTrack.isEnabled=true
        publishAudio(.enabled)
    }

    static func addReceiveOnlyAudio(to peer:RTCPeerConnection) throws -> RTCRtpTransceiver {
        let direction=RTCRtpTransceiverInit()
        direction.direction = .recvOnly
        guard let audio=peer.addTransceiver(of:.audio,init:direction),audio.sender.track == nil else {
            throw ViewerError("Receive-only audio is unavailable")
        }
        let track=audio.receiver.track as? RTCAudioTrack
        track?.source.volume=0
        track?.isEnabled=false
        return audio
    }

    @MainActor func setRemoteSound(_ enable:Bool) async {
        guard !closed, ready, let id, let pc else { return }
        if !enable {
            wantsAudio=false
            localMute(audioTrack)
            publishAudio(.muted)
            return
        }
        guard audioState != .requesting else { return }
        if case .unavailable = audioState { return }
        wantsAudio=true
        if audioNegotiated {
            unmuteTrack()
            return
        }
        publishAudio(.requesting)
        var offered=false
        do {
            let audio=try Self.addReceiveOnlyAudio(to:pc)
            audioTransceiver=audio
            let localTrack=audio.receiver.track as? RTCAudioTrack
            localMute(localTrack)
            let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
            let offer=try await pc.offer(for:constraints)
            guard !closed else { return }
            let stereo=RTCSessionDescription(type:.offer,sdp:AudioSDP.stereoOffer(offer.sdp))
            try await pc.setLocalDescription(stereo)
            offered=true
            guard !closed else { return }
            let sdp=stereo.sdp.components(separatedBy:"\r\n").filter { !$0.hasPrefix("a=candidate:") }.joined(separator:"\r\n")
            let answer=try await Host.shared.request(device,"/api/sessions/"+id+"/audio","POST",["sdp":sdp])
            guard !closed,self.id == id else { return }
            guard let remote=answer["sdp"] as? String else { throw ViewerError("Host did not return an audio answer") }
            let pinned=try Host.validatedAnswer(remote,routes:routes)
            guard AudioSDP.canReceive(pinned) else { throw ViewerError("Host did not accept audio playback") }
            try await pc.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:pinned))
            guard !closed else { return }
            audioNegotiated=true
            if audioTrack == nil { audioTrack=audio.receiver.track as? RTCAudioTrack }
            guard audioTrack != nil else { throw ViewerError("Host did not provide an audio track") }
            unmuteTrack()
        } catch {
            wantsAudio=false
            localMute(audioTrack)
            if offered && !closed && pc.signalingState == .haveLocalOffer {
                // Leave the existing video session stable if the host rejects
                // optional audio. A failed rollback is surfaced, not hidden.
                do { try await pc.setLocalDescription(RTCSessionDescription(type:.rollback,sdp:"")) }
                catch { if !closed { publishAudio(.unavailable("Audio negotiation failed; reconnect to retry")) }; return }
            }
            if !closed { publishAudio(.unavailable("Host audio not available; reconnect to retry")) }
        }
    }

    @MainActor func checkAudioOutput() {
        if audioState == .enabled && Self.playbackDevice.hasOutputFailure {
            wantsAudio=false; localMute(audioTrack)
            publishAudio(.unavailable("Local audio output failed"))
        }
    }

    @MainActor func fixtureLifecycleChannels() -> (RTCDataChannel,RTCDataChannel) {
        precondition(CommandLine.arguments.contains("--fixture"),"Offline lifecycle fixture only")
        precondition(pc==nil && id==nil && !closed)
        let cfg=RTCConfiguration();cfg.sdpSemantics = .unifiedPlan;cfg.iceServers=[]
        pc=Self.factory.peerConnection(with:cfg,constraints:RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil),delegate:self)!
        let reliable=RTCDataChannelConfiguration();reliable.isOrdered=true
        let lossy=RTCDataChannelConfiguration();lossy.isOrdered=false;lossy.maxRetransmits=0
        input=pc.dataChannel(forLabel:"input",configuration:reliable)!
        mouse=pc.dataChannel(forLabel:"mouse",configuration:lossy)!
        return (input!,mouse!)
    }

    func control(_ message: String) -> Bool {
        guard ready, ["video-ready","request-keyframe"].contains(message) else { return false }
        return input?.sendData(RTCDataBuffer(data: Data(message.utf8), isBinary: false)) == true
    }

    func continuousWritable(_ hover:Bool) -> Bool {
        guard !closed, ready, let input, input.bufferedAmount == 0 else { return false }
        if hover, let mouse, mouse.readyState == .open { return mouse.bufferedAmount == 0 }
        return true
    }

    func send(_ bytes: Data, hover: Bool) -> Bool {
        guard !closed, ready else { return false }
        let channel = hover && mouse?.readyState == .open ? mouse : input
        let sent = channel?.sendData(RTCDataBuffer(data: bytes, isBinary: true)) == true
        if sent { inputCount += 1 }
        return sent
    }

    @MainActor func deleteSession() async {
        guard let id else { return }
        self.id = nil
        do {
            _ = try await Host.shared.request(device,"/api/sessions/" + id, "DELETE")
            print("Session removed")
        } catch { print("Session cleanup HTTP request failed") }
    }

    func close() {
        closed = true
        wantsAudio=false
        localMute(audioTrack)
        audioTrack=nil
        audioTransceiver=nil
        onAudioState=nil
        track?.remove(sink)
        track = nil
        input?.delegate = nil
        mouse?.delegate = nil
        onInputDrain = nil
        input?.close()
        mouse?.close()
        pc?.delegate = nil
        pc?.close()
    }

    func stats() async -> String {
        guard let pc else { return "" }
        let report = await pc.statistics().statistics
        var route = "pending"
        var video = ""
        for stat in report.values {
            let v = stat.values
            func value(_ key: String) -> Double { (v[key] as? NSNumber)?.doubleValue ?? 0 }
            if stat.type == "candidate-pair", v["nominated"] as? Bool == true,
               let key = v["remoteCandidateId"] as? String, let dest = report[key]?.values {
                let pinned = PinnedICE.matches(dest["ip"] as? String ?? "",routes:routes) && dest["candidateType"] as? String == "host"
                route = (pinned ? "tailnet" : "unconfirmed") + String(format: " %.1f ms RTT", value("currentRoundTripTime")*1000)
            }
            if stat.type == "inbound-rtp", v["kind"] as? String == "video" {
                let mime = report[v["codecId"] as? String ?? ""]?.values["mimeType"] as? String ?? "?"
                let decode = 1000*value("totalDecodeTime")/max(1,value("framesDecoded"))
                let jitter = 1000*value("jitterBufferDelay")/max(1,value("jitterBufferEmittedCount"))
                video = String(format: "%@  %.2f ms decode  %.2f ms buffer  %.0f lost", mime,decode,jitter,value("packetsLost"))
            }
        }
        return video + "  " + route
    }

    func peerConnection(_ p: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        if let audio = receiver.track as? RTCAudioTrack {
            // Never play a remote track simply because it arrived. A separate
            // deliberate speaker action must authorize this receiver's playout.
            localMute(audio)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed, self.audioTransceiver?.receiver.receiverId == receiver.receiverId else { return }
                self.audioTrack=audio
                self.unmuteTrack()
            }
            return
        }
        guard let t = receiver.track as? RTCVideoTrack else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.track = t
            t.add(self.sink)
        }
    }
    func peerConnection(_ p: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        if state == .failed {
            DispatchQueue.main.async { [weak self] in self?.onFailure?("Connection failed") }
        }
    }
    func dataChannelDidChangeState(_ channel: RTCDataChannel) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            if channel === self.input && channel.readyState == .closed {
                self.onFailure?("Input channel closed")
            } else if channel === self.mouse || channel === self.input {
                // Optional mouse channel closure falls back to reliable input.
                self.onInputDrain?()
            }
        }
    }
    func dataChannel(_ channel: RTCDataChannel, didChangeBufferedAmount amount: UInt64) {
        // Keep callback delivery itself bounded while the signaling thread
        // drains many packets. The UI thread checks current channel state.
        let schedule = inputDrainLock.withLock {
            guard !inputDrainScheduled else { return false }
            inputDrainScheduled = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.inputDrainLock.withLock { self.inputDrainScheduled = false }
            guard !self.closed else { return }
            self.onInputDrain?()
        }
    }
    func dataChannel(_ channel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let b = buffer.data
        if !buffer.isBinary {
            guard let end=HostSessionEnd.fromChannel(b,binary:false) else{return}
            DispatchQueue.main.async { [weak self] in
                // A stale peer or the optional lossy mouse channel must not
                // terminate an unrelated session. The existing failure path
                // releases keys/buttons and Control, closes all channels and
                // never retries or attempts to unlock the host.
                guard let self,!self.closed,channel === self.input else{return}
                self.onFailure?(end.message)
            }
            return
        }
        guard b.count >= 2 else { return }
        if b[0] == 16 {
            DispatchQueue.main.async { [weak self] in self?.onCursor?(b[1] != 0, nil) }
        } else if b[0] == 17, Int(b[1])+2 == b.count {
            let shape = String(data: b.dropFirst(2),encoding: .utf8)
            DispatchQueue.main.async { [weak self] in self?.onCursor?(nil, shape) }
        }
    }
    func peerConnection(_ p: RTCPeerConnection, didChange state: RTCSignalingState) {}
    func peerConnection(_ p: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ p: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ p: RTCPeerConnection) {}
    func peerConnection(_ p: RTCPeerConnection, didChange state: RTCIceConnectionState) {}
    func peerConnection(_ p: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    func peerConnection(_ p: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ p: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ p: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

struct RateWindow {
    private var history: [(time:Double,total:Int)] = []
    mutating func observe(_ count:Int, at time:Double) {
        if let prev = history.last, count < prev.total || time <= prev.time { history.removeAll() }
        history.append((time,count))
        if history.count > 3 { history.removeFirst() }
    }
    func read(at time:Double) -> String {
        guard let start = history.first, let end = history.last, end.time-start.time > 0.3,
              time-end.time < 3 else { return "–" }
        return String(format:"%.0f",Double(end.total-start.total)/(end.time-start.time))
    }
}
