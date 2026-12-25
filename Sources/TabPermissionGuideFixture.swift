// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension App {
    // Use the real settings menu target and button actions with an injected
    // permission environment. Nothing here contacts macOS TCC or a remote host.
    func testPermissionGuide() {
        let saved = tabPermissionEnvironment
        defer { closeTabPermissionGuide(); tabPermissionEnvironment = saved; setDevicePreference("captureTabs",false) }
        var allowed = false, asks = 0, opened = 0, revealed = 0
        let actualPath = URL(fileURLWithPath:"/Applications/TailRemote Viewer.app")
        tabPermissionEnvironment = TabPermissionEnvironment(bundle:actualPath,readOnlyBundle:false,
            trusted:{ allowed },request:{ asks += 1 },openSettings:{ opened += 1; return true },
            reveal:{ revealed += 1 },presentUI:false)
        // Simulate a previously checked setting after an ad-hoc app update.
        setDevicePreference("captureTabs",true)
        let menu = settingsMenu()
        let title = "Set Up ⌘Tab Capture…"
        precondition(menu.item(withTitle:title)?.state == .off)
        precondition(menu.item(withTitle:"⌘Tab permission not granted · ordinary Control still works")?.isEnabled == false)
        menu.performActionForItem(at:menu.indexOfItem(withTitle:title))
        guard let guide = tabPermissionGuide else { preconditionFailure("Setup must create the guide") }
        precondition(!captureTabs && control.state == .off && !screen.input.enabled)
        precondition(asks == 0 && opened == 0 && revealed == 0)
        precondition(guide.requestButton.isEnabled && !guide.enableButton.isEnabled)
        if let idx = args.firstIndex(of:"--guide-proof"), idx+1 < args.count {
            let view = guide.panel.contentView!
            // Make the offscreen preview legible while retaining the live system appearance.
            guide.panel.appearance = NSAppearance(named:.aqua)
            view.appearance = NSAppearance(named:.aqua)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { preconditionFailure("No guide bitmap") }
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:args[idx+1]))
        }
        // The standard request is allowed once only after the actual button.
        guide.requestButton.performClick(nil)
        precondition(asks == 1 && !guide.requestButton.isEnabled && !guide.enableButton.isEnabled)
        guide.requestPermission()
        guide.checkButton.performClick(nil)
        for _ in 0..<4 { guide.refresh() }
        precondition(asks == 1 && opened == 0 && !captureTabs)
        guide.settingsButton.performClick(nil)
        guide.revealButton.performClick(nil)
        precondition(opened == 1 && revealed == 1 && asks == 1)
        // Returning from Settings with grant only updates status, never arms.
        allowed = true
        guide.checkButton.performClick(nil)
        precondition(guide.enableButton.isEnabled && guide.statusLabel.stringValue.contains("Permission granted"))
        precondition(!captureTabs && !screen.input.enabled && control.state == .off)
        // Revoke between the display refresh and the actual Enable press.
        allowed = false
        guide.enableCapture()
        precondition(!captureTabs && tabPermissionGuide === guide && !guide.enableButton.isEnabled)
        allowed = true
        guide.refresh()
        guide.enableButton.performClick(nil)
        precondition(captureTabs && tabPermissionGuide == nil && !screen.input.enabled && control.state == .off)
        precondition(asks == 1 && settingsMenu().item(withTitle:"Capture ⌘Tab")?.state == .on)
        // A later rejection never generates an automatic system request.
        allowed = false
        let denied = settingsMenu()
        precondition(denied.item(withTitle:title)?.state == .off)
        denied.performActionForItem(at:denied.indexOfItem(withTitle:title))
        precondition(asks == 1 && !captureTabs && tabPermissionGuide != nil)
        tabPermissionGuide?.cancelButton.performClick(nil)
        precondition(tabPermissionGuide == nil && !captureTabs)
        // Do not request permission for a Viewer opened directly from a DMG.
        tabPermissionEnvironment = TabPermissionEnvironment(bundle:URL(fileURLWithPath:"/Volumes/TailRemote Viewer/TailRemote Viewer.app"),readOnlyBundle:true,
            trusted:{ true },request:{ preconditionFailure("No request from installer volume") },
            openSettings:{ preconditionFailure("No setup for wrong copy") },
            reveal:{},presentUI:false)
        let installerMenu = settingsMenu()
        installerMenu.performActionForItem(at:installerMenu.indexOfItem(withTitle:title))
        guard let mountedGuide = tabPermissionGuide else { preconditionFailure("Missing installer guidance") }
        precondition(!mountedGuide.requestButton.isEnabled && !mountedGuide.settingsButton.isEnabled && !mountedGuide.enableButton.isEnabled)
        mountedGuide.requestPermission(); mountedGuide.enableCapture()
        precondition(!captureTabs && !screen.input.enabled)
        mountedGuide.cancelButton.performClick(nil)
        precondition(tabPermissionGuide == nil)
        print("PASS guided ⌘Tab setup: real menu/button actions, stale preference, one deliberate request, manual add and reveal, grant/revoke recheck, no auto-enable, read-only installer guard, no TCC changes")
    }
}
