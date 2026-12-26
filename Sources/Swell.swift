import AVFoundation
import MediaToolbox

/// The sound of one picture turning into another. Nothing in it is a recording: it is made on the spot out of what was just heard, the trailer on the way into a film and the film itself on the way back, and it follows the lens frame by frame.
///  grains: the old sound, stretched until it nearly stands still, wider and darker the farther the picture is out of focus · strings: a few notes found in that very sound, which ring on when it touches them · floor: a deep tone of the same key, which falls as the scenes change places · room: a space that opens and closes with the blur.
/// Whatever makes the picture wait makes the sound wait too, so the two never come apart.
final class Swell {
    static let shared = Swell(); private static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil || ProcessInfo.processInfo.environment["TEST_PART"] == "swell", test = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private let q = DispatchQueue(label: "swell", qos: .userInitiated), lock = NSLock(); private var engine: AVAudioEngine?, stopping: DispatchWorkItem?, play: Play?; private(set) var kept: [Float] = []   // kept: tests look at what would be heard

    /// A stretch of sound, made even in loudness, with the notes it is in.
    final class Stuff { let l: [Float], r: [Float], head: Int, notes: [Float], root: Float
        init?(_ a: [Float], _ b: [Float], _ rate: Double, home: Bool) {
            guard a.count == b.count, Double(a.count) > rate * 1.2 else { return nil }; let step = rate / 48000, n = Int(Double(a.count - 2) / step); var l = [Float](repeating: 0, count: n), r = l
            for i in 0..<n { let x = Double(i) * step, k = Int(x), f = Float(x - Double(k)); l[i] = a[k] + (a[k + 1] - a[k]) * f; r[i] = b[k] + (b[k + 1] - b[k]) * f }
            // Loudness in steps of a twentieth of a second. Quiet moments are brought up, silence stays silence
            let w = 2400, m = n / w; guard m > 12 else { return nil }; var e = (0..<m).map { k -> Float in var s: Float = 0; for i in k * w..<(k + 1) * w { s += l[i] * l[i] + r[i] * r[i] }; return (s / Float(2 * w)).squareRoot() }
            let top = e.sorted()[m * 9 / 10]; guard top > 0.0015, top.isFinite else { return nil }; for _ in 0..<2 { e = e.indices.map { (e[max(0, $0 - 2)] + e[max(0, $0 - 1)] + e[$0] + e[min(m - 1, $0 + 1)] + e[min(m - 1, $0 + 2)]) / 5 } }
            for i in 0..<n { let x = max(0, Float(i) / Float(w) - 0.5), k = min(m - 1, Int(x)), v = e[k] + (e[min(m - 1, k + 1)] - e[k]) * (x - Float(k)), g = 0.14 / max(v, top * 0.16); l[i] *= g; r[i] *= g }
            // The latest moment, unless there was next to nothing in it
            func strong(_ k: Int) -> Float { let s = max(0, k - 14)...k; return s.reduce(0) { $0 + e[$1] } / Float(s.count) }; let best = (14..<max(15, m)).max { strong($0) < strong($1) } ?? m - 1, end = strong(m - 1) > strong(min(best, m - 1)) * 0.3 ? m - 1 : min(best, m - 1); head = max(4800, end * w - (home ? 2400 : 72000))
            // Which notes are in it: every half tone from 65 to 1000 Hz, folded into one octave
            var mono = [Float](); mono.reserveCapacity(n / 4); let from = max(0, min(n - 192000, head - 96000)); for i in stride(from: from, to: min(n - 4, from + 192000), by: 4) { mono.append((l[i] + l[i + 1] + l[i + 2] + l[i + 3] + r[i] + r[i + 1] + r[i + 2] + r[i + 3]) / 8) }
            var c = [Float](repeating: 0, count: 12); for k in 36..<84 { let f = 440 * pow(2, (Float(k) - 69) / 12), z = 2 * cos(2 * Float.pi * f / 12000); var x: Float = 0, y: Float = 0; for (i, s) in mono.enumerated() { let h = 0.5 - 0.5 * cos(2 * Float.pi * Float(i) / Float(mono.count)), t = s * h + z * x - y; y = x; x = t }; c[k % 12] += max(0, x * x + y * y - z * x * y).squareRoot() }
            let k0 = c.indices.max { c[$0] < c[$1] }!, fits: [Float] = [0, 0.05, 0.3, 0.9, 0.9, 0.8, 0.05, 1.3, 0.6, 0.7, 0.6, 0.15]; var set = [0]; for d in (1..<12).sorted(by: { c[(k0 + $0) % 12] * fits[$0] > c[(k0 + $1) % 12] * fits[$1] }) where set.count < 4 && !set.contains(where: { abs($0 - d) < 2 || abs($0 - d) == 11 }) { set.append(d) }
            root = 440 * pow(2, (Float(k0 < 4 ? k0 + 12 : k0) + 24 - 69) / 12); let low = root; notes = set.flatMap { d in [4, 8, 16].map { low * Float($0) * pow(2, Float(d) / 12) } }.filter { $0 < 2600 }; self.l = l; self.r = r
        }
        /// Where nothing can be heard: breath in a room, in a quiet key.
        static let air: Stuff = { var s: UInt32 = 7, a = [Float](), b = a, x: Float = 0, y: Float = 0; for i in 0..<240000 { func n() -> Float { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return Float(s) / Float(UInt32.max) * 2 - 1 }; x += (n() - x) * 0.09; y += (n() - y) * 0.09; let t = Float(i) / 48000 * 2 * .pi, v = 0.10 * (sin(110 * t) + 0.7 * sin(164.81 * t) + 0.5 * sin(261.63 * t)); a.append(x * 0.5 + v); b.append(y * 0.5 + v) }; return Stuff(a, b, 48000, home: false)! }()
    }

    /// What sounds, sample by sample. Made ready beforehand: while it runs, nothing is allocated.
    final class Play { let s: Stuff, home: Bool; var blur: Float = 0, here: Float = 0, ended = false   // set by the picture
        private struct Grain { var on = false, at: Float = 0, step: Float = 1, age: Float = 0, long: Float = 1, l: Float = 0, r: Float = 0, high = false }
        private var up = SIMD2<Float>(), grains = [Grain](repeating: Grain(), count: 20), next: Float = 0, head: Float, b: Float = 0, h: Float = 0, age: Float = 0, gone: Float = 1, rng: UInt32 = 0x9E3779B9, fell: Float = -1, deep: Float = 0, lo = SIMD4<Float>(), fall: Float = 0
        private var y1: [SIMD2<Float>], y2: [SIMD2<Float>], co: [SIMD2<Float>], q: Float, lines: [[Float]], at = [Int](repeating: 0, count: 8), damp = [Float](repeating: 0, count: 8), out = [Float](repeating: 0, count: 8), dc = SIMD2<Float>(), was = SIMD2<Float>(); var over: Bool { ended && gone < 0.0006 }
        init(_ s: Stuff, home: Bool) { self.s = s; self.home = home; head = Float(s.head); q = exp(-1 / (48000 * 0.75)); let k = q; co = s.notes.map { SIMD2(2 * k * cos(2 * .pi * $0 * 0.9985 / 48000), 2 * k * cos(2 * .pi * $0 * 1.0015 / 48000)) }; y1 = .init(repeating: SIMD2(), count: s.notes.count); y2 = y1; lines = [1621, 1973, 2381, 2801, 3307, 3767, 4337, 4943].map { [Float](repeating: 0, count: $0) } }
        private func dice() -> Float { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return Float(rng >> 8) / 16777216 }
        func render(_ n: Int, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>) {
            let one: Float = 1 / 48000, count = Float(s.l.count) - 4; s.l.withUnsafeBufferPointer { sl in s.r.withUnsafeBufferPointer { sr in
            for i in 0..<n {
                b += (min(1, max(0, blur)) - b) * 0.00045; h += (min(1, max(0, here)) - h) * 0.00045; age += one; if ended { gone *= 0.999982 }   // the picture speaks 60 times a second, the sound listens in between
                let mid = 4 * h * (1 - h)
                // Grains. Time slows with the blur, down to a crawl
                head += home ? -(1 - 0.9 * b) * 0.8 : pow(1 - b, 1.6) * 0.9 + 0.02; head = min(count - 30000, max(9600, head)); next -= 1
                if next <= 0, gone > 0.05, let k = grains.firstIndex(where: { !$0.on }) { let long = (0.11 + 0.27 * b) * 48000, x = dice(), high = x < 0.30 * mid + (home ? 0.10 * b : 0), low = !high && x > 1 - (home ? 0.15 : 0.55) * b, step: Float = high ? 2 : low ? 0.5 : 1, p = (dice() * 2 - 1) * (0.15 + 0.75 * b), g: Float = high ? 0.42 : low ? 1.05 : 0.85
                    grains[k] = Grain(on: true, at: min(count - long * step - 4, max(long * step + 4, head - dice() * (240 + 38000 * b * b))), step: home ? -step : step, age: 0, long: long, l: g * cos((p + 1) * .pi / 4), r: g * sin((p + 1) * .pi / 4), high: high); next = long / 6 * (0.75 + 0.5 * dice()) }
                var l: Float = 0, r: Float = 0, hl: Float = 0, hr: Float = 0; for k in 0..<grains.count where grains[k].on { let p = grains[k].at, j = Int(p), f = p - Float(j), z = grains[k].age / grains[k].long, w = 4 * z * (1 - z), e = w * w * (1.6 - 0.6 * w); let gl = (sl[j] + (sl[j + 1] - sl[j]) * f) * e * grains[k].l, gr = (sr[j] + (sr[j + 1] - sr[j]) * f) * e * grains[k].r; if grains[k].high { hl += gl; hr += gr } else { l += gl; r += gr }; grains[k].at += grains[k].step; grains[k].age += 1; if grains[k].age >= grains[k].long { grains[k].on = false } }
                // Dark and far with the blur, opening like a door with the new scene
                let cut = 15000 * pow(0.036, b) * one * 2 * .pi, a = min(0.95, cut / (1 + cut)); lo.x += (l - lo.x) * a; lo.y += (r - lo.y) * a; lo.z += (lo.x - lo.z) * a; lo.w += (lo.y - lo.w) * a; up.x += (hl - up.x) * 0.10; up.y += (hr - up.y) * 0.10; hl = (hl - up.x) * 1.7; hr = (hr - up.y) * 1.7; let gl = lo.z + hl, gr = lo.w + hr   // the shimmer that comes with the new scene stays bright
                // The strings, set ringing by the grains
                var sl2: Float = 0, sr2: Float = 0; let push = SIMD2(l + r, l + r) * 0.5 * (1 - q) * 5.5; for k in 0..<co.count { let v = push + co[k] * y1[k] - q * q * y2[k]; y2[k] = y1[k]; y1[k] = v; let sway = 0.65 + 0.35 * sin(age * (0.7 + 0.23 * Float(k)) + Float(k) * 2.1), g = sway * (k % 3 == 2 ? 0.25 + 0.75 * mid : k % 3 == 1 ? 0.8 : 1); let left: Float = k % 2 == 0 ? 1 : 0.55; sl2 += v.x * g * left; sr2 += v.y * g * (1.55 - left) }; let ring = 0.15 + 0.85 * b; sl2 *= ring; sr2 *= ring
                // The floor falls once, at the moment the old scene gives way
                if !home, fell < 0, h > 0.42 { fell = age }; let since = fell < 0 ? 0 : age - fell, f0 = s.root * (fell < 0 ? 1 + 0.5 * exp(-age / 0.35) : 1 + 0.9 * exp(-since / 0.16) - 0.12 * min(1, since)); fall += f0 * one; if fall > 1 { fall -= 1 }; let hit: Float = fell < 0 ? 0 : (1 - exp(-since / 0.012)) * exp(-since / 0.75); deep += ((home ? 0.03 : 0.06) * b * b * (1 - 0.6 * h) + 0.24 * hit - deep) * 0.004; let u = sin(2 * .pi * fall), sub = deep * (u + 0.22 * u * u * u)
                // The room
                let send = (gl + gr) * 0.22 * (0.3 + 0.7 * b) + (sl2 + sr2) * 0.20, keep = 0.80 + 0.145 * b; var sum: Float = 0; for k in 0..<8 { out[k] = lines[k][at[k]]; damp[k] += (out[k] - damp[k]) * (0.55 - 0.25 * b); sum += damp[k] }; sum *= 0.25
                for k in 0..<8 { lines[k][at[k]] = (damp[k] - sum) * keep + (k % 2 == 0 ? send : -send) * 0.5; at[k] += 1; if at[k] >= lines[k].count { at[k] = 0 } }; let wl = out[0] + out[2] - out[5] + out[7], wr = out[1] - out[3] + out[4] + out[6], wet = 0.35 + 0.5 * b
                // It comes out of the old sound and leaves into the new one
                let rise = min(1, age / 0.45), new = home ? 1 - 0.75 * h * (1 - b) : 1 - 0.85 * h * (1 - b), body = (0.12 + 0.88 * min(1, b * 1.5)) * new, g = rise * rise * (3 - 2 * rise) * body * gone * (home ? 0.30 : 0.42)
                var x = SIMD2(gl * 0.8 + sl2 + wl * wet, gr * 0.8 + sr2 + wr * wet) * g + SIMD2(repeating: sub * gone * rise); let y = x - was + dc * 0.9985; was = x; dc = y; x = y / (SIMD2(repeating: 1) + SIMD2(abs(y.x), abs(y.y)) * 0.55)   // never harsh, however loud the source was
                L[i] += x.x; R[i] += x.y
            } } } }
    }

    // MARK: Listening to the trailer
    private final class Ring { var l = [Float](repeating: 0, count: 48000 * 8), r = [Float](repeating: 0, count: 48000 * 8), at = 0, full = 0, rate = 44100.0, own = false; let lock = NSLock() }
    private var ring = Ring(), last: Stuff?
    /// Follows a trailer silently, whether you hear it or not. The last eight seconds are kept in memory, never more.
    func follow(_ it: AVPlayerItem) { let g = Ring(); lock.withLock { ring = g; last = nil }
        Task.detached { guard let t = try? await it.asset.loadTracks(withMediaType: .audio).first else { return }
            var c = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(g).toOpaque(), init: { _, i, o in o.pointee = i }, finalize: { Unmanaged<Ring>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
                prepare: { t, _, f in let g = Unmanaged<Ring>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue(), d = f.pointee; g.rate = d.mSampleRate; g.own = d.mFormatFlags & kAudioFormatFlagIsFloat != 0 && d.mBitsPerChannel == 32 && d.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 }, unprepare: nil,
                process: { t, n, _, l, out, fl in guard MTAudioProcessingTapGetSourceAudio(t, n, l, fl, nil, out) == noErr else { return }; let g = Unmanaged<Ring>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue(), a = UnsafeMutableAudioBufferListPointer(l); guard g.own, a.count > 0, let x = a[0].mData?.assumingMemoryBound(to: Float.self), g.lock.try() else { return }; defer { g.lock.unlock() }; let y = (a.count > 1 ? a[1].mData?.assumingMemoryBound(to: Float.self) : nil) ?? x, c = g.l.count
                    for i in 0..<Int(out.pointee) { g.l[g.at] = x[i]; g.r[g.at] = y[i]; g.at += 1; if g.at == c { g.at = 0 } }; g.full = min(c, g.full + Int(out.pointee)) })
            var tap: MTAudioProcessingTap?; guard MTAudioProcessingTapCreate(nil, &c, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr, let tap else { return }
            let m = AVMutableAudioMix(), p = AVMutableAudioMixInputParameters(track: t); p.audioTapProcessor = tap; m.inputParameters = [p]; await MainActor.run { it.audioMix = m } } }
    func forget() { lock.withLock { ring = Ring(); last = nil } }
    private func trailer() -> Stuff? { let g = lock.withLock { ring }; let (l, r, rate) = g.lock.withLock { () -> ([Float], [Float], Double) in let n = g.full, c = g.l.count, s = (g.at - n + c) % c; return ((0..<n).map { g.l[(s + $0) % c] }, (0..<n).map { g.r[(s + $0) % c] }, g.rate) }; return Stuff(l, r, rate, home: false) }

    // MARK: Following the picture
    /// Gets the output ready while the film loads, so the sound is there with the first frame of the lens.
    func warm() { q.async { self.stopping?.cancel(); let w = DispatchWorkItem { [weak self] in guard let self else { return }; if self.lock.withLock({ self.play != nil }) { return self.warm() }; self.engine?.stop(); self.engine = nil }; self.stopping = w; self.q.asyncAfter(deadline: .now() + 12, execute: w); guard self.engine == nil else { return }
        let e = AVAudioEngine(), f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, s = AVAudioSourceNode(format: f) { [unowned self] _, _, n, out in let b = UnsafeMutableAudioBufferListPointer(out), l = b[0].mData!.assumingMemoryBound(to: Float.self), r = b[1].mData!.assumingMemoryBound(to: Float.self); memset(l, 0, Int(n) * 4); memset(r, 0, Int(n) * 4)
            self.lock.lock(); let p = self.play; self.lock.unlock(); if let p { p.render(Int(n), l, r); if p.over { self.lock.lock(); if self.play === p { self.play = nil }; self.lock.unlock() }; if Self.test { for i in 0..<Int(n) { self.kept.append(l[i]); self.kept.append(r[i]) } } }; return noErr }
        e.attach(s); e.connect(s, to: e.mainMixerNode, format: f); if Self.test { e.mainMixerNode.outputVolume = 0; self.kept.reserveCapacity(48000 * 2 * 30) }; e.prepare(); if (try? e.start()) != nil { self.engine = e } } }
    /// `film`: a few seconds of the film's own sound, for the way back or when there is no trailer.
    func begin(home: Bool, film: [([Float], [Float], Double)] = []) { warm(); q.async { let j = Date(), own = film.first.flatMap { Stuff($0.0, $0.1, $0.2, home: home) }, t = home ? nil : self.trailer(), s = home ? own ?? self.lock.withLock { self.last } ?? .air : t ?? own ?? .air, p = Play(s, home: home); self.lock.withLock { self.last = s; self.play = p }
        if Self.told { print(String(format: "swell: out of %@, key %.1f Hz, %d strings, ready after %.0f ms", s === Stuff.air ? "nothing" : s === t ? "the trailer" : s === own ? "the film" : "the trailer from before", s.root, s.notes.count, -j.timeIntervalSinceNow * 1000)) } } }
    /// How far out of focus the picture is, and how far the new scene has taken over. Called with every frame.
    func follow(_ focus: Float, _ here: Float) { lock.withLock { play?.blur = pow(min(1, max(0, focus / 9)), 0.55); play?.here = here } }
    func end() { lock.withLock { play?.ended = true } }
    var sounding: Bool { lock.withLock { play != nil } }
}
