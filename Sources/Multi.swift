// SPDX-License-Identifier: AGPL-3.0
import AppKit
import SwiftUI

enum SessionPhase: String {
    case connecting = "Connecting"
    case connected = "Connected"
    case disconnecting = "Disconnecting"
    var tint: Color { self == .connected ? .green : .orange }
}

// Ports do not permit duplicate sessions to one named computer. The Receiver's
// private DNS/ICE restrictions and remote busy check remain mandatory.
func sessionHost(_ device:Device) -> String? {
    guard let valid = try? device.normalized() else { return nil }
    return URL(string:valid.origin)?.host?.lowercased()
}

extension App {
    var coordinator: App { hub ?? self }
    var isChildSession: Bool { hub != nil }
    var multiEnabled:Bool {
        !args.contains("--fixture") && !args.contains("--smoke") &&
        !args.contains("--orientation") && !args.contains("--setup-test") &&
        !args.contains("--motion-test") && !args.contains("--transfer-live-fixture") &&
        !args.contains("--multi-proof")
    }

    // One coordinator owns the native windows and reserves the canonical host
    // before starting any asynchronous connection work.
    @discardableResult
    func reserve(_ device:Device) -> App? {
        guard hub == nil, !terminating, let host = sessionHost(device) else { return nil }
        guard children[host] == nil else { return nil }
        let child = App()
        child.hub = self
        child.sessionKey = host
        child.sessionName = device.name
        child.dashboard.library = Library(devices:[device], selected:device.id)
        child.preferences = preferences
        child.dashboard.info = dashboard.current?.id == device.id ? dashboard.info : nil
        children[host] = child
        dashboard.openSessions[host] = .connecting
        dashboard.sessionErrors[host] = nil
        return child
    }

    func openDevice(_ device:Device,fromStatusMenu:Bool=false) {
        guard let host = sessionHost(device) else { return }
        if let old = children[host] {
            if dashboard.openSessions[host] != .disconnecting { old.win.makeKeyAndOrderFront(nil) }
            return
        }
        guard !dashboard.connectionBlocked(device) else{return}
        if let updates=coordinator.softwareUpdates,updates.blocksConnection {updates.connectionBlocked();return}
        guard let child = reserve(device) else { return }
        child.startedFromStatusMenu=fromStatusMenu
        child.configureWindow()
        child.win.setFrameOrigin(NSPoint(x:win.frame.origin.x+CGFloat(children.count*22),
                                        y:win.frame.origin.y-CGFloat(children.count*22)))
        child.toggle()
    }

    @objc func showDevices() {
        let root = coordinator
        root.releaseOthers(except:nil)
        guard !root.terminating else{return}
        let hidden = !root.win.isVisible
        if hidden {root.dashboard.resumeHiddenHub(probe:root.multiEnabled)}
        root.win.makeKeyAndOrderFront(nil)
        if root.multiEnabled {NSApp.activate(ignoringOtherApps:true)}
        root.updateSavedStatusVisibility()
    }
    @objc func showCurrentSettings() {
        let target = children.values.first(where: { $0.win.isKeyWindow || NSApp.keyWindow?.sheetParent === $0.win }) ?? self
        guard target.win.attachedSheet == nil else { return }
        if !target.win.isVisible { if target === self {showDevices()} else {target.win.makeKeyAndOrderFront(nil)} }
        target.openSettings()
    }
    func releaseOthers(except owner:App?) {
        let root = coordinator
        for client in [root] + Array(root.children.values) where client !== owner {
            if client.screen.input.enabled || client.control.state == .on || client.initialControl.pending { client.disarm() }
        }
    }
    func publish(_ phase:SessionPhase) {
        guard let hub, let sessionKey, hub.children[sessionKey] === self else { return }
        hub.dashboard.openSessions[sessionKey] = phase
    }
    // This is invoked only after peer cleanup and file-transfer cancellation
    // have finished. Until then the reservation is kept, including during quit.
    func retire(_ message:String) {
        guard let hub, let key = sessionKey, hub.children[key] === self else { return }
        disarm()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        win.delegate = nil
        win.close()
        if message != "Disconnected" && message != "Closing" {
            hub.dashboard.sessionErrors[key] = message
        }
        hub.children.removeValue(forKey:key)
        hub.dashboard.openSessions[key] = nil
        if hub.multiEnabled, hub.win.isVisible, hub.dashboard.current.flatMap(sessionHost) == key,
           message != "Closing", !hub.terminating {
            hub.dashboard.refresh()
        }
        if hub.multiEnabled && !hub.terminating && !hub.win.isVisible && hub.children.isEmpty {
            // A failed deliberate menu connection must not vanish silently
            // into a hidden hub. Surface its existing per-device error. A
            // normal explicit Disconnect keeps the opted-in menu-only state.
            let failed=startedFromStatusMenu && message != "Disconnected" && message != "Closing"
            if failed,let device=dashboard.current {hub.dashboard.select(device.id,probe:false)}
            if failed || !hub.canRemainInMenuBar {hub.showDevices()}
        }
    }

    func closeChild() {
        guard isChildSession else { return }
        closeTabPermissionGuide()
        disarm()
        win.orderOut(nil)
        if let panel = win.attachedSheet as? NSOpenPanel { panel.cancel(nil) }
        if peer != nil { stop("Disconnected") }
        else if cleanup == nil {
            if transferTask != nil {
                publish(.disconnecting)
                cancelTransferOnDisconnect()
                cleanup = Task {
                    await transferTask?.value
                    cleanup = nil
                    retire("Disconnected")
                }
            } else { retire("Disconnected") }
        }
    }
}
