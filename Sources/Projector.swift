import AVFoundation
import CoreText
import Metal
import QuartzCore
import SwiftUI

/// What is said about a film while it is shown.
struct Bill: Equatable { var title: Title }

/// Shows a piece. Film and words are drawn through one and the same lens: when the film goes out of focus its frame dissolves and its light fills the room, and in that light the words come into focus. When the film comes back, the light gathers into a sharp picture again.
/// Everything follows the clock of the film alone. Whatever time it is, there is exactly one picture for it, so it can be paused, and nothing can be late.
final class Projector: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    static let shared = Projector()
    /// One film, ready to run.
    final class Show: @unchecked Sendable { let cut: Splice.Cut, bill: Bill, player: AVPlayer, tap: AVPlayerItemVideoOutput, still: MTLTexture?, logo: CGImage?, signs: [String: CGImage]   // signs: of the places that are quoted
        @MainActor init(_ c: Splice.Cut, _ i: AVPlayerItem, _ b: Bill, _ logo: CGImage?, _ signs: [String: CGImage] = [:]) { self.signs = signs; cut = c; bill = b; self.logo = logo; tap = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]); i.add(tap); i.preferredForwardBufferDuration = 4; player = AVPlayer(playerItem: i); player.automaticallyWaitsToMinimizeStalling = false; player.actionAtItemEnd = .pause; still = c.still.flatMap(Projector.texture) } }

    /// A film that stays in the room after it has run. Nothing is written on it any more.
    final class Stay: @unchecked Sendable { let id: String, art: CGImage?, still: MTLTexture?, tap: AVPlayerItemVideoOutput?; var whole = false; fileprivate var trim = 0.0, cut = 0.0, rows = [UInt8](repeating: 0, count: 180), bright = 0, count = 0; init(_ s: Show) { id = s.bill.title.id; art = s.cut.still; long = Double(s.cut.shape); still = s.still; tap = s.tap }; init(_ id: String, _ i: CGImage?) { self.id = id; art = i; still = i.flatMap(Projector.texture); tap = nil }
        /// A video that runs in its whole frame, with its light around it.
        init(_ id: String, tap: AVPlayerItemVideoOutput) { self.id = id; art = nil; still = nil; self.tap = tap; whole = true }
        fileprivate var long = 0.0; fileprivate var shape: Double { long > 0 ? long : art.map { Double($0.width) / Double($0.height) } ?? 16 / 9 } }
    private var gloom = SIMD4<Double>(0, 0, 0, 0), gloomy = SIMD4<Double>(0, 0, 0, 0)
    /// Where words stand on it, the film gives way a little: left, right, below, everywhere.
    func dusk(_ x: SIMD4<Double>) { gate.withLock { gloomy = x } }
    private var lifted = 0.0, lift = 0.0
    /// How far above the middle a video in its whole frame stands, in heights of the screen. On an upright phone the page goes on below it.
    func raise(_ x: Double) { gate.withLock { lifted = x } }
    /// Black edges belong to the file and not to the film. Where they are, its light may go: they are found by what never gets bright.
    private func edges(_ s: Stay, _ b: CVPixelBuffer) { s.count += 1; guard s.count % 12 == 0, s.bright < 40 else { return }; CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), n = CVPixelBufferGetBytesPerRow(b); var now = [UInt8](repeating: 0, count: 180); for y in 0..<180 { let r = min(h - 1, (y * 2 + 1) * h / 360) * n; for x in stride(from: w / 16, to: w * 15 / 16, by: max(1, w / 60)) { now[y] = max(now[y], p[r + x * 4 + 1]) } }
        guard now[60..<120].max() ?? 0 > 70 else { return }; s.bright += 1; for y in 0..<180 { s.rows[y] = max(s.rows[y], now[y]) }; guard s.bright > 5 else { return }; let e = min(s.rows.firstIndex { $0 > 26 } ?? 0, 179 - (s.rows.lastIndex { $0 > 26 } ?? 179)); s.trim = e < 5 || e > 48 ? 0 : (Double(e) + 0.6) / 180 }
    private var resting = false, stay: Stay?, coming: Stay?, comes = false, turned = 0.0, came = 0.0, hazy = 0.0, goal = 0.0, asleep = false
    /// The lens moves over to this film: out of focus, across, and into focus again. Nil: it leaves. `from`: what is in the lens now, if it isn't resting yet. `waits`: the new film first has to go to its place, `arrived` tells when it is there.
    func rest(_ s: Stay?, from: Stay? = nil, waits: Bool = false) { let s = s?.art == nil && s?.tap == nil ? nil : s, now = CACurrentMediaTime(), real = !Motion.calm && glass.borrow()
        let old: CIImage?? = gate.withLock { let begins = !resting; if begins { resting = true; stay = from; came = from == nil ? now : 0; show = nil; words = nil; left = nil; moving = false }
            turned = !real && begins && from == nil ? now - 0.3 : now; asleep = false; ask += 1; waiting = waits; made = false; first = nil
            guard real else { moving = false; coming = s; comes = true; return nil }
            // a change that is still on its way: what is arriving is what now leaves
            if moving, come > 0 { va = vb ?? va; come = 0; returning = false; fall = nil; shown = [false, false]; again = stay?.tap != nil } else if !moving { ring = Coil(); turnTo = Coil(); fall = nil; come = 0; returning = false; va = nil; shown = [false, false]; begun = 0 }
            vb = nil; fresh = [nil, nil]; coming = s; comes = true; let go = !moving; moving = true; last0 = 0; guard go, let y = stay else { return nil }; return .some(kept.flatMap { y.tap == nil ? nil : Self.picture($0) } ?? y.art.map { CIImage(cgImage: $0) }) }
        let mine = gate.withLock { ask }; if let old { if let old { study.async { [self] in let v = glass.make(old, exact: true); gate.withLock { if moving, va == nil, mine >= ask - 3 { va = v } } } } else { gate.withLock { stay = nil } } }
        if real, let i = s?.art, s?.tap == nil { bring(CIImage(cgImage: i), mine) }; wake() }
    /// The film stands at its new place: from now on its pictures belong to what is coming.
    func arrived() { gate.withLock { waiting = false } }
    /// Answers once everything is so soft that the film can change its place.
    @MainActor func deep() async { let j = CACurrentMediaTime(); while CACurrentMediaTime() - j < 1.4, gate.withLock({ comes && !asleep && (moving ? stay != nil && ring.x < 0.70 && come == 0 : CACurrentMediaTime() - turned < 0.29) }) { try? await Task.sleep(for: .milliseconds(8)) } }
    /// While somebody writes, the film gives way a little.
    func haze(_ x: Double) { gate.withLock { goal = x }; wake() }
    func sleep(_ yes: Bool) { gate.withLock { asleep = yes && resting }; wake() }

    // MARK: the change
    // The same glass as on Home and in the player: the film leaves focus from the distance towards you, and the new one opens from what is nearest into the distance
    private let glass = Lamp(like: .shared), study = DispatchQueue(label: "projector.study", qos: .userInitiated); private var moving = false, va: Vista?, vb: Vista?, ring = Coil(), turnTo = Coil(), fall: Float?, come: Float = 0, returning = false, waiting = false, made = false, again = false, ask = 0, begun = 0.0, last0 = 0.0, shown = [false, false], first: CVPixelBuffer?, kept: CVPixelBuffer?, fresh: [(MTLTexture, Depth.Scale?)?] = [nil, nil], busy = [false, false], readAt = 0.0, seen: MTLTexture?
    /// Its values are taken as they are, so the lens and the plain picture have the same colours.
    private static func picture(_ p: CVPixelBuffer) -> CIImage { CIImage(cvPixelBuffer: p, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]) }
    /// Many scenes of a trailer begin in the dark. The lens doesn't open onto nothing: it stays soft until there is something to see.
    private static func black(_ b: CVPixelBuffer) -> Bool { CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return false }; let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), n = CVPixelBufferGetBytesPerRow(b); var lit = 0
        for y in 1..<20 { for x in 1..<32 where p[y * h / 20 * n + x * w / 32 * 4 + 1] > 34 { lit += 1 } }; return lit < 24 }
    private func bring(_ i: CIImage, _ mine: Int) { gate.withLock { made = true }; study.async { [self] in let v = glass.make(i, exact: true); gate.withLock { if mine == ask { vb = v } } } }
    /// How near everything is in the running picture, one reading after the other.
    private func read(_ p: CVPixelBuffer, _ k: Int) { guard gate.withLock({ let t = CACurrentMediaTime(); if busy[0] || busy[1] || t - readAt < 0.09 { return false }; readAt = t; busy[k] = true; return true }) else { return }; let mine = gate.withLock { ask }; study.async { [self] in var s: Depth.Scale?; let d = Lamp.shared.depth(Self.picture(p), &s); gate.withLock { busy[k] = false; if mine == ask, let d { fresh[k] = (d, s) } } } }
    /// Where a film lies on the screen, in its pixels, and how much of it is black edge.
    private func lies(_ s: Stay?, _ W: Double, _ H: Double) -> (SIMD4<Float>, Float) { guard let s else { return (SIMD4(0, 0, Float(W), Float(H)), 0) }; let S = s.shape, h = s.whole ? min(H, W / S) : max(H, W / S), w = h * S, c = s.whole ? s.cut : 0, y = H / 2 - h / 2 - (s.whole ? lift * H : 0); return (SIMD4(Float((W - w) / 2), Float(y + h * c), Float(w), Float(h * (1 - 2 * c))), Float(c)) }
    private func change(_ u: CAMetalDisplayLink.Update, _ k: CAMetalDisplayLink) { guard let c = glass.queue.makeCommandBuffer() else { return }; let at = u.targetPresentationTimestamp, W = Double(u.drawable.texture.width), H = Double(u.drawable.texture.height)
        var (a, b, still, mine): (Stay?, Stay?, Bool, Int) = gate.withLock { (stay, comes ? coming : stay, waiting, ask) }
        func next(_ s: Stay?) -> CVPixelBuffer? { guard let t = s?.tap else { return nil }; let i = t.itemTime(forHostTime: at); return t.hasNewPixelBuffer(forItemTime: i) ? t.copyPixelBuffer(forItemTime: i, itemTimeForDisplay: nil) : nil }
        let same = a?.tap != nil && a?.tap === b?.tap, over = gate.withLock { !comes }
        if !over, !same || still { if let p = next(a) ?? (gate.withLock { again } ? gate.withLock { kept } : nil) { if ring.x < 0.7 || !same { take(p); if let a, a.whole { edges(a, p) }; if gate.withLock({ va != nil }) { shown[0] = glass.film(Self.picture(p), 0, in: c) != nil; read(p, 0) } } }; gate.withLock { again = false } }
        if !still, let p = next(b) { if let b, b.whole { edges(b, p) }; first = p; if over { take(p) }; if gate.withLock({ vb != nil }) { shown[1] = glass.film(Self.picture(p), 1, in: c) != nil; read(p, 1) } else if !gate.withLock({ made }), at - turned > 2.6 || !Self.black(p) { bring(Self.picture(p), mine) } }
        let end: Bool = gate.withLock { let dt = Float(last0 == 0 ? 1 / 60 : min(0.05, max(0, at - last0))); last0 = at; if begun == 0 { begun = at }; mine = ask
            for (i, v) in [va, vb].enumerated() { if let f = fresh[i], let v { v.depth = f.0; v.scale = f.1 ?? v.scale; fresh[i] = nil } }
            lift += (lifted - lift) * 0.12; hazy += (goal - hazy) * 0.075; if let s = stay, s.whole { s.cut += (s.trim - s.cut) * 0.05 }; if comes, let s = coming, s !== stay, s.whole { s.cut = s.trim }
            func over() { if comes { if coming !== stay { frame = nil; held = nil }; stay = coming; coming = nil; comes = false } }
            if comes, coming == nil { guard stay != nil else { over(); return true }; if va != nil || at - begun > 0.5 { turnTo.ease(1, 0.55, dt); ring.ease(turnTo.x, 0.75, dt) }; if ring.x > 0.9 { over(); return true }; return false }   // it leaves, and nothing comes
            if stay == nil, comes { ring.x = 0.62; ring.v = 0; turnTo = ring; if vb != nil { come = 1; returning = true; came = at; over() } else if at - turned > 3 { over(); came = at; return true }; return false }   // out of the dark
            if !returning { if va != nil || at - begun > 0.5 { turnTo.ease(1, 0.55, dt); ring.ease(turnTo.x, 0.75, dt) }; if vb != nil, ring.x > 0.72 || come > 0 { come = min(1, come + dt / 0.5); if come > 0.5 { returning = true; over() } } else if at - turned > 3.5 { over(); came = at; return true } } else { come = min(1, come + dt / 0.5) }
            if returning { let f = fall ?? turnTo.x, q = min(1, max(0, (f - 0.40) / 0.35)); fall = max(0, f - dt * (1.7 * q + (1 - q) * 1.6 * max(0.12, f))); turnTo.ease(fall!, 0.22, dt); ring.ease(turnTo.x, 0.45, dt) }
            return returning && ring.x < 0.003 && come >= 1 }
        if !still, frame == nil, let p = first, gate.withLock({ !comes }) { take(p) }
        // its video never came: the still picture of it has to do
        if gate.withLock({ comes && !made && at - turned > 1.6 }), let i = b?.art { bring(CIImage(cgImage: i), mine) }
        (a, b) = gate.withLock { (comes ? stay : a, comes ? coming : stay) }; let (x, y, light): (Vista?, Vista?, Double) = gate.withLock { (va, vb, comes && coming == nil ? 1 - Self.ramp(0.25, 0.95, Double(ring.x)) : Self.ramp(0, 0.9, at - came)) }
        var l = Look(); let s = gate.withLock { stay }; l.close = s?.whole == true ? 0 : 1; l.light = light * (1 - 0.26 * hazy); let o = Double(min(1, max(0, ring.x / 0.5))); gate.withLock { gloom += (gloomy - gloom) * 0.06; if s?.whole == true { l.shade = gloom * (1 - o); l.trim = SIMD2(0, s!.cut); l.spill = 1 - o; l.shift = SIMD2(0, -lift) } }
        var lens: MTLTexture?; if x != nil || y != nil { let k = min(1, min(1920, Double(Lamp.wide)) / W), w = Int(W * k), h = Int(H * k); if seen?.width != w || seen?.height != h, let d = Reverie.device { let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false); e.usage = [.renderTarget, .shaderRead]; e.storageMode = .private; seen = d.makeTexture(descriptor: e) }
            if let seen { var q = Beam(); q.size = SIMD2(Float(w), Float(h)); let from = lies(a, Double(w), Double(h)), to = lies(b, Double(w), Double(h)); (q.frame, q.crop) = from; (q.frameB, q.cropB) = to; q.aspect = q.frame.z / max(1, q.frame.w); let t = Float(at - begun); q.time = t; q.had = x == nil ? 0 : 1; q.here = y == nil ? 0 : come * come * (3 - 2 * come); q.focus = Sky.at(max(0, ring.x)); q.whole = q.here >= 1 ? 2 : 1
                q.slideA = 0.6 * sin(0.83 * t + 0.4) + 0.3 * sin(1.9 * t + 1.3) + 0.1 * sin(4.1 * t); q.slideB = 0.6 * sin(0.71 * t + 2) + 0.3 * sin(2.3 * t) + 0.1 * sin(3.7 * t + 1); if x != nil || q.here >= 1 { glass.draw(seen, q, from: x, to: y, live: [0, 1].map { shown[$0] ? glass.last($0) : nil }, in: c); lens = seen } } }
        if let film = (s?.tap == nil ? nil : frame) ?? s?.still ?? seen { paint(u.drawable.texture, c, l, film, at, over: lens) { _ in [] } } else { clear(u.drawable.texture, c) }
        c.present(u.drawable); if tests { c.addCompletedHandler { [weak self] b in let t = b.gpuEndTime - b.gpuStartTime; self?.gate.withLock { self?.cost = max(t, (self?.cost ?? 0) * 0.995) } } }; c.commit()
        if end { gate.withLock { if mine == ask { moving = false; va = nil; vb = nil; first = nil; shown = [false, false] } }; glass.rest() }
    }
    private func rested(_ u: CAMetalDisplayLink.Update, _ k: CAMetalDisplayLink, _ b: MTLCommandBuffer) { let at = u.targetPresentationTimestamp, still = Motion.calm
        if gate.withLock({ moving && !asleep }) { change(u, k); return }
        let (s, x, y, h, off): (Stay?, Double, Double, Double, Bool) = gate.withLock { let x = at - turned; if x >= 0.3, comes { if coming !== stay { frame = nil; held = nil }; stay = coming; coming = nil; comes = false; moving = false }; hazy += (goal - hazy) * 0.075; return (stay, comes || still ? x : 9, at - came, hazy, asleep) }
        guard let s else { clear(u.drawable.texture, b); b.present(u.drawable); b.commit(); if at - turned > 1 { k.isPaused = true }; return }; if off { k.isPaused = true }
        if let t = s.tap { let i = t.itemTime(forHostTime: at); if t.hasNewPixelBuffer(forItemTime: i), let p = t.copyPixelBuffer(forItemTime: i, itemTimeForDisplay: nil) { take(p); if s.whole { edges(s, p) } } }
        guard let film = (s.tap == nil ? nil : frame) ?? s.still else { clear(u.drawable.texture, b); b.present(u.drawable); b.commit(); return }
        var l = Look(); let o = x < 0.3 ? Self.ramp(-0.02, 0.32, x) : 1 - Self.ramp(0.3, 1.3, x); l.close = 1; l.blur = (still ? 0.03 : 0.105) * o + 0.034 * h; l.light = (1 - 0.34 * o) * (1 - 0.26 * h) * Self.ramp(0, 0.9, y)   // between two changes the picture stands perfectly still
        if s.whole { gate.withLock { gloom += (gloomy - gloom) * 0.06; s.cut += (s.trim - s.cut) * 0.05; l.shade = gloom * (1 - o); l.trim = SIMD2(0, s.cut); lift += (lifted - lift) * 0.12; l.shift = SIMD2(0, -lift * (1 - o)) }; l.close = still ? 0 : o; l.spill = 1 - o }
        paint(u.drawable.texture, b, l, film, at) { _ in [] }
        b.present(u.drawable); if tests { b.addCompletedHandler { [weak self] b in let t = b.gpuEndTime - b.gpuStartTime; self?.gate.withLock { self?.cost = max(t, (self?.cost ?? 0) * 0.995) } } }; b.commit() }

    private let gate = NSLock(), line = Reverie.device?.makeCommandQueue(); private var show: Show?, words: Words?, size = SIMD2<Double>(1440, 900), scale = 2.0, wide = true, inset = 0.0, frame: MTLTexture?, held: CVMetalTexture?, cache: CVMetalTextureCache?, left: Double?, last = 0.0, gone = 0.0, hold = false
    private(set) var beats: [Double] = [], cost = 0.0; var tests = false
    override init() { super.init(); if let d = Reverie.device { CVMetalTextureCacheCreate(nil, nil, d, nil, &cache) } }

    // MARK: what it is told
    /// From now on this film. The one before leaves out of focus.
    func run(_ s: Show?) { gate.withLock { show = s; words = nil; frame = nil; held = nil; left = nil; gone = 0; resting = false; stay = nil; coming = nil; comes = false; asleep = false; hazy = 0 }; letter(); wake() }
    /// The film leaves: it goes out of focus and the light goes out.
    func leave() { gate.withLock { left = left ?? last }; wake() }
    func fit(_ s: CGSize, _ k: Double) { let new = gate.withLock { let n = SIMD2(Double(s.width), Double(s.height)); guard s.width > 1, s.height > 1, n != size || k != scale else { return false }; size = n; scale = k; return true }; if new { letter() }; wake() }
    /// `wide`: a desk or a tablet, where the last page stands on the left. `inset`: how much of the bottom belongs to somebody else.
    func aim(wide: Bool, inset: Double) { let new = gate.withLock { let n = wide != self.wide || inset != self.inset; self.wide = wide; self.inset = inset; return n }; if new { letter() } }
    private func letter() { let (s, z, k, w): (Show?, SIMD2<Double>, Double, Bool) = gate.withLock { (show, size, scale, wide) }; guard let s else { return }; let l = Words(s, z, k, w); gate.withLock { if show === s { words = l } }; wake() }

    // MARK: the plan
    /// What the picture looks like at one moment. `blur` is the radius of the discs of light, in heights of the screen.
    struct Look { var blur = 0.0, light = 1.0, close = 0.0, near = 1.0, calm = 0.0, still = false, corner = 0.0, spill = 0.0, shift = SIMD2<Double>(0, 0), round = 0.0, trim = SIMD2<Double>(0, 0), shade = SIMD4<Double>(0, 0, 0, 0) }   // shade: how much darker the film gets under small words: at the left, at the right, below, everywhere
    // close: 0 the whole frame, 1 it fills the room. near: how large. calm: room for the words. corner: room for the last page
    static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * t * (t * (t * 6 - 15) + 10) }
    /// Where small words stand inside the running film, in parts of the screen. The film stays as large as it is. Only on an upright phone, where it is a narrow strip, they stand right below it.
    static func seat(_ s: Director.Stand, _ A: Double, _ S: Double, _ wide: Bool) -> (room: CGRect, film: CGRect, inside: Bool) {
        let h = min(1, A / S), w = h * S / A, f = CGRect(x: 0.5 - w / 2, y: 0.5 - h / 2, width: w, height: h); guard wide, A > 1.15 else { return (CGRect(x: 0.062, y: f.maxY + 0.022, width: 0.876, height: max(0.1, 0.86 - f.maxY)), f, false) }
        let x = w * 0.042, y = h * 0.085, long = w * 0.31; switch s { case .right: return (CGRect(x: f.maxX - x - long, y: f.minY + y, width: long, height: h - 2 * y), f, true); case .below, .full: return (CGRect(x: 0.5 - w * 0.29, y: f.maxY - y - h * 0.24, width: w * 0.58, height: h * 0.24), f, true); default: return (CGRect(x: f.minX + x, y: f.minY + y, width: long, height: h - 2 * y), f, true) } }
    static func look(_ c: Splice.Cut, _ t: Double) -> Look { var l = Look(); let calm = Motion.calm
        let far = Splice.Cut.lies(c.far, t), dark = Splice.Cut.lies(c.dark, t), lands = c.hits.first.map { $0 < c.hit + 0.05 } ?? false
        if t < c.title { let e = t - (c.hits.last { $0 <= t } ?? -9)
            l.blur = 0.115 * far + 0.006 * sin(t * 0.9) * far; l.close = ramp(0.1, 0.95, far); l.calm = far; l.spill = 1 - far; l.light = (1 - 0.52 * far + (calm ? 0 : 0.9 * exp(-e / 0.10))) * (1 - dark) * (lands ? 1 : ramp(c.hit - 0.1, c.hit + 0.9, t))
            // it lands, and the camera gives way a little. Where the director wants it, it comes closer and closer
            l.near = 1 + 0.10 * far; if !calm { l.near += 0.045 * exp(-e / 0.28); for p in c.push where p.contains(t) { l.near += 0.075 * pow((t - p.lowerBound) / (p.upperBound - p.lowerBound), 1.4) } }; return l }
        let e = t - c.title; l.blur = 0.13 * (1 - ramp(0, 1.15, e)); l.light = 0.9 + (calm ? 0 : 0.8 * exp(-e / 0.13));   // the name stands there on the beat, and the film goes on behind it
        l.close = 1; l.near = 1.0 + (calm ? 0 : 0.075 * exp(-e / 5.5)); l.corner = c.middle ? 0 : 1; if c.middle { l.blur += 0.03; l.calm = 0.8; l.light *= 0.8 }
        do { let b = c.bridge, x = ramp(b - 0.8, b + 0.2, t); l.blur += 0.17 * x; l.near += 0.08 * x; l.calm = max(l.calm, x); l.corner *= 1 - x; l.light *= (1 - 0.6 * x) * (1 - ramp(c.end - 0.9, c.end - 0.1, t)) }; return l }

    // MARK: the thread
    private var loop: CFRunLoop?, link: CAMetalDisplayLink?, layer: CAMetalLayer?, turn = 0
    func attach(_ l: CAMetalLayer) { guard Self.pipes != nil else { return }; let mine: Int = gate.withLock { turn += 1; layer = l; return turn }
        let t = Thread { [self] in let k = CAMetalDisplayLink(metalLayer: l); k.preferredFrameLatency = 2; k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60); k.delegate = self; k.add(to: .current, forMode: .default); gate.withLock { if turn == mine { loop = CFRunLoopGetCurrent(); link = k } }
            while gate.withLock({ turn == mine }) { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25)) }; k.invalidate() }
        t.qualityOfService = .userInteractive; t.name = "Projector"; t.start() }
    func has(_ l: CAMetalLayer) -> Bool { gate.withLock { layer === l } }
    func detach(_ l: CAMetalLayer) { gate.withLock { if layer === l { turn += 1; layer = nil; loop = nil; link = nil } } }
    private func wake() { let (l, k) = gate.withLock { (loop, link) }; guard let l, let k else { return }; CFRunLoopPerformBlock(l, CFRunLoopMode.defaultMode.rawValue) { k.isPaused = false }; CFRunLoopWakeUp(l) }
    func metalDisplayLink(_ k: CAMetalDisplayLink, needsUpdate u: CAMetalDisplayLink.Update) {
        let at = u.targetPresentationTimestamp, s = gate.withLock { if tests { beats.append(at) }; return show }; guard let b = line?.makeCommandBuffer() else { return }
        if gate.withLock({ resting }) { rested(u, k, b); return }
        guard let s else { clear(u.drawable.texture, b); b.present(u.drawable); b.commit(); k.isPaused = true; return }
        let i = s.tap.itemTime(forHostTime: at), t = min(max(0, i.seconds.isFinite ? i.seconds : 0), s.cut.end - 0.01)
        if s.tap.hasNewPixelBuffer(forItemTime: i), let p = s.tap.copyPixelBuffer(forItemTime: i, itemTimeForDisplay: nil) { take(p) }
        let since: Double? = gate.withLock { last = at; if let l = left { return at - (l == 0 ? at : l) }; return nil }
        draw(u.drawable.texture, b, s, t, since); b.present(u.drawable); if tests { b.addCompletedHandler { [weak self] b in let t = b.gpuEndTime - b.gpuStartTime; self?.gate.withLock { self?.cost = max(t, (self?.cost ?? 0) * 0.995) } } }; b.commit()
    }
    private func take(_ p: CVPixelBuffer) { gate.withLock { kept = p; if resting, let s = stay, s.tap != nil { s.long = Double(CVPixelBufferGetWidth(p)) / Double(CVPixelBufferGetHeight(p)) } }; guard let cache else { return }; var t: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, cache, p, nil, .bgra8Unorm_srgb, CVPixelBufferGetWidth(p), CVPixelBufferGetHeight(p), 0, &t); if let t, let m = CVMetalTextureGetTexture(t) { held = t; frame = m } }
    private func clear(_ to: MTLTexture, _ b: MTLCommandBuffer) { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1); r.colorAttachments[0].storeAction = .store; b.makeRenderCommandEncoder(descriptor: r)?.endEncoding() }

    // MARK: drawing
    private struct Glass { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float>, d: SIMD4<Float>, e = SIMD4<Float>(0, 0, 0, 0), f = SIMD4<Float>(0, 0, 0, 0) }
    private var open: MTLTexture?, soft: MTLTexture?
    private func draw(_ to: MTLTexture, _ b: MTLCommandBuffer, _ s: Show, _ t: Double, _ since: Double?) {
        var l = Self.look(s.cut, t); if let x = since { let o = Self.ramp(0, 0.75, x); l.blur += 0.14 * o; l.light *= 1 - Self.ramp(0.05, 0.8, x); l.near += 0.05 * o }
        guard let film = l.still ? s.still : frame ?? s.still else { clear(to, b); return }
        // where small words stand in the picture, it gives way by a breath of light
        for (x, stand) in s.cut.aside { let o = Splice.Cut.lies([x], t); guard o > 0, Self.seat(stand, Double(to.width) / Double(to.height), Double(film.width) / Double(film.height), gate.withLock { wide }).inside else { continue }; switch stand { case .left: l.shade.x = max(l.shade.x, o); case .right: l.shade.y = max(l.shade.y, o); case .below, .full: l.shade.z = max(l.shade.z, o); case .crowd: l.shade.w = max(l.shade.w, o) } }
        paint(to, b, l, film, t) { [self] z in gate.withLock { words }?.cells(s.cut, t, since, z.y) ?? [] } }
    private func paint(_ to: MTLTexture, _ b: MTLCommandBuffer, _ l: Look, _ film: MTLTexture, _ t: Double, over: MTLTexture? = nil, _ cells: (SIMD2<Double>) -> [Words.Cell]) {
        guard let pipes = Self.pipes, let d = Reverie.device else { return }; let W = Double(to.width), H = Double(to.height), (z, k, words, wide): (SIMD2<Double>, Double, Words?, Bool) = gate.withLock { (size, scale, self.words, self.wide) }
        let shape = Double(film.width) / Double(film.height); var g = Glass(a: SIMD4(Float(W), Float(H), Float(W / H), Float(t.truncatingRemainder(dividingBy: 61))), b: SIMD4(Float(shape), Float(l.close), Float(l.near), Float(l.blur)), c: SIMD4(Float(l.light), Float(l.calm), Float(l.corner), Float(l.spill)), d: SIMD4(wide ? 1 : 0, Float(l.shift.x), Float(l.shift.y), Float(l.round)), e: SIMD4(Float(l.trim.x), Float(l.trim.y), 0, 0), f: SIMD4<Float>(l.shade))
        let q = max(1, (min(W, H) / 540).rounded()), w = max(8, Int(W / q)), h = max(8, Int(H / q)), ow = 960, oh = max(8, Int(960 / shape))
        func room(_ x: MTLTexture?, _ w: Int, _ h: Int, _ mips: Bool) -> MTLTexture? { if let x, x.width == w, x.height == h { return x }; let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: mips); e.usage = [.renderTarget, .shaderRead]; e.storageMode = .private; return d.makeTexture(descriptor: e) }
        open = room(open, ow, oh, true); soft = room(soft, w, h, false); guard let open, let soft else { return }
        func pass(_ x: MTLTexture, _ y: MTLRenderPipelineState, _ f: (MTLRenderCommandEncoder) -> Void) { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; guard let e = b.makeRenderCommandEncoder(descriptor: r) else { return }; e.setRenderPipelineState(y); e.setFragmentBytes(&g, length: MemoryLayout<Glass>.stride, index: 0); f(e); e.endEncoding() }
        pass(open, pipes.open) { $0.setFragmentTexture(film, index: 0); $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }; if let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: open); e.endEncoding() }
        if l.blur > 0.0008 { pass(soft, pipes.gather) { $0.setFragmentTexture(open, index: 0); $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) } }
        pass(to, pipes.show) { e in e.setFragmentTexture(film, index: 0); e.setFragmentTexture(open, index: 1); e.setFragmentTexture(soft, index: 2); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if let over { e.setRenderPipelineState(pipes.over); e.setFragmentTexture(over, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
            guard let words else { return }; var c = cells(z); guard !c.isEmpty else { return }; e.setRenderPipelineState(pipes.word); var v = SIMD4<Float>(Float(W / k), Float(H / k), Float(k), 0); e.setVertexBytes(&v, length: 16, index: 1); e.setFragmentBytes(&v, length: 16, index: 1)
            for art in [false, true] { var x = c.filter { $0.look.w == (art ? 1 : 0) }; guard !x.isEmpty, let t = art ? words.sign : words.atlas else { continue }; e.setVertexBytes(&x, length: MemoryLayout<Words.Cell>.stride * x.count, index: 0); e.setFragmentTexture(t, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: x.count) }; c.removeAll() }
    }
    private var drawn = CGSize.zero
    /// One picture of it without a window. For looking at it.
    func still(_ s: Show, _ f: CVPixelBuffer?, at t: Double, _ z: CGSize, _ k: Double, wide: Bool = true, onto p: CVPixelBuffer? = nil) -> CGImage? {
        guard let d = Reverie.device, let cache else { return nil }; let W = Int(z.width * k), H = Int(z.height * k); gate.withLock { size = SIMD2(z.width, z.height); scale = k; self.wide = wide; if show !== s || drawn != z { show = s; words = nil; drawn = z } }; if gate.withLock({ words == nil }) { letter() }; if let f { take(f) }
        var to: MTLTexture?, hold: CVMetalTexture?; if let p { CVMetalTextureCacheCreateTextureFromImage(nil, cache, p, [kCVMetalTextureUsage: MTLTextureUsage.renderTarget.rawValue] as CFDictionary, .bgra8Unorm_srgb, W, H, 0, &hold); to = hold.flatMap(CVMetalTextureGetTexture) } else { let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: W, height: H, mipmapped: false); e.usage = .renderTarget; e.storageMode = .shared; to = d.makeTexture(descriptor: e) }
        guard let to, let b = line?.makeCommandBuffer() else { return nil }; draw(to, b, s, t, nil); b.commit(); b.waitUntilCompleted(); cost = max(cost, b.gpuEndTime - b.gpuStartTime); if p != nil { return nil }
        var px = [UInt8](repeating: 0, count: W * H * 4); to.getBytes(&px, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        return CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() }
    static func texture(_ i: CGImage) -> MTLTexture? { let w = i.width, h = i.height; var px = [UInt8](repeating: 0, count: w * h * 4); guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false); d.usage = .shaderRead; let t = Reverie.device?.makeTexture(descriptor: d); t?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 4); return t }

    private struct Pipes { let open: MTLRenderPipelineState, gather: MTLRenderPipelineState, show: MTLRenderPipelineState, word: MTLRenderPipelineState, over: MTLRenderPipelineState }
    private static let pipes: Pipes? = { guard let device = Reverie.device else { return nil }; do { let l = try device.makeLibrary(source: source, options: nil)
        func pipe(_ v: String, _ f: String, _ p: MTLPixelFormat, blend: Bool = false) throws -> MTLRenderPipelineState { let d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: v); d.fragmentFunction = l.makeFunction(name: f); d.colorAttachments[0].pixelFormat = p; if blend { let a = d.colorAttachments[0]!; a.isBlendingEnabled = true; a.sourceRGBBlendFactor = .one; a.destinationRGBBlendFactor = .oneMinusSourceAlpha; a.sourceAlphaBlendFactor = .one; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha }; return try device.makeRenderPipelineState(descriptor: d) }
        return Pipes(open: try pipe("wall", "opened", .rgba16Float), gather: try pipe("wall", "gather", .rgba16Float), show: try pipe("wall", "shown", .bgra8Unorm_srgb), word: try pipe("cell", "word", .bgra8Unorm_srgb, blend: true), over: try pipe("wall", "glass", .bgra8Unorm_srgb, blend: true)) } catch { print("PROJECTOR", error); return nil } }()
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Glass { float4 a, b, c, d, e, f; };   // a: size, shape, time · b: shape of the film, from its frame to the whole room, how near, how far out of focus · c: light, calm for the words, corner for the last page, spill · d: wide, how far the film has moved, how round its corners are · e: black edges that belong to the file and not to the film
    struct P { float4 at [[position]]; float2 p; };
    constexpr sampler z(filter::linear, mip_filter::linear, address::clamp_to_zero);
    constexpr sampler e(filter::linear, mip_filter::linear, address::clamp_to_edge);
    vertex P wall(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) }; }
    static float hash(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    // lights are far brighter than paper: that makes them discs when they are out of focus
    static float3 lit(float3 c) { return c / (1 - .93 * min(1., max(c.r, max(c.g, c.b)))); }
    static float3 back(float3 c) { return c / (1 + .93 * max(c.r, max(c.g, c.b))); }
    static float high(constant Glass &g) { float W = g.a.z, S = g.b.x, whole = min(1., W / S), room = max(1., W / S); return mix(whole, room, g.b.y) * g.b.z; }   // of the film, in heights of the screen
    static float2 place(float2 p, constant Glass &g) { float h = high(g); return (p - .5 - g.d.yz) * float2(g.a.z, 1) / (h * float2(g.b.x, 1)) + .5; }
    fragment float4 opened(P in [[stage_in]], constant Glass &g [[buffer(0)]], texture2d<float> t [[texture(0)]]) { float2 o = .5 / float2(t.get_width(), t.get_height()); float3 c = 0; for (int i = 0; i < 4; i++) c += lit(t.sample(e, in.p + o * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1)).rgb); return float4(c / 4, 1); }
    fragment float4 gather(P in [[stage_in]], constant Glass &g [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        const int N = 80; float R = g.b.w, h = high(g), W = g.a.z; float2 far = (in.p - .5) * float2(W, 1) * .55; float gap = mix(1.2, 3.2, smoothstep(.02, .10, R)) * R / sqrt(float(N)) / h * float(t.get_height()), l = max(0., log2(gap)); float3 c = 0; float n = 0;
        for (int i = 0; i < N; i++) { float q = sqrt((i + .5) / N), a = i * 2.39996323; float2 o = q * float2(cos(a), sin(a)); float w = (1 + .6 * pow(q, 5.)) * (1 - smoothstep(.96, 1.12, length(o + far))); float2 u = place(in.p + o * R * float2(1 / W, 1), g); c += t.sample(z, u, level(l)).rgb * w; n += w; }
        return float4(back(c / max(n, 1e-4)), 1); }
    static float3 grain(float3 c, float2 at, float time) { float3 x = select(1.055 * pow(max(c, 1e-6), 1 / 2.4) - .055, 12.92 * c, c < .0031308); float2 n = at + time * 60; x += (hash(n) + hash(n + 71.7) - 1) / 255. * 1.8; x = max(x, 0); return select(pow((x + .055) / 1.055, 2.4), x / 12.92, x < .04045); }
    static float shade(float2 u, constant Glass &g) { return any(g.f > 0) ? 1 - min(.66, .62 * g.f.x * smoothstep(.50, .02, u.x) * mix(.5, 1., smoothstep(.05, .75, u.y)) + .58 * g.f.y * smoothstep(.52, .98, u.x) + .62 * g.f.z * smoothstep(.56, .98, u.y) * smoothstep(1.02, .2, abs(u.x - .5) * 2) + .34 * g.f.w) : 1; }
    // the picture as the real lens sees it, in the colours of this screen
    fragment float4 glass(P in [[stage_in]], constant Glass &g [[buffer(0)]], texture2d<float> t [[texture(0)]]) { float4 s = t.sample(e, in.p); float3 x = max(s.rgb, 0); x = select(pow((x + .055) / 1.055, 2.4), x / 12.92, x < .04045);
        float3 c = max(float3(1.2249 * x.r - .2247 * x.g, 1.0419 * x.g - .0420 * x.r, 1.0979 * x.b - .0196 * x.r - .0786 * x.g), 0) * shade(place(in.p, g), g) * g.c.x; float a = saturate(s.a); return float4(grain(c, in.at.xy, g.a.w) * a, a); }
    fragment float4 shown(P in [[stage_in]], constant Glass &g [[buffer(0)]], texture2d<float> film [[texture(0)]], texture2d<float> open [[texture(1)]], texture2d<float> soft [[texture(2)]]) {
        float2 u = place(in.p, g), m = (in.p - .5) * float2(g.a.z, 1); float3 c = 0; float R = g.b.w, k = smoothstep(.0009, .0075, R);
        if (k < 1) { float2 big = high(g) * float2(g.b.x, 1), q = abs(u - .5) * big - big * (.5 - g.e.xy) + g.d.w; float d = length(max(q, 0.)) + min(max(q.x, q.y), 0.) - g.d.w, px = 1 / g.a.y, a = 1 - smoothstep(-.5 * px, .5 * px, d); c = film.sample(e, u).rgb * a;
            if (g.c.w > .01) { float2 v = clamp(u, .06, .94); float3 s = 0; float far = mix(.05, .16, smoothstep(0., .02, g.d.w)); for (int i = 0; i < 8; i++) { float t = i * .785398 + hash(in.at.xy) * .7; s += open.sample(e, v + far * (i & 1 ? 1. : .55) * float2(cos(t), sin(t)), level(6.4)).rgb; } float off = length(max(abs(u - .5) - (.5 - g.e.xy), 0.) * float2(g.b.x, 1)) * 2.2; c += back(s / 8) * .10 * exp(-off * 5.) * (1 - a) * g.c.w; } }   // a breath of its light around it
        if (k > 0) { float3 s = soft.sample(e, in.p).rgb; float l = dot(s, float3(.2126, .7152, .0722)); s = max(0, l + (s - l) * (1 + .28 * k)); c = mix(c, s, k); }
        c *= shade(u, g);
        c *= g.c.x; c *= 1 - .46 * g.c.y * exp(-m.y * m.y / .055) * exp(-m.x * m.x / .7);
        c *= 1 - .34 * max(g.c.y, g.c.z) * smoothstep(.15, 1.1, dot(m, m) / (.25 * g.a.z * g.a.z + .25));
        if (g.c.z > 0) { float s = g.d.x > .5 ? smoothstep(.66, .04, in.p.x) * smoothstep(.10, .75, in.p.y) : 0, l = smoothstep(.34, .96, in.p.y); c *= 1 - g.c.z * min(.93, .80 * l + .62 * s); c *= 1 - .3 * g.c.z * smoothstep(.16, 0., in.p.y); }
        return float4(grain(c, in.at.xy, g.a.w), 1); }
    // words
    struct Cell { float4 at, uv, look, own; };   // at: middle and half size in points · uv: where it stands in the texture · look: blur in points, strength, size, picture · own: colour
    struct Q { float4 at [[position]]; float2 p; float4 uv [[flat]]; float4 look [[flat]]; float4 own [[flat]]; float2 half_ [[flat]]; };
    vertex Q cell(uint i [[vertex_id]], uint n [[instance_id]], constant Cell *c [[buffer(0)]], constant float4 &v [[buffer(1)]]) { Cell q = c[n]; float2 k = float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1), h = q.at.zw + q.look.x * 1.05 + 2, p = q.at.xy + k * h * q.look.z; return { float4(p.x / v.x * 2 - 1, 1 - p.y / v.y * 2, 0, 1), k * h, q.uv, q.look, q.own, q.at.zw }; }
    fragment float4 word(Q in [[stage_in]], constant float4 &v [[buffer(1)]], texture2d<float> t [[texture(0)]]) {
        float2 size = float2(t.get_width(), t.get_height()), per = in.uv.zw / (in.half_ * 2); float R = in.look.x; float4 c = 0; int N = R < .3 ? 1 : 44; float n = 0, l = max(0., log2(max(1e-3, .9 * R / sqrt(float(N)) * per.y * size.y)));
        for (int i = 0; i < N; i++) { float q = N == 1 ? 0 : sqrt((i + .5) / N), a = i * 2.39996323, w = 1 + .5 * pow(q, 5.); float2 p = in.p + q * R * float2(cos(a), sin(a)), u = in.uv.xy + (p + in.half_) * per; float2 lo = in.uv.xy, hi = in.uv.xy + in.uv.zw; if (all(u >= lo) && all(u <= hi)) c += (in.look.w > .5 ? t.sample(z, u, level(l)) : t.sample(z, u, level(l)).rrrr) * w; n += w; }
        c /= n; if (in.look.w < .5) c *= float4(in.own.rgb, 1); else if (in.own.a < .5) c = float4(float3(c.a), c.a); return c * in.look.y; }
    """

    // MARK: words
    /// All words of a film, set for one size of window. Each one is a piece of light of its own, so each can come into focus by itself.
    final class Words: @unchecked Sendable {
        struct Cell { var at: SIMD4<Float>, uv: SIMD4<Float>, look: SIMD4<Float>, own: SIMD4<Float> }
        private struct Word { let cell: Cell, from: Double, to: Double, way: Double; var small = false }   // small: it stands in the running picture and brings its own soft shadow
        private var all: [Word] = []; let atlas: MTLTexture?, sign: MTLTexture?; private let high: Double; private(set) var name = CGRect.zero   // name: where the title stands
        /// San Francisco and New York in all the ways the system draws them, so every film can have its own type.
        static func font(_ s: CGFloat, _ w: CGFloat, _ h: Director.Hand = .clean) -> CTFont {
            #if canImport(UIKit)
            let design: [Director.Hand: UIFontDescriptor.SystemDesign] = [.serif: .serif, .round: .rounded, .typed: .monospaced]
            let f = h == .narrow || h == .wide ? UIFont.systemFont(ofSize: s, weight: UIFont.Weight(rawValue: w + 0.1), width: h == .narrow ? .condensed : .expanded) : UIFont.systemFont(ofSize: s, weight: UIFont.Weight(rawValue: w))
            return (design[h].flatMap { f.fontDescriptor.withDesign($0) }.map { UIFont(descriptor: $0, size: s) } ?? f) as CTFont
            #else
            let design: [Director.Hand: NSFontDescriptor.SystemDesign] = [.serif: .serif, .round: .rounded, .typed: .monospaced]
            let f = h == .narrow || h == .wide ? NSFont.systemFont(ofSize: s, weight: NSFont.Weight(rawValue: w + 0.1), width: h == .narrow ? .condensed : .expanded) : NSFont.systemFont(ofSize: s, weight: NSFont.Weight(rawValue: w))
            return (design[h].flatMap { f.fontDescriptor.withDesign($0) }.flatMap { NSFont(descriptor: $0, size: s) } ?? f) as CTFont
            #endif
        }
        private static func tight(_ h: Director.Hand) -> CGFloat { switch h { case .clean, .round, .wide: 0.022; case .serif: 0.012; case .typed: 0.05; case .narrow: 0.004 } }
        private struct Set { let word: String, x: CGFloat, line: Int, wide: CGFloat }
        /// Breaks lines so that they are about equally long.
        private static func broken(_ s: String, _ f: CTFont, _ most: CGFloat, _ tight: CGFloat) -> ([Set], [CGFloat]) {
            let w = s.split(separator: " ").map(String.init), a: [CFString: Any] = [kCTFontAttributeName: f, kCTKernAttributeName: tight]; func long(_ t: String) -> CGFloat { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, t as CFString, a as CFDictionary)), nil, nil, nil) }; let gap = long("n n") - long("nn"), l = w.map(long)
            func lay(_ m: CGFloat) -> [[Int]] { var o: [[Int]] = [[]], x: CGFloat = 0; for i in w.indices { if !o[o.count - 1].isEmpty, x + gap + l[i] > m { o.append([]); x = 0 }; x += (o[o.count - 1].isEmpty ? 0 : gap) + l[i]; o[o.count - 1].append(i) }; return o }
            let n = lay(most).count; var lo = l.max() ?? 0, hi = most; for _ in 0..<14 { let m = (lo + hi) / 2; if lay(m).count <= n { hi = m } else { lo = m } }; var out: [Set] = [], widths: [CGFloat] = []
            for (k, r) in lay(hi).enumerated() { var x: CGFloat = 0; for i in r { out.append(Set(word: w[i], x: x, line: k, wide: l[i])); x += l[i] + gap }; widths.append(max(0, x - gap)) }; return (out, widths) }

        init(_ s: Show, _ z: SIMD2<Double>, _ k: Double, _ wide: Bool) {
            let W = CGFloat(z.x), H = CGFloat(z.y), c = s.cut; high = z.y; struct Job { let word: String, font: CTFont, tight: CGFloat, x: CGFloat, y: CGFloat, w: CGFloat, up: CGFloat, down: CGFloat, from: Double, to: Double, grey: Float, small: Bool }; var jobs: [Job] = []
            /// `mid`: where the middle of the text is, in points from the top. `left`: nil means centred.
            func say(_ t: String, _ size: CGFloat, _ weight: CGFloat, mid: CGFloat, left: CGFloat? = nil, most: CGFloat, from: Double, to: Double, step: Double, grey: Float = 1, on: [Double] = [], hand: Director.Hand = .clean, hang: CGFloat = 0, small: Bool = false) -> CGFloat { guard !t.isEmpty else { return 0 }; let t = t.replacingOccurrences(of: "'", with: "’"), f = Words.font(size, weight, hand), tight = -size * Words.tight(hand), (set, widths) = Words.broken(t, f, most, tight), up = CTFontGetAscent(f), down = CTFontGetDescent(f), line = size * 1.12, all = CGFloat(widths.count) * line
                for (i, x) in set.enumerated() { let l = left ?? (W - widths[x.line]) / 2; jobs.append(Job(word: x.word, font: f, tight: tight, x: l + x.x - (x.line == 0 ? hang : 0), y: mid - all / 2 + CGFloat(x.line) * line + (line - (up + down)) / 2 + up, w: x.wide, up: up, down: down, from: on.indices.contains(i) ? on[i] - 0.18 : from + min(step, 1.5 / Double(set.count)) * Double(i), to: to, grey: grey, small: small)) }; return all }
            let big = min(wide ? W / 15.5 : W / 8.6, H / 7.2), most = min(W * (wide ? 0.76 : 0.88), 1500), gone = c.bridge - 0.7, middle = H * 0.5
            var signs: [(CGImage, CGRect, Double, Double)] = []
            /// What somebody wrote stands in quotation marks. A fact and what the film is about don't.
            func dressed(_ l: Splice.Cut.Line) -> String { l.quote?.kind == .voice ? "“" + l.text + "”" : l.text }
            func tall(_ l: Splice.Cut.Line, _ size: CGFloat, _ most: CGFloat) -> CGFloat { CGFloat(Words.broken(dressed(l).replacingOccurrences(of: "'", with: "’"), Words.font(size, 0.3, l.hand), most, -size * Words.tight(l.hand)).1.count) * size * 1.12 }
            func long(_ t: String, _ f: CTFont, _ tight: CGFloat) -> CGFloat { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, t as CFString, [kCTFontAttributeName: f, kCTKernAttributeName: tight] as CFDictionary)), nil, nil, nil) }
            func under(_ size: CGFloat) -> CGFloat { max(11.5, size * 0.50) }
            /// Real words, and under them where they stand: the sign of the place and its name. At the left edge the quotation mark hangs outside, so the lines begin exactly below each other.
            func voice(_ l: Splice.Cut.Line, _ size: CGFloat, top: CGFloat, left: CGFloat?, most: CGFloat) { guard let q = l.quote else { return }; let h = tall(l, size, most), small = under(size), icon = small * 1.6, y = top + h + small * 1.45, late = l.from + min(1.0, Splice.reading(l.text) * 0.35), mark = left == nil || q.kind != .voice ? 0 : long("“", Words.font(size, 0.3, l.hand), 0)
                _ = say(dressed(l), size, 0.3, mid: top + h / 2, left: left, most: most, from: l.from, to: l.to, step: 0.075, hand: l.hand, hang: mark, small: true); let name = long(q.line, Words.font(small, 0.23), -small * 0.022), sign = s.signs[q.host], all = (sign == nil ? 0 : icon + small * 0.5) + name, x = left ?? (W - all) / 2
                if let sign { signs.append((sign, CGRect(x: x, y: y - icon / 2, width: icon, height: icon), late, l.to)) }; _ = say(q.line, small, 0.23, mid: y, left: x + all - name, most: W, from: late + 0.12, to: l.to, step: 0.05, grey: 0.80, small: true) }
            for l in c.lines where l.quote == nil { _ = say(l.text, big * l.size, l.size < 0.7 ? 0.23 : 0.4, mid: middle, most: most, from: l.from, to: l.to, step: l.size < 0.7 ? 0.15 : 0.125, on: l.on) }
            for all in Dictionary(grouping: c.lines.filter { $0.quote != nil }, by: { "\($0.group) \($0.stand.turns ? $0.from : 0)" }).values { let l = all.sorted { $0.seat < $1.seat }, stand = l[0].stand
                let (r, f, inside) = Projector.seat(stand, Double(W / H), Double(c.shape), wide), room = CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H), film = CGRect(x: f.minX * W, y: f.minY * H, width: f.width * W, height: f.height * H), note = inside ? min(34, max(15, film.width / 53)) : min(27, max(18, W / 21))
                if stand == .crowd, inside { let seats: [(x: CGFloat, y: CGFloat, w: CGFloat, big: CGFloat)] = l.count < 3 ? [(0.05, 0.30, 0.34, 1.12), (0.60, 0.66, 0.34, 1)] : l.count == 3 ? [(0.05, 0.22, 0.33, 1.1), (0.62, 0.46, 0.32, 0.96), (0.09, 0.77, 0.34, 1.02)] : [(0.05, 0.19, 0.32, 1.08), (0.63, 0.32, 0.31, 0.94), (0.07, 0.70, 0.32, 1), (0.58, 0.82, 0.34, 0.9)]
                    for (x, p) in zip(l, seats) { let size = note * p.big, m = film.width * p.w; voice(x, size, top: film.minY + film.height * p.y - tall(x, size, m) / 2 - under(size), left: film.minX + film.width * p.x, most: m) }; continue }
                let centre = stand.turns && inside; var size = note; func high(_ x: Splice.Cut.Line) -> CGFloat { tall(x, size, room.width) + under(size) * 2.3 }; func whole() -> CGFloat { l.reduce(0) { $0 + high($1) } + CGFloat(l.count - 1) * size * 0.8 }
                while whole() > room.height, size > 12 { size *= 0.95 }; var y = !inside ? room.minY : stand == .right ? room.midY - whole() / 2 : room.maxY - whole(); for x in l { voice(x, size, top: y, left: centre ? nil : room.minX, most: room.width); y += high(x) + size * 0.8 } }
            // the title: its own lettering, if there is one
            let mid = c.middle, side: CGFloat = wide ? max(48, W * 0.05) : 24, box = mid ? CGSize(width: W * (wide ? 0.46 : 0.8), height: H * 0.26) : CGSize(width: wide ? min(460, W * 0.36) : W * 0.72, height: wide ? min(170, H * 0.2) : 120), foot = mid ? H * 0.54 : H - (wide ? min(330, H * 0.40) : 330); var arts: [Word] = [], sheet: [(CGImage, Bool)] = [], spots0: [(CGRect, SIMD4<Float>, Double, Double)] = []
            if let i = s.logo { let q = min(box.width / CGFloat(i.width), box.height / CGFloat(i.height)), w = CGFloat(i.width) * q, h = CGFloat(i.height) * q, x = wide && !mid ? side : (W - w) / 2, y = foot - h; name = CGRect(x: x, y: y, width: w, height: h); sheet.append((i, false)); spots0.append((name, SIMD4(1, 1, 1, i.isDark || Projector.dim(i) ? 0 : 1), c.title - 0.16, gone)) }
            else { let size = min(wide ? 74 : 44, big) * (mid ? 1.35 : 1), h = say(s.bill.title.name, size, 0.4, mid: foot - size * 0.6, left: wide && !mid ? side : nil, most: wide ? W * 0.55 : W - 40, from: c.title, to: gone, step: 0.06); name = CGRect(x: side, y: foot - h, width: box.width, height: h) }
            for x in signs { sheet.append((x.0, true)); spots0.append((x.1, SIMD4(1, 1, 1, 1), x.2, x.3)) }
            let (picture, places) = Projector.board(sheet); for (p, u) in zip(spots0, places) { let r = p.0; arts.append(Word(cell: Cell(at: SIMD4(Float(r.midX), Float(r.midY), Float(r.width / 2), Float(r.height / 2)), uv: u, look: SIMD4(0, 1, 1, 1), own: p.1), from: p.2, to: p.3, way: Double(r.midX) - z.x / 2)) }
            sign = picture
            // every word gets its place in one texture, with room around it, because light spreads
            let pad = CGFloat(48), width = 4096; var x = pad, y = pad, row: CGFloat = 0, spots: [CGRect] = []; for j in jobs { let w = ((j.w + j.font.edge * 2) * k).rounded(.up), h = ((j.up + j.down) * k).rounded(.up); if x + w + pad > CGFloat(width) { x = pad; y += row + pad; row = 0 }; spots.append(CGRect(x: x, y: y, width: w, height: h)); x += w + pad; row = max(row, h) }; let height = max(64, Int(y + row + pad))
            var tex: MTLTexture?; if !jobs.isEmpty, height < 8192, let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { g.setFillColor(gray: 0, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: width, height: height)); g.setShouldSmoothFonts(false)
                for (j, r) in zip(jobs, spots) { let a: [CFString: Any] = [kCTFontAttributeName: j.font, kCTKernAttributeName: j.tight, kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)]; g.saveGState(); g.translateBy(x: r.minX + j.font.edge * k, y: CGFloat(height) - r.maxY + j.down * k); g.scaleBy(x: k, y: k); g.textPosition = .zero; CTLineDraw(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, j.word as CFString, a as CFDictionary)), g); g.restoreGState() }
                if let d = Reverie.device, let data = g.data { let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: true); e.usage = .shaderRead; tex = d.makeTexture(descriptor: e); tex?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width); if let tex { Projector.mips(tex) } } }
            atlas = tex; let tw = Float(width), th = Float(height)
            all = zip(jobs, spots).enumerated().map { i, p in let (j, r) = p, w = r.width / k, h = r.height / k, x = j.x - j.font.edge + w / 2, y = j.y - j.up + h / 2; return Word(cell: Cell(at: SIMD4(Float(x), Float(y), Float(w / 2), Float(h / 2)), uv: SIMD4(Float(r.minX) / tw, Float(r.minY) / th, Float(r.width) / tw, Float(r.height) / th), look: SIMD4(0, 1, 1, 0), own: SIMD4(j.grey, j.grey, j.grey, 1)), from: j.from, to: j.to, way: Double(x) - z.x / 2, small: j.small) } + arts
        }
        /// The words as they are at one moment. They come from far behind the focus, one after the other, and all leave together towards you.
        func cells(_ c: Splice.Cut, _ t: Double, _ since: Double?, _ H: Double) -> [Cell] { let calm = Motion.calm
            var dark: [Cell] = []; let lit: [Cell] = all.compactMap { w in let long = w.cell.look.w > 0.5 ? 1.05 : 0.85; guard t > w.from, t < w.to + 0.5 else { return nil }; let x = min(1, (t - w.from) / long), come = 1 - pow(1 - x, 3.2); var go = w.to.isFinite ? Projector.ramp(-0.05, 0.5, t - w.to) : 0; if let since { go = max(go, Projector.ramp(0, 0.6, since)) }
                var q = w.cell; let far = 1 - come; q.look.x = Float(calm ? 0 : (0.062 * far + 0.075 * go) * H * (w.small || w.cell.look.w > 0.5 && w.to.isFinite && w.cell.at.z < 40 ? 0.30 : 1)); q.look.y = Float(min(1, x * (calm ? 2 : 3.2)) * (1 - go) * (1 - go)); let k = calm ? 1 : 1 - 0.09 * far + 0.10 * go + 0.004 * min(6, t - w.from); q.look.z = Float(k); if w.cell.look.w < 0.5 || w.to.isFinite { q.at.x += Float(w.way * (k - 1)); q.at.y += Float((Double(q.at.y) - H / 2) * (k - 1)) }; if w.small, q.look.w < 0.5 { var d = q; d.own = SIMD4(0, 0, 0, 1); d.look.x += 0.20 * q.at.w + 2; d.look.y *= 0.72; dark.append(d) }; return q }; return dark + lit }
    }
    /// A name in dark blue or dark red can't be read in front of a film.
    static func dim(_ i: CGImage) -> Bool { let n = 48; var p = [UInt8](repeating: 0, count: n * n * 4); guard let c = CGContext(data: &p, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }; c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n)); var l = 0.0, a = 0.0; for k in stride(from: 0, to: p.count, by: 4) { l += 0.2126 * Double(p[k]) + 0.7152 * Double(p[k + 1]) + 0.0722 * Double(p[k + 2]); a += Double(p[k + 3]) }; return a > 0 && l / a < 0.36 }
    static func mips(_ t: MTLTexture) { guard let b = shared.line?.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() else { return }; e.generateMipmaps(for: t); e.endEncoding(); b.commit() }
    /// The name of the film and the signs of the places that are quoted, side by side in one picture. `true`: a sign, with soft corners like an app.
    static func board(_ l: [(CGImage, Bool)]) -> (MTLTexture?, [SIMD4<Float>]) { guard !l.isEmpty else { return (nil, []) }; let gap = 40; let sizes = l.map { i, sign -> (Int, Int) in let k = min(1, (sign ? 192.0 : 1400.0) / Double(max(i.width, i.height))); return (max(1, Int(Double(i.width) * k)), max(1, Int(Double(i.height) * k))) }, w = sizes.reduce(0) { $0 + $1.0 + gap * 2 }, h = (sizes.map(\.1).max() ?? 1) + gap * 2
        guard l.count > 1, w < 8192, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return (mipped(l[0].0, 1400), [SIMD4(0, 0, 1, 1)]) }
        c.interpolationQuality = .high; var x = 0, uv: [SIMD4<Float>] = []; for (p, z) in zip(l, sizes) { x += gap; let r = CGRect(x: x, y: h - gap - z.1, width: z.0, height: z.1); c.saveGState(); if p.1 { c.addPath(CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.height * 0.225, transform: nil)); c.clip() }; c.draw(p.0, in: r); c.restoreGState(); uv.append(SIMD4(Float(x) / Float(w), Float(gap) / Float(h), Float(z.0) / Float(w), Float(z.1) / Float(h))); x += z.0 + gap }
        return (c.makeImage().flatMap { mipped($0, 8192) }, uv) }
    static func mipped(_ i: CGImage, _ most: Int) -> MTLTexture? { let k = min(1, Double(most) / Double(max(i.width, i.height))), w = max(1, Int(Double(i.width) * k)), h = max(1, Int(Double(i.height) * k)); var px = [UInt8](repeating: 0, count: w * h * 4); guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }; c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: true); d.usage = .shaderRead; guard let t = Reverie.device?.makeTexture(descriptor: d) else { return nil }; t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 4); mips(t); return t }
}
private extension CTFont { var edge: CGFloat { CTFontGetSize(self) * 0.08 } }
