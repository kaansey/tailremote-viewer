// SPDX-License-Identifier: AGPL-3.0
import AppKit

// One-shot, local permission to arm a deliberately opened session. Pending
// permission belongs to this connection only, never to a future focus event.
struct InitialControlRequest {
    private(set) var pending = false

    mutating func begin(optedIn:Bool, deliberateConnect:Bool) {
        pending = optedIn && deliberateConnect
    }
    mutating func cancel() { pending = false }

    mutating func consume(connected:Bool, focused:Bool, stillOptedIn:Bool) -> Bool {
        guard connected else { return false }
        let arm = pending && focused && stillOptedIn
        pending = false
        return arm
    }
}

extension App {
    // All fresh installs default to OFF. This intentionally belongs to the
    // app rather than an individual host, so "start with Control" means every
    // newly opened device window after the user explicitly opts in.
    static var initialControlPreferenceKey:String { "startSessionsWithControl" }
    static var initialControlMenuTitle:String { "Start sessions with Control on" }
    var startsWithControl:Bool { preferences.bool(forKey:Self.initialControlPreferenceKey) }

    func setStartControl(_ value:Bool) {
        let root = coordinator
        root.preferences.set(value,forKey:Self.initialControlPreferenceKey)
        for client in [root] + Array(root.children.values) {
            client.dashboard.startSessionsWithControl = value
            // Changing the preference doesn't arm a currently connected or
            // connecting device. Turning it off can revoke even pending consent.
            if !value { client.initialControl.cancel() }
        }
    }

    @objc func toggleStartControl() { setStartControl(!startsWithControl) }

    // Only the existing readiness-acknowledgment path calls this in production.
    // The test fixture substitutes a memory-only activation rather than a real
    // remote input route or system-wide event tap.
    func applyInitialControl(connected:Bool, focused:Bool, activate:() -> Void) {
        if initialControl.consume(connected:connected,focused:focused,
                                  stillOptedIn:startsWithControl && !smoke) {
            control.state = .on
            activate()
        }
    }
}
