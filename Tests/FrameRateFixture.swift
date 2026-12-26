// SPDX-License-Identifier: AGPL-3.0
import Foundation

struct ViewerError: LocalizedError {
    let errorDescription:String?
    init(_ text:String) { errorDescription=text }
}

@main struct FrameRateFixture {
    static func main() throws {
        let auto=Device(name:"Test",origin:"example.fixture.ts.net",size:.p1080)
        func screen(_ hz:Double?) -> RemoteDisplay {
            var raw:[String:Any]=["id":"second","width":3840,"height":2160]
            if let hz { raw["refreshRate"]=hz }
            return RemoteDisplay(raw)!
        }
        let fast=screen(120)
        var saved=auto
        let encoder=JSONEncoder(), decoder=JSONDecoder()
        let legacy=try encoder.encode(saved)
        precondition(!String(decoding:legacy,as:UTF8.self).contains("fpsLimit"))
        let restored=try decoder.decode(Device.self,from:legacy)
        precondition(restored.frameRate == .automatic)
        for rate in FrameRate.allCases {
            saved.frameRate=rate
            let copy=try decoder.decode(Device.self,from:encoder.encode(saved))
            precondition(copy.frameRate==rate && copy.fpsLimit == (rate == .automatic ? nil : rate.rawValue))
        }
        saved.frameRate = .automatic
        precondition(saved.fpsLimit==nil)
        saved.fpsLimit=45
        precondition(saved.target(fast,viewerHz:120).fps==60)

        let hosts:[(Double?,Int)]=[(nil,60),(0,60),(-1,60),(.nan,60),(30,30),(50,30),(59.94,60),
                                    (60,60),(75,60),(89.91,90),(90,90),(100,90),(119.88,120),(144,120)]
        let viewers=[(0,60),(30,30),(60,60),(75,60),(90,90),(100,90),(120,120),(165,120)]
        var checked=0
        for (host,cap) in hosts {
            let display=screen(host)
            for (viewer,local) in viewers {
                for mode in StreamMode.allCases {
                    for rate in FrameRate.allCases {
                        var device=auto
                        device.frameRate=rate
                        device.streamMode=mode
                        let requested=rate == .automatic ? min(cap,local) : min(rate.rawValue,display.fpsCap)
                        let fps=mode == .dataSaver ? 30 : requested
                        let target=device.target(display,viewerHz:viewer)
                        let offer=device.offer("offline",target:target,codec:"H265")
                        precondition(offer["fps"] as? Int==fps && target.modeRequest["fps"] as? Int==fps)
                        precondition(offer["maxWidth"] as? Int==1920 && offer["maxHeight"] as? Int==1080)
                        precondition(offer["audio"] as? Bool==false && offer["showCursor"] as? Bool==false)
                        precondition(target.displayRequest.count==2 && target.displayRequest["displayId"] as? String=="second")
                        precondition(target.displayRequest["fps"] as? Int==fps)
                        precondition(offer["maxBitrateMbps"] as? Int==mode.bitrate)
                        precondition(target.modeRequest["updateBitrate"] as? Bool==true)
                        if mode == .dataSaver { precondition(target.modeRequest["maxBitrateMbps"] as? Int==3) }
                        else { precondition(target.modeRequest["maxBitrateMbps"] is NSNull) }
                        checked+=1
                    }
                }
            }
        }
        let high=auto.target(fast,viewerHz:120), low=auto.target(fast,viewerHz:60)
        precondition(high.automaticChange(for:auto,viewerHz:60)==60 && low.automaticChange(for:auto,viewerHz:120)==120)
        precondition(high.automaticChange(for:auto,viewerHz:0)==nil && high.automaticChange(for:auto,viewerHz:144)==nil)
        precondition(high.updateRequest(from:high)==nil)
        // Ambiguous POST can have reached the host: both a return to the old
        // screen and a move to a new tier must remain blocked until explicit
        // confirmation. Explicit retry of the same target forces FPS-only.
        precondition(high.automaticChange(for:auto,viewerHz:60,requestUncertain:true)==nil)
        precondition(high.automaticChange(for:auto,viewerHz:90,requestUncertain:true)==nil)
        precondition(high.automaticChange(for:auto,viewerHz:120,requestUncertain:true)==nil)
        let confirmation=high.updateRequest(from:high,forceFPS:true)!
        precondition(confirmation.count==1 && confirmation["fps"] as? Int==120)
        let change=low.updateRequest(from:high)!
        precondition(change.count==1 && change["fps"] as? Int==60)
        var manual=auto
        manual.frameRate = .fps120
        precondition(manual.target(fast,viewerHz:60).fps==120 && high.automaticChange(for:manual,viewerHz:60)==nil)
        let saver=auto.target(fast,viewerHz:120,mode:.dataSaver)
        precondition(saver.automaticChange(for:auto,viewerHz:60)==nil)
        precondition(saver.updateRequest(from:high)?["maxBitrateMbps"] as? Int==3)
        precondition(high.updateRequest(from:saver)?["maxBitrateMbps"] is NSNull)
        let duplicate:[String:Any]=["connections":1,"displays":[["id":"second"],["id":"second"]]]
        precondition((try? StreamMode.currentDisplay(duplicate,id:"second"))==nil)
        print("PASS \(checked) combinations of host, viewer, mode and rate, saved limits, screen changes and bitrate isolation")
        print("PASS ambiguous automatic FPS mutation remains paused; explicit same-target retry sends FPS-only")
    }
}
