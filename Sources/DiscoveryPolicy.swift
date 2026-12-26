// SPDX-License-Identifier: AGPL-3.0
import Foundation
import CoreFoundation

/// Treat DNS-SD TXT and peer JSON as untrusted hints, never authorization.
/// The discovery endpoint is the normalized, exact node.tailnet.ts.net HTTPS
/// origin. No IP literals, credentials, paths, query strings or redirects.
struct DiscoveryEndpoint: Hashable, Identifiable, Sendable {
    let origin:String
    let host:String
    let suffix:String
    var id:String { origin }
    init?(_ raw:String, userEntered:Bool=false) {
        guard raw.utf8.count<=512,!raw.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else{return nil}
        if !userEntered {
            guard raw.lowercased().hasPrefix("https://"),let url=URLComponents(string:raw),url.port != nil else{return nil}
        }
        guard let d=try? Device(origin:raw).normalized(),let parts=URLComponents(string:d.origin),let host=parts.host else{return nil}
        let labels=host.lowercased().split(separator:".",omittingEmptySubsequences:false)
        // Tailscale MagicDNS node name + tailnet DNS label, not a suffix trick.
        guard labels.count==4,labels[2]=="ts",labels[3]=="net" else{return nil}
        self.origin=d.origin;self.host=host.lowercased();self.suffix=labels.dropFirst().joined(separator:".")
    }
    var device:Device? {try? Device(origin:origin).normalized()}
}
struct DiscoveryCandidate: Identifiable, Hashable, Sendable {
    let endpoint:DiscoveryEndpoint
    let advertisedName:String?
    var id:String {endpoint.origin}
}
struct DiscoveredDevice: Identifiable, Hashable, Sendable {
    let endpoint:DiscoveryEndpoint
    let name:String
    let platform:String // normalized platform from independently fetched /api/status
    let deviceType:String
    let viewing:Bool
    var sessionLocked:Bool=false
    var sameDevice:Bool=false
    var id:String {endpoint.origin}
    var osTitle:String {switch platform{case "macos":return "macOS";case "linux":return "Linux";case "windows":return "Windows";default:return "Computer"}}
    var device:Device {Device(name:name,origin:endpoint.origin)}
}

enum DiscoveryPolicy {
    static let serviceType="_tailremote._tcp"
    static let maximumCandidates=24, maximumPeers=64, maximumChecks=16, maximumSeeds=3
    static let maximumBytes=256*1024
    static func cleanName(_ raw:Any?)->String? {
        guard let value=raw as? String else{return nil}
        let name=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.count<=64,name.utf8.count<=256,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && ![0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069].contains(Int($0.value)) }) else{return nil}
        return name
    }
    static func bool(_ value:Any?)->Bool? {
        guard let n=value as? NSNumber,CFGetTypeID(n)==CFBooleanGetTypeID() else{return nil}
        return n.boolValue
    }
    static func bonjour(_ txt:[String:String])->DiscoveryCandidate? {
        // Ignore the SRV/LAN host and port. The official TXT advertises the
        // private HTTPS Serve URL, or fallback direct HTTP metadata: reject it.
        guard let url=txt["url"],let endpoint=DiscoveryEndpoint(url),txt["scheme"].map({$0.lowercased()=="https"}) ?? true else{return nil}
        return DiscoveryCandidate(endpoint:endpoint,advertisedName:cleanName(txt["name"]))
    }
    static func peers(_ raw:Any, seed:DiscoveryEndpoint)->[DiscoveryCandidate] {
        guard let rows=raw as? [Any],rows.count<=maximumPeers else{return []}
        let candidates:[DiscoveryCandidate]=rows.compactMap { item in
            guard let row=item as? [String:Any], bool(row["available"])==true,
                  let url=row["url"] as? String,let endpoint=DiscoveryEndpoint(url),endpoint.suffix==seed.suffix,
                  endpoint != seed,let dns=row["dns"] as? String,dns.lowercased()==endpoint.host else{return nil}
            return DiscoveryCandidate(endpoint:endpoint,advertisedName:cleanName(row["name"]))
        }
        return unique(candidates)
    }
    static func unique(_ values:[DiscoveryCandidate])->[DiscoveryCandidate] {
        var seen=Set<String>()
        return Array(values.filter{seen.insert($0.id).inserted}.prefix(maximumCandidates))
    }
    static func automaticCandidates(_ values:[DiscoveryCandidate],approvedSuffixes:Set<String>,checked:Set<String>)->[DiscoveryCandidate] {
        let allowed=values.filter{approvedSuffixes.contains($0.endpoint.suffix) && !checked.contains($0.id)}
        return Array(unique(allowed).prefix(max(0,maximumChecks-checked.count)))
    }
    /// A peer's or Bonjour's name/OS/available are NOT verified by metadata.
    /// Only the HTTPS service response and independent status response provide
    /// verified name/type/platform. Do not copy advertised values to profiles.
    static func verified(endpoint:DiscoveryEndpoint,device:Any,status:Any)->DiscoveredDevice? {
        guard let identity=device as? [String:Any], identity["service"] as? String == "tailremote",
              let name=cleanName(identity["name"]), let type=identity["deviceType"] as? String,["desktop","laptop"].contains(type),
              let viewing=bool(identity["viewing"]),let status=status as? [String:Any],
              let platform=(status["platform"] as? String)?.lowercased(),["macos","linux","windows"].contains(platform),
              status["displays"] is [[String:Any]],let count=status["connections"] as? NSNumber,CFGetTypeID(count) != CFBooleanGetTypeID(), count.intValue>=0 else{return nil}
        guard let capabilities=try? HostStatus(status) else{return nil}
        return DiscoveredDevice(endpoint:endpoint,name:name,platform:platform,deviceType:type,viewing:viewing,sessionLocked:capabilities.sessionLocked,sameDevice:capabilities.sameDevice)
    }
}
