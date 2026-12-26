// SPDX-License-Identifier: AGPL-3.0
import AppKit
import WebRTC

extension App {
    // No remote host request, ICE gathering, real audio playback, microphone,
    // input tap or user files. Use the same shipped offer builder, native
    // receive-only transceiver creation, request serializer and toolbar.
    func testMediaOptions() async throws {
        var a=try Device(name:"Linux Desktop",origin:"linux.example.ts.net:7443",size:.p1440,fpsLimit:90).normalized()
        let b=try Device(name:"Mac Workstation",origin:"mac.example.ts.net:7443",size:.p720,fpsLimit:60).normalized()
        let d=RemoteDisplay(["id":"example","name":"Display","width":2560,"height":1440,"refreshRate":120])!
        let oldOffer=a.offer("fixture",target:a.target(d,viewerHz:60),codec:"H265")
        precondition(a.mode == .maxxing && oldOffer["audio"] as? Bool == false && oldOffer["maxBitrateMbps"] == nil)
        precondition(oldOffer["fps"] as? Int == 90)
        a.streamMode = .dataSaver
        let saver=a.offer("fixture",target:a.target(d,viewerHz:60),codec:"H265")
        precondition(saver["fps"] as? Int == 30 && saver["maxBitrateMbps"] as? Int == 3 &&
                     saver["maxWidth"] as? Int == 2560 && saver["maxHeight"] as? Int == 1440)
        let json=try JSONEncoder().encode(a)
        let restored=try JSONDecoder().decode(Device.self,from:json)
        precondition(restored.mode == .dataSaver && restored.frameRate == .fps90)
        let legacy=try JSONDecoder().decode(Device.self,from:JSONEncoder().encode(b))
        precondition(legacy.mode == .maxxing)
        let payload=a.target(d,viewerHz:120).modeRequest
        let req=try Host.makeRequest(a,"/api/sessions/demo/stream","POST",payload)
        let body=try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
        precondition(req.url?.absoluteString == a.origin+"/api/sessions/demo/stream" &&
                     req.value(forHTTPHeaderField:"Origin") == a.origin && req.httpMethod == "POST")
        precondition(body["fps"] as? Int == 30 && body["updateBitrate"] as? Bool == true && body["maxBitrateMbps"] as? Int == 3)
        let reported:[String:Any]=["platform":"macos","connections":1,"displays":[["id":"first","refreshRate":120],["id":"selected","refreshRate":60]]]
        let current=try StreamMode.currentDisplay(reported,id:"selected")
        precondition(current.fpsCap == 60)
        do { _ = try StreamMode.currentDisplay(reported,id:"missing"); preconditionFailure("Unconfirmed display must not change stream mode") } catch {}
        let max=a.target(current,viewerHz:120,mode:.maxxing).modeRequest
        let req2=try Host.makeRequest(b,"/api/sessions/other/stream","POST",max)
        let maxBody=try JSONSerialization.jsonObject(with:req2.httpBody!) as! [String:Any]
        precondition(maxBody["fps"] as? Int == 60 && maxBody["maxBitrateMbps"] is NSNull &&
                     req2.url?.host == sessionHost(b))
        let draft=Dashboard()
        draft.library=Library(devices:[a,b],selected:b.id)
        try draft.persistMode(deviceID:a.id,mode:.maxxing)
        precondition(draft.current?.id == b.id && draft.library.devices[0].mode == .maxxing &&
                     draft.library.devices[1] == b)
        print("PASS SDK stream-mode offer and live HTTP request: 30fps/3 Mbps, restore auto bitrate and saved limit, unchanged dimensions, legacy default and isolated saved profile")

        let accept="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendonly\r\n"
        precondition(AudioSDP.canReceive(accept))
        precondition(!AudioSDP.canReceive(accept.replacingOccurrences(of:"m=audio 9",with:"m=audio 0")))
        precondition(!AudioSDP.canReceive(accept.replacingOccurrences(of:"a=sendonly",with:"a=inactive")))
        precondition(!AudioSDP.canReceive(accept.replacingOccurrences(of:"a=sendonly",with:"a=recvonly")))
        precondition(!AudioSDP.canReceive("v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly"))
        let adapter=PlaybackOnlyAudioDevice()
        precondition(!adapter.initializeRecording() && !adapter.startRecording() &&
                     !adapter.isRecordingInitialized && !adapter.isRecording && !adapter.isPlaying)
        let receiver=Receiver(sink:Mailbox(),device:a)
        let config=RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers=[]
        let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
        // Merely create the local SDP on the real shipped factory; never set
        // a local description, transmit an offer, or receive any remote media.
        guard let pc=Receiver.factory.peerConnection(with:config,constraints:constraints,delegate:receiver) else {
            throw ViewerError("Unable to create offline WebRTC peer")
        }
        defer { pc.close() }
        let ti=RTCRtpTransceiverInit();ti.direction = .recvOnly
        _=pc.addTransceiver(of:.video,init:ti)
        let silentOffer=try await pc.offer(for:constraints)
        precondition(!silentOffer.sdp.contains("m=audio"))
        let tr=try Receiver.addReceiveOnlyAudio(to:pc)
        let offer=try await pc.offer(for:constraints)
        let audio=offer.sdp.components(separatedBy:"m=audio").last!
        precondition(offer.sdp.contains("m=audio") && audio.contains("a=recvonly") && tr.sender.track == nil)
        let track=tr.receiver.track as? RTCAudioTrack
        precondition(track == nil || (track!.isEnabled == false && track!.source.volume == 0))
        precondition(!Receiver.playbackDevice.isRecording)
        let stereo=AudioSDP.stereoOffer(offer.sdp)
        precondition(stereo.contains("stereo=1") && stereo.contains("a=recvonly"))
        precondition(AudioSDP.stereoOffer(stereo) == stereo)
        let audioRequest=try Host.makeRequest(a,"/api/sessions/demo/audio","POST",["sdp":stereo])
        precondition(audioRequest.url?.absoluteString == a.origin+"/api/sessions/demo/audio" &&
                     audioRequest.value(forHTTPHeaderField:"Origin") == a.origin)
        print("PASS real SDK receive-only audio SDP without local track, audio omitted before opt-in; disabled incoming track, rejected unsupported audio answers and recording denied")

        // Actual native session toolbar, separate per-window state. No
        // invocation of the network actions; fake ready/status values only.
        let first=App(),second=App()
        first.hub=self;second.hub=self
        first.dashboard.library=Library(devices:[a],selected:a.id)
        second.dashboard.library=Library(devices:[b],selected:b.id)
        first.preferences=preferences;second.preferences=preferences
        first.configureWindow();second.configureWindow()
        defer {
            for client in [first,second] {
                if let monitor=client.monitor { NSEvent.removeMonitor(monitor) }
                client.win.delegate=nil;client.win.close()
            }
        }
        first.renderMediaControls(audio:.enabled,mode:.dataSaver,ready:true)
        second.renderMediaControls(audio:.muted,mode:.maxxing,ready:true)
        precondition(first.soundButton.emphasized && first.modeButton.title == "Data Saver" &&
                     !second.soundButton.emphasized && second.modeButton.title == "Maxxing")
        first.renderMediaControls(audio:.unavailable("Host did not accept sound"),mode:.dataSaver,ready:true)
        precondition(!first.soundButton.isEnabled && first.soundButton.toolTip == "Host did not accept sound")
        precondition(second.soundButton.isEnabled)
        first.renderMediaControls(audio:.muted,mode:.dataSaver,ready:false)
        precondition(!first.soundButton.isEnabled && !first.modeButton.isEnabled)
        // Mode changes, including automatic FPS changes, must serialize with
        // audio enable; a local mute remains possible while mode is pending.
        first.modeTask=Task { }
        first.renderMediaControls(audio:.muted,mode:.maxxing,ready:true)
        precondition(!first.soundButton.isEnabled && !first.modeButton.isEnabled)
        first.renderMediaControls(audio:.enabled,mode:.maxxing,ready:true)
        precondition(first.soundButton.isEnabled && !first.modeButton.isEnabled)
        first.modeTask=nil
        first.audioTask=Task { }
        first.renderMediaControls(audio:.requesting,mode:.maxxing,ready:true)
        precondition(!first.soundButton.isEnabled && !first.modeButton.isEnabled)
        first.audioTask=nil
        first.renderMediaControls(audio:.enabled,mode:.dataSaver,ready:true)
        let noGPU=Screen(frame:NSRect(x:0,y:0,width:400,height:240),videoDevice:nil)
        precondition(!noGPU.videoOutputAvailable)
        noGPU.prepareVideo();noGPU.clear()
        print("PASS media mutation serialization, local mute and unavailable Metal guard")
        first.showWelcome(false)
        first.connect.title="Disconnect"
        first.status.stringValue="Connected"
        first.control.title="Control On"
        first.displaysButton.isEnabled=true
        first.files.isEnabled=true
        for width in [680,930,1440] {
            first.win.setContentSize(NSSize(width:width,height:420))
            first.updateMediaToolbarDensity()
            precondition(width >= 780 ? !first.files.title.isEmpty : first.files.title.isEmpty)
            let view=first.win.contentView!
            view.layoutSubtreeIfNeeded()
            precondition(first.soundButton.frame.width >= 30 && first.modeButton.frame.width >= 60)
            precondition(first.fullscreenButton.frame.minX > first.bar.frame.maxX)
            precondition(first.displaysButton.frame.width >= 30 && first.status.frame.width >= 58)
            for button in [first.displaysButton,first.soundButton,first.modeButton] {
                let point=button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:view)
                precondition(view.hitTest(point) === button)
            }
        }
        print("PASS native independent sound/mode indications, unsupported and disconnected disabled states, and both toolbar hit targets at 680/930/1440 points")
    }
}
