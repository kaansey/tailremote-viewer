// SPDX-License-Identifier: AGPL-3.0
import Foundation
import Darwin

/// TailRemote's authenticated SDP answer may list both of its Tailscale IPs
/// even when MagicDNS resolves just one. Keep only the exact DNS-pinned UDP
/// host candidate(s) and ensure the SDP connection/RTCP defaults also point
/// to those candidates. No arbitrary Tailnet, LAN, public or relay routes.
enum PinnedICE {
    struct Result { let sdp:String;let retained:Int;let discarded:Int }
    private struct Address:Hashable {
        let canonical:String
        let family:String
        init?(_ raw:String) {
            var v4=in_addr(),v6=in6_addr()
            var output=[CChar](repeating:0,count:Int(INET6_ADDRSTRLEN))
            if inet_pton(AF_INET,raw,&v4)==1,inet_ntop(AF_INET,&v4,&output,socklen_t(output.count)) != nil {
                canonical=String(cString:output);family="IP4"
            } else if inet_pton(AF_INET6,raw,&v6)==1,inet_ntop(AF_INET6,&v6,&output,socklen_t(output.count)) != nil {
                canonical=String(cString:output).lowercased();family="IP6"
            } else {return nil}
        }
        var tailnet:Bool {Tailnet.allowed(canonical)}
        var unspecified:Bool {canonical=="0.0.0.0" || canonical=="::"}
    }
    private struct Candidate:Hashable { let address:Address;let port:UInt16 }
    private static let failure=ViewerError("Unexpected ICE route. Check the host’s tailnet address.")
    private static func fields(_ line:String)->[String] {line.split(whereSeparator:{$0==" " || $0=="\t"}).map(String.init)}
    static func matches(_ address:String,routes:Set<String>)->Bool {
        guard let ip=Address(address),ip.tailnet else{return false}
        return routes.compactMap(Address.init).contains(ip)
    }
    private static func candidate(_ line:String)throws->(Candidate,String) {
        var f=fields(line)
        guard f.count>=8,f.count<=24,f[0].hasPrefix("a=candidate:"), f[0].count>12,
              f[0].count<=44,f[1]=="1",f[2].lowercased()=="udp",UInt32(f[3]) != nil,
              let ip=Address(f[4]),ip.tailnet,let port=UInt16(f[5]),port>0,
              f[6]=="typ",f[7]=="host",(f.count-8)%2==0 else{throw failure}
        // TailRTC emits generation 0. Additional numeric host hints are fine;
        // related-address, relay, TCP, unknown or hostname extensions are not.
        for i in stride(from:8,to:f.count,by:2) {
            guard ["generation","network-id","network-cost"].contains(f[i]),UInt32(f[i+1]) != nil else{throw failure}
        }
        f[4]=ip.canonical
        return (Candidate(address:ip,port:port),f.joined(separator:" "))
    }
    static func sanitize(_ answer:String,routes:Set<String>) throws->Result {
        let pinned=Set(routes.compactMap(Address.init))
        guard !routes.isEmpty,pinned.count>0,routes.allSatisfy({Address($0)?.tailnet==true}),answer.utf8.count<=65_536 else{throw failure}
        let raw=answer.replacingOccurrences(of:"\r\n",with:"\n")
        let lines=raw.components(separatedBy:"\n").filter{!$0.isEmpty}
        guard !lines.isEmpty,lines.count<=1024,lines.allSatisfy({line in
            line.utf8.count<=4096 && line.unicodeScalars.allSatisfy{$0.value>=32 && $0.value != 127 || $0.value==9} && line==line.trimmingCharacters(in:.whitespaces)
        }) else{throw failure}
        var all=[Candidate](),approved=[Candidate](),candidateLines=[Int:String](),discarded=0
        var activePort:UInt16?
        // Pass 1: every candidate must itself be a valid Tailscale UDP host
        // candidate in an active media section. Never pass an unmatched one.
        for (index,line) in lines.enumerated() {
            let lower=line.lowercased()
            if lower.hasPrefix("m=") {
                let f=fields(line);guard f.count>=4,let port=UInt16(f[1]) else{throw failure};activePort=port
            } else if lower.hasPrefix("a=candidate") {
                let (item,canonical)=try candidate(line)
                guard let port=activePort,port>0,item.port==port,all.count<32 else{throw failure}
                all.append(item)
                if pinned.contains(item.address) {approved.append(item);candidateLines[index]=canonical}
                else {discarded+=1}
            } else if lower.hasPrefix("a=remote-candidates") || lower.hasPrefix("a=source-filter") || lower.hasPrefix("a=ice-mismatch") {
                throw failure
            }
        }
        guard !approved.isEmpty else{throw failure}
        // Pass 2: the old default may be the other advertised Tailnet family.
        // Rewrite it only to an actual retained candidate on the same announced
        // port. A random/absent default, LAN/public address or different port
        // is not accepted. Disabled m-lines may contain only an unspecified IP.
        func destination(_ raw:String,family:String,port:UInt16)throws->Address {
            guard let address=Address(raw),address.family==family else{throw failure}
            if port==0 {guard address.unspecified else{throw failure};return address}
            guard address.tailnet,all.contains(Candidate(address:address,port:port)),let match=approved.first(where:{$0.address==address && $0.port==port}) ?? approved.first(where:{$0.port==port}) else{throw failure}
            return match.address
        }
        var output=[String](),mediaPort:UInt16?,hasConnection=false,activeMedia=0
        for (index,line) in lines.enumerated() {
            let lower=line.lowercased()
            if lower.hasPrefix("m=") {
                if let p=mediaPort,p>0,!hasConnection{throw failure}
                let f=fields(line);guard f.count>=4,let port=UInt16(f[1]) else{throw failure}
                mediaPort=port;hasConnection=false
                if port>0 {guard approved.contains(where:{$0.port==port}) else{throw failure};activeMedia+=1}
                output.append(line)
            } else if lower.hasPrefix("a=candidate") {
                if let verified=candidateLines[index]{output.append(verified)}
            } else if lower.hasPrefix("c=") {
                let f=fields(line)
                guard f.count==3,f[0]=="c=IN",let p=mediaPort,!hasConnection else{throw failure}
                let ip=try destination(f[2],family:f[1],port:p);hasConnection=true
                output.append("c=IN \(ip.family) \(ip.canonical)")
            } else if lower.hasPrefix("a=rtcp:") {
                let f=fields(line)
                guard let p=mediaPort,p>0,let port=UInt16(f[0].dropFirst("a=rtcp:".count)),port==p else{throw failure}
                if f.count==1 {output.append("a=rtcp:\(port)")}
                else {
                    guard f.count==4,f[1]=="IN" else{throw failure}
                    let ip=try destination(f[3],family:f[2],port:p)
                    output.append("a=rtcp:\(port) IN \(ip.family) \(ip.canonical)")
                }
            } else {output.append(line)}
        }
        guard activeMedia>0,mediaPort==0 || hasConnection else{throw failure}
        return Result(sdp:output.joined(separator:"\r\n")+"\r\n",retained:approved.count,discarded:discarded)
    }
}
