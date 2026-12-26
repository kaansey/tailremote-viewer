// SPDX-License-Identifier: AGPL-3.0
import Foundation

enum FrameRate: Int, CaseIterable {
    case automatic = 0, fps30 = 30, fps60 = 60, fps90 = 90, fps120 = 120

    var title: String { self == .automatic ? "Automatic" : "Up to \(rawValue) fps" }

    // TailRemote accepts only these four rates. Allow fractional modes such
    // as 59.94 and 119.88 Hz, and use 60 when refresh metadata is absent.
    static func tier(_ hz: Double) -> Int {
        guard hz.isFinite, hz > 0 else { return 60 }
        return [120, 90, 60, 30].first { Double($0) <= hz.rounded() } ?? 30
    }
}

// Keep the request and its eventual acknowledgement tied to the same screen
// snapshot, even if the viewer window moves while the host is responding.
struct StreamTarget {
    let display: RemoteDisplay
    let mode: StreamMode
    let fps: Int

    init(display: RemoteDisplay, mode: StreamMode, rate: FrameRate, viewerHz: Int) {
        self.display = display
        self.mode = mode
        let ceiling = rate == .automatic
            ? min(display.automaticCap, FrameRate.tier(Double(viewerHz)))
            : min(display.fpsCap, rate.rawValue)
        fps = mode == .dataSaver ? min(30, ceiling) : ceiling
    }

    // A monitor change must leave the session's bitrate and cursor alone.
    var displayRequest: [String:Any] { ["displayId":display.id, "fps":fps] }
    var modeRequest: [String:Any] {
        ["fps":fps, "updateBitrate":true, "maxBitrateMbps":mode.bitrate.map { $0 as Any } ?? NSNull()]
    }

    func updateRequest(from current: StreamTarget, forceFPS:Bool = false) -> [String:Any]? {
        if mode != current.mode { return modeRequest }
        return fps == current.fps && !forceFPS ? nil : ["fps":fps]
    }

    func automaticChange(for device:Device, viewerHz:Int, requestUncertain:Bool = false) -> Int? {
        // A timed-out POST may have changed the sender. Never infer recovery
        // from the local screen alone or send another automatic mutation.
        guard !requestUncertain, device.frameRate == .automatic, mode == .maxxing, viewerHz > 0 else { return nil }
        let next = device.target(display, viewerHz:viewerHz, mode:mode)
        return next.fps == fps ? nil : next.fps
    }
}

// Based on upstream TailRemote v2.4.0 web/app.js streamMode() and
// web/panels.js setDataSaver(). Keep the saved desktop resolution unchanged.
enum StreamMode: String, Codable, CaseIterable {
    case maxxing, dataSaver
    var title:String { self == .maxxing ? "Maxxing" : "Data Saver" }
    var bitrate:Int? { self == .dataSaver ? 3 : nil }
    static func currentDisplay(_ status:[String:Any],id:String) throws -> RemoteDisplay {
        let reported=try HostStatus(status).displays.filter { $0.id == id }
        guard !id.isEmpty, reported.count == 1, let display=reported.first else {
            throw ViewerError("Current display unavailable. Select it again or reconnect.")
        }
        return display
    }
}

enum RemoteAudioState: Equatable {
    case muted, requesting, enabled, unavailable(String)
    var title:String {
        switch self {
        case .muted: return "Sound muted"
        case .requesting: return "Requesting remote sound"
        case .enabled: return "Remote sound on"
        case .unavailable: return "Remote sound unavailable"
        }
    }
}

// A valid answer must accept an audio section which sends media to our
// receive-only offer. Reject inactive, port-zero and receive-only answers.
struct AudioSDP {
    // Upstream web setAudioOffer() asks for stereo Opus. Only modify the
    // audio section's matching fmtp, never a video payload with a reused PT.
    static func stereoOffer(_ sdp:String) -> String {
        var lines=sdp.components(separatedBy:"\r\n")
        guard let start=lines.firstIndex(where:{$0.hasPrefix("m=audio ")}) else { return sdp }
        let end=lines[(start+1)...].firstIndex(where:{$0.hasPrefix("m=")}) ?? lines.count
        guard let map=lines[start..<end].firstIndex(where:{$0.hasPrefix("a=rtpmap:") && $0.lowercased().contains("opus/48000/2")}) else { return sdp }
        let pt=lines[map].dropFirst("a=rtpmap:".count).prefix(while:{$0 != " "})
        let prefix="a=fmtp:\(pt) "
        if let fmtp=lines[start..<end].firstIndex(where:{$0.hasPrefix(prefix)}) {
            let parameters=lines[fmtp].dropFirst(prefix.count).split(separator:";").map{String($0).trimmingCharacters(in:.whitespaces)}.filter{!$0.lowercased().hasPrefix("stereo=")}
            lines[fmtp]=prefix+(parameters+["stereo=1"]).joined(separator:";")
        } else { lines.insert(prefix+"stereo=1",at:map+1) }
        return lines.joined(separator:"\r\n")
    }

    static func canReceive(_ sdp:String) -> Bool {
        let lines=sdp.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
        var audio=false, active=false, sends=true
        for line in lines {
            if line.hasPrefix("m=") {
                if audio && active && sends { return true }
                let bits=line.split(separator:" ")
                audio=bits.first == "m=audio"
                active=audio && bits.count>1 && bits[1] != "0"
                sends=true
            } else if audio && (line=="a=inactive" || line=="a=recvonly") { sends=false }
        }
        return audio && active && sends
    }
}
