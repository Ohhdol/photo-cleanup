// Draws a folder of made-up holiday pictures for trying the app safely.
// swift demo.swift demo && swift run CleanApp --demo "$PWD/demo"
import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var list: [[String: Any]] = []
struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) } }

func picture(_ id: String, scene: Int, shift: CGFloat = 0, blur: Double = 0, light: CGFloat = 1, day: Double, heart: Bool = false, shot: Bool = false, width: Int = 4000) throws {
    let w = 1200, h = 900
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var d = Dice(s: UInt64(scene) &* 7919 &+ 17)
    func col(_ hue: Double, _ s: CGFloat, _ b: CGFloat) -> CGColor { NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b * light, alpha: 1).usingColorSpace(.deviceRGB)!.cgColor }
    let hue = [0.55, 0.05, 0.60, 0.92, 0.12, 0.50, 0.72, 0.58][scene % 8]
    let sky = CGGradient(colorsSpace: nil, colors: [col(hue + 0.05, 0.25, 1), col(hue, 0.6, 0.85)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 300), end: CGPoint(x: 0, y: 900), options: [.drawsBeforeStartLocation])
    c.setFillColor(col(0.13, 0.35, 1)); c.fillEllipse(in: CGRect(x: Double.random(in: 150...900, using: &d) + shift, y: 600, width: 130, height: 130))
    for layer in 0..<4 {
        let base = 480 - Double(layer) * 120, a = Double.random(in: 40...110, using: &d), f = Double.random(in: 90...210, using: &d), p = Double.random(in: 0...6, using: &d)
        c.setFillColor(col(hue + 0.28 + Double(layer) * 0.05, 0.5, 0.75 - CGFloat(layer) * 0.14))
        c.move(to: .zero)
        for x in stride(from: 0, through: w, by: 4) { c.addLine(to: CGPoint(x: Double(x), y: base + a * sin((Double(x) - shift) / f + p) + a / 3 * sin((Double(x) - shift) / 37 + p))) }
        c.addLine(to: CGPoint(x: w, y: 0)); c.closePath(); c.fillPath()
        for _ in 0..<(60 + layer * 50) {                    // trees and grass
            let x = Double.random(in: 0...1200, using: &d) + shift, y = Double.random(in: 0...max(20, base - a - 40), using: &d), s = Double.random(in: 6...26, using: &d)
            c.setFillColor(col(hue + Double.random(in: 0.2...0.4, using: &d), 0.65, CGFloat.random(in: 0.2...0.9, using: &d)))
            c.move(to: CGPoint(x: x, y: y + s * 2)); c.addLine(to: CGPoint(x: x - s / 2, y: y)); c.addLine(to: CGPoint(x: x + s / 2, y: y)); c.fillPath()
        }
    }
    var im = CIImage(cgImage: c.makeImage()!)
    let box = im.extent
    if blur > 0 { im = im.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur]).cropped(to: box) }
    let out = NSBitmapImageRep(cgImage: CIContext().createCGImage(im, from: box)!)
    try out.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: dir.appending(path: id + ".jpg"))
    list.append(["id": id, "date": 1_650_000_000 + day * 86400, "width": width, "height": width * 3 / 4, "name": id + ".jpg", "favourite": heart, "edited": false, "screenshot": shot, "albums": [String](), "modified": 0])
}
for s in 0..<3 { try picture("same-\(s)-a", scene: s, day: Double(s) * 40); try picture("same-\(s)-b", scene: s, day: Double(s) * 40, width: 2000) }
try picture("same-0-c", scene: 0, day: 0, width: 1600)
for s in 3..<6 { for k in 0..<3 { try picture("near-\(s)-\(k)", scene: s, shift: CGFloat(k) * 5, day: Double(s) * 60 + Double(k) / 8640) } }
for s in 6..<10 { try picture("blur-\(s)", scene: s, blur: 22, day: Double(s) * 70) }
try picture("dark-1", scene: 11, light: 0.03, day: 900)
try picture("shot-1", scene: 12, day: 950, shot: true)
for s in 13..<17 { try picture("fine-\(s)", scene: s, day: Double(s - 13) * 22 + 50, heart: s == 14) }
try JSONSerialization.data(withJSONObject: list).write(to: dir.appending(path: "photos.json"))
