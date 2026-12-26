// SPDX-License-Identifier: AGPL-3.0
import AppKit
import Metal
import CoreImage
import WebRTC

func fitted(_ size: CGSize, in bounds: CGRect) -> CGRect {
    guard size.width > 0, size.height > 0 else { return .zero }
    let factor = min(bounds.width/size.width, bounds.height/size.height)
    let w = size.width*factor, h = size.height*factor
    return CGRect(x: bounds.midX-w/2, y: bounds.midY-h/2, width: w, height: h)
}

// One pending frame, even when the main thread is tracking a window resize.
final class Mailbox: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var latest: RTCVideoFrame?
    private var count = 0
    var decoded: Int { lock.withLock { count } }
    @MainActor var display: ((RTCVideoFrame) -> Void)?
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        let schedule = lock.withLock {
            let empty = latest == nil
            latest = frame
            count += 1
            return empty
        }
        if schedule {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let next = self.lock.withLock { let f = self.latest; self.latest = nil; return f }
                if let next { self.display?(next) }
            }
        }
    }
}

final class Screen: NSView {
    let metal = CAMetalLayer()
    // The device library and offline window tests need no video hardware.
    let device: MTLDevice?
    lazy var queue = device?.makeCommandQueue()
    lazy var context = queue.map { CIContext(mtlCommandQueue:$0, options:[.cacheIntermediates:false]) }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    var pixels = CGSize.zero
    var epoch = 0
    var rendered = 0
    var presented = 0
    var onFirst: (() -> Void)?
    var viewport: CGRect { fitted(pixels, in: bounds) }
    var input = Input()
    var embedded = false
    var pointer: NSCursor = .arrow
    lazy var invisible = NSCursor(image: NSImage(size:NSSize(width:8,height:8)),hotSpot:.zero)

    var videoOutputAvailable:Bool { device != nil && queue != nil && context != nil }
    override convenience init(frame: NSRect) { self.init(frame:frame,videoDevice:MTLCreateSystemDefaultDevice()) }
    init(frame: NSRect, videoDevice:MTLDevice?) {
        device=videoDevice
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = false
        metal.maximumDrawableCount = 2
        metal.colorspace = space
        layer?.addSublayer(metal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func layout() {
        super.layout()
        positionLayer()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); positionLayer() }
    func positionLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = viewport
        // Keep a 1:1 source texture. Core Animation scales it at composition.
        if pixels != .zero { metal.drawableSize = pixels }
        CATransaction.commit()
        window?.invalidateCursorRects(for: self)
    }
    private var prepared = false
    func prepareVideo() {
        guard !prepared, let gpu=device, let q=queue, let ci=context else { return }
        prepared = true
        let color = space
        DispatchQueue.global(qos:.userInitiated).async {
            // Compile the actual NV12 -> BGRA path during signaling.
            let props = [kCVPixelBufferMetalCompatibilityKey:true] as CFDictionary
            var raw:CVPixelBuffer?
            guard CVPixelBufferCreate(nil,256,144,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,props,&raw) == 0,
                  let pixel = raw else { return }
            CVPixelBufferLockBaseAddress(pixel,[])
            for i in 0...1 {
                if let p = CVPixelBufferGetBaseAddressOfPlane(pixel,i) {
                    memset(p,i == 0 ? 16 : 128,CVPixelBufferGetBytesPerRowOfPlane(pixel,i)*CVPixelBufferGetHeightOfPlane(pixel,i))
                }
            }
            CVPixelBufferUnlockBaseAddress(pixel,[])
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:256,height:144,mipmapped:false)
            desc.usage = [.renderTarget,.shaderRead,.shaderWrite]
            desc.storageMode = .private
            guard let texture = gpu.makeTexture(descriptor:desc), let cmd = q.makeCommandBuffer() else { return }
            let image = CIImage(cvPixelBuffer:pixel)
            ci.render(image,to:texture,commandBuffer:cmd,bounds:image.extent,colorSpace:color)
            cmd.commit()
        }
    }
    func clear() {
        epoch += 1
        pixels = .zero
        rendered = 0
        presented = 0
        embedded = false
        pointer = .arrow
        metal.isHidden = true
        positionLayer()
    }
    func show(_ frame: RTCVideoFrame) {
        guard let buffer = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer else { return }
        let size = CGSize(width:CVPixelBufferGetWidth(buffer), height:CVPixelBufferGetHeight(buffer))
        if pixels != size {
            pixels = size
            metal.isHidden = false
            positionLayer()
        }
        drawTexture(buffer)
    }
    func drawTexture(_ buffer: CVPixelBuffer) {
        guard let context, let queue, let drawable = metal.nextDrawable(), let command = queue.makeCommandBuffer() else { return }
        // Preserve the NV12 image orientation for CI rendering to the onscreen CAMetalDrawable.
        let image = CIImage(cvPixelBuffer: buffer)
        context.render(image, to:drawable.texture, commandBuffer:command, bounds:image.extent, colorSpace:space)
        let token = epoch
        drawable.addPresentedHandler { [weak self] drawable in
            guard drawable.presentedTime > 0 else { return }
            DispatchQueue.main.async {
                guard let self, self.epoch == token else { return }
                self.presented += 1
                if self.presented == 1 { self.onFirst?() }
            }
        }
        rendered += 1
        command.present(drawable)
        command.commit()
    }
    func setPointer(_ inside: Bool?, _ shape: String?) {
        if let inside { embedded = inside }
        if let shape {
            switch shape {
            case "pointer": pointer = .pointingHand
            case "text","vertical-text": pointer = .iBeam
            case "crosshair": pointer = .crosshair
            case "grab": pointer = .openHand
            case "grabbing": pointer = .closedHand
            case "ew-resize","col-resize": pointer = .resizeLeftRight
            case "ns-resize","row-resize": pointer = .resizeUpDown
            default: pointer = .arrow
            }
        }
        window?.invalidateCursorRects(for:self)
    }
    override func resetCursorRects() {
        if input.enabled { addCursorRect(viewport, cursor: embedded ? invisible : pointer) }
    }
    override func resignFirstResponder() -> Bool { input.releaseAll(); return super.resignFirstResponder() }

    func handle(_ e: NSEvent) -> Bool {
        guard input.enabled else { return false }
        switch e.type {
        case .flagsChanged: input.flags(e.keyCode, e.modifierFlags)
        case .keyDown,.keyUp:
            if e.type == .keyDown {
                if input.shortcut(e.keyCode,flags:e.modifierFlags) { return true }
                input.flushCommand()
            }
            input.key(e.keyCode, down:e.type == .keyDown, repeated:e.isARepeat)
        default: return false
        }
        return true
    }

    private func pointerEvent(_ e: NSEvent, _ op: UInt8) {
        guard input.enabled, window?.isKeyWindow == true, NSApp.isActive, window?.attachedSheet == nil else { return }
        routePointer(e,op)
    }
    func routePointer(_ e: NSEvent, _ op: UInt8) {
        let p = convert(e.locationInWindow, from:nil)
        guard let xy = Input.normalize(p,in:viewport,clamp:!input.buttons.isEmpty && op != 2) else { return }
        if op == 4 {
            let scale: CGFloat = e.hasPreciseScrollingDeltas ? -1 : -40
            input.scroll(xy, Float(e.scrollingDeltaX*scale),Float(e.scrollingDeltaY*scale))
        } else {
            guard op == 1 || (0...4).contains(e.buttonNumber) else { return }
            input.pointer(op,xy,button:op == 1 ? 0 : [0,2,1,3,4][e.buttonNumber])
        }
    }
    override func mouseMoved(with event:NSEvent) { pointerEvent(event,1) }
    override func mouseDown(with event:NSEvent) { pointerEvent(event,2) }
    override func mouseUp(with event:NSEvent) { pointerEvent(event,3) }
    override func mouseDragged(with event:NSEvent) { pointerEvent(event,1) }
    override func rightMouseDown(with event:NSEvent) { pointerEvent(event,2) }
    override func rightMouseUp(with event:NSEvent) { pointerEvent(event,3) }
    override func rightMouseDragged(with event:NSEvent) { pointerEvent(event,1) }
    override func otherMouseDown(with event:NSEvent) { pointerEvent(event,2) }
    override func otherMouseUp(with event:NSEvent) { pointerEvent(event,3) }
    override func otherMouseDragged(with event:NSEvent) { pointerEvent(event,1) }
    override func scrollWheel(with event:NSEvent) { pointerEvent(event,4) }
}
