import AVFoundation
import Accelerate

/// How the sound stands around you. Angles in degrees, always the same to the left and to the right.
struct Place: Codable, Equatable {
    var front = 42.0, side = 104.0, back = 150.0, high = 52.0   // where the front, the sides, the back and the ceiling sound from
    var room = 0.5, near = 0.35, voice = 0.5                    // how much of the room answers, how close it comes, how clear people speak
    static let cinema = Place(), close = Place(front: 58, side: 100, back: 142, high: 60, room: 0.28, near: 0.85, voice: 0.55), hall = Place(front: 36, side: 112, back: 156, high: 48, room: 0.9, near: 0.12, voice: 0.45), talk = Place(front: 34, side: 100, back: 146, high: 46, room: 0.22, near: 0.4, voice: 1)
    static let all: [(String, Place)] = [("Cinema", cinema), ("Close", close), ("Hall", hall), ("Dialogue", talk)]
}

/// Our own sound stage. It gets every channel of the film before macOS places them around your head, sets them up anew, and lets a room answer: a few early echoes from the walls and the ceiling, each from its own direction, and a short quiet end after them. That answer is what makes a sound stand outside of the head. macOS then does what only it can: your own ears, and the turning of your head.
final class Scape: @unchecked Sendable {
    /// The speakers macOS renders, in its order: angle to the right, height.
    private static let twelve: [(Double, Double)?] = [(-30, 0), (30, 0), (0, 0), nil, (-90, 0), (90, 0), (-135, 0), (135, 0), (-45, 45), (45, 45), (-135, 45), (135, 45)]
    static let most = 8192
    private let n: Int, speakers: [(Double, Double)?], rate: Float, lock = NSLock()
    private var place: Place, fresh = true, now: [Float], want: [Float], drive: [Float], driveWant: [Float]   // from every channel to every speaker; from every channel into the room
    private let dry: UnsafeMutablePointer<Float>, sends: UnsafeMutablePointer<Float>, wet: UnsafeMutablePointer<Float>, tail: UnsafeMutablePointer<Float>, past: UnsafeMutablePointer<Float>, lines: UnsafeMutablePointer<Float>
    private static let S = 5, long = 8192 * 2, L = 8, deep = 4096   // five things drive the room: left, right, voices, what is around, what is above
    private var at = 0, lat = 0, damp = [Float](repeating: 0, count: 5), soft = [Float](repeating: 0, count: 8), hold: Float = 1, echo: [(Int, Int, Int, Float)] = [], size: Float = 0, sizeWant: Float = 0
    private let lengths = [1123, 1301, 1481, 1613, 1823, 2003, 2213, 2417]
    /// Holds the sound back by so many samples. The second player never starts exactly on time, so it starts a little early, and this brings it into step to the sample. While it is heard, the difference is walked, not jumped.
    private let wait: UnsafeMutablePointer<Float>, lag: UnsafeMutablePointer<Int32>, hush: UnsafeMutablePointer<Int32>; fileprivate let bypass: UnsafeMutablePointer<Int32>; private static let store = 32768; private var held = 0, head = 0
    func hold(_ s: Double, now: Bool) { let k = Int32(max(0, min(Double(Self.store - Self.most - 2), (s * Double(rate)).rounded()))); lag.pointee = k; if now { hush.pointee = 1 } }
    var holds: Double { Double(lag.pointee) / Double(rate) }
    /// The last ten seconds of every channel as the film has it, for listening to one of them alone.
    private let memory: UnsafeMutablePointer<Int16>; static let keeps = 480_000; fileprivate var noted = 0
    func forget() { noted = 0 }
    func recent(_ c: Int) -> [Float] { let all = noted, k = min(all, Self.keeps - Self.most); guard c < n, k > 0 else { return [] }; let m = memory + c * Self.keeps; return (0..<k).map { Float(m[(all - k + $0) % Self.keeps]) / 32767 } }
    let levels: UnsafeMutablePointer<Float>, heard: UnsafeMutablePointer<Float>   // how loud each channel is right now, for the picture of it
    var count: Int { n }
    init?(channels: Int, rate r: Double, _ p: Place) {
        guard channels == 12, r == 48000 else { return nil }; n = channels; speakers = Self.twelve; rate = Float(r); place = p; now = .init(repeating: 0, count: n * n); want = now; drive = .init(repeating: 0, count: n * Self.S); driveWant = drive
        func room(_ k: Int) -> UnsafeMutablePointer<Float> { let x = UnsafeMutablePointer<Float>.allocate(capacity: k); x.initialize(repeating: 0, count: k); return x }
        dry = room(n * Self.most); wet = room(n * Self.most); sends = room(Self.S * Self.most); tail = room(Self.L * Self.most); past = room(Self.S * Self.long); lines = room(Self.L * Self.deep); levels = room(n); heard = room(1); wait = room(n * Self.store); memory = .allocate(capacity: n * Self.keeps); memory.initialize(repeating: 0, count: n * Self.keeps); lag = .allocate(capacity: 1); lag.initialize(to: 0); hush = .allocate(capacity: 1); hush.initialize(to: 0); bypass = .allocate(capacity: 1); bypass.initialize(to: 0); plan(); now = want; drive = driveWant; size = sizeWant
    }
    deinit { for x in [dry, wet, sends, tail, past, lines, levels, heard, wait] { x.deallocate() }; lag.deallocate(); hush.deallocate(); bypass.deallocate(); memory.deallocate() }
    func set(_ p: Place) { lock.withLock { guard p != place else { return }; place = p; fresh = true } }

    /// How much of a direction each speaker carries, always with the same power.
    private func pan(_ az: Double, _ el: Double) -> [Float] {
        var g = [Float](repeating: 0, count: n); let up = min(1, max(0, el / 45)), layers = [(false, cos(up * .pi / 2)), (true, sin(up * .pi / 2))]
        for (top, part) in layers where part > 0.001 { let ring = speakers.indices.filter { i in speakers[i].map { ($0.1 > 1) == top } ?? false && (top || i != 2) }.map { ($0, speakers[$0]!.0) }.sorted { $0.1 < $1.1 }; let a = az > 180 ? az - 360 : az
            for k in ring.indices { let (i, x) = ring[k], (j, y0) = ring[(k + 1) % ring.count], y = k + 1 == ring.count ? y0 + 360 : y0, z = a < x && k + 1 == ring.count ? a + 360 : a; if z >= x, z < y { let f = (z - x) / (y - x); g[i] += Float(cos(f * .pi / 2) * part); g[j] += Float(sin(f * .pi / 2) * part); break } } }
        return g
    }
    private func plan() {
        let p = place, near = Float(p.near); var m = [Float](repeating: 0, count: n * n), d = [Float](repeating: 0, count: n * Self.S)
        func put(_ i: Int, _ az: Double, _ el: Double, _ g: Float) { for (o, x) in pan(az, el).enumerated() { m[i * n + o] += x * g } }
        let round: Float = 1.34 + 0.3 * near
        for (l, r) in [(0, 1), (4, 5), (6, 7), (8, 9), (10, 11)] { for (i, s) in [(l, -1.0), (r, 1.0)] { switch l {
            case 0: put(i, s * p.front, 0, 0.93); put(i, s * (p.front + 8), 42, 0.32 + 0.20 * near); let g: Float = (0.17 + 0.17 * near) * (0.6 + 0.8 * Float(p.room)); for (o, q) in [(4, Float(1)), (5, -1), (6, 0.7), (7, -0.7), (8, 0.5), (9, -0.5)] { m[i * n + o] -= Float(s) * q * g }   // the front stands taller than a row of speakers
            case 4: put(i, s * p.side, 0, round * 0.95); put(i, s * p.side, 45, 0.34)
            case 6: put(i, s * p.back, 0, round)
            case 8: put(i, s * 50, p.high, round * 1.08)
            default: put(i, s * 128, p.high, round * 1.08) } } }
        m[2 * n + 2] = 1 + 0.26 * Float(p.voice - 0.5) * 2; m[3 * n + 3] = 1.22 + 0.2 * near
        for (i, s, g) in [(0, 0, 0.8), (1, 1, 0.8), (2, 2, 0.62), (4, 3, 0.7), (5, 3, -0.7), (6, 3, 0.6), (7, 3, -0.6), (8, 4, 0.7), (9, 4, -0.7), (10, 4, 0.7), (11, 4, -0.7)] as [(Int, Int, Float)] { d[i * Self.S + s] = g }
        // The first answers of the room: after so many thousandths of a second, out of this direction, this quiet.
        let k = Float(p.room) * (2.9 - 0.8 * near), far = 0.75 + 0.6 * Float(p.room), voice = 1 - 0.55 * Float(p.voice); var e: [(Int, Int, Int, Float)] = []
        func answer(_ s: Int, _ ms: Float, _ az: Double, _ el: Double, _ g: Float) { for (o, x) in pan(az, el).enumerated() where x > 0.05 { e.append((s, min(Self.long - Self.most - 1, Int(ms * far * rate / 1000)), o, x * g * k)) } }
        answer(0, 11.3, -96, 0, 0.42); answer(0, 17.9, -40, 45, 0.30); answer(0, 27.1, 100, 0, 0.24); answer(0, 36.7, -150, 0, 0.22)
        answer(1, 12.1, 96, 0, 0.42); answer(1, 18.7, 40, 45, 0.30); answer(1, 28.3, -100, 0, 0.24); answer(1, 35.3, 150, 0, 0.22)
        answer(2, 9.7, -66, 0, 0.26 * voice); answer(2, 10.9, 66, 0, 0.26 * voice); answer(2, 16.3, 0.1, 45, 0.24 * voice); answer(2, 31.9, 178, 0, 0.14 * voice)
        answer(3, 14.9, -38, 0, 0.26); answer(3, 16.7, 38, 0, -0.26); answer(3, 24.1, 120, 45, 0.24); answer(3, 25.7, -120, 45, -0.24)
        answer(4, 13.7, -90, 0, 0.24); answer(4, 15.1, 90, 0, -0.24); answer(4, 22.3, 160, 0, 0.20); answer(4, 23.9, -160, 0, -0.20)
        want = m; driveWant = d; echo = e; sizeWant = 0.14 * Float(p.room)
    }

    /// Called by macOS for every few thousandths of a second of sound, changes it in place. Never waits and never asks for memory.
    func render(_ x: UnsafeMutableAudioBufferListPointer, _ count: Int) {
        guard x.count == n, count > 0, count <= Self.most else { return }; let c = vDSP_Length(count), S = Self.S, M = Self.most
        if lock.try() { if fresh { plan(); fresh = false }; lock.unlock() }
        let W = Self.store, goal = Int(lag.pointee), old = held; if hush.pointee != 0 { hush.pointee = 0; held = goal } else if goal != held { held += goal > held ? 1 : -1 }; let turn = old != held && abs(old - held) == 1
        for i in 0..<n { guard let d = x[i].mData?.assumingMemoryBound(to: Float.self) else { return }; let w = wait + i * W; for k in 0..<count { w[(head + k) & (W - 1)] = d[k] }
            if turn { let per = 1 / Float(count); for k in 0..<count { let f = Float(k) * per; d[k] = w[(head + k - old + W) & (W - 1)] * (1 - f) + w[(head + k - held + W) & (W - 1)] * f } } else if held > 0 { for k in 0..<count { d[k] = w[(head + k - held + W) & (W - 1)] } } }
        head = (head + count) & (W - 1); let spot = noted % Self.keeps, first = min(count, Self.keeps - spot)
        for i in 0..<n { let d = x[i].mData!.assumingMemoryBound(to: Float.self), m = memory + i * Self.keeps; for k in 0..<first { m[spot + k] = Int16(max(-1, min(1, d[k])) * 32767) }; if first < count { for k in first..<count { m[k - first] = Int16(max(-1, min(1, d[k])) * 32767) } } }; noted += count
        if bypass.pointee != 0 { for i in 0..<n { var r: Float = 0; vDSP_rmsqv(x[i].mData!.assumingMemoryBound(to: Float.self), 1, &r, c); levels[i] += (r - levels[i]) * (r > levels[i] ? 0.7 : 0.22) }; return }
        memset(dry, 0, n * M * 4); memset(wet, 0, n * M * 4); memset(sends, 0, S * M * 4); let per = 1 / Float(count)
        for i in 0..<n { guard let d = x[i].mData?.assumingMemoryBound(to: Float.self) else { return }; var r: Float = 0; vDSP_rmsqv(d, 1, &r, c); levels[i] += (r - levels[i]) * (r > levels[i] ? 0.7 : 0.22)
            for o in 0..<n { let a = now[i * n + o], b = want[i * n + o]; if a == 0, b == 0 { continue }; var from = a, step = (b - a) * per; vDSP_vrampmuladd(d, 1, &from, &step, dry + o * M, 1, c); now[i * n + o] = b }
            for s in 0..<S { let a = drive[i * S + s], b = driveWant[i * S + s]; if a == 0, b == 0 { continue }; var from = a, step = (b - a) * per; vDSP_vrampmuladd(d, 1, &from, &step, sends + s * M, 1, c); drive[i * S + s] = b } }
        // walls take the brightness first, and a room doesn't answer the deepest notes
        let N = Self.long; for s in 0..<S { let p = past + s * N, y = sends + s * M; var z = damp[s], low = soft[s]; for i in 0..<count { z += (y[i] - z) * 0.42; low += (z - low) * 0.016; p[(at + i) & (N - 1)] = z - low }; damp[s] = z; soft[s] = low }
        for (s, t, o, g) in echo { let p = past + s * N, from = (at - t + N) & (N - 1), first = min(count, N - from); var g = g; vDSP_vsma(p + from, 1, &g, wet + o * M, 1, wet + o * M, 1, vDSP_Length(first)); if first < count { vDSP_vsma(p, 1, &g, wet + o * M + first, 1, wet + o * M + first, 1, vDSP_Length(count - first)) } }
        // the end of the room: eight paths that keep feeding each other, each heard from another side
        let D = Self.deep; withUnsafeTemporaryAllocation(of: Float.self, capacity: 16) { q in
            for i in 0..<count { let w = lat & (D - 1); var sum: Float = 0
                for l in 0..<8 { let v = lines[l * D + ((lat - lengths[l] + D * 2) & (D - 1))]; q[8 + l] += 0; q[l] = v; sum += v }; sum *= 0.25
                let j = (at + i) & (N - 1), a = past[j], b = past[N + j], m = past[2 * N + j] * 0.4, u = past[3 * N + j], h = past[4 * N + j]
                for l in 0..<8 { let feed = l & 1 == 0 ? a + (l & 2 == 0 ? u : h) : b - (l & 2 == 0 ? u : h); lines[l * D + w] = (q[l] - sum) * 0.80 + feed + m; tail[l * M + i] = q[l] }; lat &+= 1 } }
        at = (at + count) & (N - 1); var from = size, step = (sizeWant - size) * per; size = sizeWant
        for (l, o) in [4, 5, 6, 7, 8, 9, 10, 11].enumerated() { vDSP_vrampmuladd(tail + l * M, 1, &from, &step, wet + o * M, 1, c); from = size - step * Float(count) }
        // all of it together, and never louder than it may be. Every channel is held back by the same amount, so nothing moves
        var top: Float = 0; for o in 0..<n { let d = x[o].mData!.assumingMemoryBound(to: Float.self); vDSP_vadd(dry + o * M, 1, wet + o * M, 1, d, 1, c); var k: Float = 0.89; vDSP_vsmul(d, 1, &k, d, 1, c); var p: Float = 0; vDSP_maxmgv(d, 1, &p, c); top = max(top, p) }
        let to = min(1, 0.97 / max(0.0001, top)), was = hold; hold = to < hold ? to : hold + (to - hold) * 0.12
        if was < 0.9999 || hold < 0.9999 { let quick = hold < was ? min(count, 96) : count; for o in 0..<n { let d = x[o].mData!.assumingMemoryBound(to: Float.self); var a = was, s = (hold - was) / Float(quick); vDSP_vrampmul(d, 1, &a, &s, d, 1, vDSP_Length(quick)); if quick < count { var k = hold; vDSP_vsmul(d + quick, 1, &k, d + quick, 1, vDSP_Length(count - quick)) } } }
        for o in 0..<n { let d = x[o].mData!.assumingMemoryBound(to: Float.self); var a: Float = -1, b: Float = 1; vDSP_vclip(d, 1, &a, &b, d, 1, c) }; heard.pointee = top
    }

    /// Listens in on a film's sound track and puts the stage in between.
    static func mix(_ t: AVAssetTrack, _ hold: Holder) -> AVAudioMix? {
        var c = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(hold).toOpaque(), init: { _, i, o in o.pointee = i }, finalize: { Unmanaged<Holder>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
            prepare: { t, _, f in let h = Unmanaged<Holder>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue(), d = f.pointee, plain = d.mFormatFlags & kAudioFormatFlagIsFloat != 0 && d.mBitsPerChannel == 32 && d.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                h.channels = Int(d.mChannelsPerFrame); let s = plain ? Scape(channels: Int(d.mChannelsPerFrame), rate: d.mSampleRate, h.place) : nil; h.lock.withLock { h.stage = s } }, unprepare: nil,
            process: { t, n, _, l, out, fl in guard MTAudioProcessingTapGetSourceAudio(t, n, l, fl, nil, out) == noErr else { return }; let h = Unmanaged<Holder>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue(); h.stage?.render(UnsafeMutableAudioBufferListPointer(l), out.pointee); h.blocks += 1 })
        var tap: MTAudioProcessingTap?; guard MTAudioProcessingTapCreate(nil, &c, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr, let tap else { return nil }
        let m = AVMutableAudioMix(), p = AVMutableAudioMixInputParameters(track: t); p.audioTapProcessor = tap; m.inputParameters = [p]; return m
    }
    final class Holder: @unchecked Sendable { fileprivate(set) var stage: Scape?; fileprivate(set) var channels = 0, blocks = 0; fileprivate let lock = NSLock(); var place: Place { didSet { lock.withLock { stage }?.set(place) } }; init(_ p: Place) { place = p }
        func recent(_ c: Int) -> [Float] { lock.withLock { stage }?.recent(c) ?? [] }; func forget() { lock.withLock { stage }?.forget() }; var enough: Bool { (lock.withLock { stage }?.noted ?? 0) > 60_000 }
        func through(_ on: Bool) { lock.withLock { stage }?.bypass.pointee = on ? 1 : 0 }
        func hold(_ s: Double, now: Bool) { lock.withLock { stage }?.hold(s, now: now) }; var holds: Double { lock.withLock { stage }?.holds ?? 0 }
        /// A copy of how loud every channel is.
        var levels: [Float] { lock.withLock { stage.map { s in (0..<s.count).map { s.levels[$0] } } ?? [] } } }
}

/// The film's sound alone, as a file macOS can read like any other. The file doesn't exist: every frame of Dolby's sound is equally long, so it is known in advance where each one would lie, and it is taken out of the film's own pieces when it is asked for. That is the only way to all channels of a film that streams.
final class Track12: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let step = 1536.0 / 48000
    private struct Box { let kind: String, all, body: Range<Int> }
    private static func u32(_ d: UnsafeRawBufferPointer, _ i: Int) -> Int { i >= 0 && i + 4 <= d.count ? Int(d[i]) << 24 | Int(d[i + 1]) << 16 | Int(d[i + 2]) << 8 | Int(d[i + 3]) : 0 }
    private static func boxes(_ d: UnsafeRawBufferPointer, _ r: Range<Int>) -> [Box] { var o = r.lowerBound, l: [Box] = []; while o + 8 <= r.upperBound { let z = u32(d, o); guard z >= 8 else { break }; l.append(Box(kind: String(decoding: [d[o + 4], d[o + 5], d[o + 6], d[o + 7]], as: UTF8.self), all: o..<(o + z), body: (o + 8)..<min(r.upperBound, o + z))); o += z }; return l }
    private var id = 0, scale = 0.0, usual = (0, 0), entry = Data(), head = Data(), size = 0, frames = 0; private(set) var phase = 0.0
    private let q = DispatchQueue(label: "track12", qos: .userInitiated), piece: (Double) -> Data?, long: Double; private var kept: [Int: Data] = [:], order: [Int] = [], asks: [AVAssetResourceLoadingRequest] = [], soon = false, over = false, seen: [Int: Int] = [:]
    let asset: AVURLAsset; private var pure: ((Int) -> Data?)?   // a disc's sound, decoded already: every frame as it is
    /// `first`: a piece of the film with its beginning. `piece`: what is here of the film around a moment.
    nonisolated(unsafe) static var early = false   // the last one failed only because too little had arrived
    init?(_ first: Data, head h: Data, long l: Double, piece p: @escaping (Double) -> Data?) {
        var whole = true; defer { Self.early = !whole }; long = l; piece = p; asset = AVURLAsset(url: URL(string: "film-sound://\(UUID().uuidString).mp4")!); super.init()
        let ok = h.withUnsafeBytes { d -> Bool in guard let moov = Self.boxes(d, 0..<d.count).first(where: { $0.kind == "moov" }) else { return false }; var use: [Int: (Int, Int)] = [:]
            for b in Self.boxes(d, moov.body) { if b.kind == "mvex" { for x in Self.boxes(d, b.body) where x.kind == "trex" { let o = x.body.lowerBound; use[Self.u32(d, o + 4)] = (Self.u32(d, o + 12), Self.u32(d, o + 16)) } }
                guard b.kind == "trak" else { continue }; let k = Self.boxes(d, b.body); guard let tk = k.first(where: { $0.kind == "tkhd" }), let m = k.first(where: { $0.kind == "mdia" }) else { continue }; let i = Self.boxes(d, m.body)
                guard let hd = i.first(where: { $0.kind == "hdlr" }), Self.u32(d, hd.body.lowerBound + 8) == 0x736F756E, let md = i.first(where: { $0.kind == "mdhd" }), let mi = i.first(where: { $0.kind == "minf" }), let st = Self.boxes(d, mi.body).first(where: { $0.kind == "stbl" }), let sd = Self.boxes(d, st.body).first(where: { $0.kind == "stsd" }) else { continue }
                id = Self.u32(d, tk.body.lowerBound + (d[tk.body.lowerBound] == 1 ? 20 : 12)); scale = Double(Self.u32(d, md.body.lowerBound + (d[md.body.lowerBound] == 1 ? 20 : 12))); entry = Data(d[sd.all]); let kind = String(decoding: d[(sd.body.lowerBound + 12)..<(sd.body.lowerBound + 16)], as: UTF8.self); guard kind == "ec-3" else { return false } }
            usual = use[id] ?? (0, 0); return id > 0 && scale > 0 }
        guard ok else { return nil }; let f = cut(first); whole = f.count > 8; guard whole, let a = f.first, f.dropLast().allSatisfy({ $0.1.count == a.1.count }), abs((f[8].0 - a.0) / 8 - Self.step) < 0.0006 else { return nil }
        size = a.1.count; phase = a.0 - (a.0 / Self.step).rounded(.down) * Self.step; frames = Int((l - phase) / Self.step); guard frames > 100 else { return nil }; head = build(); asset.resourceLoader.setDelegate(self, queue: q)
    }
    /// The same for a disc's sound: 7.1.4, nothing lost and nothing packed.
    init?(_ d: Disc, long l: Double) {
        long = l; piece = { _ in nil }; asset = AVURLAsset(url: URL(string: "film-sound://\(UUID().uuidString).mov")!); super.init(); let n = 12
        guard let lay = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Atmos_7_1_4) else { return nil }; var f: CMAudioFormatDescription?, b: CMBlockBuffer?, a = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: UInt32(n * 4), mFramesPerPacket: 1, mBytesPerFrame: UInt32(n * 4), mChannelsPerFrame: UInt32(n), mBitsPerChannel: 32, mReserved: 0)
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &a, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: lay.layout, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f) == noErr, let f, CMAudioFormatDescriptionCopyAsBigEndianSoundDescriptionBlockBuffer(allocator: nil, audioFormatDescription: f, flavor: .quickTimeMovie, blockBufferOut: &b) == noErr, let b else { return nil }
        entry = Data(count: b.dataLength); guard entry.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: $0.baseAddress!) }) == noErr else { return nil }
        entry = withUnsafeBytes(of: UInt32(entry.count + 16).bigEndian) { Data($0) } + Data("stsd".utf8) + Data([0, 0, 0, 0, 0, 0, 0, 1]) + entry; size = 1536 * n * 4; frames = Int(l / Self.step); guard frames > 100 else { return nil }; pure = { [weak d] k in d?.frames(at: k * 1536, count: 1536).map { $0.withUnsafeBytes { Data($0) } } }; head = build(); asset.resourceLoader.setDelegate(self, queue: q)
    }
    private func cut(_ data: Data) -> [(Double, Data)] { var out: [(Double, Data)] = []
        data.withUnsafeBytes { d in for m in Self.boxes(d, 0..<d.count) where m.kind == "moof" && m.all.upperBound <= d.count { for t in Self.boxes(d, m.body) where t.kind == "traf" { let l = Self.boxes(d, t.body); guard let h = l.first(where: { $0.kind == "tfhd" }), Self.u32(d, h.body.lowerBound + 4) == id else { continue }
            let hf = Self.u32(d, h.body.lowerBound); var o = h.body.lowerBound + 8, (dur, z) = usual; if hf & 1 != 0 { o += 8 }; if hf & 2 != 0 { o += 4 }; if hf & 8 != 0 { dur = Self.u32(d, o); o += 4 }; if hf & 16 != 0 { z = Self.u32(d, o) }
            guard let td = l.first(where: { $0.kind == "tfdt" }) else { continue }; let b = td.body.lowerBound; var now = d[b] == 1 ? Self.u32(d, b + 4) << 32 | Self.u32(d, b + 8) : Self.u32(d, b + 4), place = m.all.upperBound + 8
            for r in l where r.kind == "trun" { let f = Self.u32(d, r.body.lowerBound), n = Self.u32(d, r.body.lowerBound + 4); var p = r.body.lowerBound + 8; if f & 1 != 0 { place = m.all.lowerBound + Int(Int32(truncatingIfNeeded: Self.u32(d, p))); p += 4 }; if f & 4 != 0 { p += 4 }
                for _ in 0..<n { var dd = dur, zz = z; if f & 0x100 != 0 { dd = Self.u32(d, p); p += 4 }; if f & 0x200 != 0 { zz = Self.u32(d, p); p += 4 }; if f & 0x400 != 0 { p += 4 }; if f & 0x800 != 0 { p += 4 }; if place >= 0, zz > 0, place + zz <= d.count { out.append((Double(now) / scale, Data(d[place..<(place + zz)]))) }; now += dd; place += zz } } } } }
        return out }
    private func build() -> Data {
        func w(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).bigEndian) { Data($0) } }; func box(_ k: String, _ parts: Data...) -> Data { let b = parts.reduce(Data(), +); return w(b.count + 8) + Data(k.utf8) + b }; func z(_ n: Int) -> Data { Data(count: n) }; func far(_ v: Int) -> Data { w(v >> 32) + w(v) }; let raw = pure != nil, each = raw ? 1536 : 1
        let per = 32, whole = frames / per, rest = frames % per, chunks = whole + (rest > 0 ? 1 : 0), dur = frames * 1536, unity = w(0x10000) + z(12) + w(0x10000) + z(12) + w(0x40000000)
        func moov(_ from: Int) -> Data { var at = Data(capacity: chunks * 4); for k in 0..<chunks { at += raw ? far(from + k * per * size) : w(from + k * per * size) }; let split = rest > 0 && whole > 0
            let stbl = box("stbl", entry, box("stts", z(4), w(1), w(frames * each), w(1536 / each)), box("stsc", z(4), w(split ? 2 : 1), w(1), w((whole > 0 ? per : rest) * each), w(1), split ? w(whole + 1) + w(rest * each) + w(1) : Data()), box("stsz", z(4), w(size / each), w(frames * each)), box(raw ? "co64" : "stco", z(4), w(chunks), at))
            return box("moov", box("mvhd", z(12), w(48000), w(dur), w(0x10000), Data([1, 0]), z(10), unity, z(24), w(2)), box("trak", box("tkhd", w(7), z(8), w(1), z(4), w(dur), z(8), z(4), Data([1, 0]), z(2), unity, z(8)), box("mdia", box("mdhd", z(12), w(48000), w(dur), Data([0x55, 0xC4]), z(2)), box("hdlr", z(8), Data("soun".utf8), z(12), Data("Sound\0".utf8)), box("minf", box("smhd", z(8)), box("dinf", box("dref", z(4), w(1), box("url ", w(1)))), stbl)))) }
        let type = raw ? box("ftyp", Data("qt  ".utf8), w(512), Data("qt  ".utf8)) : box("ftyp", Data("isom".utf8), w(512), Data("isommp42".utf8)), n = moov(0).count; if raw { return type + moov(type.count + n + 16) + w(1) + Data("mdat".utf8) + far(frames * size + 16) }; return type + moov(type.count + n + 8) + w(frames * size + 8) + Data("mdat".utf8)
    }
    /// One frame of the sound. A piece of the film begins with a whole picture, and that comes a little ahead of its time: the last bits of sound before a cut lie at the start of the next piece. So both sides of a cut are looked through. What is really missing is bridged by the frame before it.
    private func frame(_ k: Int) -> Data? {
        if let d = kept[k] { return d }; if let pure { guard let d = pure(k) else { return nil }; kept[k] = d; order.append(k); if order.count > 420 { for i in order.prefix(60) { kept[i] = nil }; order.removeFirst(60) }; return d }; let t = Double(k) * Self.step + phase
        for x in [t + 0.004, t + 0.6, t - 0.6] where x >= 0 && x < long { guard let p = piece(x) else { if x == t + 0.004 { return nil }; continue }
            for (at, d) in cut(p) where d.count == size { let i = Int(((at - phase) / Self.step).rounded()); if kept[i] == nil { kept[i] = d; order.append(i) } }; if let d = kept[k] { trim(); return d } }
        trim(); if let near = kept[k - 1], (1...16).contains(where: { kept[k + $0] != nil }) { return near }; return nil }
    private func trim() { if order.count > 3000 { for i in order.prefix(1000) { kept[i] = nil }; order.removeFirst(1000) } }
    /// How far sound is ready from a moment on, in seconds.
    func ready(_ t: Double, _ need: Double) -> Bool { q.sync { let a = Int((t - phase) / Self.step), b = min(frames - 1, a + Int(need / Self.step)); return a >= 0 && a <= b && (a...b).allSatisfy { frame($0) != nil } } }
    func reach(_ t: Double) -> Double { q.sync { var k = Int((t - phase) / Self.step); let a = k; while k < frames, k - a < 1000, frame(k) != nil { k += 8 }; return Double(k - a) * Self.step } }
    private(set) var log: [String] = []
    func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool { if Room.trace, let d = r.dataRequest { log.append(String(format: "%.1f+%@", (Double(d.requestedOffset) - Double(head.count)) / Double(size) * Self.step, d.requestsAllDataToEndOfResource ? "all" : "\(d.requestedLength / 1000)k")) }; asks.append(r); pump(); return true }
    func resourceLoader(_ l: AVAssetResourceLoader, didCancel r: AVAssetResourceLoadingRequest) { asks.removeAll { $0 === r } }
    private func pump() { guard !over else { return }
        asks.removeAll { r in if let i = r.contentInformationRequest { i.contentType = pure != nil ? "com.apple.quicktime-movie" : "public.mpeg-4"; i.contentLength = Int64(head.count + frames * size); i.isByteRangeAccessSupported = true }
            guard let d = r.dataRequest else { r.finishLoading(); return true }; let end = d.requestsAllDataToEndOfResource ? head.count + frames * size : Int(d.requestedOffset) + d.requestedLength; var o = Int(d.currentOffset), sent = 0
            while o < end, sent < (pure != nil ? 4_000_000 : 400_000) { if o < head.count { let z = min(end, head.count); d.respond(with: head.subdata(in: o..<z)); sent += z - o; o = z; continue }
                let k = (o - head.count) / size, a = (o - head.count) % size; guard k < frames, let f = frame(k) else { break }; let z = min(size, a + end - o); d.respond(with: f.subdata(in: a..<z)); o += z - a; sent += z - a }
            if o >= end { r.finishLoading(); return true }; return false }
        if !asks.isEmpty, !soon { soon = true; q.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.soon = false; self?.pump() } } }
    func close() { q.async { self.over = true; for r in self.asks { r.finishLoading(with: Failure("")) }; self.asks = []; self.kept = [:]; self.order = [] } }
}
