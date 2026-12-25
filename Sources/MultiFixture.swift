// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension App {
    // All peer objects below are inert: no connect(), no real input, no event
    // taps, no DNS/HTTP, no screen capture. We use the shipping reserve, focus,
    // settings, disarm, close and shutdown paths.
    func multiFixture(proofs:Bool) async throws {
        precondition(children.isEmpty && peer == nil)
        for focused in [true,false] { for active in [true,false] { for sheet in [true,false] {
            precondition(App.focusAllowsInput(focused:focused,foreground:active,sheet:sheet) == (focused && active && !sheet))
        } } }
        let a = try Device(name:"Linux Desktop",origin:"linux.example.ts.net:7443",size:.p1080,fpsLimit:60).normalized()
        let b = try Device(name:"Mac Workstation",origin:"mac.example.ts.net:7443",size:.p720,fpsLimit:30).normalized()
        var dup = Device(name:"Same host",origin:"HTTPS://LINUX.EXAMPLE.TS.NET:7444/")
        dup = try dup.normalized()
        dashboard.cancelLookup()
        dashboard.library = Library(devices:[a,b],selected:a.id)
        dashboard.editing = nil
        dashboard.info = try HostStatus(["platform":"linux","connections":0,"displays":[
          ["id":"demo","name":"Demo display","width":1920,"height":1080,"primary":true,"refreshRate":60]]])
        let first = reserve(a)!
        let second = reserve(b)!
        precondition(reserve(dup) == nil && children.count == 2)
        precondition(first.dashboard.current?.size == .p1080 && second.dashboard.current?.size == .p720)
        first.configureWindow(); second.configureWindow()
        let ra=Receiver(sink:Mailbox(),device:a), rb=Receiver(sink:Mailbox(),device:b)
        first.peer=ra; second.peer=rb
        first.readySent = true; second.readySent = true
        first.showWelcome(false); second.showWelcome(false)
        first.publish(.connected); second.publish(.connected)
        first.statusDot.phase = .connected; second.statusDot.phase = .connected
        first.connect.title="Disconnect"; second.connect.title="Disconnect"
        first.status.stringValue = "Connected · View only"; second.status.stringValue = "Connected · View only"
        first.control.isEnabled = true; second.control.isEnabled = true
        precondition(dashboard.phase(a) == .connected && dashboard.phase(b) == .connected)
        testInitialControl(first:first,second:second)
        first.setDevicePreference("showStats",false); second.setDevicePreference("showStats",true)
        first.setDevicePreference("editingKeys",true); second.setDevicePreference("editingKeys",false)
        first.setDevicePreference("captureTabs",true); second.setDevicePreference("captureTabs",false)
        precondition(!first.details && second.details && first.editingKeys && !second.editingKeys)
        precondition(first.captureTabs && !second.captureTabs)
        first.setDevicePreference("captureTabs",false)
        var packetsA=[Data](), packetsB=[Data]()
        first.screen.input.send = { data,_ in packetsA.append(data); return true }
        second.screen.input.send = { data,_ in packetsB.append(data); return true }
        func fakeArm(_ client:App) {
            client.coordinator.releaseOthers(except:client)
            client.control.state = .on
            client.enableFocusedInput { preconditionFailure("Real event tap forbidden in fixture") }
        }
        fakeArm(first)
        first.screen.input.key(0,down:true); first.screen.input.pointer(2,(10,10))
        precondition(first.control.title == "Control On" && first.screen.input.enabled && !second.screen.input.enabled)
        first.screen.input.mapTabs = true
        _ = first.screen.input.shortcut(48,flags:.command)
        fakeArm(second)
        precondition(!first.screen.input.enabled && first.control.title == "Control" && first.screen.input.keysDown.isEmpty && first.screen.input.buttons.isEmpty)
        let oldA=packetsA.count
        second.screen.input.key(1,down:true)
        second.screen.input.pointer(2,(100,100))
        first.screen.input.key(4,down:true)
        precondition(packetsA.count == oldA && packetsB.count >= 2 && second.screen.input.enabled)
        precondition(second.control.title == "Control On" && second.control.contentTintColor != nil && second.control.emphasized)
        second.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification,object:second.win))
        precondition(!second.screen.input.enabled && second.screen.input.keysDown.isEmpty && second.screen.input.buttons.isEmpty)
        precondition(second.control.title == "Control" && !second.control.emphasized)
        print("PASS independent device profiles, canonical-host duplicate veto, exclusive input ownership, active appearance and focus-safe key/button release")

        // Endpoint construction uses the owning receiver's immutable device.
        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent("MultiSynthetic-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:scratch) }
        let source=scratch.appendingPathComponent("demo.txt")
        try Data("fixture".utf8).write(to:source)
        let entry=try TransferPlan.build([source]).entries[0]
        let u1=try TransferClient.request(device:ra.device,entry:entry,destination:.downloads,grouped:false)
        let u2=try TransferClient.request(device:rb.device,entry:entry,destination:.desktop,grouped:false)
        precondition(u1.url?.host == sessionHost(a) && u2.url?.host == sessionHost(b))
        precondition(u1.value(forHTTPHeaderField:"Origin") == a.origin && u2.value(forHTTPHeaderField:"Origin") == b.origin)
        precondition(u1.value(forHTTPHeaderField:"X-Destination") != u2.value(forHTTPHeaderField:"X-Destination"))
        // Simulate file work in two windows; cancellation of one must not affect
        // the other, and a closing window's identity must remain reserved until
        // its corresponding cleanup completes.
        first.transferTask = Task { try? await Task.sleep(nanoseconds:1_000_000_000) }
        second.transferTask = Task { try? await Task.sleep(nanoseconds:1_000_000_000) }
        fakeArm(second)
        second.status.stringValue = "Connected"
        if proofs {
            first.renderMediaControls(audio:.muted,mode:.maxxing,ready:true)
            second.renderMediaControls(audio:.enabled,mode:.dataSaver,ready:true)
            let folder=URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            NSApp.appearance = NSAppearance(named:.darkAqua)
            for (client,name,size) in [(self,"Devices",NSSize(width:930,height:580)),
                                        (first,"View-only",NSSize(width:930,height:380)),
                                        (second,"Control-on",NSSize(width:930,height:380))] {
                client.win.appearance = NSAppearance(named:.darkAqua)
                client.win.setContentSize(size)
                let view=client.win.contentView!
                for _ in 0..<4 { view.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds:60_000_000) }
                view.displayIfNeeded()
                let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:rep)
                try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
            second.win.appearance = NSAppearance(named:.aqua)
            second.win.setContentSize(NSSize(width:680,height:400))
            let view=second.win.contentView!
            for _ in 0..<4 { view.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds:60_000_000) }
            view.displayIfNeeded()
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("Control-on-Compact-Light.png"))
        }
        for client in [first,second] {
            for width in [680,930,1440] {
                client.win.setContentSize(NSSize(width:width,height:420))
                let parent=client.win.contentView!
                parent.layoutSubtreeIfNeeded()
                precondition(client.gear.frame.minX > client.fullscreenButton.frame.maxX && client.fullscreenButton.frame.minX > client.bar.frame.maxX)
                precondition(parent.hitTest(CGPoint(x:client.fullscreenButton.frame.midX,y:client.fullscreenButton.frame.midY)) === client.fullscreenButton)
                precondition(parent.hitTest(CGPoint(x:client.gear.frame.midX,y:client.gear.frame.midY)) === client.gear)
                precondition(client.control.frame.width > 40 && client.files.frame.width >= 30 && client.devicesButton.frame.width > 20)
            }
        }
        print("PASS compact and large session toolbar, settings hit target and all session controls")
        first.closeChild()
        precondition(dashboard.phase(a) == .disconnecting && children.count == 2)
        precondition(first.transferTask?.isCancelled == true && second.transferTask?.isCancelled == false)
        precondition(second.peer === rb && second.screen.input.enabled && !first.screen.input.enabled)
        await first.cleanup?.value
        precondition(children.count == 1 && dashboard.phase(a) == nil && dashboard.phase(b) == .connected)
        precondition(second.peer === rb && !rb.closed)
        second.closeChild()
        await second.cleanup?.value
        precondition(children.isEmpty && dashboard.openSessions.isEmpty && !second.screen.input.enabled)
        precondition(ra.closed && rb.closed)
        print("PASS separate file upload targets and tasks, disconnect reservation, independent peer lifetime, close-one/keep-other, release on close")
        for d in [a,b] {
            for name in ["showStats","editingKeys","captureTabs"] { preferences.removeObject(forKey:name+"."+d.id.uuidString) }
        }
        print("PASS two synthetic hosts only; no real connection, TCC change, or remote input")
    }
}
