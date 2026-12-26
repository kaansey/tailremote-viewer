// SPDX-License-Identifier: AGPL-3.0
import AppKit
import WebRTC
import SwiftUI

@MainActor final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak var hub:App?
    var sessionKey:String?
    var children:[String:App] = [:]
    lazy var devicesButton = SessionPill(image:NSImage(systemSymbolName:"rectangle.stack",accessibilityDescription:"Show Devices")!,target:self,action:#selector(showDevices))
    let win = NSWindow(contentRect:NSRect(x:0,y:0,width:1152,height:696),
                       styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
    let screen = Screen(frame:.zero)
    let dashboard:Dashboard
    var menuBar:ViewerMenuBar?
    override init(){dashboard=Dashboard();super.init()}
    init(dashboard:Dashboard){self.dashboard=dashboard;super.init()}
    lazy var welcome = NSHostingView(rootView:Home(model:dashboard))
    var sessionName = ""
    var startedFromStatusMenu=false
    var caption: String { peer == nil ? "TailRemote Viewer" : sessionName + "  ·  TailRemote Viewer" }
    func prepareWelcome(in parent:NSView) {
        welcome.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(welcome,positioned:.below,relativeTo:gear)
        NSLayoutConstraint.activate([
            welcome.leadingAnchor.constraint(equalTo:parent.leadingAnchor),
            welcome.trailingAnchor.constraint(equalTo:parent.trailingAnchor),
            welcome.topAnchor.constraint(equalTo:parent.topAnchor),
            welcome.bottomAnchor.constraint(equalTo:parent.bottomAnchor)
        ])
        dashboard.launch = { [weak self] in
            guard let self, self.peer == nil, !self.dashboard.closing, !self.welcome.isHidden else { return }
            if self.multiEnabled, !self.isChildSession, let device = self.dashboard.current {
                self.openDevice(device)
            } else { self.toggle() }
        }
        dashboard.startSessionsWithControl = startsWithControl
        if isChildSession { showWelcome(false); return }
        dashboard.disconnect = { [weak self] device in
            if let key = sessionHost(device) { self?.children[key]?.closeChild() }
        }
        let offline = args.contains("--multi-proof") || args.contains("--fixture") || args.contains("--orientation") || args.contains("--setup-test") || args.contains("--motion-test") || args.contains("--transfer-live-fixture")
        dashboard.load(at:offline ? nil : Library.path,probe:!smoke && !offline)
        showWelcome(true)
    }
    func showWelcome(_ visible:Bool) {
        welcome.isHidden = !visible
        bar.isHidden = visible
        fullscreenButton.isHidden = visible
        sessionChrome.isHidden = visible
        win.title = caption
        if !visible { win.makeFirstResponder(screen) }
        updateSavedStatusVisibility()
    }
    // The foreground Devices hub or an explicitly opened status menu shares
    // one bounded poll. A closed/idle menu never schedules hidden probes.
    static func savedStatusVisible(isHub:Bool,normal:Bool,visible:Bool,key:Bool,foreground:Bool,
                                   minimized:Bool,occluded:Bool,welcome:Bool,terminating:Bool)->Bool {
        isHub && normal && visible && key && foreground && !minimized && !occluded && welcome && !terminating
    }
    func updateSavedStatusVisibility() {
        let eligible=Self.savedStatusVisible(isHub:!isChildSession,normal:multiEnabled,
            visible:win.isVisible,key:win.isKeyWindow,foreground:NSApp.isActive,minimized:win.isMiniaturized,
            occluded:!win.occlusionState.contains(.visible),welcome:!welcome.isHidden,terminating:terminating)
        dashboard.savedStatus.setVisible(!terminating && (eligible || (!isChildSession && menuBar?.requestsStatus == true)))
    }
    lazy var testSuite = "local.tailremote.test." + (args.compactMap { UUID(uuidString:$0) }.first ?? UUID()).uuidString
    lazy var preferences = args.contains("--multi-proof") || args.contains("--fixture") || args.contains("--setup-test") ? UserDefaults(suiteName:testSuite)! : UserDefaults.standard
    var initialControl = InitialControlRequest()
    let tabCapture = TabCapture()
    var tabCaptureIssue = false
    lazy var tabPermissionEnvironment = TabPermissionEnvironment.live()
    var tabPermissionGuide: TabPermissionGuide?
    var sendSwitchAfterMenu = false
    var lastReport = ""
    lazy var gear = SessionPill(image:NSImage(systemSymbolName:"gearshape",accessibilityDescription:"Settings")!,target:self,action:#selector(openSettings))
    let sessionChrome = NSVisualEffectView()
    lazy var fullscreenButton = SessionPill(image: NSImage(systemSymbolName:"arrow.up.left.and.arrow.down.right",accessibilityDescription:"Toggle full screen")!, target:self, action:#selector(fullscreenAction))
    @objc func fullscreenAction() { win.toggleFullScreen(nil) }
    let bar = NSStackView()
    let status = NSTextField(labelWithString:"Disconnected")
    let statusDot = SessionDot()
    let connect = SessionPill(title:"Connect",target:nil,action:nil)
    let control = SessionPill(checkboxWithTitle:"Control",target:nil,action:nil)
    let files = SessionPill(title:"Files…",target:nil,action:nil)
    lazy var displaysButton = SessionPill(image:NSImage(systemSymbolName:"display.2",accessibilityDescription:"Displays")!,target:self,action:#selector(openDisplays))
    var displayPanel:SessionDisplayPanel?
    lazy var soundButton=SessionPill(image:NSImage(systemSymbolName:"speaker.slash.fill",accessibilityDescription:"Remote sound")!,target:self,action:#selector(toggleSound))
    lazy var modeButton=SessionPill(title:"Maxxing",target:self,action:#selector(showStreamModes))
    var audioTask:Task<Void,Never>?
    var modeTask:Task<Void,Never>?
    var modeError:String?
    var failedAutomaticFPS:Int?
    var transferTask:Task<Void,Never>?
    var transferProgress:TransferProgressWindow?
    weak var transferConfirmation:NSWindow?

    let args = CommandLine.arguments
    var smoke: Bool { args.contains("--smoke") }
    static func focusAllowsInput(focused:Bool, foreground:Bool, sheet:Bool) -> Bool {
        focused && foreground && !sheet
    }
    var focusedForInput:Bool { Self.focusAllowsInput(focused:win.isKeyWindow,foreground:NSApp.isActive,sheet:win.attachedSheet != nil) }
    var peer: Receiver?
    var pending: Task<Void,Never>?
    var cleanup: Task<Void,Never>?
    var timer: Timer?
    var monitor: Any?
    var start = 0.0
    var readySent = false
    var didAsk = false
    var collecting = false
    var offlineTicks = 0
    var visibleTicks = 0
    var decodedWindow = RateWindow()
    var shownWindow = RateWindow()
    var terminating = false
    var softwareUpdates:ViewerUpdates?
    var rounds = 0

    func applicationDidFinishLaunching(_ note:Notification) {
        setbuf(stdout,nil)
        let menu = NSMenu()
        let root = NSMenuItem()
        menu.addItem(root)
        let appMenu = NSMenu()
        root.submenu = appMenu
        appMenu.addItem(withTitle:"Settings…",action:#selector(showCurrentSettings),keyEquivalent:",").target = self
        appMenu.addItem(withTitle:"Check for Updates…",action:#selector(checkSoftwareUpdates),keyEquivalent:"").target = self
        appMenu.addItem(withTitle:"Software Update Settings…",action:#selector(showSoftwareUpdateSettings),keyEquivalent:"").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Close Window", action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        appMenu.addItem(withTitle:"Quit TailRemote Viewer",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenuItem()
        menu.addItem(edit)
        edit.submenu = NSMenu(title:"Edit")
        for (name,action,key) in [("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.submenu?.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        let view = NSMenuItem()
        menu.addItem(view)
        view.submenu = NSMenu(title:"View")
        let full = view.submenu!.addItem(withTitle:"Toggle Full Screen",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
        full.keyEquivalentModifierMask = [.control,.command]
        let windows = NSMenuItem()
        menu.addItem(windows)
        windows.submenu = NSMenu(title:"Window")
        windows.submenu!.addItem(withTitle:"Devices",action:#selector(showDevices),keyEquivalent:"").target = self
        windows.submenu!.addItem(.separator())
        windows.submenu!.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        NSApp.windowsMenu = windows.submenu
        NSApp.mainMenu = menu
        configureWindow()
        if !args.dropFirst().contains(where:{$0.hasPrefix("--")}) {
            softwareUpdates=ViewerUpdates(app:self)
            menuBar=ViewerMenuBar(app:self)
        }
        if args.contains("--multi-proof") {
            Task {
                do { try await multiFixture(proofs:true) }
                catch { print("Multi-device proof failed",error); exit(1) }
                NSApp.terminate(nil)
            }
            return
        }
        runExistingFixtures()
    }
    func configureWindow() {
        win.title = caption
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.collectionBehavior = [.fullScreenPrimary]
        win.acceptsMouseMovedEvents = true
        win.contentMinSize = NSSize(width:680,height:400)
        for b in [connect,control] { b.target = self }
        connect.action = #selector(toggle)
        control.action = #selector(arm)
        control.isEnabled = false
        control.toolTip = "Forward keyboard and pointer while focused. Press ⌃⌥Esc to release."
        connect.setContentCompressionResistancePriority(.required, for:.horizontal)
        gear.bezelStyle = .accessoryBarAction
        gear.toolTip = "Settings"
        gear.setContentCompressionResistancePriority(.required,for:.horizontal)
        tabCapture.onTab = { [weak self] reverse in
            guard let self, self.screen.input.enabled, self.focusedForInput else { return false }
            return self.screen.input.shortcut(48,flags:reverse ? [.command,.shift] : [.command])
        }
        tabCapture.onDisable = { [weak self] in
            if self?.screen.input.enabled == true { self?.captureFailed() }
        }
        files.target = self; files.action = #selector(chooseTransfer)
        files.isEnabled = false
        displaysButton.toolTip = "Choose a remote display and see supported host display settings"
        displaysButton.setAccessibilityLabel("Displays")
        displaysButton.imagePosition = .imageOnly
        displaysButton.widthAnchor.constraint(greaterThanOrEqualToConstant:34).isActive = true
        displaysButton.isEnabled = false
        files.toolTip = "Send explicitly selected local files or folders to the connected host"
        files.setContentCompressionResistancePriority(.required,for:.horizontal)
        // Controls live below (not over) the Metal surface, so pointer events and frame delivery are unchanged.
        sessionChrome.material = .headerView
        sessionChrome.blendingMode = .withinWindow
        sessionChrome.state = .followsWindowActiveState
        connect.image = NSImage(systemSymbolName:"power",accessibilityDescription:nil)
        connect.imagePosition = .imageLeft
        connect.bezelStyle = .rounded
        control.setButtonType(.pushOnPushOff)
        control.bezelStyle = .rounded
        control.widthAnchor.constraint(greaterThanOrEqualToConstant:106).isActive = true
        control.image = NSImage(systemSymbolName:"cursorarrow",accessibilityDescription:nil)
        control.imagePosition = .imageLeft
        control.setAccessibilityLabel("Control remote keyboard and pointer")
        control.setContentCompressionResistancePriority(.required,for:.horizontal)
        fullscreenButton.bezelStyle = .accessoryBarAction
        fullscreenButton.toolTip = "Toggle full screen · ⌃⌘F"
        fullscreenButton.setContentCompressionResistancePriority(.required,for:.horizontal)
        files.image = NSImage(systemSymbolName:"folder",accessibilityDescription:nil)
        files.imagePosition = .imageLeft
        devicesButton.bezelStyle = .accessoryBarAction
        devicesButton.toolTip = "Back to Devices (does not disconnect)"
        devicesButton.setContentCompressionResistancePriority(.required,for:.horizontal)
        if isChildSession { bar.addArrangedSubview(devicesButton) }
        for pill in [devicesButton,connect,control,files,displaysButton,fullscreenButton,gear] { pill.configurePill() }
        statusDot.setContentCompressionResistancePriority(.required,for:.horizontal)
        statusDot.setContentHuggingPriority(.required,for:.horizontal)
        statusDot.setAccessibilityElement(true)
        let badges = NSStackView(views:[statusDot,status])
        badges.spacing = 6; badges.alignment = .centerY
        badges.setContentHuggingPriority(.defaultLow,for:.horizontal)
        badges.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        configureMediaControls()
        for item in [connect,control,files,displaysButton,soundButton,modeButton,badges] { bar.addArrangedSubview(item) }
        bar.spacing = 7
        status.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        status.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let parent = win.contentView!
        for v in [sessionChrome,screen,bar,fullscreenButton,gear] { v.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(v) }
        NSLayoutConstraint.activate([
            sessionChrome.leadingAnchor.constraint(equalTo:parent.leadingAnchor),
            sessionChrome.trailingAnchor.constraint(equalTo:parent.trailingAnchor),
            sessionChrome.bottomAnchor.constraint(equalTo:parent.bottomAnchor),
            sessionChrome.heightAnchor.constraint(equalToConstant:48),
            screen.leadingAnchor.constraint(equalTo:parent.leadingAnchor),screen.trailingAnchor.constraint(equalTo:parent.trailingAnchor),
            screen.topAnchor.constraint(equalTo:parent.topAnchor),screen.bottomAnchor.constraint(equalTo:bar.topAnchor,constant:-10),
            bar.bottomAnchor.constraint(equalTo:parent.bottomAnchor,constant:-10),bar.leadingAnchor.constraint(equalTo:parent.leadingAnchor,constant:14),
            gear.trailingAnchor.constraint(equalTo:parent.trailingAnchor,constant:-14),
            gear.centerYAnchor.constraint(equalTo:bar.centerYAnchor),
            gear.widthAnchor.constraint(equalToConstant:38),
            fullscreenButton.trailingAnchor.constraint(equalTo:gear.leadingAnchor,constant:-7),
            fullscreenButton.centerYAnchor.constraint(equalTo:gear.centerYAnchor),
            fullscreenButton.widthAnchor.constraint(equalToConstant:36),
            bar.trailingAnchor.constraint(equalTo:fullscreenButton.leadingAnchor,constant:-12),bar.heightAnchor.constraint(equalToConstant:28)
        ])
        prepareWelcome(in:parent)
        win.center()
        if !args.contains("--multi-proof") && !args.contains("--fixture") { win.makeKeyAndOrderFront(nil) }
        if !args.contains("--multi-proof") && !smoke && !args.contains("--fixture") && !args.contains("--transfer-live-fixture") { NSApp.activate(ignoringOtherApps:true) }
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.flagsChanged,.keyDown,.keyUp]) { [weak self] e in
            guard let self, self.focusedForInput else { return e }
            return self.routeKey(e)
        }
        updateMediaToolbarDensity()
        win.contentView?.layoutSubtreeIfNeeded()
        updateSavedStatusVisibility()
    }
    func runExistingFixtures() {
        if let index = args.firstIndex(of:"--transfer-live-fixture"), index + 1 < args.count {
            let origin = args[index+1]
            Task { await transferLiveFixture(origin); NSApp.terminate(nil) }
            return
        }
        if args.contains("--motion-test") {
            win.setContentSize(NSSize(width:704,height:444))
            win.center()
            win.title = "Local video test · no remote session"
            win.level = .floating
            control.isEnabled = false
            connect.isEnabled = false
            showWelcome(false)
            screen.prepareVideo()
            motionTest(screen:screen,status:status,hevc:!args.contains("--h264"))
            return
        }
        if args.contains("--orientation") {
            win.setContentSize(NSSize(width:704,height:444))
            win.center()
            win.title = "Orientation test · TOP should be upright at the upper left"
            control.isEnabled = false
            connect.isEnabled = false
            status.stringValue = "Local NV12 test · No connection"
            showWelcome(false)
            orientationFixture(screen)
            DispatchQueue.main.asyncAfter(deadline:.now()+90) { NSApp.terminate(nil) }
            return
        }
        if args.contains("--fixture") {
            if let i=args.firstIndex(of:"--local-device-proof"),i+1<args.count {
                Task {do {try await localDeviceFixture(folder:URL(fileURLWithPath:args[i+1],isDirectory:true))} catch {print("Local device fixture failed",error);exit(1)};NSApp.terminate(nil)};return
            }
            if let i=args.firstIndex(of:"--menu-bar-proof"),i+1<args.count {
                Task {do {try await menuBarFixture(folder:URL(fileURLWithPath:args[i+1],isDirectory:true))} catch {print("Menu bar fixture failed",error);exit(1)};NSApp.terminate(nil)};return
            }
            if let i=args.firstIndex(of:"--update-proof"),i+1<args.count {try! softwareUpdateFixture(folder:URL(fileURLWithPath:args[i+1],isDirectory:true));NSApp.terminate(nil);return}
            UpdatePolicy.fixture()
            precondition(screen.bounds.width > 600 && screen.bounds.height > 300)
            precondition(welcome.frame.width > 600 && welcome.frame.height > 300)
            print("Window layout", screen.bounds.size, "home", welcome.frame.size)
            if args.contains("--save-test") || args.contains("--restore-test") {
                testRelaunch()
                NSApp.terminate(nil)
                return
            }
            if let index=args.firstIndex(of:"--saved-status-proof"),index+1<args.count {
                Task {
                    do {try await savedStatusProof(folder:URL(fileURLWithPath:args[index+1],isDirectory:true))}
                    catch {print("Saved status proof failed",error);exit(1)}
                    NSApp.terminate(nil)
                }
                return
            }
            if let index=args.firstIndex(of:"--discovery-proof"),index+1<args.count {
                Task {
                    do {try await discoveryProof(folder:URL(fileURLWithPath:args[index+1],isDirectory:true))}
                    catch {print("Discovery proof failed",error);exit(1)}
                    NSApp.terminate(nil)
                }
                return
            }
            try! discoveryNativeFixture()
            testSettings()
            fixture(screen)
            testPermissionFallback()
            testPermissionGuide()
            transferFixture()
            Task { try! await localDeviceFixture(folder:nil);try! await menuBarFixture(folder:nil);await savedStatusFixture(); await upstream250Fixture(); await displayControlsFixture(); await transferHTTPFixture(); try! await testMediaOptions(); try! await multiFixture(proofs:false); NSApp.terminate(nil) }
            return
        }
        if smoke {
            guard dashboard.current != nil else { print("Save a device first"); NSApp.terminate(nil); return }
            testClick()
        }
    }

    func routeKey(_ e:NSEvent) -> NSEvent? {
        // Release is also available while the one-shot initial request waits
        // for its first frame, without forwarding any input to the host.
        if initialControl.pending && e.type == .keyDown && e.keyCode == 53 &&
           e.modifierFlags.intersection([.command,.option,.control,.shift]) == [.control,.option] {
            disarm()
            return nil
        }
        guard screen.input.enabled else { return e }
        if e.type == .keyDown {
            let flags = e.modifierFlags.intersection([.command,.option,.control,.shift])
            if e.keyCode == 53 && flags == [.control,.option] { self.disarm(); return nil }
            if flags == .command && e.keyCode == 43 { self.openSettings(); return nil }
            if (flags == .command && [12,13].contains(e.keyCode)) ||
                (flags.contains(.command) && e.keyCode == 48 && !screen.input.mapTabs) ||
                (flags == [.control,.command] && e.keyCode == 3) {
                self.disarm()
                return e
            }
        }
        return self.screen.handle(e) ? nil : e
    }

    func testClick() {
        connect.isEnabled = true
        connect.performClick(nil)
        connect.isEnabled = false
    }

    @objc func arm() {
        guard displayPanel?.busy != true, displayPanel?.uncertainDisplay != true, !smoke, focusedForInput, readySent, control.state == .on, peer?.ready == true, screen.presented > 0 else { disarm(); return }
        initialControl.cancel()
        coordinator.releaseOthers(except:self)
        win.makeFirstResponder(screen)
        enableFocusedInput { tabCapture.start() }
        win.invalidateCursorRects(for:screen)
        win.title = sessionName + "  ·  Control active  ·  ⌃⌥Esc to release"
    }
    // Ordinary input only handles events addressed to our window. A system
    // shortcut is an optional enhancement, never a prerequisite for Control.
    func enableFocusedInput(startTabs: () -> Bool) {
        screen.input.mapEditing = editingKeys && remoteOS.ctrlEdits
        screen.input.tabUsesMeta = useMeta(remoteOS,key:deviceKey)
        let requested = captureTabs && tabMode(deviceKey) != "local"
        screen.input.mapTabs = requested && startTabs()
        if requested && !screen.input.mapTabs { captureFailed() }
        screen.input.enabled = true
        updateControlAppearance()
    }
    func updateControlAppearance() {
        let armed = screen.input.enabled && control.state == .on
        control.title = armed ? "Control On" : "Control"
        control.emphasized = armed
        control.image = NSImage(systemSymbolName:armed ? "checkmark.circle.fill" : "cursorarrow",accessibilityDescription:nil)
        control.setAccessibilityValue(armed ? "On" : "Off")
        control.toolTip = armed ? "Control is active in this window. Press ⌃⌥Esc to release." : "Enable remote keyboard and pointer while focused."
    }
    func disarm() {
        initialControl.cancel()
        tabCapture.stop()
        screen.input.releaseAll()
        screen.input.enabled = false
        control.state = .off
        updateControlAppearance()
        win.invalidateCursorRects(for:screen)
        win.title = caption
    }
    func windowWillBeginSheet(_ notification:Notification) { disarm() }
    func windowDidEndSheet(_ notification:Notification) { refreshTransferButton() }
    func windowDidResize(_ notification:Notification) { updateMediaToolbarDensity() }
    func windowDidResignKey(_ notification: Notification) {disarm();updateSavedStatusVisibility()}
    func windowDidBecomeKey(_ notification:Notification) { coordinator.releaseOthers(except:self);updateSavedStatusVisibility() }
    func windowDidChangeOcclusionState(_ notification:Notification) {updateSavedStatusVisibility()}
    func windowWillMiniaturize(_ notification:Notification) {dashboard.savedStatus.setVisible(!isChildSession && !terminating && menuBar?.requestsStatus == true)}
    func windowDidDeminiaturize(_ notification:Notification) {updateSavedStatusVisibility()}
    func applicationDidBecomeActive(_ notification:Notification) {updateSavedStatusVisibility()}
    func applicationDidResignActive(_ notification: Notification) {coordinator.releaseOthers(except:nil);updateSavedStatusVisibility()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showDevices()
        return true
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if isChildSession { closeChild(); return false }
        if (multiEnabled && !children.isEmpty) || canRemainInMenuBar {hideDevicesHub();return false}
        return true
    }
    func windowWillClose(_ notification:Notification) {
        dashboard.suspendHiddenHub();dashboard.savedStatus.setVisible(false)
        if !isChildSession && !terminating {NSApp.terminate(nil)}
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateLater }
        terminating = true
        menuBar?.shutdown()
        let clients = [self] + Array(children.values)
        for client in clients {
            client.terminating = true
            client.dashboard.suspendHiddenHub()
            client.dashboard.savedStatus.setVisible(false)
            client.disarm()
            client.closeTabPermissionGuide()
            client.cancelTransferOnDisconnect()
            if let panel = client.win.attachedSheet as? NSOpenPanel { panel.cancel(nil) }
            if client.peer != nil { client.stop("Closing") }
        }
        guard clients.contains(where:{ $0.cleanup != nil || $0.transferTask != nil }) else { return .terminateNow }
        Task {
            for client in clients {
                await client.cleanup?.value
                await client.transferTask?.value
            }
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }

    @objc func toggle() {
        if peer != nil { stop(smoke ? "Read-only test finished" : "Disconnected"); return }
        if let updates=coordinator.softwareUpdates,updates.blocksConnection {updates.connectionBlocked();return}
        guard var device = dashboard.current, !dashboard.closing else { return }
        guard screen.videoOutputAvailable else {
            let reason="Metal video output is unavailable on this Mac."
            if isChildSession { retire(reason) } else { dashboard.error=reason }
            return
        }
        // Only a deliberate opening through Devices or its status menu is eligible. A smoke
        // test, background task, return to an existing window or old session
        // can never request initial control.
        initialControl.begin(optedIn:startsWithControl,
                             deliberateConnect:multiEnabled && isChildSession && !smoke)
        if smoke {
            device.codec = args.contains("--h264") ? "H264" : "H265"
            device.size = StreamSize.allCases.first(where: { args.contains("--" + $0.rawValue) }) ?? .native
        }
        dashboard.cancelLookup()
        dashboard.error = ""
        publish(.connecting)
        statusDot.phase = .connecting
        sessionName = device.name
        connect.title = "Disconnect"
        lastReport = ""
        status.toolTip = nil
        status.stringValue = "Connecting to " + sessionName + "…"
        screen.prepareVideo()
        let sink = Mailbox()
        let r = Receiver(sink:sink,device:device)
        peer = r
        modeError=nil
        failedAutomaticFPS=nil
        r.onAudioState = { [weak self,weak r] _ in
            guard let self, let r, self.peer === r else { return }
            self.updateMediaControls()
        }
        updateMediaControls()
        showWelcome(false)
        rounds += 1
        readySent = false
        updateMediaControls()
        didAsk = false
        offlineTicks = 0
        visibleTicks = 0
        start = CACurrentMediaTime()
        decodedWindow = RateWindow()
        shownWindow = RateWindow()
        print("Opening \(device.codec), initially view only")
        screen.onFirst = { [weak self,weak r] in
            guard let self, let r, self.peer === r else { return }
            print("Metal first presentation \(Int(self.screen.pixels.width))x\(Int(self.screen.pixels.height)) after \(Int(1000*(CACurrentMediaTime()-self.start))) ms from Connect")
            self.ack(r)
        }
        sink.display = { [weak self, weak r] frame in
            guard let self, let r, self.peer === r else { return }
            self.screen.show(frame)
        }
        r.onCursor = { [weak self,weak r] embedded,shape in
            guard let self, let r, self.peer === r else { return }
            self.screen.setPointer(embedded,shape)
        }
        r.onFailure = { [weak self,weak r] reason in
            guard let self, let r, self.peer === r else { return }
            self.stop(reason)
        }
        if !smoke {
            screen.input.send = { [weak r] in r?.send($0,hover:$1) == true }
            screen.input.continuousWritable = { [weak r] in r?.continuousWritable($0) == true }
            r.onInputDrain = { [weak self,weak r] in
                guard let self, let r, self.peer === r else { return }
                self.screen.input.drainPending()
            }
            screen.input.failure = { [weak r] in DispatchQueue.main.async { r?.onFailure?("Input delivery failed") } }
        }
        pending = Task { [self] in
            do {
                try await r.connect(viewerHz:viewerHz)
                guard peer === r else { return }
                if details || smoke { r.pollHost() }
                print("Answer applied, waiting for video")
                status.stringValue = "Waiting for video…"
                timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                }
            } catch {
                if peer === r { stop(error.localizedDescription) }
            }
        }
    }

    func ack(_ r:Receiver) {
        guard peer === r else { return }
        if !readySent && screen.presented > 0 && r.ready {
            readySent = r.control("video-ready")
            control.isEnabled = !smoke && readySent
            if readySent {
                if !smoke { bindDisplays(r) }
                publish(.connected); statusDot.phase = .connected
                applyInitialControl(connected:true,focused:focusedForInput) { arm() }
            }
            refreshTransferButton()
            updateMediaControls()
        }
    }
    func tick() {
        guard let r = peer, let sink = r.sink as? Mailbox else { return }
        ack(r)
        r.checkAudioOutput()
        refreshAutomaticFPS(r)
        let age = CACurrentMediaTime()-start
        if !didAsk && screen.presented == 0 && age > 2 { didAsk = r.control("request-keyframe") }
        offlineTicks = r.state == .disconnected ? offlineTicks+1 : 0
        if offlineTicks >= 5 { stop("Connection lost. Reconnect when the host is online."); return }
        // Core Animation can skip every presentation while a window is covered.
        // Count presentation timeouts only while the result can be seen.
        let visible = win.occlusionState.contains(.visible) && !win.isMiniaturized
        if !readySent && visible { visibleTicks += 1 }
        if smoke && !readySent && !visible && screen.rendered > 0 && age > 12 {
            stop("Test window covered. Run the viewing check in the foreground.")
            return
        }
        if !readySent && (visibleTicks >= 12 || (age > 12 && (screen.rendered == 0 || !r.ready))) {
            stop(screen.presented == 0 ? "No video presented. Try the other codec." : "Input channel unavailable.")
            return
        }
        let stamp = ProcessInfo.processInfo.systemUptime
        decodedWindow.observe(sink.decoded,at:stamp)
        shownWindow.observe(screen.presented,at:stamp)
        if !details && !smoke && readySent {
            if lastReport.isEmpty { status.stringValue = "Connected" }
            return
        }
        r.pollHost()
        if !collecting {
            collecting = true
            Task {
                let report = await r.stats()
                collecting = false
                guard peer === r else { return }
                let rates = "FPS  target \(r.targetFPS)   host \(r.hostFPS)   decoded \(decodedWindow.read(at:stamp))   shown \(shownWindow.read(at:stamp))"
                lastReport = "\(Int(screen.pixels.width))×\(Int(screen.pixels.height))   " + rates + "   " + report
                if smoke { status.stringValue = lastReport } else { displayReport() }
                if smoke {
                    print("\(status.stringValue) decoded=\(sink.decoded) submitted=\(screen.rendered) presented=\(screen.presented) inputOpen=\(r.ready) events=\(r.inputCount)")
                    if age > 6 && readySent { testClick() }
                }
            }
        }
    }
    func stop(_ message:String) {
        guard let r = peer else { return }
        if isChildSession { terminating = true }
        publish(.disconnecting)
        statusDot.phase = .disconnecting
        timer?.invalidate()
        timer = nil
        closeTabPermissionGuide()
        let displayChange = displayPanel?.task
        displayPanel?.invalidate()
        displayPanel = nil; displaysButton.isEnabled = false
        cancelTransferOnDisconnect()
        files.isEnabled = false
        disarm()
        peer = nil
        screen.input.send = nil
        screen.input.continuousWritable = nil
        screen.clear()
        dashboard.closing = true
        dashboard.error = message == "Disconnected" ? "" : message
        showWelcome(true)
        control.isEnabled = false
        connect.isEnabled = false
        status.stringValue = message
        print(message)
        if isChildSession, let panel = win.attachedSheet as? NSOpenPanel { panel.cancel(nil) }
        let audio=audioTask, mode=modeTask
        audioTask?.cancel(); modeTask?.cancel()
        audioTask=nil; modeTask=nil
        updateMediaControls()
        r.close()
        let opening = pending
        pending = nil
        cleanup = Task {
            await opening?.value
            await audio?.value; await mode?.value; await displayChange?.value
            await r.deleteSession()
            if isChildSession { await transferTask?.value }
            cleanup = nil
            dashboard.closing = false
            if isChildSession { retire(message); return }
            guard !terminating else { return }
            connect.title = "Reconnect"
            if smoke {
                if args.contains("--reconnect") && rounds == 1 && message == "Read-only test finished" { testClick() }
                else { NSApp.terminate(nil) }
            } else {
                connect.isEnabled = true
                if message == "Disconnected" { dashboard.refresh() }
            }
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { App() }
app.setActivationPolicy(CommandLine.arguments.contains("--multi-proof") || CommandLine.arguments.contains("--fixture") ? .prohibited : .regular)
app.delegate = delegate
app.run()
