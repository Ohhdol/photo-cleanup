// Draws the app icon. Usage: swift icon.swift <folder.iconset>
import AppKit
let dir = CommandLine.arguments[1]
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    NSColor(red: 0.16, green: 0.45, blue: 0.40, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    func card(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat) {
        NSColor(white: 1, alpha: a).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 420, height: 340), xRadius: 44, yRadius: 44).fill()
    }
    card(370, 430, 0.35); card(310, 360, 0.6); card(250, 290, 1)
    NSColor(red: 0.16, green: 0.45, blue: 0.40, alpha: 1).setStroke()
    let c = NSBezierPath(); c.lineWidth = 48; c.lineCapStyle = .round; c.lineJoinStyle = .round
    c.move(to: NSPoint(x: 360, y: 460)); c.line(to: NSPoint(x: 435, y: 385)); c.line(to: NSPoint(x: 565, y: 535)); c.stroke()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/icon_\(n).png"))
}
