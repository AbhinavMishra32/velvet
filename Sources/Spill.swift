import AppKit
import CoreVideo
import SwiftUI
import simd

/// A picture as nothing but where its light is: 48 by 27 colours.
struct Embers: Sendable {
    static let w = 48, h = 27; var c: [SIMD3<Float>], shape: CGFloat   // shape: how wide the whole picture is for its height
    init?(_ i: CGImage) {
        let w = Self.w, h = Self.h, n = w * 4; var raw = [UInt8](repeating: 0, count: n * h); shape = CGFloat(i.width) / CGFloat(max(1, i.height))
        guard let x = CGContext(data: &raw, width: w, height: h, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        x.interpolationQuality = .medium; x.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); c = (0..<w * h).map { SIMD3(Float(raw[$0 * 4]), Float(raw[$0 * 4 + 1]), Float(raw[$0 * 4 + 2])) / 255 }
    }
    /// The same of a running video. Twelve places in each cell are enough.
    init?(_ b: CVPixelBuffer, shape own: CGFloat? = nil) {   // shape: where the copy has been squeezed into another one
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPlaneCount(b) == 2, let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self), let uv = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), ry = CVPixelBufferGetBytesPerRowOfPlane(b, 0), rc = CVPixelBufferGetBytesPerRowOfPlane(b, 1); guard W > 96, H > 54 else { return nil }; shape = own ?? CGFloat(W) / CGFloat(H); var out: [SIMD3<Float>] = []; out.reserveCapacity(Self.w * Self.h)
        for j in 0..<Self.h { for i in 0..<Self.w { var s = SIMD3<Float>()
            for a in 0..<3 { let q = min(H - 2, (j * 3 + a) * H / (Self.h * 3)); for k in 0..<4 { let p = min(W - 2, (i * 4 + k) * W / (Self.w * 4)); let l = (Float(y[q * ry + p]) - 16) / 219, u = (Float(uv[q / 2 * rc + p / 2 * 2]) - 128) / 224, v = (Float(uv[q / 2 * rc + p / 2 * 2 + 1]) - 128) / 224; s += SIMD3(l + 1.5748 * v, l - 0.1873 * u - 0.4681 * v, l + 1.8556 * u) } }
            out.append(simd_clamp(s / 12, SIMD3(repeating: 0), SIMD3(repeating: 1))) } }
        c = out
    }
    private init(c: [SIMD3<Float>], shape: CGFloat) { self.c = c; self.shape = shape }
    /// Out of focus, by this many cells to each side.
    func soft(_ r: Int) -> Embers {
        var a = c, b = c; let w = Self.w, h = Self.h, k = 1 / Float(2 * r + 1)
        // a window that moves along: what comes in is added and what goes out is taken off, so it costs the same however wide it is
        func go(_ f: UnsafeMutablePointer<SIMD3<Float>>, _ t: UnsafeMutablePointer<SIMD3<Float>>, _ n: Int, _ step: Int) { var s = f[0] * Float(r + 1); for d in 1...r { s += f[min(n - 1, d) * step] }; for x in 0..<n { t[x * step] = s * k; s += f[min(n - 1, x + r + 1) * step] - f[max(0, x - r) * step] } }
        a.withUnsafeMutableBufferPointer { a in b.withUnsafeMutableBufferPointer { b in let a = a.baseAddress!, b = b.baseAddress!; for _ in 0..<2 { for y in 0..<h { go(a + y * w, b + y * w, w, 1) }; for x in 0..<w { go(b + x, a + x, h, w) } } } }
        return Embers(c: a, shape: shape)
    }
    /// A little of what is new, so that a cut in the trailer is no flash on the page.
    func toward(_ n: Embers, _ k: Float) -> Embers { Embers(c: zip(c, n.c).map { $0 + ($1 - $0) * k }, shape: n.shape) }
    func at(_ u: Float, _ v: Float) -> SIMD3<Float> {
        let x = min(Float(Self.w) - 1.001, max(0, u * Float(Self.w) - 0.5)), y = min(Float(Self.h) - 1.001, max(0, v * Float(Self.h) - 0.5)), i = Int(x), j = Int(y), fx = x - Float(i), fy = y - Float(j), w = Self.w
        let a = c[j * w + i] * (1 - fx) + c[j * w + i + 1] * fx, b = c[(j + 1) * w + i] * (1 - fx) + c[(j + 1) * w + i + 1] * fx; return a * (1 - fy) + b * fy
    }
}

/// How a large picture ends: nowhere. Its edge is feathered the way Apple feathers immersive video: it goes out of focus and thins out along a soft curve, bright parts first and dark ones last, so there is never a line. What shows through is its own light, mirrored past the edge. In the dark it sinks into the page, on a light Home it turns into a pale wash that lies behind the first row. Where a trailer runs, the edge is the trailer's own and moves with it. The third kind is the paper of a light page: pale, in the film's colours, which follow a trailer only slowly.
struct Spill: NSViewRepresentable {
    enum Kind { case home, lift, page, under }   // lift: on its way between the two, with Home already standing beneath it. under: below a picture that ends before its window does
    let id: String, art: CGImage?, pane: CGSize, foot: CGFloat, light: Bool; var kind = Kind.home, fit: Preview.Fit? = nil   // pane: the room the picture fills. foot: where in it the picture ends
    static let rise: CGFloat = 300, tail: CGFloat = 380, sheet: CGFloat = 1700, all = rise + tail; var fall: CGFloat { light && kind == .page ? Self.sheet : Self.tail }
    func makeNSView(context: Context) -> Plate { let p = Plate(); Spills.shared.plates.add(p); return p }
    func updateNSView(_ p: Plate, context: Context) { p.want(self) }
    final class Plate: NSView {
        private(set) var s: Spill?; private var from: Embers?, slow: Embers?, seen: CGImage?, turn = 0, given = 0, lit = false, hold = 0.0, going = false, more = false   // lit: it follows a trailer. hold: until when a soft change takes. going: a picture is being drawn. more: and there is a newer one already
        init() { super.init(frame: .zero); wantsLayer = true; layer?.magnificationFilter = .linear; layer?.contentsGravity = .resize; layer?.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()] }; required init?(coder: NSCoder) { nil }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        func want(_ n: Spill) {
            let o = s; s = n; let new = o?.id != n.id || seen !== n.art; if new { seen = n.art }
            if new, Spills.shared.live?.id != n.id { if o?.id != n.id { from = nil; slow = nil; lit = false }; if let a = n.art { let id = n.id; Task { @MainActor in let e = await Spills.shared.of(a); guard self.s?.id == id, self.seen === a, Spills.shared.live?.id != id else { return }; let first = self.from == nil; self.from = e; self.slow = e; self.draw(soft: first ? 0 : 0.5) } } else if from == nil { layer?.contents = nil } }
            else if new, let l = Spills.shared.live { from = l.e; slow = slow ?? l.slow; lit = true; draw() } else if o?.kind != n.kind { draw(soft: 0.45) } else if o?.light != n.light || o?.pane != n.pane || o?.foot != n.foot || o?.fit != n.fit { draw() }
        }
        /// The trailer's light, or with nothing the picture's own again.
        /// It comes in softly, and from then on it moves with every single picture.
        func burn(_ l: (id: String, e: Embers, slow: Embers)?) { if let l { let now = CACurrentMediaTime(); slow = l.slow
                guard lit, let f = from else { lit = true; from = l.e; draw(soft: 0.3); return }; guard now >= hold else { return }   // a soft change is let finish
                let k = Float(min(1, (now - hold) / 0.25 + 0.15)); from = k < 1 ? f.toward(l.e, k) : l.e; if s?.kind == .under, let s, let f = s.fit, f.foot >= s.pane.height - 1 { return }   // there it is not to be seen
                if going { more = true } else { going = draw() } } else if let a = seen { lit = false; Task { @MainActor in let e = await Spills.shared.of(a); guard self.seen === a, Spills.shared.live?.id != self.s?.id else { return }; self.from = e; self.slow = e; self.draw(soft: 0.5) } } }
        @discardableResult private func draw(soft: Double = 0) -> Bool {
            guard let s, let e = from, s.pane.height > 1 else { return false }; if soft > 0 { hold = CACurrentMediaTime() + soft }; turn += 1; let me = turn, live = Spills.shared.live?.id == s.id, stand = live ? s.fit ?? Preview.shared.fit(s.pane) : nil, high = stand?.whole ?? max(s.pane.height * 1.02, s.pane.width * 1.08 / e.shape), wide = high * e.shape, foot = 0.5 + (s.foot - s.pane.height / 2 - (stand?.shift ?? 0)) / high, part = s.pane.width / wide, edge = live ? 0.5 + 0.5 / Preview.shared.crop - 0.012 : 1, wash = slow ?? e, light = s.light, kind = s.kind, fall = s.fall
            Spills.desk.async { let i = light ? Self.dawn(e, wash, kind: kind, fall: fall, high: high, foot: foot, part: part, edge: edge) : Self.dusk(e, kind: kind, high: high, foot: foot, part: part, edge: edge); DispatchQueue.main.async { MainActor.assumeIsolated { if self.going { self.going = false; if self.more { self.more = false; self.going = self.draw() } }; guard me > self.given else { return }; self.given = me
                if soft > 0, self.layer?.contents != nil { let a = CABasicAnimation(keyPath: "contents"); a.fromValue = self.layer?.presentation()?.contents ?? self.layer?.contents; a.toValue = i; a.duration = soft; self.layer?.add(a, forKey: "contents") }; self.layer?.contents = i } } }; return true
        }
        nonisolated private static func ease(_ t: Float) -> Float { let t = min(1, max(0, t)); return t * t * (3 - 2 * t) }
        /// Below the end of the picture it is mirrored.
        nonisolated private static func fold(_ v: Float, _ e: CGFloat) -> Float { let e = Float(e); return max(0.02, v > e ? 2 * e - v : v) }
        nonisolated private static func lum(_ c: SIMD3<Float>) -> Float { c.x * 0.3 + c.y * 0.59 + c.z * 0.11 }
        /// high: how high the whole picture is. foot: which part of it lies above the edge. part: how much of its width is to be seen.
        nonisolated private static func dawn(_ e: Embers, _ wash: Embers, kind: Kind, fall: CGFloat, high: CGFloat, foot: CGFloat, part: CGFloat, edge: CGFloat) -> CGImage? {
            let w = 96, h = Int((Spill.rise + fall) / 7), near = e.soft(3), far = wash.soft(8), all = Float(Spill.rise + fall), rise = Float(Spill.rise), hi = Float(high), fo = Float(foot), pt = Float(min(1, part)), page = kind == .page, one = SIMD3<Float>(repeating: 1); var out = [UInt8](repeating: 0, count: w * h * 4)
            for j in 0..<h { let d = -rise + (Float(j) + 0.5) / Float(h) * all, v = fold(fo - abs(d) * (d < 0 ? 1 : 0.55) / hi, edge), deep = page ? max(0.08, fold(fo, edge) - max(0, d) / 620 * 0.9) : max(0.3, v), q = page ? 1 - 0.4 * ease(d / 1100) : 1 - ease((d - 60) / 310), veil = kind == .lift ? 1 - ease((d - 24) / 170) : 1
                for i in 0..<w { let u = (Float(i) + 0.5) / Float(w), x = 0.5 + (u - 0.5) * pt, c = near.at(x, v), f = far.at(x, deep)
                    // further up where no words stand, and where the picture is bright
                    let r = 52 + 210 * ease((u - 0.28) / 0.3) * ease(lum(c) / 0.36) + ease((lum(c) - 0.25) / 0.6) * 50 * ease((u - 0.26) / 0.12), s = ease((d + r) / (r + 92))
                    if page { let n = (f + SIMD3(repeating: 0.06)) / (max(f.x, max(f.y, f.z)) + 0.06), t = ease((d + 66) / 270), k = 0.62 - 0.38 * t, o = one - (one - n) * k * q - SIMD3(repeating: 0.012), a = ease((d + 66) / 96), z = (j * w + i) * 4; out[z] = UInt8(o.z * a * 255 + 0.5); out[z + 1] = UInt8(o.y * a * 255 + 0.5); out[z + 2] = UInt8(o.x * a * 255 + 0.5); out[z + 3] = UInt8(a * 255 + 0.5); continue }   // the paper: it comes out of the dark in the film's own colour and gets paler as it goes on
                    let top = max(f.x, max(f.y, f.z)) + 0.06, goal = one - ((one - (f + SIMD3(repeating: 0.06)) / top) * 0.3 + SIMD3(repeating: 0.012)) * q, m = c + (goal - c) * s, l = lum(m), o = simd_clamp(SIMD3(repeating: l) + (m - SIMD3(repeating: l)) * (1 + 0.8 * s * (1 - s)), SIMD3(repeating: 0), one), a = ease((d + r) / (r * 0.95)) * veil
                    let k = (j * w + i) * 4; out[k] = UInt8(o.z * a * 255 + 0.5); out[k + 1] = UInt8(o.y * a * 255 + 0.5); out[k + 2] = UInt8(o.x * a * 255 + 0.5); out[k + 3] = UInt8(a * 255 + 0.5) } }
            return image(out, w, h)
        }
        /// It covers the picture completely a few points before that ends, or a bright picture would show its last row as a line.
        nonisolated private static func dusk(_ e: Embers, kind: Kind, high: CGFloat, foot: CGFloat, part: CGFloat, edge: CGFloat) -> CGImage? {
            let w = 64, h = 124, near = e.soft(3), far = e.soft(7), all = Float(Spill.all), rise = Float(Spill.rise), hi = Float(high), fo = Float(foot), pt = Float(min(1, part)), ground = SIMD3<Float>(0.118, 0.114, 0.112); var out = [UInt8](repeating: 0, count: w * h * 4)
            // everything that changes from row to row is worked out once for the row, and only the way across is left for each place
            let W = Embers.w, H = Embers.h, cut = (0..<w).map { i -> (Int, Float) in let x = min(Float(W) - 1.001, max(0, (0.5 + ((Float(i) + 0.5) / Float(w) - 0.5) * pt) * Float(W) - 0.5)); return (Int(x), x - Float(Int(x))) }; var line = [SIMD3<Float>](repeating: .zero, count: W); let zero = SIMD3<Float>(repeating: 0), one = SIMD3<Float>(repeating: 1)
            near.c.withUnsafeBufferPointer { near in far.c.withUnsafeBufferPointer { far in cut.withUnsafeBufferPointer { cut in line.withUnsafeMutableBufferPointer { line in out.withUnsafeMutableBufferPointer { out in
                for j in 0..<h { let d = -rise + (Float(j) + 0.5) / Float(h) * all, v = fold(fo - abs(d) * (d < 0 ? 1 : 0.6) / hi, edge), under = kind == .under, blur = min(1, max(0, (d + 20) / 160)), f = under ? 1 : exp(-max(0, d - 24) / 104) * (1 - ease((d - 110) / 240)), t = min(1, max(0, under ? (d + 98) / 86 : (d + 146) / 134)), a = t * t * t * (t * (t * 6 - 15) + 10) * (kind == .lift ? 1 - ease((d - 24) / 170) : 1)
                    let y = min(Float(H) - 1.001, max(0, v * Float(H) - 0.5)), J = Int(y) * W, fy = y - Float(Int(y)), g = (under ? 1 - 0.36 * ease((d + 30) / 190) : 1 - 0.42 * ease((d + 80) / 170)) * f, base = ground * (1 - f), A = a * 255
                    for x in 0..<W { let n = near[J + x] * (1 - fy) + near[J + W + x] * fy, m = far[J + x] * (1 - fy) + far[J + W + x] * fy; line[x] = (n * (1 - blur) + m * blur) * g + base }
                    for i in 0..<w { let (x, fx) = cut[i], o = simd_clamp(line[x] * (1 - fx) + line[x + 1] * fx, zero, one) * A + SIMD3(repeating: 0.5), k = (j * w + i) * 4; out[k] = UInt8(o.z); out[k + 1] = UInt8(o.y); out[k + 2] = UInt8(o.x); out[k + 3] = UInt8(A + 0.5) } }
            } } } } }
            return image(out, w, h)
        }
        /// In the order in which the screen keeps its colours, so nothing has to be turned round for it.
        nonisolated private static func image(_ out: [UInt8], _ w: Int, _ h: Int) -> CGImage? { CGDataProvider(data: Data(out) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) } }
    }
}
/// The same light, also on a photograph of the page: there it is the picture that the one on the screen has drawn last.
struct Foot: View {
    @Environment(\.photo) private var photo; let id: String, art: CGImage?, pane: CGSize, foot: CGFloat, light: Bool; var kind = Spill.Kind.home, fit: Preview.Fit? = nil
    var body: some View { if !photo { Spill(id: id, art: art, pane: pane, foot: foot, light: light, kind: kind, fit: fit) } else if let i = Spills.shared.drawn(id, kind, light) { Image(decorative: i, scale: 1).resizable().interpolation(.high) } }
}
/// Knows the light of every picture that ends in it, and hands on the light of the running trailer.
@MainActor final class Spills {
    static let shared = Spills(); nonisolated static let desk = DispatchQueue(label: "spill", qos: .userInitiated)
    let plates = NSHashTable<Spill.Plate>.weakObjects(); private(set) var live: (id: String, e: Embers, slow: Embers)?; private let known = NSMapTable<CGImage, Box>.weakToStrongObjects(); private final class Box { let e: Embers; init(_ e: Embers) { self.e = e } }
    func of(_ i: CGImage) async -> Embers? { if let b = known.object(forKey: i) { return b.e }; let e = await Task.detached(priority: .userInitiated) { Embers(i) }.value; if let e { known.setObject(Box(e), forKey: i) }; return e }
    func drawn(_ id: String, _ kind: Spill.Kind, _ light: Bool) -> CGImage? { for p in plates.allObjects { if let s = p.s, s.id == id, s.kind == kind, s.light == light, let c = p.layer?.contents, CFGetTypeID(c as CFTypeRef) == CGImage.typeID { return (c as! CGImage) } }; return nil }
    private var last = 0.0
    /// As often as there is a new picture. How far it goes with each depends on the time that has passed, so a cut in the trailer is there at once and yet no flash.
    func burn(_ id: String?, _ e: Embers?) { let was = live?.id, now = CACurrentMediaTime(), d = min(0.25, now - last); last = now
        live = id.flatMap { i in e.map { n in if let l = live, l.id == i { (i, l.e.toward(n, Float(1 - exp(-d / 0.04))), l.slow.toward(n, Float(1 - pow(0.93, d / 0.25)))) } else { (i, n, n) } } }
        for p in plates.allObjects where p.window != nil { if let l = live, p.s?.id == l.id { p.burn(l) } else if live == nil, was != nil, p.s?.id == was { p.burn(nil) } } }
}
