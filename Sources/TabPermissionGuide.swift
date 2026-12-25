// SPDX-License-Identifier: AGPL-3.0
import AppKit
import ApplicationServices

// The only prompt is requested by an explicit button click in this guide.
// AXIsProcessTrustedWithOptions is asynchronous; it cannot grant permission
// or guarantee a prompt/list entry. Manual macOS approval is always distinct.
@MainActor struct TabPermissionEnvironment {
    let bundle: URL
    let readOnlyBundle: Bool
    let trusted: () -> Bool
    let request: () -> Void
    let openSettings: () -> Bool
    let reveal: () -> Void
    let presentUI: Bool

    static func readOnlyVolume(_ bundle: URL) -> Bool {
        (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
    }

    static func live() -> Self {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        return Self(
            bundle: bundle, readOnlyBundle: readOnlyVolume(bundle),
            trusted: { AXIsProcessTrusted() },
            request: {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            },
            openSettings: {
                // Apple has changed the pane's name. If the route is not
                // available, open Settings and keep the manual steps visible.
                let workspace = NSWorkspace.shared
                if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
                   workspace.open(url) { return true }
                if let app = workspace.urlForApplication(withBundleIdentifier:"com.apple.systempreferences") {
                    return workspace.open(app)
                }
                return false
            },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([bundle]) },
            presentUI: true
        )
    }
}

@MainActor private final class GuideBackground: NSView {
    override func draw(_ dirtyRect:NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor final class TabPermissionGuide: NSObject {
    let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:564,height:432),
                        styleMask:[.titled], backing:.buffered, defer:false)
    let environment: TabPermissionEnvironment
    private let enable: () -> Bool
    private let dismiss: () -> Void
    private var requested = false
    private var closed = false
    private var observer: NSObjectProtocol?
    private var granted = false
    let statusLabel = NSTextField(wrappingLabelWithString:"")
    let requestButton = NSButton(title:"Request macOS Permission",target:nil,action:nil)
    let settingsButton = NSButton(title:"Open System Settings",target:nil,action:nil)
    let revealButton = NSButton(title:"Reveal Viewer in Finder",target:nil,action:nil)
    let checkButton = NSButton(title:"Check Permission",target:nil,action:nil)
    let cancelButton = NSButton(title:"Cancel",target:nil,action:nil)
    let enableButton = NSButton(title:"Enable Capture",target:nil,action:nil)

    init(environment:TabPermissionEnvironment, enable:@escaping () -> Bool,
         dismiss:@escaping () -> Void) {
        self.environment = environment
        self.enable = enable
        self.dismiss = dismiss
        super.init()
        panel.title = "Optional ⌘Tab Permission"
        panel.isReleasedWhenClosed = false
        let outer = GuideBackground(frame:NSRect(x:0,y:0,width:564,height:432))
        panel.contentView = outer

        let title = NSTextField(labelWithString:"Set up ⌘Tab capture")
        title.font = .systemFont(ofSize:22,weight:.semibold)
        func label(_ text:String, tone:NSColor = .labelColor) -> NSTextField {
            let item = NSTextField(wrappingLabelWithString:text)
            item.font = .systemFont(ofSize:13)
            item.textColor = tone
            item.preferredMaxLayoutWidth = 516
            item.lineBreakMode = .byWordWrapping
            item.setContentCompressionResistancePriority(.required, for:.vertical)
            return item
        }
        let subtitle = label("Optional device-control permission for the global ⌘Tab shortcut. Viewer only uses this shortcut while Control is on and the session is focused. Ordinary keyboard and mouse control does not need it.",tone:.secondaryLabelColor)
        statusLabel.font = .systemFont(ofSize:13,weight:.semibold)
        statusLabel.preferredMaxLayoutWidth = 516
        let steps = label("1. Request permission once, or Open System Settings → Privacy & Security → Device Control and Data Access (Accessibility on older macOS).\n2. If TailRemote Viewer is missing, click + and select the installed app shown below, not the TailRemote host. Toggle it on if you want this feature. Eject the installer disk image after copying.\n3. Return here, Check Permission, then Enable Capture. Finally turn Control on in the session.")
        let pathHeading = NSTextField(labelWithString:"Exact Viewer application:")
        pathHeading.font = .systemFont(ofSize:12,weight:.medium)
        let path = label(environment.bundle.path,tone:.secondaryLabelColor)
        path.font = .monospacedSystemFont(ofSize:11,weight:.regular)
        path.isSelectable = true
        path.toolTip = environment.bundle.path
        let fallback = label("If no permission prompt appears, use + to add this exact app. An ad-hoc signed update may need a new grant. You can cancel and use Send App Switch to Remote without permission.",tone:.secondaryLabelColor)
        fallback.font = .systemFont(ofSize:12)
        for (button,action) in [(requestButton,#selector(requestPermission)),(settingsButton,#selector(openSettings)),
            (revealButton,#selector(revealViewer)),(checkButton,#selector(checkPermission)),
            (cancelButton,#selector(cancel)),(enableButton,#selector(enableCapture))] {
            button.target = self; button.action = action; button.bezelStyle = .rounded
        }
        cancelButton.keyEquivalent = "\u{1b}"
        enableButton.keyEquivalent = "\r"
        let row1 = NSStackView(views:[requestButton,settingsButton]); row1.orientation = .horizontal
        let row2 = NSStackView(views:[revealButton,checkButton]); row2.orientation = .horizontal
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let row3 = NSStackView(views:[spacer,cancelButton,enableButton]); row3.orientation = .horizontal
        let stack = NSStackView(views:[title,subtitle,statusLabel,steps,pathHeading,path,row1,row2,fallback,row3])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        outer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:outer.leadingAnchor,constant:24),
            stack.trailingAnchor.constraint(equalTo:outer.trailingAnchor,constant:-24),
            stack.topAnchor.constraint(equalTo:outer.topAnchor,constant:20),
            row3.widthAnchor.constraint(equalTo:stack.widthAnchor),
            subtitle.widthAnchor.constraint(equalTo:stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo:stack.widthAnchor),
            steps.widthAnchor.constraint(equalTo:stack.widthAnchor),
            path.widthAnchor.constraint(equalTo:stack.widthAnchor),
            fallback.widthAnchor.constraint(equalTo:stack.widthAnchor)
        ])
        refresh()
        outer.layoutSubtreeIfNeeded()
        let needed = max(432, ceil(stack.fittingSize.height)+40)
        panel.setContentSize(NSSize(width:564,height:needed))
        outer.layoutSubtreeIfNeeded()
    }

    func present(on owner:NSWindow) {
        guard environment.presentUI else { return }
        owner.beginSheet(panel,completionHandler:{ [weak self] _ in self?.close() })
        observer = NotificationCenter.default.addObserver(forName:NSApplication.didBecomeActiveNotification,
            object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        granted = environment.trusted()
        requestButton.isEnabled = !environment.readOnlyBundle && !granted && !requested && !closed
        settingsButton.isEnabled = !environment.readOnlyBundle && !closed
        enableButton.isEnabled = !environment.readOnlyBundle && granted && !closed
        if environment.readOnlyBundle {
            statusLabel.stringValue = "Copy the Viewer to Applications first. Do not grant the copy inside the installer."
            statusLabel.textColor = .systemOrange
        } else if granted {
            statusLabel.stringValue = "Permission granted by macOS — choose Enable Capture, then turn Control on."
            statusLabel.textColor = .systemGreen
        } else if requested {
            statusLabel.stringValue = "Permission not yet granted. If no prompt appeared, use Open System Settings and +."
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.stringValue = "Permission not granted — ordinary session Control is still available."
            statusLabel.textColor = .systemOrange
        }
    }

    @objc func requestPermission() {
        refresh()
        guard requestButton.isEnabled else { return }
        requested = true
        environment.request()
        refresh()
    }
    @objc func openSettings() {
        guard settingsButton.isEnabled else { return }
        if !environment.openSettings() {
            statusLabel.stringValue = "Settings did not open. Open System Settings yourself and follow the steps above."
            statusLabel.textColor = .systemOrange
        }
    }
    @objc func revealViewer() { environment.reveal() }
    @objc func checkPermission() { refresh() }
    @objc func enableCapture() {
        refresh()
        guard enableButton.isEnabled else { return }
        guard enable() else {
            statusLabel.stringValue = "Permission or session changed. Check Permission again or reopen this setup."
            statusLabel.textColor = .systemOrange
            return
        }
        close()
    }
    @objc func cancel() { close() }
    func close() {
        guard !closed else { return }
        closed = true
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        if let owner = panel.sheetParent { owner.endSheet(panel) }
        panel.orderOut(nil)
        dismiss()
    }
}
