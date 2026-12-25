// SPDX-License-Identifier: AGPL-3.0
import AppKit

// Native NSButton behavior (keyboard focus, targets, tracking, disabled state)
// with a consistent compact material-bar pill around it.
final class SessionPill: NSButton {
    var emphasized = false { didSet { refreshPill() } }
    override var isEnabled:Bool { didSet { refreshPill() } }
    override var intrinsicContentSize:NSSize {
        let natural = super.intrinsicContentSize
        return NSSize(width:max(30,natural.width+16),height:26)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshPill()
    }
    func configurePill() {
        isBordered = false
        alignment = .center
        imageHugsTitle = true
        wantsLayer = true
        font = .systemFont(ofSize:12,weight:.medium)
        heightAnchor.constraint(equalToConstant:26).isActive = true
        setContentCompressionResistancePriority(.required,for:.horizontal)
        refreshPill()
    }
    func refreshPill() {
        guard let layer else { return }
        layer.cornerRadius = 13
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let accent = dark ? NSColor.systemTeal : NSColor(red:0.04,green:0.38,blue:0.41,alpha:1)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = (emphasized && isEnabled ? accent.withAlphaComponent(dark ? 0.20 : 0.10) :
                 NSColor.labelColor.withAlphaComponent(isEnabled ? 0.075 : 0.035)).cgColor
            layer.borderColor = (emphasized && isEnabled ? accent.withAlphaComponent(0.55) :
                 NSColor.labelColor.withAlphaComponent(isEnabled ? 0.07 : 0.03)).cgColor
        }
        layer.borderWidth = 1
        contentTintColor = emphasized && isEnabled ? accent : nil
    }
}

final class SessionDot: NSView {
    var phase:SessionPhase? { didSet { needsDisplay = true
        setAccessibilityLabel(phase?.rawValue ?? "Not connected") } }
    override var intrinsicContentSize:NSSize { NSSize(width:8,height:8) }
    override func draw(_ dirtyRect:NSRect) {
        (phase == .connected ? NSColor.systemGreen :
            phase == .connecting ? NSColor.systemOrange : NSColor.tertiaryLabelColor).setFill()
        NSBezierPath(ovalIn:bounds.insetBy(dx:0.5,dy:0.5)).fill()
    }
}
