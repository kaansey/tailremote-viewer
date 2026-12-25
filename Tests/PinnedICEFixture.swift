// SPDX-License-Identifier: AGPL-3.0
import Foundation
struct ViewerError:LocalizedError {let errorDescription:String?;init(_ text:String){errorDescription=text}}
@main struct PinnedICEFixture {
    static let v4="100.64.10.11",v6="fd7a:115c:a1e0::abcd:1001"
    static let expanded="fd7a:115c:a1e0:0000:0000:0000:ABCD:1001"
    static let port="45321"
    static func sdp(primary:String=v4,candidates:[String]=[v4,v6],audio:Bool=false)->String {
        let family=primary.contains(":") ? "IP6":"IP4"
        var lines=["v=0","o=- 4219847261 2 IN IP4 127.0.0.1","s=-","t=0 0","a=group:BUNDLE 0 1"+(audio ? " 2":""),"a=extmap-allow-mixed","m=video \(port) UDP/TLS/RTP/SAVPF 96 97","c=IN \(family) \(primary)","a=rtcp:\(port) IN \(family) \(primary)","a=ice-ufrag:fixture","a=ice-pwd:fixtureonly-not-real-credential","a=mid:0","a=sendonly","a=rtcp-mux","a=rtpmap:96 H264/90000"]
        for (i,ip) in candidates.enumerated(){lines.append("a=candidate:\(i+1) 1 udp \(2122260223-i*256) \(ip) \(port) typ host generation 0")}
        lines += ["a=end-of-candidates","m=application \(port) UDP/DTLS/SCTP webrtc-datachannel","c=IN \(family) \(primary)","a=ice-ufrag:fixture","a=ice-pwd:fixtureonly-not-real-credential","a=mid:1","a=sctp-port:5000","a=end-of-candidates"]
        if audio{lines += ["m=audio \(port) UDP/TLS/RTP/SAVPF 111","c=IN \(family) \(primary)","a=rtcp:\(port) IN \(family) \(primary)","a=mid:2","a=sendonly","a=rtcp-mux","a=end-of-candidates"]}
        // TailRTC rejected m-line is explicitly inactive with unspecified c=.
        lines += ["m=audio 0 UDP/TLS/RTP/SAVPF 111","c=IN IP4 0.0.0.0","a=mid:3","a=inactive"]
        return lines.joined(separator:"\r\n")+"\r\n"
    }
    static func fails(_ value:String,_ routes:Set<String>){assert((try? PinnedICE.sanitize(value,routes:routes))==nil,value)}
    static func main() throws {
        let dual=sdp(audio:true)
        // Exact upstream macOS bug: host advertises both Tailscale families,
        // MagicDNS returns one. Never retain the unmatched alternate.
        let ipv4=try PinnedICE.sanitize(dual,routes:[v4])
        assert(ipv4.retained==1 && ipv4.discarded==1 && ipv4.sdp.contains(v4) && !ipv4.sdp.contains(v6))
        assert(ipv4.sdp.contains("c=IN IP4 \(v4)") && ipv4.sdp.contains("a=rtcp:\(port) IN IP4 \(v4)"))
        let ipv6=try PinnedICE.sanitize(dual,routes:[expanded])
        assert(ipv6.retained==1 && ipv6.discarded==1 && !ipv6.sdp.contains(v4))
        assert(ipv6.sdp.contains("c=IN IP6 \(v6)") && ipv6.sdp.contains("a=rtcp:\(port) IN IP6 \(v6)"))
        let both=try PinnedICE.sanitize(sdp(primary:expanded,candidates:[expanded,v4]),routes:[v4,v6]);assert(both.retained==2 && both.discarded==0 && both.sdp.contains(v6))
        let linux=try PinnedICE.sanitize(sdp(candidates:[v4]),routes:[v4]);assert(linux.retained==1 && linux.discarded==0)
        assert(PinnedICE.matches(expanded,routes:[v6]) && !PinnedICE.matches("100.64.1.1",routes:[v4]))
        // No exact DNS match: fail closed even for another Tailnet address.
        fails(dual,["100.99.55.55"]);fails(dual,[]);fails(dual,[v4,"8.8.8.8"])
        for ip in ["192.168.1.10","8.8.8.8","fd00::1","host.local","127.0.0.1","0.0.0.0"] {fails(sdp(candidates:[v4,ip]),[v4])}
        fails(sdp(candidates:[v4]).replacingOccurrences(of:"typ host",with:"typ relay"),[v4])
        fails(sdp(candidates:[v4]).replacingOccurrences(of:"1 udp",with:"1 tcp"),[v4])
        fails(sdp(candidates:[v4]).replacingOccurrences(of:"1 udp",with:"2 udp"),[v4])
        fails(sdp(candidates:[v4]).replacingOccurrences(of:"generation 0",with:"raddr 8.8.8.8 rport 1234"),[v4])
        fails(sdp(candidates:[v4]).replacingOccurrences(of:"\(port) typ host",with:"9999 typ host"),[v4])
        fails(dual.replacingOccurrences(of:"c=IN IP4 \(v4)",with:"c=IN IP4 192.168.0.123"),[v4])
        fails(dual.replacingOccurrences(of:"c=IN IP4 \(v4)",with:"c=IN IP4 100.64.5.6"),[v4])
        fails(dual.replacingOccurrences(of:"a=rtcp:\(port) IN IP4 \(v4)",with:"a=rtcp:4444 IN IP4 \(v4)"),[v4])
        fails(dual.replacingOccurrences(of:"a=rtcp:\(port) IN IP4 \(v4)",with:"a=rtcp:\(port) IN IP4 8.8.8.8"),[v4])
        fails(dual.replacingOccurrences(of:"c=IN IP4 \(v4)\r\n",with:""),[v4]);fails(dual+"a=remote-candidates:1 8.8.8.8 9999\r\n",[v4])
        fails(dual.replacingOccurrences(of:"a=candidate:",with:" a=candidate:"),[v4])
        fails(dual.replacingOccurrences(of:"a=candidate:",with:"A=Candidate:"),[v4])
        fails(dual.replacingOccurrences(of:"c=IN IP4 0.0.0.0",with:"c=IN IP4 8.8.8.8"),[v4])
        let lf=try PinnedICE.sanitize(dual.replacingOccurrences(of:"\r\n",with:"\n"),routes:[v4]);assert(lf.sdp==ipv4.sdp)
        print("PASS strict DNS-pinned dual-stack TailRTC SDP route filtering, canonical IPv6, safe default/RTCP rewrite, Linux single-stack, bundled data/audio, inactive lines and rejection of unmatched-only, non-Tailnet, malformed, relay/TCP/mDNS/port/related/default injection")
    }
}
