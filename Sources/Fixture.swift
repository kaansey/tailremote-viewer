// SPDX-License-Identifier: AGPL-3.0
import AppKit
import WebRTC
import CoreVideo

@MainActor func fixture(_ screen:Screen) {
    var packets: [Data] = []
    let i = screen.input
    i.send = { data,_ in packets.append(data); return true }
    let box = fitted(CGSize(width:1920,height:1080),in:CGRect(x:0,y:0,width:800,height:800))
    precondition(box == CGRect(x:0,y:175,width:800,height:450))
    precondition(Input.normalize(.zero,in:box,clamp:false) == nil)
    let xy = Input.normalize(CGPoint(x:400,y:400),in:box,clamp:false)!
    precondition(xy == (32768,32768))
    precondition(Input.normalize(CGPoint(x:810,y:630),in:box,clamp:true)! == (65535,0))
    i.key(0,down:true)
    i.pointer(1,xy)
    precondition(packets.isEmpty)
    i.enabled = true
    i.flags(55,.command)
    i.key(0,down:true)
    i.flags(55,[])
    precondition(packets.count == 4 && packets[1] == Data([5,8,0,4]+Array("KeyA".utf8)))
    precondition(packets[2][0] == 6 && packets[3][1] == 0 && i.keysDown.isEmpty)
    i.flags(56,.shift)
    i.flags(60,.shift)
    i.flags(56,.shift)
    i.pointer(1,xy)
    precondition(packets.last! == Data([1,1,0,128,0,128,1,0,0,0]))
    i.pointer(2,xy,button:2)
    precondition(packets.last! == Data([2,1,2,0,128,0,128,2,0,0,0]))
    i.scroll(xy,1,-2)
    precondition(packets.last! == Data([4,1,3,0,128,0,128,0,0,128,63,0,0,0,192]))
    i.releaseAll()
    precondition(i.buttons.isEmpty && i.keysDown.isEmpty && packets.last![1] == 0)
    precondition(packets[packets.count-2][0] == 3)
    // Dispatch AppKit events locally. No CGEvent post, global monitor or remote channel.
    screen.pixels = CGSize(width:1920,height:1080)
    let number = screen.window!.windowNumber
    let at = screen.convert(CGPoint(x:screen.bounds.midX,y:screen.bounds.midY),to:nil)
    for type in [NSEvent.EventType.keyDown,.keyUp] {
        let event = NSEvent.keyEvent(with:type, location:at, modifierFlags:[], timestamp:0,
            windowNumber:number, context:nil, characters:"s", charactersIgnoringModifiers:"s", isARepeat:false,keyCode:1)!
        precondition(screen.handle(event))
        precondition(packets.last! == Data([type == .keyDown ? 5 : 6,0,0,4]+Array("KeyS".utf8)))
    }
    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
        let event = NSEvent.mouseEvent(with:type,location:at,modifierFlags:[],timestamp:0,
            windowNumber:number,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        let op:UInt8 = type == .leftMouseDown ? 2 : 3
        screen.routePointer(event,op)
        precondition(packets.last!.prefix(7) == Data([op,0,0,0,128,0,128]))
    }
    i.enabled = false
    i.send = nil
    print("PASS synthetic AppKit key and click events")
    // Verify orientation on the presented CAMetalDrawable via --orientation.
    // Offscreen MTLTexture byte order does not establish onscreen orientation.
    let address = "100.72.4.5"
    // Realistic TailRTC bundled SDP, including the dual-stack alternate
    // and transport defaults that must be sanitized before WebRTC sees them.
    let alternate = "fd7a:115c:a1e0::beef"
    let answer = [
        "v=0","o=- 123 2 IN IP4 127.0.0.1","s=-","t=0 0","a=group:BUNDLE 0 1",
        "m=video 1234 UDP/TLS/RTP/SAVPF 96","c=IN IP6 \(alternate)","a=mid:0",
        "a=rtcp:1234 IN IP6 \(alternate)","a=rtcp-mux",
        "a=candidate:1 1 udp 100 \(alternate) 1234 typ host",
        "a=candidate:2 1 udp 99 \(address) 1234 typ host","a=end-of-candidates",
        "m=application 1234 UDP/DTLS/SCTP webrtc-datachannel","c=IN IP6 \(alternate)",
        "a=mid:1","a=sctp-port:5000","a=end-of-candidates"
    ].joined(separator:"\r\n")+"\r\n"
    let pinned = try! Host.validatedAnswer(answer,routes:[address])
    precondition(!pinned.contains(alternate) && pinned.contains("c=IN IP4 "+address) &&
        pinned.contains("a=rtcp:1234 IN IP4 "+address))
    precondition((try? Host.validatedAnswer(answer,routes:["100.72.4.6"])) == nil)
    precondition((try? Host.validatedAnswer(answer.replacingOccurrences(of:"host",with:"relay"),routes:[address])) == nil)
    precondition((try? Host.validatedAnswer(answer.replacingOccurrences(of:address,with:"192.168.1.1"),routes:["192.168.1.1"])) == nil)
    print("PASS native receiver ICE route policy: DNS-pinned dual-stack answer and default routes")
    precondition(Tailnet.allowed("100.64.0.1") && Tailnet.allowed("100.127.255.255") && Tailnet.allowed("fd7a:115c:a1e0::1"))
    precondition(!Tailnet.allowed("100.128.0.1") && !Tailnet.allowed("100.63.255.255") && !Tailnet.allowed("::1"))
    let encoded = Data([0,0,0,1,64,5,0,0,1,66,33,1,0,0,3,1,0,0,0,1,68])
    precondition(HardwareDecoder.splitAnnexB(encoded) == [4..<6,9..<16,20..<21])
    precondition(HardwareDecoder.splitAnnexB(Data([0,0,1,0,0,1])).isEmpty)
    precondition(HardwareDecoder.splitAnnexB(Data()).isEmpty)
    try! deviceFixture()
    print("PASS offline: view-only gate, letterbox, edge clamp, key chords, dual Shift, hover, right click, scroll, release-all, peer filter")
}

// NV12 with a TOP label in the first rows, exactly where the host puts its menu bar.
@MainActor func orientationFixture(_ screen:Screen) {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferMetalCompatibilityKey:true] as CFDictionary
        precondition(CVPixelBufferCreate(nil,480,270,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,attrs,&pb) == 0)
        let pixel = pb!
        let glyph = ["11111 01110 11110","00100 10001 10001","00100 10001 11110","00100 10001 10000","00100 01110 10000"].map { Array($0.utf8) }
        CVPixelBufferLockBaseAddress(pixel,[])
        for plane in 0...1 {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pixel,plane)
            let base = CVPixelBufferGetBaseAddressOfPlane(pixel,plane)!.assumingMemoryBound(to:UInt8.self)
            for y in 0..<CVPixelBufferGetHeightOfPlane(pixel,plane) {
                for x in 0..<480 {
                    var v:UInt8 = plane == 0 ? (y < 135 ? 210 : 45) : 128
                    if plane == 0 && (20..<190).contains(x) && (20..<70).contains(y) && glyph[(y-20)/10][(x-20)/10] == 49 { v = 16 }
                    base[y*stride+x] = v
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixel,[])
        let frame = RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:pixel),rotation:._0,timeStampNs:0)
        DispatchQueue.main.async { screen.show(frame) }
}

func deviceFixture() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = dir.appendingPathComponent("devices.json")
    defer { try? FileManager.default.removeItem(at:dir) }
    var lib = try Library.read(from:file)
    precondition(lib.devices.isEmpty)
    var first = Device(origin:"One.Example.ts.net/")
    first.size = .p720
    try lib.save(first)
    precondition(lib.current?.origin == "https://one.example.ts.net:7443")
    try lib.save(Device(name:"Second",origin:"https://two.example.ts.net:8888"))
    precondition(lib.devices.count == 2 && lib.current?.name == "Second")
    try lib.write(to:file)
    lib = try Library.read(from:file)
    precondition(lib.current?.name == "Second" && lib.devices.first?.size == .p720)
    let duplicate = Device(origin:"https://one.example.ts.net:7443")
    precondition((try? lib.save(duplicate)) == nil)
    lib.remove(lib.current!.id)
    precondition(lib.current?.id == first.id)
    first.name = "Renamed"
    try lib.save(first)
    precondition(lib.current?.name == "Renamed" && lib.devices.count == 1)
    for bad in ["http://one.example.ts.net","user@one.example.ts.net","one.example.ts.net:0",
                "one.example.ts.net:65536","one.example.ts.net/path","a.example.ts.net.evil.com",
                "127.0.0.1","one.example.ts.net?token=redacted",""] {
        precondition((try? Device(origin:bad).normalized()) == nil)
    }
    let displays:[[String:Any]] = [["id":"other","width":900,"height":1200],
                                    ["id":"desk","primary":true,"pixelWidth":1920,"pixelHeight":1080]]
    let status = try HostStatus(["displays":displays,"connections":0,"codecs":["H264"]])
    let (screen,codec) = try status.select(first)
    precondition(screen.id == "desk" && codec == "H264")
    var rates = RateWindow()
    rates.observe(10,at:0)
    rates.observe(130,at:2)
    precondition(rates.read(at:2) == "60" && rates.read(at:6) == "–")
    rates.observe(1,at:7)
    precondition(rates.read(at:7) == "–")
    let body = first.offer("",target:first.target(screen,viewerHz:120),codec:codec)
    precondition(body["fps"] as? Int == 60)
    first.fpsLimit = 120
    precondition(first.offer("",target:first.target(screen,viewerHz:120),codec:codec)["fps"] as? Int == 60)
    let fast = RemoteDisplay(["id":"fast","refreshRate":120])!
    precondition(first.offer("",target:first.target(fast,viewerHz:120),codec:codec)["fps"] as? Int == 120)
    first.fpsLimit = 30
    precondition(first.offer("",target:first.target(screen,viewerHz:120),codec:codec)["fps"] as? Int == 30)
    print("PASS FPS measurement and display-aware session limits")
    precondition(body["maxWidth"] as? Int == 1280 && body["maxHeight"] as? Int == 720)
    first.display = "other"
    let (portrait,_) = try status.select(first)
    precondition(first.offer("",target:first.target(portrait,viewerHz:120),codec:codec)["maxHeight"] as? Int == 1280)
    first.size = .native
    precondition(first.offer("",target:first.target(portrait,viewerHz:120),codec:codec)["maxWidth"] == nil)
    first.display = "missing"
    precondition((try? status.select(first)) == nil)
    print("PASS device library, first run, selection, editing, URL checks, display choice, stream size, codec fallback")
}

extension App {
    func testPermissionFallback() {
        let local = screen.input
        var sent = [Data]()
        // The shipping menu/control code, isolated preferences and a memory-only
        // packet sink. No event tap, real keys, remote host or TCC changes.
        var attempts = 0, setups = 0
        local.send = { data,_ in sent.append(data); return true }
        control.state = .on
        chooseTabCapture(trusted:false) { setups += 1 }
        precondition(setups == 1 && !captureTabs && tabCaptureIssue && win.attachedSheet == nil)
        chooseTabCapture(trusted:true) { preconditionFailure("unexpected setup") }
        precondition(captureTabs)
        enableFocusedInput { attempts += 1; return false }
        precondition(attempts == 1 && !captureTabs && !local.mapTabs && local.enabled && control.state == .on)
        precondition(win.attachedSheet == nil)
        for _ in 0..<3 {
            disarm(); control.state = .on
            enableFocusedInput { preconditionFailure("retried a failed permission") }
            precondition(local.enabled && !local.mapTabs && win.attachedSheet == nil)
        }
        let start = sent.count
        for type:NSEvent.EventType in [.keyDown,.keyUp] {
            let event = NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],timestamp:0,
              windowNumber:win.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
            precondition(routeKey(event) == nil)
        }
        local.pointer(2,(10,10)); local.pointer(3,(10,10))
        precondition(Array(sent[start...].map { $0[0] }) == [5,6,2,3])
        for (meta,mask) in [(true,UInt8(8)),(false,UInt8(4))] {
            local.tabUsesMeta = meta
            local.sendAppSwitch()
            let chord = sent.suffix(4)
            precondition(chord.map { $0[0] } == [5,5,6,6] && chord.map { $0[1] } == [mask,mask,mask,0])
            precondition(local.keysDown.isEmpty)
        }
        chooseTabCapture(trusted:true) { preconditionFailure("unexpected setup") }
        enableFocusedInput { true }
        precondition(local.mapTabs && captureTabs)
        local.flags(55,.command); _ = local.shortcut(48,flags:.command)
        captureFailed()
        precondition(!captureTabs && !local.mapTabs && local.enabled && local.keysDown.isEmpty && sent.last?[1] == 0)
        disarm(); let stopped = sent.count; local.sendAppSwitch(); precondition(stopped == sent.count)
        local.send = nil
        print("PASS no repeated shortcut prompts/retries; ordinary key and pointer packets survive denial; active-tap loss releases held modifiers without disarming; unprivileged remote app-switch chords")

        print("Installed viewer Accessibility preflight:", settingsMenu().item(withTitle:"Set Up ⌘Tab Capture…") == nil ? "granted" : "not granted")
    }
    func testSettings() {
        let menu = settingsMenu()
        precondition(details && !captureTabs && !editingKeys && !gear.isHidden)
        lastReport = "1920×1080  FPS  target 60"
        menu.performActionForItem(at:1)
        precondition(!details && status.stringValue == "Connected" && status.toolTip == nil)
        toggleStats()
        precondition(details && status.stringValue == lastReport)
        toggleEditing()
        precondition(editingKeys && settingsMenu().item(at:5)?.state == .on)
        precondition(TabCapture.matches(48,[.maskCommand,.maskShift]))
        precondition(!TabCapture.matches(48,[.maskControl,.maskCommand]))
        precondition(!TabCapture.matches(48,[]) && !TabCapture.matches(8,.maskCommand))
        let i = Input()
        var sent = [Data]()
        i.send = { data,_ in sent.append(data); return true }
        i.mapEditing = true
        i.mapTabs = true
        precondition(!i.shortcut(48,flags:.command))
        i.enabled = true
        i.flags(55,.command)
        precondition(i.shortcut(48,flags:.command))
        precondition(i.keysDown == [58] && sent[1][1] == 4)
        i.flags(56,[.command,.shift])
        precondition(i.shortcut(48,flags:[.command,.shift]))
        precondition(sent.last![1] == 5)
        i.flags(56,.command)
        i.flags(55,[])
        precondition(i.keysDown.isEmpty && sent.last![1] == 0)
        for id:UInt16 in [0,7,8,9] {
            i.flags(55,.command)
            precondition(i.shortcut(id,flags:.command))
            i.flags(55,[])
            precondition(sent[sent.count-3][1] == 2 && i.keysDown.isEmpty)
        }
        precondition(!sent.contains { $0[1] & 8 != 0 })
        i.flags(55,.command)
        _ = i.shortcut(48,flags:.command)
        i.releaseAll()
        precondition(i.keysDown.isEmpty && sent.last![1] == 0)
        let local = screen.input
        local.enabled = true
        local.mapTabs = true
        local.send = { data,_ in sent.append(data); return true }
        let tab = NSEvent.keyEvent(with:.keyDown, location:.zero,modifierFlags:.command,timestamp:0,
              windowNumber:win.windowNumber,context:nil,characters:"\t",charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48)!
        precondition(routeKey(tab) == nil && local.enabled && local.keysDown == [58])
        local.mapTabs = false
        precondition(routeKey(tab) != nil && !local.enabled && local.keysDown.isEmpty)
        local.send = nil
        for name in ["linux","windows","macos","unknown"] {
            let platform = try! HostStatus(["platform":name,"connections":0,"displays":[[String:Any]]()]).platform
            precondition(platform.rawValue == name)
            precondition(platform.ctrlEdits == (name == "linux" || name == "windows"))
            let meta = name == "linux" || name == "macos"
            i.tabUsesMeta = useMeta(platform,key:"test1")
            precondition(i.tabUsesMeta == meta)
            i.flags(55,.command)
            let start = sent.count
            precondition(i.shortcut(48,flags:.command))
            precondition(i.keysDown == [meta ? 55 : 58] && sent[start+1][1] == (meta ? 8 : 4))
            precondition(i.shortcut(48,flags:.command) && sent.count == start+5)
            i.flags(56,[.command,.shift])
            precondition(i.shortcut(48,flags:[.command,.shift]))
            precondition(sent.last![1] == (meta ? 9 : 5))
            i.flags(56,.command)
            i.flags(55,[])
            precondition(i.keysDown.isEmpty && sent.last![1] == 0)
        }
        let d1 = Device(), d2 = Device()
        dashboard.library.devices = [d1,d2]
        dashboard.info = try! HostStatus(["platform":"linux","connections":0,"displays":[[String:Any]]()])
        let chooser = settingsMenu()
        precondition(chooser.item(withTitle:"Automatic (Super+Tab)")?.state == .on)
        chooser.performActionForItem(at:chooser.indexOfItem(withTitle:"Alt+Tab"))
        precondition(settingsMenu().item(withTitle:"Alt+Tab")?.state == .on && !useMeta(remoteOS,key:deviceKey))
        dashboard.library.selected = d2.id
        precondition(settingsMenu().item(withTitle:"Automatic (Super+Tab)")?.state == .on)
        dashboard.library.selected = d1.id
        precondition(tabMode(deviceKey) == "alt")
        dashboard.library = Library()
        dashboard.info = nil
        print("PASS per-device Settings menu selection and restoration")
        preferences.set("alt",forKey:"test1")
        precondition(!useMeta(.linux,key:"test1") && useMeta(.linux,key:"test2"))
        print("PASS automatic Linux, Windows, macOS, unknown, repeated Tab, reverse, release and device overrides")
        print("PASS local ⌘Tab routing, focus and modifier cleanup")
        print("PASS Settings menu, hide/show details, shortcut gating, Alt+Tab, Shift+Alt+Tab, Ctrl edits and release")
    }
}

extension App {
    func testRelaunch() {
        var device = Device()
        device.id = UUID(uuidString:"83C29F6C-91CD-42CF-A927-33CE857B363D")!
        dashboard.library.devices = [device]
        if args.contains("--save-test") {
            let menu = settingsMenu()
            menu.performActionForItem(at:1)
            menu.performActionForItem(at:5)
            menu.performActionForItem(at:menu.indexOfItem(withTitle:"Alt+Tab"))
            preferences.set(true,forKey:"captureTabs")
            setStartControl(true)
            setKeepInMenuBar(true)
            precondition(settingsMenu().item(withTitle:Self.keepInMenuBarTitle)?.state == .on)
            precondition(settingsMenu().item(withTitle:Self.initialControlMenuTitle)?.state == .on)
            print("PASS saved settings including initial Control opt-in in isolated test profile")
        } else {
            precondition(!details && editingKeys && captureTabs && tabMode(deviceKey) == "alt")
            precondition(settingsMenu().item(withTitle:"Alt+Tab")?.state == .on)
            precondition(startsWithControl && settingsMenu().item(withTitle:Self.initialControlMenuTitle)?.state == .on)
            precondition(keepInMenuBar && settingsMenu().item(withTitle:Self.keepInMenuBarTitle)?.state == .on)
            print("PASS restored stats, editing, capture, device preference, menu-bar keep-running and initial Control opt-in on relaunch")
            preferences.removePersistentDomain(forName:testSuite)
        }
        let parent = win.contentView!
        for width in [1152,680,1440] {
            win.setContentSize(NSSize(width:width,height:640))
            for home in [true,false] {
                showWelcome(home)
                for label in ["Connected",String(repeating:"1920×1080  FPS  target 60   ",count:10)] {
                    status.stringValue = label
                    parent.layoutSubtreeIfNeeded()
                    let margin = parent.bounds.maxX - gear.frame.maxX
                    precondition(abs(margin-14)<1 && !gear.isHidden && gear.frame.minX > bar.frame.maxX)
                    precondition(parent.hitTest(CGPoint(x:gear.frame.midX,y:gear.frame.midY)) === gear)
                }
            }
        }
        print("PASS right edge and hit test on both screens at 680, 1152, 1440 points")
    }
}
