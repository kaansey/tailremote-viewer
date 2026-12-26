// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension App {
    // Drive the same target/action as the toolbar and the same monitor rows as real clicks.
    // The injected transport has no URLSession and cannot change host displays.
    func displayControlsFixture() async {
        typealias J=[String:Any]
        let main:J=["id":"24","name":"Built-in Retina Display","width":1800,"height":1169,
                    "pixelWidth":3600,"refreshRate":60,"modes":[[1800,1169,2],[1800,1169,1]]]
        var other:J=["id":"31","name":"Second screen","width":1920,"height":1080,"pixelWidth":1920]
        let virtual:J=["id":"89","name":"TailRemote virtual","isVirtual":true,"width":1920,"height":1080,"pixelWidth":1920]
        var status:J=["platform":"macos","update":["current":"2.4.0"],"displays":[main,other]]
        var mutations:[(String,String,J)]=[], allowed=true, live=true, failSwitch=false, expireOnRead=false
        let receiver=Receiver(sink:Mailbox(),device:Device())
        var hz=120, mode=StreamMode.maxxing
        receiver.didSwitchDisplay(receiver.device.target(RemoteDisplay(main)!,viewerHz:hz))
        let p=SessionDisplayPanel(sid:"sid-test",current:"24",hostName:"Fixture host",api:{ path,method,body in
            if method == "GET" { precondition(path=="/api/status"); if expireOnRead { live=false }; return status }
            mutations.append((path,method,body ?? [:]))
            if path=="/api/sessions/sid-test/display" {
                if failSwitch { throw ViewerError("Switch rejected") }
                // Simulate moving between screens before the response.
                hz=60
                return [:]
            }
            if path=="/api/displays/24/mode" {
                var m=main;m["pixelWidth"]=(body?["hiDPI"] as? Bool == true ? 3600 : 1800)
                status["displays"]=[m,other];return m
            }
            if path=="/api/displays" { status["displays"]=[main,other,virtual];return virtual }
            if path=="/api/displays/89" && method=="DELETE" { status["displays"]=[main,other];return [:] }
            preconditionFailure("Unknown display operation")
        },valid:{live},target:{receiver.device.target($0,viewerHz:hz,mode:mode)},
          selected:{receiver.didSwitchDisplay($0)})
        displayPanel=p; displaysButton.isEnabled=true
        defer { p.invalidate(); displayPanel=nil;displaysButton.isEnabled=false;showWelcome(true) }
        // An NSPopover cannot be shown against an unordered window. Order a transparent
        // fixture window behind existing apps; never request foreground or keyboard focus.
        let originalAlpha=win.alphaValue
        win.alphaValue=0
        win.orderBack(nil)
        defer { win.orderOut(nil); win.alphaValue=originalAlpha }
        showWelcome(false)
        win.contentView?.layoutSubtreeIfNeeded()
        displaysButton.performClick(nil)
        await p.task?.value
        print("Fixture Displays popover:",p.pop.isShown,p.pop.contentSize,p.actions.count)
        precondition(p.pop.isShown && p.pop.contentSize.width>=320 && p.pop.contentSize.height>=180)
        precondition(mutations.isEmpty)
        func button(_ a:DisplayChoice)->NSButton? { p.actions.first(where:{$0.value==a})?.key }
        func tap(_ a:DisplayChoice) async {
            guard let b=button(a),b.isEnabled else { fatalError("Unavailable fixture control: "+String(describing:a)) }
            b.performClick(nil)
            if let apply=p.reviewApply,let cancel=p.reviewCancel {
                (allowed ? apply : cancel).performClick(nil)
            }
            await p.task?.value
        }
        precondition(button(.select("24"))?.isEnabled==false && button(.scale("24",2))?.isEnabled==false)
        allowed=false; await tap(.scale("24",1)); precondition(mutations.isEmpty)
        allowed=true; await tap(.scale("24",1))
        precondition(mutations.last?.0=="/api/displays/24/mode" && mutations.last?.2["width"] as? Int==1800 && mutations.last?.2["height"] as? Int==1169 && mutations.last?.2["hiDPI"] as? Bool==false)
        other["refreshRate"]=120
        status["displays"]=[main,other]
        failSwitch=true; await tap(.select("31"))
        precondition(receiver.currentDisplayID=="24" && receiver.targetFPS==60 && p.uncertainDisplay)
        failSwitch=false;await tap(.select("31"))
        precondition(!p.uncertainDisplay && receiver.currentDisplayID=="31" && mutations.last?.0=="/api/sessions/sid-test/display" && mutations.last?.2["displayId"] as? String=="31" && mutations.last?.2.count==2)
        precondition(mutations.last?.2["fps"] as? Int==120 && receiver.targetFPS==120 && hz==60)
        hz=120
        await tap(.select("24"))
        precondition(mutations.last?.2["fps"] as? Int==60 && receiver.targetFPS==60)
        mode = .dataSaver
        await tap(.select("31"))
        precondition(mutations.last?.2["fps"] as? Int==30 && receiver.targetFPS==30 && receiver.streamMode == .dataSaver)
        mode = .maxxing
        print("PASS display FPS: refreshed target, rejected change, in-flight screen move, 60 to 120 and back, Data Saver")
        allowed=false;let n=mutations.count;await tap(.add);precondition(mutations.count==n)
        allowed=true;await tap(.add)
        precondition(mutations.last?.0=="/api/displays" && mutations.last?.2["width"] as? Int==1920 && button(.remove("89"))?.isEnabled==true)
        await tap(.select("89"));precondition(button(.remove("89"))?.isEnabled==false)
        await tap(.select("24"));await tap(.remove("89"));precondition(mutations.last?.0=="/api/displays/89" && mutations.last?.1=="DELETE")
        let safeCount=mutations.count
        status["virtualDisplays"]=false;await tap(.add);precondition(mutations.count==safeCount)
        precondition(button(.add)==nil)
        status["displayModes"]=false;p.load();await p.task?.value
        precondition(button(.scale("24",1))==nil)
        status=["platform":"linux","virtualDisplays":true,"displayModes":true,"displays":[main,virtual]]
        p.load();await p.task?.value
        precondition(button(.scale("24",1))==nil && button(.remove("89"))==nil)
        status=["platform":"windows","displays":[main,other],"virtualDisplays":true,"virtualDisplayDriverInstalled":false]
        p.load();await p.task?.value;precondition(button(.add)==nil && button(.scale("24",1))==nil)
        status["virtualDisplayDriverInstalled"]=true;p.load();await p.task?.value;precondition(button(.add)?.isEnabled==true)
        status["virtualDisplayDriverDisabled"]=true;p.load();await p.task?.value;precondition(button(.add)==nil)
        status=["platform":"future","displays":[main,other],"virtualDisplays":true,"displayModes":true]
        p.load();await p.task?.value;precondition(button(.add)==nil && button(.select("31"))?.isEnabled==false)
        status=["platform":"macos","update":["current":"2.4.0"],"displays":[main,other]]
        p.load();await p.task?.value;expireOnRead=true;await tap(.select("31"))
        precondition(mutations.count==safeCount)
        precondition(DisplayRow(["id":"../physical"])==nil)
        print("PASS native Displays toolbar/popover, host-gated selection/Retina/virtual actions, exact REST, cancel/error/stale-session isolation")
    }
}
