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
    var enabled = false
    var send: ((Data,Bool)->Bool)?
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
        if down {
            if keysDown.contains(id) { if !repeated { return } }
            else { keysDown.append(id) }
        } else {
            guard let index = keysDown.firstIndex(of:id) else { return }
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
    private func move(_ op:UInt8, _ button:UInt8, _ xy:XY, hover:Bool) {
        var data = Data([op,mask])
        if op != 1 { data.append(button) }
        data.little(xy.0); data.little(xy.1)
        seq &+= 1
        if seq == 0 { seq = 1 }
        data.little(seq)
        emit(data,hover:hover)
    }
    func pointer(_ op:UInt8, _ xy:XY, button:UInt8 = 0) {
        guard enabled else { return }
        if op == 2 { flushCommand() }
        if op == 3 && buttons.remove(button) == nil { return }
        if op == 2 { buttons.insert(button) }
        last = xy
        settle?.cancel()
        let hover = op == 1 && buttons.isEmpty
        move(op,button,xy,hover:hover)
        if hover {
            let item = DispatchWorkItem { [weak self] in self?.move(1,0,xy,hover:false) }
            settle = item
            DispatchQueue.main.asyncAfter(deadline:.now()+0.035,execute:item)
        }
    }
    func scroll(_ xy:XY,_ dx:Float,_ dy:Float) {
        settle?.cancel()
        var data = Data([4,mask,3])
        data.little(xy.0); data.little(xy.1)
        data.little(dx.bitPattern); data.little(dy.bitPattern)
        emit(data)
    }
    func releaseAll() {
        pendingCommand = nil
        switching = false
        settle?.cancel()
        for b in buttons { pointer(3,last,button:b) }
        for id in keysDown.reversed() { key(id,down:false) }
        caps = 0
        buttons.removeAll()
        keysDown.removeAll()
    }
}
