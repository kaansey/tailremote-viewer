// SPDX-License-Identifier: AGPL-3.0
import AppKit
import SwiftUI

private final class MenuFixtureTransport:SavedStatusTransport,@unchecked Sendable {
    private let lock=NSLock()
    private var requests:[String]=[],active=0,peak=0
    func probeSaved(_ endpoint:DiscoveryEndpoint) async throws->SavedReachability {
        lock.withLock{requests.append(endpoint.host);active+=1;peak=max(peak,active)}
        defer{lock.withLock{active-=1}}
        try await Task.sleep(nanoseconds:65_000_000)
        if endpoint.host.hasPrefix("busy."){return .busy}
        if endpoint.host.hasPrefix("locked."){return .locked}
        if endpoint.host.hasPrefix("unreachable."){throw ViewerError("fixture unreachable")}
        return .available
    }
    func close(){}
    var seen:[String]{lock.withLock{requests}}
    var maximum:Int{lock.withLock{peak}}
}

extension App {
    private func awaitMenu(_ predicate:()->Bool) async {
        for _ in 0..<150 {if predicate(){return};try? await Task.sleep(nanoseconds:10_000_000)}
        precondition(predicate(),"Native menu fixture timeout")
    }
    func menuBarFixture(folder:URL?) async throws {
        precondition(args.contains("--fixture"))
        let devices=[Device(name:"Studio Mac",origin:"https://studio.example.ts.net:7443"),
                     Device(name:"Build workstation",origin:"https://work.example.ts.net:7443"),
                     Device(name:"Media PC",origin:"https://busy.example.ts.net:7443"),
                     Device(name:"Travel laptop",origin:"https://locked.example.ts.net:7443"),
                     Device(name:"Home server",origin:"https://unreachable.example.ts.net:7443")]
        let fake=MenuFixtureTransport()
        let shared=SavedDeviceStatusMonitor(makeTransport:{fake},cadence:2_000_000_000,limit:1_000_000_000,debounce:15_000_000,freshness:30)
        let model=Dashboard(savedStatus:shared)
        model.library=Library(devices:devices,selected:devices[0].id)
        let root=App(dashboard:model)
        let suite="local.tailremote.menu-fixture."+UUID().uuidString
        root.preferences=UserDefaults(suiteName:suite)!
        defer{root.preferences.removePersistentDomain(forName:suite)}
        root.configureWindow()
        root.softwareUpdates=ViewerUpdates(app:root,fixtureMode:true)
        var intents:[UUID]=[]
        let bar=ViewerMenuBar(app:root,onConnect:{device in
            intents.append(device.id)
            if root.dashboard.phase(device)==nil {root.reserve(device)?.win.isReleasedWhenClosed=false}
        })
        root.menuBar=bar
        defer {
            bar.shutdown();root.menuBar=nil
            if let local=root.monitor{NSEvent.removeMonitor(local);root.monitor=nil}
            root.win.delegate=nil;root.win.close()
        }
        precondition(bar.installed && root.dashboard.savedStatus === shared)
        precondition(!root.keepInMenuBar && !root.canRemainInMenuBar)
        precondition(root.windowShouldClose(root.win)) // fresh defaults retain normal Close → Quit
        let keep=bar.menu.item(withTitle:Self.keepInMenuBarTitle)!
        bar.menu.performActionForItem(at:bar.menu.index(of:keep))
        precondition(root.canRemainInMenuBar && root.preferences.bool(forKey:Self.keepInMenuBarKey))
        precondition(UserDefaults(suiteName:suite)!.bool(forKey:Self.keepInMenuBarKey))
        root.win.orderFront(nil)
        // Real close dispatch has the same behavior as pressing the red button.
        root.win.performClose(nil)
        precondition(!root.win.isVisible && !root.terminating && !shared.visible)
        precondition(fake.seen.isEmpty && intents.isEmpty)
        let show=bar.menu.item(withTitle:"Show Main Window")!
        bar.menu.performActionForItem(at:bar.menu.index(of:show));precondition(root.win.isVisible)
        root.win.performClose(nil);precondition(!root.win.isVisible)

        // The real status menu delegates use the exact same monitor. Opening
        // a menu, refreshing or dismissing it sends no remote input/offer.
        bar.menuWillOpen(bar.menu)
        await awaitMenu{shared.checking}
        await awaitMenu{!shared.checking}
        await awaitMenu{bar.menu.item(withTitle:"Studio Mac  ·  Available")?.isEnabled == true}
        precondition(fake.maximum<=3 && fake.seen.count==devices.count && intents.isEmpty)
        precondition(bar.menu.item(withTitle:"Media PC  ·  In use")?.isEnabled==false)
        precondition(bar.menu.item(withTitle:"Travel laptop  ·  Locked")?.isEnabled==false)
        precondition(bar.menu.item(withTitle:"Home server  ·  Unreachable")?.isEnabled==false)
        for title in ["Media PC  ·  In use","Travel laptop  ·  Locked","Home server  ·  Unreachable"] {
            let disabled=bar.menu.item(withTitle:title)!
            if let action=disabled.action {NSApp.sendAction(action,to:disabled.target,from:disabled)}
        }
        precondition(intents.isEmpty && root.children.isEmpty)
        precondition(bar.menu.item(withTitle:Self.keepInMenuBarTitle)?.state == .on)
        precondition(bar.menu.item(withTitle:"Check for Updates…")?.isEnabled == true)
        let version="TailRemote Viewer · v"+(Home.bundleVersion() ?? "")
        precondition(bar.menu.items.contains(where:{$0.title==version}))
        let available=bar.menu.item(withTitle:"Studio Mac  ·  Available")!
        // Dispatch the native NSMenuItem action, then attest the real
        // canonical-host reservation, without creating an offer or input.
        bar.menu.performActionForItem(at:bar.menu.index(of:available))
        precondition(intents==[devices[0].id] && root.children.count==1 && root.children.values.first?.peer == nil)
        precondition(root.children.values.allSatisfy{!$0.screen.input.enabled && !$0.initialControl.pending})
        await awaitMenu{bar.menu.item(withTitle:"Studio Mac  ·  Connecting")?.isEnabled == true}
        precondition(bar.menu.item(withTitle:"Check for Updates…")?.isEnabled == false)
        let connected=bar.menu.item(withTitle:"Studio Mac  ·  Connecting")!
        bar.menu.performActionForItem(at:bar.menu.index(of:connected))
        precondition(intents.count==2 && root.children.count==1) // focus existing, no duplicate
        let child=root.children.values.first!
        child.publish(.connected)
        await awaitMenu{bar.menu.item(withTitle:"Studio Mac  ·  Connected") != nil}
        child.publish(.disconnecting)
        await awaitMenu{bar.menu.item(withTitle:"Studio Mac  ·  Disconnecting")?.isEnabled == false}
        child.retire("Disconnected")
        precondition(root.children.isEmpty && !root.win.isVisible && !root.terminating)
        await awaitMenu{!shared.checking}
        bar.menuDidClose(bar.menu)
        precondition(!shared.visible)
        let idleCount=fake.seen.count
        try await Task.sleep(nanoseconds:100_000_000)
        precondition(fake.seen.count==idleCount)

        // Explicit refresh survives closing the menu for one bounded round.
        bar.refreshStatus();precondition(shared.visible)
        await awaitMenu{!shared.visible && !shared.checking}
        precondition(fake.seen.count==idleCount+devices.count)
        let refreshed=fake.seen.count
        try await Task.sleep(nanoseconds:100_000_000)
        precondition(fake.seen.count==refreshed)
        // Same UUID with a changed endpoint cannot use a stale menu item.
        bar.menuWillOpen(bar.menu)
        await awaitMenu{!shared.checking && bar.menu.item(withTitle:"Studio Mac  ·  Available") != nil}
        let stale=bar.menu.item(withTitle:"Studio Mac  ·  Available")!
        var revised=model.library;revised.devices[0].origin="https://replacement.example.ts.net:7443";model.library=revised
        // Deliberately invoke the previously enabled item before deferred UI
        // updates to ensure action revalidates the target itself.
        if let action=stale.action {NSApp.sendAction(action,to:stale.target,from:stale)}
        precondition(intents.count==2 && root.children.isEmpty)
        bar.menuDidClose(bar.menu)
        await awaitMenu{!shared.visible && !shared.checking}

        if let folder {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            model.library=Library(devices:devices,selected:devices[0].id)
            shared.fixtureState([(devices[0],.available),(devices[1],.available),(devices[2],.busy),(devices[3],.locked),(devices[4],.unreachable)])
            // The very same NSMenu tracks natively. This is a real interactive
            // menu proof, with one offline synthetic active session. Do not
            // access screen capture APIs or ask for system privacy grants.
            let proofChild=root.reserve(devices[1])!
            proofChild.win.isReleasedWhenClosed=false;proofChild.publish(.connected)
            root.win.setContentSize(NSSize(width:730,height:460));root.win.center()
            root.win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
            var tracked=false
            let capture=Timer(timeInterval:0.65,repeats:false){_ in
                MainActor.assumeIsolated {tracked=bar.requestsStatus;bar.menu.cancelTracking()}
            }
            RunLoop.main.add(capture,forMode:.eventTracking)
            RunLoop.main.add(capture,forMode:.common)
            bar.menu.popUp(positioning:nil,at:NSPoint(x:root.win.frame.midX-150,y:root.win.frame.maxY-20),in:nil)
            capture.invalidate()
            precondition(tracked && !bar.requestsStatus,"Native status menu did not finish tracking")
            print("PASS actual native status menu opened and dismissed in isolated fixture")
            let items=bar.menu.items.map(MenuLayoutProof.Item.init)
            try await Self.renderMenuProof(items,folder:folder)
            proofChild.retire("Disconnected")
            root.win.orderOut(nil)
        }
        root.setKeepInMenuBar(false)
        precondition(!root.keepInMenuBar && root.win.isVisible)
        precondition(root.windowShouldClose(root.win))
        // Updating with any reserved session remains prohibited. Explicit
        // termination tears down menu even with keep-running enabled.
        root.setKeepInMenuBar(true)
        let reserved=root.reserve(devices[1])!;reserved.win.isReleasedWhenClosed=false;precondition(root.softwareUpdates?.sessionBusy==true)
        reserved.retire("Disconnected")
        precondition(root.softwareUpdates?.sessionBusy==false)
        precondition(root.applicationShouldTerminate(NSApp) == .terminateNow)
        precondition(!bar.installed && root.terminating && !shared.visible)
        print("PASS native menu bar: default-off/persisted close policy, real close/reopen, shared bounded status, locked/busy rows, native action dispatch, stale-address rejection, one reservation, explicit refresh/idle cancellation, update/quit safeguards")
    }
    // A native, offscreen SwiftUI layout preview derived from the exact
    // NSMenuItem titles, icons, states and enabled flags. Clearly labelled:
    // this is not a screenshot of the OS menu or the user's desktop.
    private static func renderMenuProof(_ items:[MenuLayoutProof.Item],folder:URL) async throws {
        for (name,appearance,scheme) in [("Menu-Layout-Dark",NSAppearance.Name.darkAqua,ColorScheme.dark),("Menu-Layout-Light",NSAppearance.Name.aqua,ColorScheme.light)] {
            let host=NSHostingView(rootView:MenuLayoutProof(items:items).environment(\.colorScheme,scheme))
            host.appearance=NSAppearance(named:appearance)
            host.frame=CGRect(x:0,y:0,width:500,height:640)
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            try await Task.sleep(nanoseconds:80_000_000)
            host.layoutSubtreeIfNeeded()
            guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw ViewerError("Menu layout preview unavailable")}
            host.cacheDisplay(in:host.bounds,to:bitmap)
            guard let png=bitmap.representation(using:.png,properties:[:]) else{throw ViewerError("Menu layout PNG unavailable")}
            try png.write(to:folder.appendingPathComponent(name+".png"))
        }
        print("PASS native offscreen menu layout previews (light/dark; exact item content, not OS screenshot)")
    }
}

private struct MenuLayoutProof:View {
    struct Item:Identifiable {
        let id=UUID()
        let title:String,image:NSImage?,separator:Bool,heading:Bool,enabled:Bool,checked:Bool
        init(_ value:NSMenuItem){title=value.title;image=value.image;separator=value.isSeparatorItem;heading=value.action == nil;enabled=value.isEnabled;checked=value.state == .on}
    }
    let items:[Item]
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            VStack(alignment:.leading,spacing:5) {
                Text("TailRemote Viewer").font(.system(size:25,weight:.semibold,design:.default))
                Text("Native menu layout preview · synthetic devices").font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal,6)
            VStack(alignment:.leading,spacing:1) {
                ForEach(items){row in
                    if row.separator {Divider().padding(.horizontal,8).padding(.vertical,4)}
                    else if row.heading {Text(row.title).font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary).padding(.leading,11).padding(.vertical,4)}
                    else {
                        HStack(spacing:8) {
                            Image(systemName:row.checked ? "checkmark" : "checkmark").font(.system(size:11,weight:.semibold)).opacity(row.checked ? 1:0).frame(width:12)
                            if let image=row.image {Image(nsImage:image).resizable().scaledToFit().frame(width:14,height:14)} else {Color.clear.frame(width:14,height:14)}
                            Text(row.title).font(.system(size:14)).foregroundStyle(row.enabled ? Color.primary : Color.secondary).lineLimit(1)
                            Spacer(minLength:0)
                        }.padding(.horizontal,8).frame(minHeight:25)
                    }
                }
            }.padding(9).background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).strokeBorder(.primary.opacity(0.13)))
            Text("Shown from the actual NSMenu items. Not a screenshot of your desktop.").font(.caption).foregroundStyle(.secondary).padding(.horizontal,6)
        }.padding(24).frame(width:500,height:640,alignment:.topLeading).background(Color(nsColor:.underPageBackgroundColor))
    }
}
