// SPDX-License-Identifier: AGPL-3.0
// Code-native artwork for the Finder disk image, no private data.
import AppKit

let w = 620, h = 410
guard CommandLine.arguments.count == 2,
      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(2) }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
func box(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
    NSRect(x: x, y: CGFloat(h) - top - height, width: width, height: height)
}
func color(_ hex: UInt32) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: UInt32, rounded: CGFloat = 0) {
    color(fill).setFill()
    NSBezierPath(roundedRect: box(x,y,width,height), xRadius: rounded, yRadius: rounded).fill()
}
func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
          _ size: CGFloat, _ weight: NSFont.Weight, _ fill: UInt32, centered: Bool = false) {
    let p = NSMutableParagraphStyle(); p.alignment = centered ? .center : .left
    (string as NSString).draw(in: box(x,y,width,height),
      withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                       .foregroundColor: color(fill), .paragraphStyle: p])
}
rect(0,0,620,410,0xF5F7FA)
rect(0,0,620,6,0x16A39C)
text("Install TailRemote Viewer", 30, 22, 560, 34, 24, .semibold, 0x18272F, centered: true)
text("Drag the app into Applications.", 30, 56, 560, 24, 15, .medium, 0x52646E, centered: true)

rect(84,101,162,136,0xE7EDF0,rounded: 18)
rect(374,101,162,136,0xE7EDF0,rounded: 18)
// Teal directional arrow leaves each native Finder icon unobscured.
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 270, y: CGFloat(h)-165))
arrow.line(to: NSPoint(x: 350, y: CGFloat(h)-165))
arrow.move(to: NSPoint(x: 332, y: CGFloat(h)-149))
arrow.line(to: NSPoint(x: 350, y: CGFloat(h)-165))
arrow.line(to: NSPoint(x: 332, y: CGFloat(h)-181))
arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
color(0x16A39C).setStroke(); arrow.stroke()

rect(30,257,560,130,0xE8EDF2,rounded: 14)
text("First launch", 48, 278, 350, 24, 16, .semibold, 0x283B46)
text("Not Apple-notarized. Only open a verified download", 48, 306, 375, 22, 13, .medium, 0x465964)
text("you trust. Read START HERE for macOS guidance.", 48, 327, 375, 22, 13, .regular, 0x465964)

NSGraphicsContext.restoreGraphicsState()
guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(3) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
