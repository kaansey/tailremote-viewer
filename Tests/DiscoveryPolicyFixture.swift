// SPDX-License-Identifier: AGPL-3.0
import Foundation
struct ViewerError:LocalizedError {let errorDescription:String?;init(_ text:String){errorDescription=text}}
@main struct DiscoveryFixture {
    static func main() throws {
        let seed=DiscoveryEndpoint("https://seed.example.ts.net:7443")!
        let peer=DiscoveryEndpoint("https://peer.example.ts.net:7443")!
        assert(seed.suffix=="example.ts.net" && peer.host=="peer.example.ts.net")
        assert(DiscoveryEndpoint("PEER.Example.ts.net",userEntered:true)==peer)
        for invalid in ["http://peer.example.ts.net:7443","https://peer.example.ts.net","https://peer.example.ts.net.evil.com:7443","https://peer.fake.example.ts.net:7443","https://example.ts.net:7443","https://peer.example.ts.net:0","https://peer.example.ts.net:65536","https://peer.example.ts.net:7443/a","https://peer.example.ts.net:7443?secret=x","https://peer.example.ts.net:7443#frag","https://user@peer.example.ts.net:7443","https://100.64.0.1:7443","https://evil.com:7443","https://peer.example.ts.net:7443\\n","https://peer.exa_mple.ts.net:7443"] { assert(DiscoveryEndpoint(invalid)==nil,invalid) }
        assert(Tailnet.allowed("100.64.1.1") && Tailnet.allowed("fd7a:115c:a1e0::1"));assert(!Tailnet.allowed("192.168.1.1") && !Tailnet.allowed("8.8.8.8") && !Tailnet.allowed("::1"))
        let candidate=DiscoveryPolicy.bonjour(["url":peer.origin,"name":"Not authoritative","os":"macOS"])!
        assert(candidate.endpoint==peer && candidate.advertisedName=="Not authoritative")
        assert(DiscoveryPolicy.bonjour(["port":"7443","scheme":"http","host":"private.local"])==nil)
        assert(DiscoveryPolicy.bonjour(["url":peer.origin,"scheme":"http"])==nil)
        assert(DiscoveryPolicy.bonjour(["url":"http://peer.example.ts.net:7443"])==nil)
        assert(DiscoveryPolicy.bonjour(["url":peer.origin,"name":"\u{202e}evil"])?.advertisedName==nil)
        let good:[String:Any]=["id":"a","name":"Bogus name","url":peer.origin,"dns":peer.host,"available":true,"os":"macOS","viewing":false]
        var offline=good;offline["available"]=false
        var numeric=good;numeric["available"]=1
        var wrongDNS=good;wrongDNS["dns"]="different.example.ts.net"
        var cross=good;cross["url"]="https://peer.other.ts.net:7443";cross["dns"]="peer.other.ts.net"
        var malformed=good;malformed["url"]="https://public.example.com:7443"
        var selfRow=good;selfRow["url"]=seed.origin;selfRow["dns"]=seed.host
        assert(DiscoveryPolicy.peers([good,good,offline,numeric,wrongDNS,cross,malformed,selfRow,"nonsense"],seed:seed)==[candidateWithName(peer,"Bogus name")])
        assert(DiscoveryPolicy.peers(["peers":[good]],seed:seed).isEmpty)
        assert(DiscoveryPolicy.peers(Array(repeating:good,count:65),seed:seed).isEmpty)
        let many=(0..<64).compactMap{DiscoveryEndpoint("https://peer\($0).example.ts.net:7443")}.map{DiscoveryCandidate(endpoint:$0,advertisedName:nil)}
        assert(DiscoveryPolicy.unique(many).count==DiscoveryPolicy.maximumCandidates)
        // A fresh user has no approved tailnet, so a nearby TXT hint remains
        // unverified until explicitly checked. Existing saved suffix permits
        // only same-tailnet checks, never arbitrary / recursive hosts.
        let other=DiscoveryEndpoint("https://other.unapproved.ts.net:7443")!
        let otherHint=DiscoveryCandidate(endpoint:other,advertisedName:"Another network")
        assert(DiscoveryPolicy.automaticCandidates([candidate,otherHint],approvedSuffixes:[],checked:[]).isEmpty)
        assert(DiscoveryPolicy.automaticCandidates([candidate,otherHint,candidate],approvedSuffixes:[seed.suffix],checked:[])==[candidate])
        assert(DiscoveryPolicy.automaticCandidates([candidate,otherHint],approvedSuffixes:[seed.suffix],checked:[candidate.id]).isEmpty)
        assert(DiscoveryPolicy.automaticCandidates(many,approvedSuffixes:[seed.suffix],checked:[]).count==DiscoveryPolicy.maximumChecks)
        let identity:[String:Any]=["service":"tailremote","name":"Verified Linux","deviceType":"desktop","viewing":false]
        let status:[String:Any]=["platform":"linux","connections":0,"displays":[["id":"a"]]]
        let item=DiscoveryPolicy.verified(endpoint:peer,device:identity,status:status)!
        assert(item.name=="Verified Linux" && item.osTitle=="Linux" && item.device.origin==peer.origin)
        var unrelated=identity;unrelated["service"]="other";assert(DiscoveryPolicy.verified(endpoint:peer,device:unrelated,status:status)==nil)
        var missing=identity;missing.removeValue(forKey:"viewing");assert(DiscoveryPolicy.verified(endpoint:peer,device:missing,status:status)==nil)
        var invalidName=identity;invalidName["name"]=String(repeating:"a",count:65);assert(DiscoveryPolicy.verified(endpoint:peer,device:invalidName,status:status)==nil)
        var badType=identity;badType["deviceType"]="router";assert(DiscoveryPolicy.verified(endpoint:peer,device:badType,status:status)==nil)
        var badOS=status;badOS["platform"]="unknown";assert(DiscoveryPolicy.verified(endpoint:peer,device:identity,status:badOS)==nil)
        var invalidStatus=status;invalidStatus["connections"]=true;assert(DiscoveryPolicy.verified(endpoint:peer,device:identity,status:invalidStatus)==nil)
        var missingStatus=status;missingStatus.removeValue(forKey:"displays");assert(DiscoveryPolicy.verified(endpoint:peer,device:identity,status:missingStatus)==nil)
        // Metadata names are never persisted; normalized endpoint deduplication
        // in existing Library prevents creating a duplicate saved device.
        var library=Library();try library.save(item.device);assert((try? library.save(item.device))==nil)
        assert(library.devices.count==1 && library.current?.name=="Verified Linux")
        print("PASS strict discovery endpoint shape, Tailnet IP policy, untrusted TXT rejection, same-suffix available-only peer list, DNS/URL consistency, dedup and caps, verified service/OS/name schema, saved profile deduplication")
    }
    static func candidateWithName(_ e:DiscoveryEndpoint,_ name:String)->DiscoveryCandidate {DiscoveryCandidate(endpoint:e,advertisedName:name)}
}
