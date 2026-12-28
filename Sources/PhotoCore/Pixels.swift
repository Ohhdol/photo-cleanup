import CoreGraphics
import Foundation

func grey(_ im: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: w * h)
    b.withUnsafeMutableBytes { p in
        guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
        c.interpolationQuality = .high
        c.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return b
}

func fitted(_ im: CGImage, _ side: Int) -> (Int, Int) {
    let k = min(1, Double(side) / Double(max(im.width, im.height)))
    return (max(1, Int((Double(im.width) * k).rounded())), max(1, Int((Double(im.height) * k).rounded())))
}

/// Brightness, contrast and sharpness. Ported from the rules checked against 72,522 photos.
public func measurePixels(_ im: CGImage) -> Measure {
    var m = Measure()
    m.signature = grey(im, 32, 32)
    let (w, h) = fitted(im, 512)
    let a = grey(im, w, h).map(Float.init)
    var sum = 0.0, sq = 0.0
    for v in a { sum += Double(v); sq += Double(v) * Double(v) }
    let n = Double(a.count)
    m.mean = sum / n
    m.sd = max(0, sq / n - m.mean * m.mean).squareRoot()

    let T = 32
    var lap = [Float]()
    for ty in 0..<max(0, (h - 2) / T) { for tx in 0..<max(0, (w - 2) / T) {
        var s: Float = 0
        for y in (ty * T + 1)...(ty * T + T) { for x in (tx * T + 1)...(tx * T + T) {
            let i = y * w + x
            s += abs(4 * a[i] - a[i - w] - a[i + w] - a[i - 1] - a[i + 1])
        } }
        lap.append(s / Float(T * T))
    } }
    lap.sort()
    m.lap95 = lap.isEmpty ? 0 : Double(lap[Int(Double(lap.count) * 0.95)])

    // How much edge strength is lost when the picture is blurred again: sharp pictures lose a lot.
    var loss = [Double]()
    for ty in 0..<max(0, (h - 1) / T) { for tx in 0..<max(0, (w - 5) / T) {
        var o: Float = 0, b: Float = 0
        for y in (ty * T)..<(ty * T + T) { for x in (tx * T)..<(tx * T + T) {
            let i = y * w + x
            o += abs(a[i + 3] - a[i + 2])
            b += abs(a[i + 5] - a[i]) / 5
        } }
        o /= Float(T * T); b /= Float(T * T)
        if o > 1.5 { loss.append(Double(1 - b / o)) }
    } }
    if loss.count >= 3 {
        loss.sort()
        let p = 0.9 * Double(loss.count - 1), i = Int(p)
        m.crete = i + 1 < loss.count ? loss[i] + (loss[i + 1] - loss[i]) * (p - Double(i)) : loss[i]
    } else { m.crete = -1 }
    return m
}

/// A finer 128 x 128 picture used to compare two photos closely.
public struct Fine: Sendable {
    public var grey: [UInt8]
    public var aspect: Double
    public init(grey: [UInt8], aspect: Double) { self.grey = grey; self.aspect = aspect }

    public init(_ im: CGImage) {
        let (w, h) = fitted(im, 320)
        var small = im
        if let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) {
            c.interpolationQuality = .high
            c.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
            small = c.makeImage() ?? im
        }
        grey = PhotoCore.grey(small, 128, 128)
        aspect = Double(w) / Double(h)
    }

    func smooth() -> [Float] {
        var o = [Float](repeating: 0, count: 14400)
        for y in 0..<120 { for x in 0..<120 {
            let i = y * 128 + x
            o[y * 120 + x] = (Float(grey[i]) + Float(grey[i + 1]) + Float(grey[i + 128]) + Float(grey[i + 129])) / 4
        } }
        return o
    }
}

/// Likeness (1 = same) and the largest local difference left after matching brightness and contrast.
/// `added` means that something like a caption or sticker is on only one of them: a few of the 64 blocks differ
/// a lot while the rest hardly do. Saving a photo again or changing its colours affects all blocks more evenly.
public func compare(_ a: Fine, _ b: Fine) -> (likeness: Double, block: Double, added: Bool)? {
    let k = a.aspect / b.aspect
    guard a.grey.count == 16384, b.grey.count == 16384, k > 0.97, k < 1.03 else { return nil }
    let x = a.smooth(), y = b.smooth(), n = Float(14400)
    let xm = x.reduce(0, +) / n, ym = y.reduce(0, +) / n
    var xx: Float = 0, yy: Float = 0, xy: Float = 0
    for i in 0..<14400 { let p = x[i] - xm, q = y[i] - ym; xx += p * p; yy += q * q; xy += p * q }
    let sx = (xx / n).squareRoot(), sy = (yy / n).squareRoot()
    guard sx >= 1, sy >= 1 else { return nil }
    let r = xy / n / (sx * sy), g = r * sx / sy
    var blocks: [Float] = []
    for by in 0..<8 { for bx in 0..<8 {
        var s: Float = 0
        for yy in (by * 15)..<(by * 15 + 15) { for xx in (bx * 15)..<(bx * 15 + 15) {
            let i = yy * 120 + xx
            s += abs(x[i] - xm - g * (y[i] - ym))
        } }
        blocks.append(s / 225)
    } }
    blocks.sort()
    let worst = blocks[63]
    return (Double(r), Double(worst), worst > 1.5 && worst > 3 * blocks[56])
}
