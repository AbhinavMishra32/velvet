import AVFoundation
import SwiftUI

/// A real spring: it keeps its speed when its goal changes, so nothing ever starts or stops with a jolt.
struct Coil { var x: Float = 0, v: Float = 0
    /// A critically damped spring, solved exactly instead of in small steps: the same curve at any frame rate, no bounce, and a long soft end. A new goal never changes the speed at once.
    mutating func ease(_ to: Float, _ response: Float, _ dt: Float) { let w = 2 * Float.pi / response, d = x - to, e = exp(-w * dt), k = (v + w * d) * dt; x = to + (d + k) * e; v = (v - w * k) * e }
    mutating func pull(_ to: Float, _ response: Float, _ damping: Float, _ dt: Float) { let w = 2 * Float.pi / max(0.08, response), h = dt / 4; for _ in 0..<4 { v += (w * w * (to - x) - 2 * damping * w * v) * h; x += v * h } } }

/// When the film has to travel somewhere, the picture itself tells it. Everything moves along the real depth of the scene:
///  ring: the focus ring of one camera. It turns away from the distance towards you, on past the nearest thing until neither scene can be told from the other, and back again · come: at the far end of that turn the old place becomes the new one · pass: the sheen, a quiet band of light that glides from the front into the depth while the film loads · dawn: the film taking over.
/// When the film is ready sooner, everything only moves faster from where it is. It never makes anyone wait.
final class Sky {
    var on = false, dry = false, done = false, at = Date.distantPast, born = Date(), came = Date.distantPast, left = Date.distantPast, hop = false, nip = false; private(set) var from: Vista?, to: Vista?, over = true
    private var ring = Coil(), goal = Coil(), dawn = Coil(), glow = Coil(), pass: Float = 0, puller = Hand(), come: Float = 0
    private var fall: Float?                      // the walk back into focus
    static let rest: Float = 0.452                // where the ring stands when exactly the nearest thing is sharp
    static func at(_ x: Float) -> Float { let beyond = max(0, (x - 0.42) / 0.58); return -0.1 + 2.25 * x + 11.75 * beyond * beyond }
    static func ring(_ f: Float) -> Float { var a: Float = 0, b: Float = 0.6; for _ in 0..<14 { let m = (a + b) / 2; if at(m) < f { a = m } else { b = m } }; return b }
    /// What there is to look at in a scene, as places of the ring. `last` is where the focus comes to rest. `first` is a face with something clearly in front of it: there it lingers on its way.
    static func stops(_ s: Depth.Scale?) -> (first: Float?, last: Float) { func on(_ z: Float) -> Float { ring(min(0.965, max(0.2, z + 0.02))) }; guard let f = s?.face else { return (nil, rest) }; guard let a = s?.front else { return (nil, on(f)) }; return (on(f), on(a)) }
    /// A hand on the focus ring. A spring starts at once and a steady walk never breathes: neither is how somebody pulls focus. A hand knows where it is going. It sets out slowly, is quickest on the way and comes in softly on its mark, stays a beat, and moves on to the next one. The farther apart two marks lie, the longer it takes.
    struct Hand {
        var x: Float; private var v: Float = 0, mark: (Float?, Float)?
        init(_ x: Float = 0) { self.x = x }
        /// One movement, which never halts on its way: it only takes its time where there is something to see, and eases into and out of that. It stands still in one case alone, on the last mark while the new place still loads.
        /// `slow`: how much time it takes itself. `hold`: how long it dwells on the last mark as it passes. `ready`: it may go past it. `drop`: how slowly it goes on from there, to `end`.
        mutating func pull(_ dt: Float, _ s: (first: Float?, last: Float), slow: Float, hold: Float, ready: Bool, drop: Float, end: Float) -> Float {
            let k = min(1, dt * 2.5), was = mark ?? (s.first, s.last), last = was.1 + (s.last - was.1) * k, first = s.first.map { f in (was.0 ?? f) + (f - (was.0 ?? f)) * k }; mark = (first, last)   // it follows a face that moves
            func near(_ m: Float, _ w: Float) -> Float { let d = (x - m) / w; return exp(-d * d) }
            let over = min(1, max(0, (x - last) / 0.15)), base = 0.30 / slow * (1 - over) + 0.58 / drop * over
            let dwell = 1 - 1 / (1 + 4.5 * hold), see = max(dwell * near(last - 0.05, 0.12), first.map { last - $0 > 0.03 ? 0.5 * dwell * near($0, 0.07) : 0 } ?? 0)
            let to = ready ? end : last, left = to - x, want = left <= 0 ? 0 : min(base * (1 - see), left * 2.6 / max(0.5, slow))
            v += (want - v) * (1 - exp(-dt / (0.28 * max(0.5, slow)))); x += v * dt; if x > to, v > 0, left > 0 { x = to; v = 0 }
            return x }
    }
    private var hand = Coil()                     // how much the depth moves: not at all while a scene waits, only once the change has begun
    private var air = Coil(), breath: Float = 0   // how much the waiting blur breathes, and where in the breath it is
    private var sway = SIMD4<Float>(1, 0, 0, 1), tempo: Float = 1, count = -1   // no two passes of the light are quite the same
    private func vary() { guard Int(pass) != count else { return }; count = Int(pass); sway = SIMD4(Float.random(in: 0...1) < 0.35 ? -sway.x : sway.x, .random(in: -0.10...0.10), .random(in: -0.16...0.16), .random(in: 0.92...1.18)); tempo = .random(in: 0.88...1.12) }   // it only changes while the light is outside the picture
    private var lit = false                       // whether the light has set out. It lets the focus travel first
    private var last: Float = 0                   // the light's closing pass, 0 to 1
    static let sigh: Float = 6.4                  // seconds for one breath
    var back = false       // out of the film, into its page: the light comes from the distance towards you
    var haste: Float = 1   // a film that starts takes less time over it than a far jump
    static let speed: Float = 1.12, loop: Float = 3.4, span = log(Float(15))   // speed: how fast the whole journey runs, the one place to change it · seconds for one pass of the sheen, and how far the ring turns
    var gone: Date { left }
    /// How far the new scene has taken over
    private var here: Float { come * come * (3 - 2 * come) }
    /// Where the lens is focused, in distances of the scene: 0 is the farthest thing, 1 the nearest, beyond that everything is out of focus. The eye judges blur by how many times larger it gets, so equal turns of the ring multiply it
    var focus: Float {
        let x = max(0, ring.x)
        if hop || nip { return exp(x * Self.span) - 1.1 }
        // Spend the first half of the throw inside the measured scene.
        // Beyond the foreground the blur grows rapidly to hide the dissolve.
        return Self.at(x)
    }
    /// So far out of focus that the player can change without anyone seeing it
    var heavy: Bool { hop || come > 0 || ring.x > 0.66 }
    private func anew() { come = 0 }
    func turn(_ x: Bool, _ now: Date = Date(), way w: Float = 1) { guard x != on else { return }; on = x
        if x { if over { anew(); ring = Coil(); goal = Coil(); glow = Coil(); air = Coil(); hand = Coil(); breath = 0; pass = 0; count = -1; last = 0; lit = false; puller = Hand(); born = now; to = nil; from = nil; at = now } else { puller = Hand(min(0.8, max(0, ring.x))); last = 0 }; came = now; dawn = Coil(); over = false } else { left = now } }
    /// A sharper picture of the same place takes over without a seam, because both are still out of focus. Another place starts anew.
    func see(from a: Vista?, to v: Vista?, _ now: Date = Date()) { if nip { if let a, a !== from { from = a; if to != nil { to = nil; come = 0 } }; if let v, v !== to { to = v }; return }; if from == nil || ring.x < 0.03 { from = a ?? from }; guard v !== to else { return }; if v == nil { if let o = to, come > 0.5 { from = o }; anew() }; if let o = to, let v, come > 0 { if o.part < 1 { return }; v.before = o; v.part = 0 }; to = v }
    /// Once everything is sharp, the film itself is drawn.
    var settled: Bool { !on && ring.x < 0.003 && come >= 1 }
    /// A few seconds left or right, inside what is in memory: a clean cut, nothing goes out of focus. The old picture stands until the new one is there, a few hundredths of a second later, and the film is already running. `joined`: macOS plays it by now, so nothing is needed any more.
    private func blink(_ dt: Float, _ now: Date, _ joined: Bool, _ thin: Bool) -> Beam {
        if to != nil { come = 1 }; ring.ease(0, 0.1, dt); if !on, joined, ring.x < 0.004, come >= 1 || now.timeIntervalSince(left) > 1.5 { over = true }
        var b = Beam(); b.time = Float(now.timeIntervalSince(born)); b.had = from == nil ? 0 : 1; b.here = to == nil ? 0 : here; b.focus = focus; return b
    }
    /// The film ran out of data by itself. Its picture stays as sharp as it was, and only the light moves: one slow band after the other. When the film goes on, the band that is on its way is finished over the running picture.
    private func glide(_ dt: Float, _ now: Date) -> Beam {
        if on { done = false }; vary(); let next = pass + dt / (5.6 * tempo); if !on, Int(next) > Int(pass) { done = true }; if !done { pass = next }; glow.ease(done ? 0 : 0.85, 1.1, dt); if !on, done && glow.x < 0.01 || now.timeIntervalSince(left) > 8 { over = true }
        var b = Beam(); b.time = Float(now.timeIntervalSince(born)); b.had = from == nil ? 0 : 1; b.focus = -0.1; b.pass = pass.truncatingRemainder(dividingBy: 1); b.glow = min(1, max(0, glow.x)); b.sway = sway; return b
    }
    func step(_ now: Date, _ fill: Double, film: Bool = true, slow: Bool = false, clear: Bool = true, thin: Bool = false, met: Bool = false) -> Beam {   // film: its own frames can be drawn by now. met: the new place is loaded and only waits to be shown
        if dry { let d = Float(min(0.1, max(0, now.timeIntervalSince(at)))); at = now; return glide(d, now) }
        let dt = Float(min(0.1, max(0, now.timeIntervalSince(at)))) * (hop || nip ? 1 : Self.speed * haste), waited = Float(now.timeIntervalSince(came)); at = now; if nip { return blink(dt, now, film && clear, thin) }
        if let to, to.before != nil { to.part = min(1, to.part + dt / (hop ? 0.25 : 0.9)); if to.part >= 1 { to.before = nil } }
        var aim: Float = 0, pace: Float; let gentle = !hop && haste == 1   // inside a film: you see it leave focus and find it again, only the deep blur between is quick
        func change(_ t: Float) { if ring.x > (hop ? 0.3 : 0.72) || come > 0 { come = min(1, come + dt / t) } }
        // Everything is sharp, and the focus comes towards you: the background goes first, then each thing in front of it, and what is nearest last. That is the last look at the scene you leave. There it stays for as long as the new place needs to load, and it stands quite still. Only when everything is there does it let go and drop into the deep blur. Where nothing has to load it still rests for a beat
        let all = Self.stops(from?.scale), stop = all.last
        func walk(_ ready: Bool, _ end: Float) -> Float { puller.pull(dt, all, slow: (ready ? 1.3 : 1.7) * (gentle ? 0.9 : 1), hold: self.back ? 0.55 : 0.45, ready: ready, drop: gentle ? 2.1 : 2.7, end: end) }
        if on { fall = nil
            if hop { if to != nil { change(0.2); aim = 0.55; pace = 0.45 } else { aim = 0.4; pace = 0.42 } }
            else { let go = come > 0 || to?.exact == true || met; if go, to != nil { change(2.3) }; aim = walk(go, come < 1 ? 1 : 0.8); pace = aim < 0.5 ? 0.42 : 1.55 }   // the old scene plays on all the while
        } else {
            let s = Float(now.timeIntervalSince(left)), back = come > (hop ? 0.55 : 0.65) && to?.exact == true && !slow; if to != nil { change(hop ? 0.16 : 2.3) }
            aim = back ? 0 : hop ? 0.55 : walk(true, 1); pace = back ? (hop ? 0.7 : 2.3) : hop ? 0.4 : aim < 0.5 ? 0.42 : 1.55
            if back, !hop { let f = fall ?? goal.x, q = min(1, max(0, (f - 0.40) / 0.35)); fall = max(0, f - dt * (gentle ? 1.5 : 1) * (0.20 * q + (1 - q) * 0.75 * max(0.10, f))); aim = fall!; pace = 0.6 } else { fall = nil }   // it walks back too: a spring alone would coast through the sharp part. At the end it lands on its mark, as a focus puller does, and doesn't creep up to it
            let lost = to?.exact != true && s > (hop ? 0.18 : 1.2);            if film && (lost || settled || s > (hop ? 2 : 13)) || s > 14 { dawn.pull(1.06, hop ? 0.2 : 0.3, 1, dt); if dawn.x >= 1, clear || s > 15 { over = true } }
        }
        // Slow the lens through the subject, leaving the deep blend on its own clock.
        let led = !hop && fall == nil && aim == puller.x
        if !hop, !led, fall == nil, aim == 0 || aim >= 0.5 {
            let zone = min(1, max(0, (0.60 - ring.x) / 0.25))
            pace *= 1 + (aim == 0 ? 1.0 : 0.55) * zone * zone * (3 - 2 * zone)
        }
        goal.ease(aim, led ? 0.14 : hop || fall != nil ? 0.22 : 0.45, dt); ring.ease(goal.x, led ? 0.20 : pace, dt)   // where the hand leads, the springs only follow it. Elsewhere the goal glides too, so even the push on the spring never starts or stops at once
        // A moving focus and a moving light at once look like a filter. So the light waits while the focus goes from one thing to the next, comes up as it settles on the last one, and is still there when that lets go
        if hop || come > 0 || ring.x > stop - 0.25 * (stop - min(stop, all.first ?? 0)) { lit = true }
        vary(); let next = lit ? pass + dt / (Self.loop * tempo * (pass < 1 && on ? 0.8 : 1)) : pass, end = !on && Int(next) > Int(pass); if !end { pass = next }; glow.pull(!lit || hop || end || ring.x > (pass < 1 ? 0.7 : 0.6) ? 0 : 1, pass < 0.5 ? 0.4 : 0.6, 1, dt)   // a pass that has begun is finished, also when the film is there
        // Where it has to wait fully out of focus, the blur breathes: it opens and closes a little, slowly. Only the last, softest step of it moves: the lens before it stays exactly as it is, otherwise lamps would jump
        let real = dt / (hop ? 1 : Self.speed * haste), waits = !Motion.calm && aim > 0.5 && ring.x > 0.5 && waited > 1.2
        air.ease(waits ? 1 : 0, waits ? 3.2 : 1.1, real); breath = waits || air.x > 0.01 ? breath + real / Self.sigh : 0; let sigh = min(1, max(0, air.x)) * sin(2 * .pi * breath)
        var b = Beam(); b.pass = pass.truncatingRemainder(dividingBy: 1); b.glow = min(1, max(0, glow.x)); b.time = Float(now.timeIntervalSince(born)); b.had = from == nil ? 0 : 1; b.here = to == nil ? 0 : here; b.focus = focus; b.breath = sigh; b.sway = sway
        hand.ease(on && come == 0 && aim < 0.5 ? 0 : 1, 0.8, dt)
        if !hop, !Motion.calm { let t = b.time; b.slideA = 0.6 * sin(0.83 * t + 0.4) + 0.3 * sin(1.9 * t + 1.3) + 0.1 * sin(4.1 * t); b.slideB = 0.6 * sin(0.71 * t + 2) + 0.3 * sin(2.3 * t) + 0.1 * sin(3.7 * t + 1); b.slideA *= hand.x; b.slideB *= hand.x }   // a hand that tries to hold still
        if !hop && !on && to?.exact == true && come > 0.5 && !slow {
            if back {   // out of the distance, together with the page
                let progress = min(1, max(0, 1 - ring.x / 0.74)); b.pass = 0.84 - 0.76 * progress; b.glow = 0.95 * sin(.pi * progress) * (2 * come - 1)
            } else {   // the light opened the change, and it closes it: it passes through the new picture while that comes into focus. The lens itself carries it, so it is strongest in the soft picture, and only a last glimmer trails off as everything turns sharp. Focus comes back in equal parts, not in equal steps, hence the logarithm: to the eye the light moves evenly
                let k = come >= 0.85 ? min(1, max(0, log(0.5 / max(0.001, ring.x)) / log(Float(0.5 / 0.035)))) : 0
                if last == 0, k > 0 { count = -1; vary() }; last = max(last, min(k, last + dt / 1.1))   // never faster than the eye can follow
                func soft(_ a: Float, _ z: Float) -> Float { let k = min(1, max(0, (last - a) / (z - a))); return k * k * (3 - 2 * k) }
                b.pass = last > 0 ? 0.05 + 0.90 * last : b.pass; b.glow = last > 0 ? soft(0, 0.2) * (1 - soft(0.45, 1)) : b.glow * min(1, max(0, (ring.x - 0.5) / 0.2)); b.sway = sway
            }
        }
        b.dawn = min(1, dawn.x); return b
    }
    var sharp: Bool { come >= 1 && ring.x < 0.002 }
    func clear() { from = nil; to = nil; over = true; on = false }
    /// The picture exactly as the film shows it, for measuring that both have the same brightness.
    static var still: Beam { var b = Beam(); b.here = 1; b.focus = -0.1; return b }
}

/// Tests only: draws each frame a second time out of sight and says which ones differ most from the one before, and what had changed.
final class Jumps { static let on = ProcessInfo.processInfo.environment["TEST_JUMPS"] != nil, shared = Jumps(); private var sheet: MTLTexture?, last: [Float] = [], was = "", all: [(Double, Float, String)] = [], prior = (0.0, Float(0)), line: [String] = []; private let t0 = CACurrentMediaTime()
    func note(_ b: Beam, _ from: Vista?, _ to: Vista?, _ live: [MTLTexture?], _ on: Bool, _ film: Double) {
        let m = Lamp.shared; if sheet == nil { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 960, height: 400, mipmapped: true); d.usage = [.renderTarget, .shaderRead]; sheet = m.device.makeTexture(descriptor: d) }
        guard let sheet, let c = m.queue.makeCommandBuffer(), let o = m.device.makeBuffer(length: 30 * 12 * 8, options: .storageModeShared) else { return }; var b = b; b.size = SIMD2(960, 400); b.frame = SIMD4(0, 0, 960, 400); m.draw(sheet, b, from: from, to: to, live: live, in: c)
        if let e = c.makeBlitCommandEncoder() { e.generateMipmaps(for: sheet); e.copy(from: sheet, sourceSlice: 0, sourceLevel: 5, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 30, height: 12, depth: 1), to: o, destinationOffset: 0, destinationBytesPerRow: 240, destinationBytesPerImage: 240 * 12); e.endEncoding() }
        func id(_ x: AnyObject?) -> String { x.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue) % 9973) } ?? "-" }; let at = CACurrentMediaTime() - t0, now = "from \(id(from)) to \(id(to)) depths \(id(from?.depth)) \(id(to?.depth)) live \(live[0] != nil) \(live[1] != nil) lens \(b.focus < 6)", said = String(format: "focus %.2f here %.2f breath %.2f room %.2f glow %.2f on %@", b.focus, b.here, b.breath, b.room, b.glow, on ? "yes" : "no") + String(format: ", %.0f ms after here %.2f", (at - prior.0) * 1000, prior.1); prior = (at, b.here); let mid = to?.mean ?? -1, old = from?.mean ?? -1, part = to?.part ?? -1, before = to?.before != nil
        c.addCompletedHandler { _ in let p = o.contents().assumingMemoryBound(to: Float16.self), g = (0..<30 * 12 * 4).map { Float(p[$0]) }; DispatchQueue.main.async { [self] in if !last.isEmpty { let light = g.enumerated().filter { $0.0 % 4 == 1 }.map(\.1).reduce(0, +) / 360; line.append(String(format: "%.2f light %.2f film %.2f focus %.1f here %.2f old %.2f new %.2f part %.2f %@ live %@", at, light, film, b.focus, b.here, old, mid, part, before ? "blending" : "", live[1] == nil ? "no" : "yes")); let d = zip(g, last).map { abs($0 - $1) }, k = d.indices.max { d[$0] < d[$1] } ?? 0; all.append((at, d[k], said + String(format: ", column %d row %d colour %d from %.3f to %.3f, %d cells moved", k / 4 % 30, k / 120, k % 4, last[k], g[k], d.filter { $0 > 0.1 }.count) + (now != was ? " | CHANGED " + was + " -> " + now : ""))) }; last = g; was = now } }; c.commit()
    }
    func tell() { if let k = all.indices.max(by: { all[$0].1 < all[$1].1 }) { for i in stride(from: max(0, k - 40), to: min(line.count, k + 12), by: 3) { print("LINE", line[i]) } }; let m = all.map(\.1).sorted(); guard m.count > 9 else { return }; print(String(format: "JUMPS %d frames, usually %.4f, 95%% under %.4f", m.count, m[m.count / 2], m[m.count * 95 / 100])); for x in all.sorted(by: { $0.1 > $1.1 }).prefix(14).sorted(by: { $0.0 < $1.0 }) { print(String(format: "JUMP %.4f at %.2f: ", x.1, x.0) + x.2) }; print("STEPS " + stride(from: 0, to: all.count, by: 30).map { String(format: "%.1f:%.4f", all[$0].0, all[$0..<min(all.count, $0 + 30)].map(\.1).max() ?? 0) }.joined(separator: " ")) }
}

struct LightView: NSViewRepresentable {
    let net: Signal; let on: Bool, crop: Double, hdr: Bool, high: Bool
    final class Pane: NSView {
        let sky = Sky(), metal = CAMetalLayer(); weak var net: Signal?; var crop = 0.0, hdr = true, own = true, room = Coil(), link: CADisplayLink?, shown = [false, false], soon = Lookout(), at = CMTime.zero, drawn: CIImage?, scene: Vista?, rested = false, moving = false, aim = -1, taken = 0, mapped = 0, flying = 0,   // moving: a short skip shows the running film again
            seen: [(Double, Double)] = [], cost: [Double] = []; static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; metal.device = Lamp.shared.device; metal.pixelFormat = .rgba16Float; metal.colorspace = Lamp.space; metal.edrMetadata = .hdr10(minLuminance: 0.005, maxLuminance: 1000, opticalOutputScale: 203); metal.isOpaque = false; metal.framebufferOnly = true; metal.maximumDrawableCount = 3; metal.isHidden = true; layer?.addSublayer(metal) }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); let live = net.map({ n in MainActor.assumeIsolated { n.was != nil } }) == true ? window?.contentView?.bounds.size ?? bounds.size : bounds.size, area = bounds.insetBy(dx: min(0, (bounds.width - live.width) / 2), dy: min(0, (bounds.height - live.height) / 2)); metal.frame = area   // on the way into a film of another shape the window is still the larger one for a moment
            let s = min(window?.backingScaleFactor ?? 2, CGFloat(Lamp.wide) / max(area.width, 1)); metal.contentsScale = s; let z = CGSize(width: max(1, area.width * s), height: max(1, area.height * s)); if metal.drawableSize != z { metal.drawableSize = z }; CATransaction.commit() }
        func set(_ on: Bool, _ film: Bool, _ high: Bool) { let wide = film || high; if film != own { own = film; metal.edrMetadata = film ? .hdr10(minLuminance: 0.005, maxLuminance: 1000, opticalOutputScale: 203) : nil }; if wide != hdr || metal.preferredDynamicRange != (wide ? .high : .standard) { hdr = wide; metal.preferredDynamicRange = wide ? .high : .standard }; if on { let glide = net.map { n in MainActor.assumeIsolated { n.dry && n.lamp } } ?? false; if sky.on, sky.dry, !glide { sky.came = Date(); sky.hop = net.map { n in MainActor.assumeIsolated { n.hop } } ?? false; sky.haste = 1; sky.back = false }; sky.dry = glide; if let net { MainActor.assumeIsolated { net.gliding = glide } }; let nip = net.map { n in MainActor.assumeIsolated { n.blink } } ?? false; if !sky.on || nip != sky.nip { sky.hop = net.map { n in MainActor.assumeIsolated { n.hop } } ?? false; sky.nip = nip; sky.back = net.map { n in MainActor.assumeIsolated { n.back } } ?? false; sky.haste = sky.back ? 1.8 : net.map { n in MainActor.assumeIsolated { n.start } } ?? false ? 1.6 : 1 } }; sky.turn(on, way: net.map { n in MainActor.assumeIsolated { n.way } } ?? 1); if on, link == nil { layout(); let l = displayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); l.add(to: .main, forMode: .common); link = l } }
        override func viewDidMoveToWindow() { if window == nil { rest() } }
        private func rest() { if Self.told, let a = seen.first { print("shown speed, every 0.1 s: " + stride(from: 0.0, to: (seen.last!.0 - a.0), by: 0.1).map { t in let x = seen.last { $0.0 - a.0 <= t }!, y = seen.last { $0.0 - a.0 <= t + 0.1 }!; return String(format: "%.0f", (y.1 - x.1) * 1000) }.joined(separator: " ") + String(format: " (100 is normal), first picture at %.2f s", a.1)); seen = []; print("trailer depth read \(mapped) times"); mapped = 0; Depth.shared.tell(); let t = cost.sorted(); cost = []; if !t.isEmpty { print(String(format: "light: %d frames, usually %.1f ms, nearly all under %.1f ms, slowest %.1f ms", t.count, t[t.count / 2], t[t.count * 95 / 100], t.last!)) } }; link?.invalidate(); link = nil; metal.isHidden = true; if Self.told { print("pictures with their own distances: " + soon.told) }; soon = Lookout(); aim = -1; sky.clear(); sky.dry = false; shown = [false, false]; drawn = nil; scene = nil; moving = false; Lamp.shared.rest(); if let net { MainActor.assumeIsolated { net.left = nil; net.ahead = nil; net.start = false; net.back = false; net.old = nil; if net.was != nil { net.was = nil; net.will = nil; needsLayout = true }; taken = 0; Swell.shared.end(); net.ease(); net.lit = false; net.gliding = false } } }   // the pictures are large, so they never stay
        @objc func tick() { MainActor.assumeIsolated { let t0 = CACurrentMediaTime(); var t1 = t0; defer { if Self.told { let t2 = CACurrentMediaTime(); if t2 - t0 > 0.010 { print(String(format: "   slow frame: %.0f ms, %.0f of them waiting for a drawable, ring %.2f", (t2 - t0) * 1000, (t1 - t0) * 1000, sky.focus)) } } }
            guard let net, bounds.width > 1 else { return }; if net.back, net.landed { return rest() }; var b: Beam, from: Vista?, to: Vista?; let s0 = sky.on ? 0 : Date().timeIntervalSince(sky.gone)
            if let p = net.pin { b = Sky.still; b.veil = net.veil; to = p } else { sky.see(from: net.left, to: net.ahead); b = sky.step(Date(timeIntervalSinceNow: max(0, (link?.targetTimestamp ?? 0) - CACurrentMediaTime())), net.fill, film: !net.back && (shown[1] || net.live == nil || sky.to?.exact != true && s0 > 0.4), slow: net.slow, clear: s0 < 0.1 || net.shows, thin: net.relay?.thin == true && !moving && Date().timeIntervalSince(sky.came) < 0.9, met: net.met); net.heavy = sky.heavy; net.focus = b.focus; net.turned = b.here; if net.start || net.back { Swell.shared.follow(b.focus, b.here) }; if sky.over { return rest() }; from = sky.from; to = sky.to }; if !sky.on, from == nil && to == nil { return rest() }
            if sky.nip, sky.sharp, rested, to != nil, scene === from { let h = CACurrentMediaTime() + 0.012; if net.joined || net.relay == nil ? !(net.live?.hasNewPixelBuffer(forItemTime: CMTime(seconds: net.clock?() ?? 0, preferredTimescale: 60000)) ?? true) : net.relay?.frame(net.relay?.now(h)) === drawn { return } }   // sharp again: only a new picture of the film is worth drawing
            rested = sky.nip && sky.sharp; guard from != nil || to != nil, Lamp.shared.scene != nil, flying < 2, let d = metal.nextDrawable(), let c = Lamp.shared.queue.makeCommandBuffer() else { return }; t1 = CACurrentMediaTime()
            // Both ends of the journey are the running film itself, taken for the very moment this frame is shown
            net.lit = true; var live: [MTLTexture?] = [nil, nil]; if sky.nip {   // the new scene runs from its first picture on: out of memory, and then from macOS, both in step
                if scene !== from { scene = from; shown[1] = false; drawn = nil; moving = false }; let h = link?.targetTimestamp ?? CACurrentMediaTime()
                if to != nil, net.joined || net.relay == nil, let o = net.live, let t = net.clock.map({ CMTime(seconds: $0() + max(0, h - CACurrentMediaTime()) * 0.5, preferredTimescale: 60000) }), let p = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &at) { shown[1] = Lamp.shared.film(p, 1, in: c) != nil; moving = true; if Self.told { seen.append((CACurrentMediaTime(), at.seconds)) } }
                else if to != nil, let i = net.relay?.frame(net.relay?.now(h)), i !== drawn { drawn = i; shown[1] = Lamp.shared.film(i, 1, in: c) != nil }
                live[1] = shown[1] ? Lamp.shared.last(1) : nil } else { do { let k = net.pin != nil ? 1 : sky.dry ? 0 : net.back ? (from != nil ? 0 : -1) : !sky.on ? (to?.exact == true ? 1 : -1) : net.running && !net.start && from != nil ? 0 : -1
                if k >= 0, let o = net.live, let l = link { let t = net.clock.map { CMTime(seconds: $0() + max(0, l.targetTimestamp - CACurrentMediaTime()) * 0.5, preferredTimescale: 60000) } ?? o.itemTime(forHostTime: l.targetTimestamp); let v = k == 0 ? from : to
                    if net.pin == nil, !sky.settled, let v { if aim != k { aim = k; soon.clear() }; if let i = soon.next(o, now: t.seconds, at: { CMTimeAdd(t, CMTime(seconds: $0, preferredTimescale: 60000)) }, scale: v.scale, make: { Dolby.picture($0) }) { at = t; if Self.told, k == 1 { seen.append((CACurrentMediaTime(), at.seconds)) }; shown[k] = Lamp.shared.film(i, k, in: c) != nil }; if let d = soon.depth { v.depth = d; v.scale = soon.known ?? v.scale } }
                    else if !shown[k] || o.hasNewPixelBuffer(forItemTime: t), let p = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &at) { if Self.told, k == 1 { seen.append((CACurrentMediaTime(), at.seconds)) }; shown[k] = Lamp.shared.film(p, k, in: c) != nil } }   // every picture of the film comes with its own distances, so the blur never lies beside what moves
                if net.start, from != nil, let i = net.old?.now, i.1 != taken { taken = i.1; shown[0] = Lamp.shared.film(i.0, 0, in: c) != nil; if Self.told { mapped += 1 } }
                if net.start, let v = from, let d = net.old?.depth { v.depth = d.0; v.scale = d.1 ?? v.scale }   // the trailer runs on, and each of its pictures has its own distances, like the film's
                if sky.on, k != 1 { shown[1] = false }; live = [0, 1].map { shown[$0] ? Lamp.shared.last($0) : nil } }; if sky.dry, !sky.on, live[0] == nil { return rest() } }   // never an old picture over the running film
            b.whole = net.pin != nil && net.veil == 0 ? 0 : live[1] != nil && (net.pin != nil || !sky.on) ? 2 : (sky.on || sky.dry) && from?.exact == true ? 1 : 0; b.own = net.pin != nil || sky.settled ? 1 : 0
            b.size = SIMD2(Float(metal.drawableSize.width), Float(metal.drawableSize.height)); let k = metal.contentsScale, a = net.aspect, hug = abs(bounds.width / bounds.height / a - 1) < 0.005, w = hug ? bounds.width : min(bounds.width, bounds.height * a), h = hug ? bounds.height : w / a
            b.frame = SIMD4(Float((bounds.midX - w / 2) * k), Float((bounds.midY - h / 2) * k), Float(w * k), Float(h * k)); b.aspect = Float(a); b.crop = Float(crop); b.calm = Motion.calm ? 1 : 0
            if let was = net.was {   // from one film into another: each scene fills the window as it is at this moment, whatever shape that has just now. In full screen each has its own place
                let live = window?.contentView?.bounds.size ?? bounds.size, full = window?.styleMask.contains(.fullScreen) == true, mid = CGPoint(x: metal.bounds.midX, y: metal.bounds.midY), new = net.will ?? (a, crop)
                func place(_ a: Double) -> SIMD4<Float> { let w = full ? min(live.width, live.height * a) : max(live.width, live.height * a), h = w / a; return SIMD4(Float((mid.x - w / 2) * k), Float((mid.y - h / 2) * k), Float(w * k), Float(h * k)) }
                b.frame = place(was.0); b.crop = Float(was.1); b.frameB = place(new.0); b.cropB = Float(new.1) }
            room.ease(hdr && net.pin == nil ? Float(min(1.6, max(0, (window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1) - 1))) : 0, 1.2, 1 / 60); b.room = net.pin == nil ? max(0, room.x) : 0   // the screen makes room for bright light in steps, the picture must not
            Lamp.shared.draw(d.texture, b, from: from, to: to, live: live, in: c); if Jumps.on { Jumps.shared.note(b, from, to, live, sky.on, at.seconds) }; c.present(d); flying += 1; c.addCompletedHandler { [weak self] _ in DispatchQueue.main.async { self?.flying -= 1 } }; if Self.told { c.addCompletedHandler { b in let t = (b.gpuEndTime - b.gpuStartTime) * 1000; DispatchQueue.main.async { [weak self] in self?.cost.append(t) } } }; c.commit(); if metal.isHidden { metal.isHidden = false }
        } }
    }
    func makeNSView(context: Context) -> Pane { let v = Pane(); v.net = net; return v }
    func updateNSView(_ v: Pane, context: Context) { v.net = net; v.crop = crop; v.set(on, hdr, high) }
}

struct Dawn: View {
    @ObservedObject var net: Signal; let crop: Double, hdr: Bool; var high = false   // hdr: the film itself is. high: the light may go above white on any film
    var body: some View { LightView(net: net, on: net.waiting && !net.dry || net.lamp || net.travelling || net.recall || net.blink, crop: crop, hdr: hdr, high: high).allowsHitTesting(false).accessibilityElement().accessibilityLabel(net.waiting || net.travelling || net.recall ? "Loading" : "") }
}
