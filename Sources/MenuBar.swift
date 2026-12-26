// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Combine

/// Text, symbol and action accompany every status; colour is never the only
/// distinction. A failed metadata request is unreachable, not proof of power-off.
struct MenuDeviceRow {
    enum Intent:Equatable {case connect,showSession,none}
    let target:SavedStatusTarget
    let title:String, explanation:String
    let tint:NSColor
    let intent:Intent
    init?(device:Device,status:SavedReachability,phase:SessionPhase?) {
        guard let target=SavedStatusTarget(device) else{return nil}
        self.target=target
        if let phase {
            title=device.name+"  ·  "+phase.rawValue
            intent=phase == .disconnecting ? .none : .showSession
            tint=phase == .connected ? .systemGreen : .systemOrange
            explanation=intent == .showSession ? "Show existing session for \(device.name)." : "Session is closing."
        }else{
            title=device.name+"  ·  "+status.rawValue
            intent=status == .available ? .connect : .none
            switch status {
            case .available:tint = .systemGreen
            case .busy,.locked,.localBusy:tint = .systemOrange
            case .unreachable:tint = .systemRed
            case .checking,.unknown,.localDevice:tint = .secondaryLabelColor
            }
            explanation=intent == .connect ? "Connect to \(device.name). TailRemote rechecks the host before connecting." : status.explanation
        }
    }
}

/// One native status item owned by the root window. This uses the *same*
/// bounded, route-validated SavedDeviceStatusMonitor as the Devices sidebar.
/// No server/session is opened by status item creation or menu tracking.
@MainActor final class ViewerMenuBar:NSObject,NSMenuDelegate {
    weak var app:App?
    let menu=NSMenu(title:"TailRemote Viewer")
    private var item:NSStatusItem?
    private var observations:[AnyCancellable]=[]
    private var rows:[SavedStatusTarget:NSMenuItem]=[:]
    private var statusRefresh:NSMenuItem?,keepItem:NSMenuItem?,updateItem:NSMenuItem?
    private var tracking=false,explicitRefresh=false,closed=false
    private var expiry:Task<Void,Never>?
    private let onConnect:((Device)->Void)? // synthetic fixture only
    var requestsStatus:Bool {!closed && (tracking || explicitRefresh)}
    var installed:Bool {!closed && item?.isVisible == true && item?.button != nil}
    init(app:App,onConnect:((Device)->Void)?=nil) {
        self.app=app;self.onConnect=onConnect
        super.init()
        let bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item=bar
        bar.behavior=[] // do not let an accidental drag remove the only menu while hub is hidden
        if let button=bar.button {
            let icon=NSImage(systemSymbolName:"rectangle.connected.to.line.below",accessibilityDescription:"TailRemote Viewer")
                ?? NSImage(systemSymbolName:"display",accessibilityDescription:"TailRemote Viewer")!
            let configured=icon.withSymbolConfiguration(.init(pointSize:16,weight:.medium)) ?? icon
            configured.isTemplate=true
            button.image=configured;button.imagePosition = .imageOnly
            button.toolTip="TailRemote Viewer · Saved devices"
            button.setAccessibilityLabel("TailRemote Viewer")
        }
        menu.autoenablesItems=false;menu.minimumWidth=300;menu.delegate=self
        bar.menu=menu
        let deferredUpdate:()->Void={ [weak self] in
            _ = Task { @MainActor in
                // ObservableObject publishes before mutation. Read the new
                // value, including any updated host identity, on the next turn.
                await Task.yield();self?.changed()
            }
        }
        observations=[app.dashboard.objectWillChange.sink{_ in deferredUpdate()},
                      app.dashboard.savedStatus.objectWillChange.sink{_ in deferredUpdate()}]
        if let updates=app.softwareUpdates {observations.append(updates.objectWillChange.sink{_ in deferredUpdate()})}
        rebuild()
    }
    func menuWillOpen(_ menu:NSMenu) {
        guard !closed,let app,!app.terminating else{return}
        // A menu does not own the remote input route. Release held shortcuts
        // and any pending one-shot Control authorization before menu tracking.
        app.releaseOthers(except:nil)
        tracking=true;app.updateSavedStatusVisibility();rebuild()
    }
    func menuDidClose(_ menu:NSMenu) {
        tracking=false
        app?.updateSavedStatusVisibility()
    }
    private func changed() {
        guard !closed,let app else{return}
        if explicitRefresh && !app.dashboard.savedStatus.checking {endRefresh()}
        if tracking {updateRows()} // never rebuild a tracking menu under the pointer
    }
    func preferenceChanged() {if tracking {updateRows()}}
    private func action(_ title:String,_ symbol:String,_ selector:Selector)->NSMenuItem {
        let row=NSMenuItem(title:title,action:selector,keyEquivalent:"")
        row.target=self
        row.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
        menu.addItem(row);return row
    }
    private func rebuild() {
        guard !closed,let app else{return}
        menu.removeAllItems();rows.removeAll()
        let version=Home.bundleVersion().map {" · v"+$0} ?? ""
        menu.addItem(.sectionHeader(title:"TailRemote Viewer"+version))
        menu.addItem(.sectionHeader(title:"Saved devices"))
        let devices=app.dashboard.library.devices
        if devices.isEmpty {
            menu.addItem(withTitle:"No saved devices",action:nil,keyEquivalent:"").isEnabled=false
        }
        for device in devices {
            guard let target=SavedStatusTarget(device) else{continue}
            let row=NSMenuItem(title:device.name,action:#selector(chooseDevice(_:)),keyEquivalent:"")
            row.target=self;row.representedObject=target;menu.addItem(row);rows[target]=row
        }
        statusRefresh=action("Refresh Status","arrow.clockwise",#selector(refreshStatus))
        menu.addItem(.separator())
        _=action("Show Main Window","rectangle.stack",#selector(showMain))
        keepItem=action(App.keepInMenuBarTitle,"menubar.rectangle",#selector(toggleKeep))
        menu.addItem(.separator())
        updateItem=action("Check for Updates…","arrow.down.circle",#selector(checkUpdates))
        menu.addItem(.separator())
        _=action("Quit TailRemote Viewer","power",#selector(quit))
        updateRows()
    }
    private func updateRows() {
        guard let app else{return}
        let dashboard=app.dashboard
        for (target,item) in rows {
            // Stale menu entries cannot connect to another address reusing
            // a saved UUID, or resurrect an entry deleted while menu was open.
            guard let device=dashboard.library.devices.first(where:{SavedStatusTarget($0)==target}),
                  let row=MenuDeviceRow(device:device,status:dashboard.menuStatus(device),phase:dashboard.phase(device)) else {
                item.isEnabled=false;item.title="Device changed · reopen menu";item.image=nil;continue
            }
            item.title=row.title
            item.toolTip=row.explanation+(dashboard.sessionError(device).map {" Last session: "+$0} ?? "")
            item.isEnabled=row.intent != .none && !app.terminating && !(row.intent == .connect && app.softwareUpdates?.blocksConnection == true)
            let image=NSImage(systemSymbolName:"circle.fill",accessibilityDescription:nil)
            item.image=image?.withSymbolConfiguration(.init(pointSize:8,weight:.regular).applying(.init(paletteColors:[row.tint]))) ?? image
        }
        statusRefresh?.title=dashboard.savedStatus.checking ? "Checking Status…" : "Refresh Status"
        statusRefresh?.isEnabled=dashboard.savedStatus.hasTargets && !dashboard.savedStatus.checking && !app.terminating
        keepItem?.state=app.keepInMenuBar ? .on : .off
        keepItem?.isEnabled=installed && !app.terminating
        updateItem?.title=app.softwareUpdates?.pendingVersion == nil ? "Check for Updates…" : "Install and Restart…"
        updateItem?.isEnabled=app.softwareUpdates?.available == true && app.softwareUpdates?.sessionBusy == false && app.softwareUpdates?.flowActive == false
    }
    /// A menu click for a freshly verified saved device uses the existing
    /// native openDevice entry point. That path reserves canonical host and
    /// re-inspects actual host/busy/locked state, then applies Control rules.
    @objc private func chooseDevice(_ sender:NSMenuItem) {
        guard !closed,let app,!app.terminating,
              let target=sender.representedObject as? SavedStatusTarget,
              let device=app.dashboard.library.devices.first(where:{SavedStatusTarget($0)==target}),
              let row=MenuDeviceRow(device:device,status:app.dashboard.menuStatus(device),phase:app.dashboard.phase(device)),
              row.intent != .none else{return}
        if row.intent == .connect,app.softwareUpdates?.blocksConnection == true {return}
        if let onConnect {onConnect(device);return}
        NSApp.activate(ignoringOtherApps:true)
        app.openDevice(device,fromStatusMenu:true)
    }
    @objc func refreshStatus() {
        guard !closed,let app,!app.terminating,app.dashboard.savedStatus.hasTargets else{return}
        // Native menus close when choosing an item. Allow that explicit
        // refresh to finish exactly one bounded round even after menu close.
        // No idle/background cadence is introduced.
        explicitRefresh=true
        app.updateSavedStatusVisibility()
        app.dashboard.savedStatus.refresh()
        expiry?.cancel()
        expiry=Task { [weak self] in
            try? await Task.sleep(nanoseconds:19_000_000_000)
            guard !Task.isCancelled else{return};self?.endRefresh()
        }
        if !app.dashboard.savedStatus.checking {endRefresh()}
    }
    private func endRefresh() {
        guard explicitRefresh else{return}
        explicitRefresh=false;expiry?.cancel();expiry=nil;app?.updateSavedStatusVisibility()
    }
    @objc private func showMain(){app?.showDevices()}
    @objc private func toggleKeep(){app?.toggleKeepInMenuBar()}
    @objc private func checkUpdates(){
        guard let app,app.softwareUpdates?.sessionBusy == false else{return}
        NSApp.activate(ignoringOtherApps:true);app.checkSoftwareUpdates()
    }
    @objc private func quit(){NSApp.terminate(nil)}
    func shutdown() {
        guard !closed else{return}
        closed=true;tracking=false;explicitRefresh=false;expiry?.cancel();expiry=nil
        observations.removeAll();menu.delegate=nil
        if let item {NSStatusBar.system.removeStatusItem(item)}
        self.item=nil;app?.updateSavedStatusVisibility()
    }
}

extension App {
    static let keepInMenuBarKey="keepRunningInMenuBar"
    static let keepInMenuBarTitle="Keep running in menu bar when closing window"
    var keepInMenuBar:Bool {coordinator.preferences.bool(forKey:Self.keepInMenuBarKey)}
    var canRemainInMenuBar:Bool {keepInMenuBar && coordinator.menuBar?.installed == true}
    func setKeepInMenuBar(_ on:Bool) {
        let root=coordinator
        guard !root.terminating else{return}
        root.preferences.set(on,forKey:Self.keepInMenuBarKey)
        root.menuBar?.preferenceChanged()
        // Opting out while only a status icon is visible must not leave the
        // application hidden. Explicit Quit is separate from the preference.
        if !on && !root.win.isVisible && root.children.isEmpty {root.showDevices()}
    }
    @objc func toggleKeepInMenuBar(){setKeepInMenuBar(!keepInMenuBar)}
    func hideDevicesHub() {
        guard !isChildSession else{return}
        disarm();dashboard.suspendHiddenHub();win.orderOut(nil);updateSavedStatusVisibility()
    }
}
