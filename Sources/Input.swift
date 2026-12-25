// SPDX-License-Identifier: AGPL-3.0
// Wire format from TailRemote v2.4.0 web/input-sender.js.
import AppKit

private extension Data {
    mutating func little<T: FixedWidthInteger>(_ x:T) {
        Swift.withUnsafeBytes(of: x.littleEndian) { append(contentsOf:$0) }
    }
}

final class Input {
    typealias XY = (UInt16,UInt16)
    static let keys: [UInt16:String] = [
        0:"KeyA",1:"KeyS",2:"KeyD",3:"KeyF",4:"KeyH",5:"KeyG",6:"KeyZ",7:"KeyX",8:"KeyC",9:"KeyV",
        10:"IntlBackslash",11:"KeyB",12:"KeyQ",13:"KeyW",14:"KeyE",15:"KeyR",16:"KeyY",17:"KeyT",
        18:"Digit1",19:"Digit2",20:"Digit3",21:"Digit4",22:"Digit6",23:"Digit5",24:"Equal",25:"Digit9",
        26:"Digit7",27:"Minus",28:"Digit8",29:"Digit0",30:"BracketRight",31:"KeyO",32:"KeyU",33:"BracketLeft",
        34:"KeyI",35:"KeyP",36:"Enter",37:"KeyL",38:"KeyJ",39:"Quote",40:"KeyK",41:"Semicolon",42:"Backslash",
        43:"Comma",44:"Slash",45:"KeyN",46:"KeyM",47:"Period",48:"Tab",49:"Space",50:"Backquote",51:"Backspace",
        53:"Escape",54:"MetaRight",55:"MetaLeft",56:"ShiftLeft",57:"CapsLock",58:"AltLeft",59:"ControlLeft",
        60:"ShiftRight",61:"AltRight",62:"ControlRight",65:"NumpadDecimal",67:"NumpadMultiply",69:"NumpadAdd",
        71:"NumLock",75:"NumpadDivide",76:"NumpadEnter",78:"NumpadSubtract",81:"NumpadEqual",82:"Numpad0",
        83:"Numpad1",84:"Numpad2",85:"Numpad3",86:"Numpad4",87:"Numpad5",88:"Numpad6",89:"Numpad7",
        91:"Numpad8",92:"Numpad9",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",103:"F11",
        105:"F13",107:"F14",109:"F10",111:"F12",113:"F15",114:"Insert",115:"Home",116:"PageUp",117:"Delete",
        118:"F4",119:"End",120:"F2",121:"PageDown",122:"F1",123:"ArrowLeft",124:"ArrowRight",125:"ArrowDown",126:"ArrowUp"
    ]
    static let bits: [UInt16:UInt8] = [56:1,60:1,59:2,62:2,58:4,61:4,55:8,54:8]
    static let pairs: [(UInt16,UInt16,NSEvent.ModifierFlags)] = [
        (56,60,.shift),(59,62,.control),(58,61,.option),(55,54,.command)
    ]
    var enabled = false {
        willSet { if enabled && !newValue { releaseAll() } }
        didSet { if !enabled { cancelPending(); hoverSinceBarrier = false } }
    }
    var send: ((Data,Bool)->Bool)? {
        didSet {
            if send == nil {
                cancelPending(); hoverSinceBarrier = false
                pendingCommand = nil; switching = false; caps = 0
                keysDown.removeAll(); buttons.removeAll()
            }
        }
    }
    // Continuous motion waits for the selected channel to drain. Edges remain
    // reliable and ordered even when this closure reports backpressure.
    var continuousWritable: ((Bool)->Bool)?
    private enum Pending {
        case motion(XY, UInt8, Bool, Bool) // coordinates, modifiers, drag, reliable settle
        case wheel(XY, UInt8, Double, Double)
    }
    private var pending: Pending?
    private var drainRetry: DispatchWorkItem?
    private var drainGeneration: UInt64 = 0
    private var settleGeneration: UInt64 = 0
    private var hoverSinceBarrier = false
    private var hoverModifiers: UInt8 = 0
    // The host clamps each wheel message to ±10000. Flush before crossing its
    // limit so coalescing never silently clips a long scroll.
    private static let wheelLimit: Double = 10000
    var failure: (() -> Void)?
    private(set) var keysDown: [UInt16] = []
    private(set) var buttons = Set<UInt8>()
    private var seq: UInt32 = 0
    private var last: XY = (0,0)
    private var settle: DispatchWorkItem?
    private var caps: UInt8 = 0
    private var mask: UInt8 { keysDown.reduce(caps) { $0 | (Self.bits[$1] ?? 0) } }

    static func normalize(_ point: CGPoint, in box: CGRect, clamp: Bool) -> XY? {
        guard box.width > 0, box.height > 0,
              clamp || (box.minX...box.maxX ~= point.x && box.minY...box.maxY ~= point.y) else { return nil }
        func unit(_ x: CGFloat)->UInt16 { UInt16((min(1,max(0,x))*65535).rounded()) }
        return (unit((point.x-box.minX)/box.width),unit((box.maxY-point.y)/box.height))
    }

    private func emit(_ data: Data, hover: Bool = false) {
        if enabled && send?(data,hover) != true && !hover { failure?() }
    }
    func key(_ id: UInt16, down: Bool, repeated: Bool = false) {
        guard enabled, let code = Self.keys[id] else { return }
        if down && keysDown.contains(id) && !repeated { return }
        if !down && !keysDown.contains(id) { return }
        // A non-coordinate key packet must not overtake queued motion or wheel.
        barrier(sendHover: true)
        if down {
            if !keysDown.contains(id) { keysDown.append(id) }
        } else if let index = keysDown.firstIndex(of:id) {
            keysDown.remove(at:index)
        }
        var packet = Data([down ? 5 : 6,mask,repeated ? 1 : 0,UInt8(code.utf8.count)])
        packet.append(contentsOf:code.utf8)
        emit(packet)
    }
    var mapEditing = false
    var mapTabs = false
    var tabUsesMeta = false
    private var switchKey:UInt16 { tabUsesMeta ? 55 : 58 }
    private var pendingCommand:UInt16?
    private var switching = false
    func flushCommand() {
        if let pendingCommand {
            self.pendingCommand = nil
            key(pendingCommand,down:true)
        }
    }
    func shortcut(_ id:UInt16, flags:NSEvent.ModifierFlags) -> Bool {
        guard enabled, flags.contains(.command), flags.intersection([.option,.control]).isEmpty else { return false }
        let tab = mapTabs && id == 48
        guard tab || (mapEditing && [0,7,8,9].contains(id)) else { return false }
        pendingCommand = nil
        if !tab || !tabUsesMeta { key(55,down:false) }
        key(54,down:false)
        if !tab && switching { key(switchKey,down:false); switching = false }
        let shift = flags.contains(.shift) && mask & 1 == 0
        if shift { key(56,down:true) }
        let modifier:UInt16 = tab ? switchKey : 59
        let owned = mask & (Self.bits[modifier] ?? 0) == 0
        if owned { key(modifier,down:true) }
        key(id,down:true); key(id,down:false)
        if tab { switching = true }
        else if owned { key(modifier,down:false) }
        if shift { key(56,down:false) }
        return true
    }
    // Called only after leaving the menu and re-arming with no held keys.
    // Send ordinary remote input packets, not local macOS events.
    func sendAppSwitch() {
        guard enabled, keysDown.isEmpty, buttons.isEmpty else { return }
        let modifier = switchKey
        key(modifier,down:true); key(48,down:true); key(48,down:false); key(modifier,down:false)
    }
    func flags(_ id: UInt16, _ flags: NSEvent.ModifierFlags) {
        if !flags.contains(.command) {
            if switching { key(switchKey,down:false); switching = false }
            flushCommand()
        } else if (mapTabs || mapEditing) && (id == 54 || id == 55) {
            if !switching { pendingCommand = id }
            return
        }
        caps = flags.contains(.capsLock) ? 16 : 0
        if id == 57 { key(id,down:true); key(id,down:false) }
        for (l,r,flag) in Self.pairs {
            if switching && flag == (tabUsesMeta ? .command : .option) { continue }
            if !flags.contains(flag) {
                if flag == .command && mask & 8 != 0 {
                    for k in keysDown.reversed() where Self.bits[k] == nil { key(k,down:false) }
                }
                key(l,down:false); key(r,down:false)
            } else if id == l || id == r {
                key(id,down:!keysDown.contains(id))
            }
        }
    }
    private func move(_ op:UInt8, _ button:UInt8, _ xy:XY, hover:Bool, modifiers:UInt8) {
        var data = Data([op,modifiers])
        if op != 1 { data.append(button) }
        data.little(xy.0); data.little(xy.1)
        seq &+= 1
        if seq == 0 { seq = 1 }
        data.little(seq)
        emit(data,hover:hover)
    }

    private func wheel(_ xy:XY, _ mods:UInt8, _ dx:Double, _ dy:Double) {
        if dx != 0 || dy != 0 {
            var data = Data([4,mods,3])
            data.little(xy.0); data.little(xy.1)
            data.little(Float(dx).bitPattern); data.little(Float(dy).bitPattern)
            emit(data)
        }
        hoverSinceBarrier = false
    }
    private func clearRetry() {
        drainGeneration &+= 1
        drainRetry?.cancel(); drainRetry = nil
    }
    private func cancelSettle() {
        settleGeneration &+= 1
        settle?.cancel(); settle = nil
    }
    private func cancelPending() {
        clearRetry(); cancelSettle()
        pending = nil
    }
    private func retryDrain() {
        guard enabled, pending != nil, drainRetry == nil else { return }
        drainGeneration &+= 1
        let generation = drainGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.drainGeneration == generation else { return }
            self.drainRetry = nil
            self.drainPending()
        }
        drainRetry = work
        // Fallback for SDK versions where a buffer-low notification is
        // delayed or the optional mouse channel closes without one.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.016,execute:work)
    }
    func drainPending() {
        guard enabled, let p = pending else { return }
        let hover:Bool
        switch p {
        case let .motion(_,_,drag,settled): hover = !drag && !settled
        case .wheel: hover = false
        }
        guard continuousWritable?(hover) ?? true else { retryDrain(); return }
        pending = nil; clearRetry()
        switch p {
        case let .motion(xy,mods,_,_):
            move(1,0,xy,hover:hover,modifiers:mods)
            if !hover { hoverSinceBarrier = false }
        case let .wheel(xy,mods,dx,dy): wheel(xy,mods,dx,dy)
        }
    }
    // Buttons and wheel carry absolute coordinates, so stale hover can be
    // discarded there. A key doesn't: send the last hover reliably first.
    // Drags and wheel distance must precede every reliable edge.
    private func barrier(sendHover:Bool) {
        cancelSettle(); clearRetry()
        let p = pending
        pending = nil
        if let p {
            switch p {
            case let .motion(xy,mods,drag,_):
                if drag || sendHover {
                    move(1,0,xy,hover:false,modifiers:mods)
                    hoverSinceBarrier = false
                }
            case let .wheel(xy,mods,dx,dy): wheel(xy,mods,dx,dy)
            }
        }
        if sendHover && hoverSinceBarrier {
            move(1,0,last,hover:false,modifiers:hoverModifiers)
        }
        hoverSinceBarrier = false
    }
    func pointer(_ op:UInt8, _ xy:XY, button:UInt8 = 0) {
        guard enabled, [1,2,3].contains(op) else { return }
        if op == 1 {
            // Moving after a pending wheel is a semantic ordering boundary.
            // Avoid an unbounded queue of old moves, but preserve scroll.
            if case .wheel? = pending { barrier(sendHover:false) }
            let drag = !buttons.isEmpty
            if !drag {
                hoverSinceBarrier = true; hoverModifiers = mask
            }
            last = xy
            cancelSettle()
            pending = .motion(xy,mask,drag,false)
            drainPending()
            if !drag {
                settleGeneration &+= 1
                let generation = settleGeneration
                let mods = mask
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.enabled, self.settleGeneration == generation,
                          self.buttons.isEmpty, self.last == xy,
                          self.hoverSinceBarrier else { return }
                    self.settle = nil
                    // Final hover position travels reliably, but never queues
                    // behind a congested reliable channel.
                    self.pending = .motion(xy,mods,false,true)
                    self.drainPending()
                }
                settle = work
                DispatchQueue.main.asyncAfter(deadline:.now()+0.035,execute:work)
            }
            return
        }
        if op == 2 { flushCommand() }
        if op == 3 && !buttons.contains(button) { return }
        barrier(sendHover:false)
        if op == 2 { buttons.insert(button) }
        else { buttons.remove(button) }
        last = xy
        move(op,button,xy,hover:false,modifiers:mask)
    }
    func scroll(_ xy:XY,_ dx:Float,_ dy:Float) {
        guard enabled, dx.isFinite, dy.isFinite else { return }
        // Preserve the host’s existing per-event clamp; aggregates are flushed before it.
        let dx = max(-Float(Self.wheelLimit),min(Float(Self.wheelLimit),dx))
        let dy = max(-Float(Self.wheelLimit),min(Float(Self.wheelLimit),dy))
        guard dx != 0 || dy != 0 else { return }
        // Cancel a hover settle before any wheel. Wheel packets already carry
        // precise coordinates, so they don't need a redundant hover packet.
        cancelSettle()
        if case let .wheel(at,mods,x,y)? = pending, at == xy, mods == mask {
            let a=x+Double(dx), b=y+Double(dy)
            if abs(a) <= Self.wheelLimit && abs(b) <= Self.wheelLimit {
                pending = .wheel(xy,mods,a,b)
                drainPending()
                return
            }
        }
        barrier(sendHover:false)
        last = xy
        pending = .wheel(xy,mask,Double(dx),Double(dy))
        drainPending()
    }
    func releaseAll() {
        pendingCommand = nil
        switching = false
        if enabled {
            // Flush continuous reliable input first, then release every edge.
            barrier(sendHover:false)
            for b in Array(buttons) { pointer(3,last,button:b) }
            for id in Array(keysDown.reversed()) { key(id,down:false) }
        }
        cancelPending()
        hoverSinceBarrier = false
        caps = 0
        buttons.removeAll()
        keysDown.removeAll()
    }
}
