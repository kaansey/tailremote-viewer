// SPDX-License-Identifier: AGPL-3.0
import AppKit
import ApplicationServices

// Installed only during an explicitly armed, focused session. Ignore everything
// except the app switcher. Never post events or inspect typed characters.
@MainActor final class TabCapture {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    var onTab: ((Bool) -> Bool)?
    var onDisable: (() -> Void)?

    nonisolated static func matches(_ code:Int64, _ flags:CGEventFlags) -> Bool {
        code == 48 && flags.contains(.maskCommand) &&
        flags.intersection([.maskControl,.maskAlternate]).isEmpty
    }
    func start() -> Bool {
        if let port {
            if CGEvent.tapIsEnabled(tap:port) { return true }
            stop()
        }
        guard AXIsProcessTrusted(), !TabPermissionEnvironment.readOnlyVolume(Bundle.main.bundleURL) else { return false }
        let handler: CGEventTapCallBack = { _, type, event, context in
            let pass = Unmanaged.passUnretained(event)
            guard let context else { return pass }
            let capture = Unmanaged<TabCapture>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { [weak capture] in
                    guard let capture, let port = capture.port, !CGEvent.tapIsEnabled(tap:port) else { return }
                    capture.onDisable?()
                }
                return pass
            }
            guard type == .keyDown, TabCapture.matches(event.getIntegerValueField(.keyboardEventKeycode),event.flags) else { return pass }
            return MainActor.assumeIsolated {
                capture.onTab?(event.flags.contains(.maskShift)) == true ? nil : pass
            }
        }
        guard let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,
            options:.defaultTap,eventsOfInterest:1 << CGEventType.keyDown.rawValue,
            callback:handler,userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let src = CFMachPortCreateRunLoopSource(nil,tap,0) else { CFMachPortInvalidate(tap); return false }
        port = tap
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(),src,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        guard CGEvent.tapIsEnabled(tap:tap) else { stop(); return false }
        return true
    }
    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }
}

extension App {
    func preferenceKey(_ name:String) -> String {
        if (multiEnabled || isChildSession), let device = peer?.device ?? dashboard.current {
            return name + "." + device.id.uuidString
        }
        return name
    }
    func devicePreference(_ name:String, default defaultValue:Bool) -> Bool {
        preferences.object(forKey:preferenceKey(name)) as? Bool ??
            preferences.object(forKey:name) as? Bool ?? defaultValue
    }
    func setDevicePreference(_ name:String,_ value:Bool) {
        preferences.set(value,forKey:preferenceKey(name))
    }
    var details:Bool { devicePreference("showStats",default:true) }
    var captureTabs:Bool { devicePreference("captureTabs",default:false) }
    var editingKeys:Bool { devicePreference("editingKeys",default:false) }
    var remoteOS:RemoteOS { peer?.platform ?? dashboard.info?.platform ?? .unknown }
    var deviceKey:String? { (peer?.device ?? dashboard.current).map { "tabMode." + $0.id.uuidString } }
    func tabMode(_ key:String?) -> String {
        guard let key else { return "auto" }
        return preferences.string(forKey:key) ?? "auto"
    }
    func useMeta(_ os:RemoteOS, key:String?) -> Bool {
        switch tabMode(key) {
        case "meta": return true
        case "alt": return false
        default: return os.tabUsesMeta
        }
    }
    @objc func selectMode(_ item:NSMenuItem) {
        guard let key = deviceKey, let value = item.representedObject as? String else { return }
        preferences.set(value,forKey:key)
    }
    func settingsMenu() -> NSMenu {
        let menu = NSMenu(title:"Settings")
        menu.autoenablesItems = false
        func toggle(_ name:String,_ on:Bool,_ action:Selector) {
            let item = menu.addItem(withTitle:name,action:action,keyEquivalent:"")
            item.target = self
            item.state = on ? .on : .off
        }
        menu.addItem(.sectionHeader(title:"Session bar"))
        toggle("Show performance details",details,#selector(toggleStats))
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title:"While Control is on"))
        let trusted = tabPermissionEnvironment.trusted() && !tabPermissionEnvironment.readOnlyBundle
        toggle(trusted ? "Capture ⌘Tab" : "Set Up ⌘Tab Capture…",
               trusted && captureTabs,#selector(toggleTabs))
        toggle("Use Ctrl for ⌘A, ⌘C, ⌘V and ⌘X on Linux and Windows",editingKeys,#selector(toggleEditing))
        let permissionStatus: String
        if !trusted { permissionStatus = "⌘Tab permission not granted · ordinary Control still works" }
        else if !captureTabs { permissionStatus = "⌘Tab permission granted · capture off" }
        else if tabMode(deviceKey) == "local" { permissionStatus = "⌘Tab configured to stay on this Mac" }
        else { permissionStatus = "⌘Tab enabled · turn Control on in the focused session" }
        menu.addItem(withTitle:permissionStatus,action:nil,keyEquivalent:"").isEnabled = false
        let guide = menu.addItem(withTitle:"⌘Tab Permission Help…",action:#selector(showTabPermissionGuide),keyEquivalent:"")
        guide.target = self

        if tabCaptureIssue {
            menu.addItem(withTitle:"⌘Tab stays on this Mac · ordinary Control is available",
                         action:nil,keyEquivalent:"").isEnabled = false
        }
        let direct = menu.addItem(withTitle:"Send App Switch to Remote (no permission needed)",
                                  action:#selector(queueAppSwitch),keyEquivalent:"")
        direct.target = self
        direct.isEnabled = control.state == .on && peer?.ready == true
        if let key = deviceKey {
            let os = remoteOS
            let meta = os.metaName + "+Tab"
            let automatic = os.tabUsesMeta ? meta : "Alt+Tab"
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title:"⌘Tab for this device · " + os.title))
            for (id,label) in [("auto","Automatic (" + automatic + ")"),("meta",meta),("alt","Alt+Tab"),("local","Keep on this Mac")] {
                let item = menu.addItem(withTitle:label,action:#selector(selectMode(_:)),keyEquivalent:"")
                item.target = self
                item.representedObject = id
                item.state = tabMode(key) == id ? .on : .off
            }
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title:"New connections · All devices"))
        toggle(Self.initialControlMenuTitle,startsWithControl,#selector(toggleStartControl))
        menu.addItem(withTitle:"Only when the new session is ready and remains focused",action:nil,keyEquivalent:"").isEnabled = false
        menu.addItem(.separator())
        menu.addItem(withTitle:"Release control     ⌃⌥Esc",action:nil,keyEquivalent:"").isEnabled = false
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title:"Application"))
        toggle(Self.keepInMenuBarTitle,keepInMenuBar,#selector(toggleKeepInMenuBar))
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title:"Software Update"))
        menu.addItem(withTitle:"Check for Updates…",action:#selector(checkSoftwareUpdates),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Software Update Settings…",action:#selector(showSoftwareUpdateSettings),keyEquivalent:"").target=self
        return menu
    }
    @objc func checkSoftwareUpdates() {coordinator.softwareUpdates?.check()}
    @objc func showSoftwareUpdateSettings() {coordinator.softwareUpdates?.showPreferences()}
    @objc func openSettings() {
        initialControl.cancel()
        sendSwitchAfterMenu = false
        let armed = screen.input.enabled
        if armed {
            tabCapture.stop()
            screen.input.releaseAll()
            screen.input.enabled = false
            updateControlAppearance()
        }
        let menu = settingsMenu()
        menu.update()
        let x = gear.frame.maxX - menu.size.width
        menu.popUp(positioning:nil,at:NSPoint(x:x,y:gear.frame.maxY + menu.size.height + 5),in:win.contentView)
        if armed && control.state == .on && win.isKeyWindow && NSApp.isActive && win.attachedSheet == nil {
            arm()
            if sendSwitchAfterMenu { screen.input.sendAppSwitch() }
        } else if armed { disarm() }
        sendSwitchAfterMenu = false
    }
    @objc func toggleStats() {
        setDevicePreference("showStats",!details)
        displayReport()
        if details { peer?.pollHost() }
    }
    func displayReport() {
        guard !lastReport.isEmpty else { return }
        status.stringValue = details ? lastReport : "Connected"
        status.toolTip = details ? lastReport + "\nHost counts encoded frames. Shown counts real Metal presentations." : nil
    }
    @objc func toggleEditing() { setDevicePreference("editingKeys",!editingKeys) }
    @objc func queueAppSwitch() { sendSwitchAfterMenu = true }
    @objc func toggleTabs() {
        chooseTabCapture(trusted:tabPermissionEnvironment.trusted() && !tabPermissionEnvironment.readOnlyBundle) {
            showTabPermissionGuide()
        }
    }
    func chooseTabCapture(trusted:Bool, openSetup:() -> Void) {
        // A saved preference from an older app signature is not proof of permission.
        guard trusted else {
            setDevicePreference("captureTabs",false)
            tabCaptureIssue = true; openSetup(); return
        }
        if captureTabs { setDevicePreference("captureTabs",false); tabCaptureIssue = false; return }
        tabCaptureIssue = false
        setDevicePreference("captureTabs",true)
    }
    @objc func showTabPermissionGuide() {
        guard !terminating, win.attachedSheet == nil, tabPermissionGuide == nil else { return }
        disarm()
        let key = preferenceKey("captureTabs")
        let guide = TabPermissionGuide(environment:tabPermissionEnvironment,enable:{ [weak self] in
            guard let self, !self.terminating, self.preferenceKey("captureTabs") == key,
                  self.tabPermissionEnvironment.trusted(), !self.tabPermissionEnvironment.readOnlyBundle else { return false }
            self.setDevicePreference("captureTabs",true)
            self.tabCaptureIssue = false
            // Do not silently restore remote input; Control remains off.
            self.gear.toolTip = "Settings · ⌘Tab enabled; turn Control on in the focused session."
            return true
        },dismiss:{ [weak self] in self?.tabPermissionGuide = nil })
        tabPermissionGuide = guide
        guide.present(on:win)
    }
    func closeTabPermissionGuide() { tabPermissionGuide?.close() }
    func captureFailed() {
        tabCapture.stop()
        if screen.input.enabled { screen.input.releaseAll() }
        screen.input.mapTabs = false
        // Do not retry on reconnect, re-arm or app relaunch after a failure.
        setDevicePreference("captureTabs",false)
        tabCaptureIssue = true
        gear.toolTip = "Settings · ⌘Tab stays local. Use Send App Switch to Remote without Accessibility."
    }
}
