// SPDX-License-Identifier: AGPL-3.0
import AppKit

extension App {
    // All operations use isolated fixture defaults, inert receiver objects,
    // synthetic focus notifications and memory-only packet sinks.
    func testInitialControl(first:App,second:App) {
        precondition(!startsWithControl && !first.startsWithControl && !second.startsWithControl)
        let menu = settingsMenu()
        let title = Self.initialControlMenuTitle
        precondition(menu.item(withTitle:title)?.state == .off)
        menu.performActionForItem(at:menu.indexOfItem(withTitle:title))
        precondition(startsWithControl && first.startsWithControl && second.startsWithControl)
        precondition(settingsMenu().item(withTitle:title)?.state == .on)
        precondition(first.dashboard.startSessionsWithControl && second.dashboard.startSessionsWithControl)
        precondition(dashboard.startSessionsWithControl && !first.initialControl.pending && !second.initialControl.pending)
        precondition(!first.screen.input.enabled && !second.screen.input.enabled)

        // Exhaustively check no initial arming without both deliberate session
        // open and saved opt-in, current permission, ready connection and focus.
        for optedIn in [false,true] {
            for deliberate in [false,true] {
                for stillOn in [false,true] {
                    for focused in [false,true] {
                        var request = InitialControlRequest()
                        request.begin(optedIn:optedIn,deliberateConnect:deliberate)
                        precondition(!request.consume(connected:false,focused:focused,stillOptedIn:stillOn))
                        precondition(request.pending == (optedIn && deliberate))
                        precondition(request.consume(connected:true,focused:focused,stillOptedIn:stillOn) ==
                                     (optedIn && deliberate && focused && stillOn))
                        precondition(!request.pending)
                        // No background completion, modal sheet or subsequent
                        // focus return creates a second opportunity.
                        precondition(!request.consume(connected:true,focused:true,stillOptedIn:true))
                    }
                }
            }
        }
        var packetsA=[Data](), packetsB=[Data](), activations=0
        first.screen.input.send = { data,_ in packetsA.append(data); return true }
        second.screen.input.send = { data,_ in packetsB.append(data); return true }
        defer {
            first.disarm(); second.disarm()
            first.screen.input.send=nil; second.screen.input.send=nil
            setStartControl(false)
        }
        func fakeActivate(_ client:App) {
            activations += 1
            client.coordinator.releaseOthers(except:client)
            client.setDevicePreference("captureTabs",false)
            client.enableFocusedInput { preconditionFailure("Real system event capture forbidden in fixture") }
        }
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        first.applyInitialControl(connected:false,focused:true) { fakeActivate(first) }
        precondition(!first.screen.input.enabled && activations == 0)
        first.applyInitialControl(connected:true,focused:true) { fakeActivate(first) }
        precondition(first.screen.input.enabled && first.control.title == "Control On" && activations == 1)
        precondition(!second.screen.input.enabled && packetsA.isEmpty && packetsB.isEmpty)
        first.applyInitialControl(connected:true,focused:true) { fakeActivate(first) }
        precondition(activations == 1)
        first.screen.input.key(0,down:true); first.screen.input.pointer(2,(10,10))
        first.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification,object:first.win))
        precondition(!first.screen.input.enabled && !first.initialControl.pending &&
                     first.screen.input.keysDown.isEmpty && first.screen.input.buttons.isEmpty)
        first.applyInitialControl(connected:true,focused:true) { fakeActivate(first) }
        precondition(!first.screen.input.enabled && activations == 1)
        // Opening another host may arm that host only once ready. The first
        // remains released; a newly opened, previously disconnected session
        // can begin a fresh request while returning focus alone cannot.
        second.initialControl.begin(optedIn:true,deliberateConnect:true)
        second.applyInitialControl(connected:true,focused:true) { fakeActivate(second) }
        precondition(!first.screen.input.enabled && second.screen.input.enabled && activations == 2)
        second.disarm()
        second.applyInitialControl(connected:true,focused:true) { fakeActivate(second) }
        precondition(activations == 2 && !second.screen.input.enabled)

        // An attempted focus switch during connection, leaving the app,
        // starting a sheet, or explicitly releasing before first video
        // permanently revokes the one-shot request for that connection.
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        releaseOthers(except:second)
        precondition(!first.initialControl.pending)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        applicationDidResignActive(Notification(name:NSApplication.didResignActiveNotification))
        precondition(!first.initialControl.pending)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        first.windowWillBeginSheet(Notification(name:NSWindow.willBeginSheetNotification,object:first.win))
        precondition(!first.initialControl.pending)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        let release=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.control,.option],
            timestamp:0,windowNumber:first.win.windowNumber,context:nil,characters:"\u{1b}",
            charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
        precondition(first.routeKey(release) == nil && !first.initialControl.pending)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        first.disarm() // same disconnect/close path
        precondition(!first.initialControl.pending && !first.screen.input.enabled)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        first.applyInitialControl(connected:true,focused:false) { fakeActivate(first) }
        precondition(!first.initialControl.pending && activations == 2)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        second.initialControl.begin(optedIn:true,deliberateConnect:true)
        second.setStartControl(false)
        precondition(!startsWithControl && !first.initialControl.pending && !second.initialControl.pending)
        setStartControl(true)
        precondition(!first.initialControl.pending && !second.initialControl.pending)
        first.initialControl.begin(optedIn:true,deliberateConnect:true)
        first.applyInitialControl(connected:true,focused:true) { fakeActivate(first) }
        precondition(activations == 3 && first.screen.input.enabled && !second.screen.input.enabled)
        print("PASS optional initial Control: fresh default off, explicit opt-in, readiness, no unsolicited packets, one-shot foreground focus, release and new connection only")
    }
}
