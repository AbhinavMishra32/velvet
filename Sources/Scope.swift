import CoreGraphics
import CoreText
import Foundation

/// Sound as a picture, for somebody who can only see: how loud it is in every fiftieth of a second, where it strikes, where somebody speaks and where the picture changes, all over one ruler of seconds.
enum Scope {
    struct Mark { let at: Double, says: String, colour: CGColor, whole: Bool }   // whole: from top to bottom, otherwise only a tick at the foot
    struct Span { let a: Double, b: Double, says: String, colour: CGColor }
    static let cut = CGColor(gray: 0.55, alpha: 1), blow = CGColor(red: 1, green: 0.45, blue: 0.2, alpha: 1), voice = CGColor(red: 0.35, green: 0.85, blue: 0.5, alpha: 1), word = CGColor(red: 0.4, green: 0.65, blue: 1, alpha: 1), beat = CGColor(red: 0.95, green: 0.85, blue: 0.3, alpha: 1)
    /// `loud` in decibels, one value for every `step` seconds, beginning at `from`.
    static func draw(_ loud: [Float], step: Double, from: Double, row: Double, _ marks: [Mark], _ spans: [Span]) -> CGImage? {
        guard loud.count > 4 else { return nil }; let long = Double(loud.count) * step, rows = min(9, max(1, Int((long / row).rounded(.up)))), W = 1500, H = 132, k = Double(W - 20) / row, s = loud.sorted(), low = max(s[s.count / 20], s[s.count - 1] - 32), span = max(12, s[s.count - 1] - low)
        guard let g = CGContext(data: nil, width: W, height: H * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }; g.setFillColor(gray: 0.06, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: W, height: H * rows)); let font = CTFontCreateWithName("Menlo" as CFString, 11, nil)
        func text(_ t: String, _ x: Double, _ y: Double, _ c: CGColor) { g.textPosition = CGPoint(x: min(Double(W) - Double(t.count) * 6.8, x), y: y); CTLineDraw(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, t as CFString, [kCTFontAttributeName: font, kCTForegroundColorAttributeName: c] as CFDictionary)), g) }
        for r in 0..<rows { let y0 = Double(H * (rows - 1 - r)), t0 = Double(r) * row, foot = y0 + 30, high = 66.0; func x(_ t: Double) -> Double { 10 + (t - from - t0) * k }; func here(_ t: Double) -> Bool { t >= from + t0 && t < from + t0 + row && t <= from + long }
            for q in spans where q.b > from + t0 && q.a < from + t0 + row { let a = max(10, x(q.a)), b = min(Double(W) - 10, x(q.b)); guard b > a else { continue }; g.setFillColor(q.colour.copy(alpha: 0.22)!); g.fill(CGRect(x: a, y: foot, width: b - a, height: high)); if q.a >= from + t0 { text(String(q.says.prefix(max(0, Int((b - a) / 6.8)))), a + 2, foot + high + 14, q.colour) } }
            g.setFillColor(gray: 0.92, alpha: 1); for i in Int(t0 / step)..<min(loud.count, Int((t0 + row) / step)) { let h = Double(max(0.01, (loud[i] - low) / span)) * high; g.fill(CGRect(x: x(from + Double(i) * step), y: foot, width: max(1, step * k - 0.4), height: h)) }
            for m in marks where here(m.at) { g.setFillColor(m.colour); g.fill(CGRect(x: x(m.at) - 0.6, y: m.whole ? foot : foot - 5, width: 1.3, height: m.whole ? high + 10 : 5)); if !m.says.isEmpty { text(m.says, x(m.at) + 3, foot + high + 2, m.colour) } }
            for n in Int((from + t0).rounded(.up))...Int(from + t0 + row) where here(Double(n)) { g.setFillColor(gray: 0.5, alpha: 1); g.fill(CGRect(x: x(Double(n)), y: foot - 9, width: 1, height: n % 5 == 0 ? 9 : 5)); if n % 2 == 0 || row < 14 { text("\(n)", x(Double(n)) + 2, foot - 20, CGColor(gray: 0.7, alpha: 1)) } } }
        return g.makeImage() }
}
