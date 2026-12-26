// SPDX-License-Identifier: AGPL-3.0
import Foundation
import Darwin
import CoreFoundation

enum StreamSize: String, Codable, CaseIterable {
    case native, p540, p720, p900, p1080, p1440, p2160
    var dimensions: (Int,Int)? {
        switch self {
        case .native: return nil
        case .p540: return (960,540)
        case .p720: return (1280,720)
        case .p900: return (1600,900)
        case .p1080: return (1920,1080)
        case .p1440: return (2560,1440)
        case .p2160: return (3840,2160)
        }
    }
    var title: String {
        guard let (w,h) = dimensions else { return "Native" }
        return "\(w) × \(h)"
    }
}

struct Device: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var origin = ""
    var display = ""
    var size = StreamSize.native
    var codec = "Auto"
    // Preserve the saved integer format. No explicit limit means Automatic.
    var fpsLimit: Int?
    var streamMode: StreamMode?
    var mode:StreamMode { streamMode ?? .maxxing }
    var frameRate: FrameRate {
        get { fpsLimit.map { FrameRate(rawValue:$0) ?? .fps60 } ?? .automatic }
        set { fpsLimit = newValue == .automatic ? nil : newValue.rawValue }
    }

    func normalized() throws -> Device {
        var item = self
        var raw = origin.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if !raw.contains("://") { raw = "https://" + raw }
        if raw.hasSuffix("/") { raw.removeLast() }
        guard raw.range(of: #"^https://[a-z0-9-]+(?:\.[a-z0-9-]+)+\.ts\.net(?::[0-9]{1,5})?$"#,options:.regularExpression) != nil,
              let url = URLComponents(string: raw), let host = url.host, host.count <= 253,
              host.split(separator:".").allSatisfy({ $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
              (1...65535).contains(url.port ?? 7443) else {
            throw ViewerError("Use the device’s HTTPS address, like mac.example.ts.net:7443. Omit paths and sign-in links.")
        }
        let port = url.port ?? 7443
        item.origin = "https://\(host):\(port)"
        item.name = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if item.name.isEmpty { item.name = String(host.prefix(while: { $0 != "." })) }
        guard item.name.count <= 64 && item.name.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw ViewerError("Use a device name of up to 64 characters.")
        }
        return item
    }

    func target(_ display:RemoteDisplay, viewerHz:Int, mode:StreamMode? = nil) -> StreamTarget {
        StreamTarget(display:display, mode:mode ?? self.mode, rate:frameRate, viewerHz:viewerHz)
    }

    func offer(_ sdp:String, target:StreamTarget, codec:String) -> [String:Any] {
        let display = target.display
        var body: [String:Any] = ["displayID":display.id, "sdp":sdp, "codec":codec,
                                  "fps":target.fps, "audio":false, "showCursor":false]
        if let cap=target.mode.bitrate { body["maxBitrateMbps"]=cap }
        if let (wide,short) = size.dimensions {
            let portrait = display.height > display.width
            body["maxWidth"] = portrait ? short : wide
            body["maxHeight"] = portrait ? wide : short
        }
        return body
    }
}

struct RemoteDisplay: Identifiable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    let primary: Bool
    let fpsCap: Int
    let automaticCap: Int
    var title: String { name + (width > 0 && height > 0 ? "  ·  \(width) × \(height)" : "") }
    init?(_ raw:[String:Any]) {
        guard let identifier = raw["id"] as? String, !identifier.isEmpty else { return nil }
        id = identifier
        name = raw["name"] as? String ?? id
        width = raw["pixelWidth"] as? Int ?? raw["width"] as? Int ?? 0
        height = raw["pixelHeight"] as? Int ?? raw["height"] as? Int ?? 0
        primary = raw["primary"] as? Bool ?? false
        let hz = (raw["refreshRate"] as? NSNumber)?.doubleValue ?? 60
        automaticCap = FrameRate.tier(hz)
        // Keep the host tiers used by manually selected ceilings in v0.7.5.
        fpsCap = hz >= 110 ? 120 : hz >= 82 ? 90 : 60
    }
}

enum RemoteOS:String {
    case linux, windows, macos, unknown
    var title:String {
        switch self {
        case .linux: return "Linux"
        case .windows: return "Windows"
        case .macos: return "macOS"
        case .unknown: return "Unidentified host"
        }
    }
    var tabUsesMeta:Bool { self == .linux || self == .macos }
    var ctrlEdits:Bool { self == .linux || self == .windows }
    var metaName:String { self == .macos ? "Command" : self == .windows ? "Win" : "Super" }
}
/// Only exact, host-defined terminal messages on the established reliable
/// input channel can end a session. Never interpret arbitrary host text as UI
/// or a command; use the local explanation for the known condition.
enum HostSessionEnd: String {
    case locked="session-locked", replaced="session-replaced", directionSwitched="direction-switched"
    var message:String {
        switch self {
        case .locked:return "This computer is locked. Unlock it on the host, then reconnect."
        case .replaced:return "Another viewer replaced this session. Reconnect when the host is available."
        case .directionSwitched:return "The host changed session direction. Reconnect when it is available."
        }
    }
    static func fromChannel(_ bytes:Data,binary:Bool)->Self? {
        guard !binary, bytes.count<=18, let token=String(data:bytes,encoding:.utf8) else{return nil}
        return Self(rawValue:token)
    }
    /// Specific, small authenticated POST /api/offer conflict only. Ignore
    /// remote error text and never interpret the code on a different endpoint.
    static func offerConflict(path:String,method:String,code:Int,sameURL:Bool,data:Data)->Self? {
        guard path=="/api/offer",method=="POST",code==409,sameURL,!data.isEmpty,data.count<=16_384,
              let raw=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              raw["code"] as? String==Self.locked.rawValue else{return nil}
        return .locked
    }
}
/// Recognize only the upstream's authenticated offer-conflict schema. The
/// Mac self-view 409 predates a machine-readable error code; match the exact
/// official message and replace it with our own local explanation. Never
/// display arbitrary response text or switch control direction automatically.
enum HostOfferConflict:Equatable {
    case localDevice, reverseControl, locked
    static let officialLocalError="This is your own Mac. Choose another desktop from the TailRemote menu."
    var message:String {
        switch self {
        case .localDevice:return "This is the Mac you’re using. Connect to it from another device, or choose another computer here."
        case .reverseControl:return "The other computer is already controlling this one. Disconnect that incoming session before connecting in the opposite direction."
        case .locked:return HostSessionEnd.locked.message
        }
    }
    static func recognize(path:String,method:String,code:Int,sameURL:Bool,data:Data)->Self? {
        guard path=="/api/offer",method=="POST",code==409,sameURL,!data.isEmpty,data.count<=16_384,
              let raw=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{return nil}
        if let token=raw["code"] as? String {
            switch token {case "session-locked":return .locked;case "reverse-control":return .reverseControl;default:return nil}
        }
        guard raw["code"]==nil else{return nil}
        return raw["error"] as? String==officialLocalError ? .localDevice : nil
    }
}
struct HostStatus {
    let platform:RemoteOS
    let displays: [RemoteDisplay]
    let codecs: [String]
    let busy: Bool
    let sessionLocked:Bool
    let canUnlock:Bool
    let sameDevice:Bool
    static let busyMessage="Device busy. Disconnect the other viewer first."
    var connectable:Bool {!sameDevice && !sessionLocked && !busy}
    var lockExplanation:String {
        canUnlock ? "Unlock the computer on the host, then refresh. Remote unlock is not supported in this viewer." : "Unlock the computer on the host, then refresh."
    }
    private static func optionalFlag(_ raw:[String:Any],_ key:String)throws->Bool {
        guard let value=raw[key] else{return false} // TailRemote v2.4 and hosts without lock metadata
        guard let n=value as? NSNumber,CFGetTypeID(n)==CFBooleanGetTypeID() else{throw ViewerError("Unexpected TailRemote host status.")}
        return n.boolValue
    }
    init(_ raw:[String:Any]) throws {
        guard let items = raw["displays"] as? [[String:Any]],
              let count = raw["connections"] as? Int else { throw ViewerError("Unexpected TailRemote status response.") }
        platform = RemoteOS(rawValue:(raw["platform"] as? String ?? "").lowercased()) ?? .unknown
        displays = items.compactMap(RemoteDisplay.init)
        codecs = raw["codecs"] as? [String] ?? ["H264"]
        busy = count != 0
        sessionLocked=try Self.optionalFlag(raw,"sessionLocked")
        canUnlock=try Self.optionalFlag(raw,"canUnlock")
        sameDevice=try Self.optionalFlag(raw,"sameDevice")
    }
    func select(_ device:Device) throws -> (RemoteDisplay,String) {
        guard !sameDevice else { throw ViewerError(HostOfferConflict.localDevice.message) }
        guard !sessionLocked else { throw ViewerError(HostSessionEnd.locked.message) }
        guard !busy else { throw ViewerError(Self.busyMessage) }
        let chosen = device.display.isEmpty ? (displays.first(where: { $0.primary }) ?? displays.first) :
            displays.first(where: { $0.id == device.display })
        guard let display = chosen else { throw ViewerError("Display unavailable. Refresh displays or choose Primary.") }
        let codec = device.codec == "Auto" ? (codecs.contains("H265") ? "H265" : "H264") : device.codec
        guard codecs.contains(codec) else { throw ViewerError("Codec unavailable. Select Automatic or H.264.") }
        return (display,codec)
    }
}

struct Library: Codable {
    static let path = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier == "local.tailremote.NativeViewer.preview" ? "TailRemote Viewer Preview/devices.json" : "TailRemote Viewer/devices.json")
    var devices: [Device] = []
    var selected: UUID?
    var current: Device? { devices.first(where: { $0.id == selected }) ?? devices.first }
    mutating func save(_ device:Device) throws {
        let item = try device.normalized()
        guard !devices.contains(where: { $0.origin == item.origin && $0.id != item.id }) else {
            throw ViewerError("This host is already in Devices.")
        }
        if let idx = devices.firstIndex(where:{ $0.id == item.id }) { devices[idx] = item }
        else { devices.append(item) }
        selected = item.id
    }
    mutating func remove(_ id:UUID) {
        devices.removeAll { $0.id == id }
        if selected == id { selected = devices.first?.id }
    }
    static func read(from file:URL) throws -> Library {
        guard FileManager.default.fileExists(atPath:file.path) else { return Library() }
        let saved = try JSONDecoder().decode(Library.self,from:Data(contentsOf:file))
        var verified = Library()
        for d in saved.devices { try verified.save(d) }
        verified.selected = saved.selected
        return verified
    }
    func write(to file:URL) throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(self).write(to:file,options:.atomic)
    }
}

enum Tailnet {
    static func allowed(_ text:String) -> Bool {
        var ip = in_addr()
        if inet_pton(AF_INET,text,&ip) == 1 {
            return UInt32(bigEndian:ip.s_addr) & 0xffc00000 == 0x64400000
        }
        var ip6 = in6_addr()
        guard inet_pton(AF_INET6,text,&ip6) == 1 else { return false }
        return withUnsafeBytes(of:ip6) { $0.starts(with:[0xfd,0x7a,0x11,0x5c,0xa1,0xe0]) }
    }

    static func resolve(_ device:Device) async throws -> Set<String> {
        let valid = try device.normalized()
        guard let name = URL(string:valid.origin)?.host else { throw ViewerError("Invalid host") }
        return try await Task.detached(priority:.userInitiated) {
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(name,nil,nil,&list) == 0, let head = list else {
                throw ViewerError("Cannot resolve this device. Check Tailscale and the full host name.")
            }
            defer { freeaddrinfo(head) }
            var ips = Set<String>()
            var node: UnsafeMutablePointer<addrinfo>? = head
            while let row = node?.pointee {
                node = row.ai_next
                var buf = [CChar](repeating:0,count:Int(NI_MAXHOST))
                guard getnameinfo(row.ai_addr,row.ai_addrlen,&buf,socklen_t(buf.count),nil,0,NI_NUMERICHOST) == 0,
                      allowed(String(cString:buf)) else { throw ViewerError("Device resolved outside Tailscale.") }
                ips.insert(String(cString:buf))
            }
            guard !ips.isEmpty else { throw ViewerError("No Tailscale address found.") }
            return ips
        }.value
    }
}
