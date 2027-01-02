import AVFoundation

/// Takes the sound out of the film's own pieces, also while they are still arriving. macOS decodes it, nothing is written anywhere.
final class Ear {
    private var last = -1.0, id: UInt32 = 0, scale = 0.0, usual: UInt32 = 0, usualSize: UInt32 = 0; private let input: AVAudioFormat, made: AVAudioFormat, machine: AVAudioConverter?; static let six = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: false, channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A)!), out = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private struct Box { let kind: String, all, body: Range<Int> }
    private static func u32(_ d: UnsafeRawBufferPointer, _ i: Int) -> UInt32 { i >= 0 && i + 4 <= d.count ? UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3]) : 0 }
    private static func boxes(_ d: UnsafeRawBufferPointer, _ r: Range<Int>) -> [Box] {
        var o = r.lowerBound, l: [Box] = []
        while o + 8 <= r.upperBound { let z = Int(u32(d, o)); guard z >= 8, o + z <= r.upperBound else { break }; l.append(Box(kind: String(decoding: [d[o + 4], d[o + 5], d[o + 6], d[o + 7]], as: UTF8.self), all: o..<(o + z), body: (o + 8)..<(o + z))); o += z }
        return l
    }
    /// Sound that is decoded already, as a disc's is: the moment of its first frame, and six channels.
    static func plain(_ at: Int, _ x: [Float]) -> Data { withUnsafeBytes(of: Int64(at)) { Data($0) } + x.withUnsafeBytes { Data($0) } }
    private func plain(_ d: Data, _ a: Double, _ b: Double) -> (Double, AVAudioPCMBuffer)? {
        guard d.count > 8 else { return nil }; return d.withUnsafeBytes { r in let at = Int(r.loadUnaligned(as: Int64.self)), n = (r.count - 8) / 24, from = max(0, Int(a * 48000) - at), to = min(n, Int(b * 48000) - at)
            guard to > from, let p = AVAudioPCMBuffer(pcmFormat: Self.six, frameCapacity: AVAudioFrameCount(to - from)) else { return nil }; p.frameLength = AVAudioFrameCount(to - from)
            for c in 0..<6 { let o = p.floatChannelData![c]; for i in from..<to { o[i - from] = r.loadUnaligned(fromByteOffset: 8 + (i * 6 + c) * 4, as: Float.self) } }; return (Double(at + from) / 48000, p) } }
    /// An empty head: the sound comes decoded.
    init?(_ head: Data) {
        if head.isEmpty { input = Self.six; made = Self.six; machine = nil; return }
        var found: (UInt32, Double, CMAudioFormatDescription)?, durations: [UInt32: (UInt32, UInt32)] = [:]
        head.withUnsafeBytes { d in
            guard let moov = Self.boxes(d, 0..<d.count).first(where: { $0.kind == "moov" }) else { return }
            for b in Self.boxes(d, moov.body) {
                if b.kind == "mvex" { for x in Self.boxes(d, b.body) where x.kind == "trex" { let o = x.body.lowerBound; durations[Self.u32(d, o + 4)] = (Self.u32(d, o + 12), Self.u32(d, o + 16)) } }
                guard b.kind == "trak" else { continue }; let parts = Self.boxes(d, b.body); guard let k = parts.first(where: { $0.kind == "tkhd" }), let m = parts.first(where: { $0.kind == "mdia" }) else { continue }
                let inner = Self.boxes(d, m.body); guard let h = inner.first(where: { $0.kind == "hdlr" }), Self.u32(d, h.body.lowerBound + 8) == 0x736F756E, let t = inner.first(where: { $0.kind == "mdhd" }), let f = inner.first(where: { $0.kind == "minf" }) else { continue }
                guard let table = Self.boxes(d, f.body).first(where: { $0.kind == "stbl" }), let s = Self.boxes(d, table.body).first(where: { $0.kind == "stsd" }) else { continue }
                let e = (s.body.lowerBound + 8)..<s.body.upperBound; var c: CMAudioFormatDescription?
                guard e.count > 8, CMAudioFormatDescriptionCreateFromBigEndianSoundDescriptionData(allocator: nil, bigEndianSoundDescriptionData: d.baseAddress!.advanced(by: e.lowerBound).assumingMemoryBound(to: UInt8.self), size: Int(Self.u32(d, e.lowerBound)), flavor: .isoFamily, formatDescriptionOut: &c) == noErr, let c else { continue }
                found = (Self.u32(d, k.body.lowerBound + (d[k.body.lowerBound] == 1 ? 20 : 12)), Double(Self.u32(d, t.body.lowerBound + (d[t.body.lowerBound] == 1 ? 20 : 12))), c); break
            }
        }
        guard let (i, s, c) = found, s > 0 else { return nil }; input = AVAudioFormat(cmAudioFormatDescription: c); made = input.channelCount > 2 ? Self.six : Self.out; guard let m = AVAudioConverter(from: input, to: made) else { return nil }
        m.downmix = true; machine = m; id = i; scale = s; usual = durations[i]?.0 ?? 0; usualSize = durations[i]?.1 ?? 0
    }
    /// Sound between two moments, from whole fragments. Returns the moment it begins at.
    func hear(_ data: Data, from a: Double, to b: Double) -> (Double, AVAudioPCMBuffer)? {
        guard let machine else { return plain(data, a, b) }
        var packets: [(Int, Int)] = [], first: Double?, step: UInt32 = 0
        return data.withUnsafeBytes { d -> (Double, AVAudioPCMBuffer)? in
            for m in Self.boxes(d, 0..<d.count) where m.kind == "moof" { for t in Self.boxes(d, m.body) where t.kind == "traf" {
                let l = Self.boxes(d, t.body); guard let h = l.first(where: { $0.kind == "tfhd" }), Self.u32(d, h.body.lowerBound + 4) == id else { continue }
                let hf = Self.u32(d, h.body.lowerBound); var o = h.body.lowerBound + 8, dur = usual, size = usualSize; if hf & 1 != 0 { o += 8 }; if hf & 2 != 0 { o += 4 }; if hf & 8 != 0 { dur = Self.u32(d, o); o += 4 }; if hf & 16 != 0 { size = Self.u32(d, o) }
                guard let td = l.first(where: { $0.kind == "tfdt" }) else { continue }; let v1 = d[td.body.lowerBound] == 1; var now = v1 ? Double(Self.u32(d, td.body.lowerBound + 4)) * 4294967296 + Double(Self.u32(d, td.body.lowerBound + 8)) : Double(Self.u32(d, td.body.lowerBound + 4)), place = m.all.upperBound + 8
                for r in l where r.kind == "trun" { let f = Self.u32(d, r.body.lowerBound), n = Int(Self.u32(d, r.body.lowerBound + 4)); var p = r.body.lowerBound + 8; if f & 1 != 0 { place = m.all.lowerBound + Int(Int32(bitPattern: Self.u32(d, p))); p += 4 }; if f & 4 != 0 { p += 4 }
                    for _ in 0..<n { var dd = dur, zz = size; if f & 0x100 != 0 { dd = Self.u32(d, p); p += 4 }; if f & 0x200 != 0 { zz = Self.u32(d, p); p += 4 }; if f & 0x400 != 0 { p += 4 }; if f & 0x800 != 0 { p += 4 }
                        let s = now / scale; if s + Double(dd) / scale > a, s < b, s > last + 0.0001, place >= 0, place + Int(zz) <= d.count, zz > 0 { if first == nil { first = s }; packets.append((place, Int(zz))); step = dd; last = s }; now += Double(dd); place += Int(zz) } }
            } }
            guard let first, !packets.isEmpty else { return nil }; let most = packets.map(\.1).max()!, c = AVAudioCompressedBuffer(format: input, packetCapacity: AVAudioPacketCount(packets.count), maximumPacketSize: most); var o = 0
            for (k, p) in packets.enumerated() { memcpy(c.data.advanced(by: o), d.baseAddress!.advanced(by: p.0), p.1); c.packetDescriptions?[k] = AudioStreamPacketDescription(mStartOffset: Int64(o), mVariableFramesInPacket: 0, mDataByteSize: UInt32(p.1)); o += p.1 }
            c.packetCount = AVAudioPacketCount(packets.count); c.byteLength = UInt32(o); let room = AVAudioFrameCount(Double(packets.count) * Double(max(step, 1)) / scale * 48000) + 8192
            guard let pcm = AVAudioPCMBuffer(pcmFormat: made, frameCapacity: room) else { return nil }; var given = false, e: NSError?
            machine.convert(to: pcm, error: &e) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return c }
            return pcm.frameLength > 0 ? (first, pcm) : nil
        }
    }
}

/// Lifts the voices out of everything else, with the voice isolation that is part of macOS. What it gives back lines up exactly with what it was given, so taking it away from the sound leaves the rest.
final class Voice {
    private let engine = AVAudioEngine(), unit = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)); private var waiting: [Float] = [], skip = 0; private let out: AVAudioPCMBuffer; static let step = 1024
    init?() {
        let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!; guard let o = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(Self.step)) else { return nil }; out = o
        guard (try? engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: AVAudioFrameCount(Self.step))) != nil else { return nil }
        let s = AVAudioSourceNode(format: f) { [unowned self] _, _, n, b in let d = UnsafeMutableAudioBufferListPointer(b)[0].mData!.assumingMemoryBound(to: Float.self), k = min(Int(n), self.waiting.count); for i in 0..<Int(n) { d[i] = i < k ? self.waiting[i] : 0 }; self.waiting.removeFirst(k); return noErr }
        engine.attach(s); engine.attach(unit); engine.connect(s, to: unit, format: f); engine.connect(unit, to: engine.mainMixerNode, format: f)
        AudioUnitSetParameter(unit.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, AudioUnitParameterValue(kAUSoundIsolationSoundType_Voice), 0); AudioUnitSetParameter(unit.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
        guard (try? engine.start()) != nil else { return nil }; skip = Int((unit.auAudioUnit.latency * 48000).rounded(.down))
        waiting = [Float](repeating: 0, count: Self.step); _ = try? engine.renderOffline(AVAudioFrameCount(Self.step), to: out); unit.reset(); waiting = []   // the first time takes longest, so it happens before anybody waits for it
    }
    /// Ready for a sound that has nothing to do with the last one.
    func clear() { waiting = []; unit.reset(); skip = Int((unit.auAudioUnit.latency * 48000).rounded(.down)) }
    /// Everything around the voices: music, room, weather.
    func around(_ l: [Float], _ r: [Float]) -> ([Float], [Float]) { clear(); let v = lift(zip(l, r).map { ($0 + $1) / 2 }); guard v.count > 48000 else { return (l, r) }; return Self.still(v.indices.map { l[$0] - v[$0] }, v.indices.map { r[$0] - v[$0] }, v) }
    /// Taking a voice out leaves its echo in the room, and stretched, that is what sounds like a ghost. So the moments between the words are joined into one, and only those are used. Where somebody talks without a pause, what is left under the words is turned down instead.
    static func still(_ l: [Float], _ r: [Float], _ v: [Float]) -> ([Float], [Float]) {
        let n = min(l.count, r.count, v.count), w = 2400, m = n / w; guard m > 8 else { return (l, r) }; var a = [Float](repeating: 0, count: m), b = a
        for k in 0..<m { for i in stride(from: k * w, to: (k + 1) * w, by: 2) { a[k] += l[i] * l[i] + r[i] * r[i]; b[k] += 2 * v[i] * v[i] } }; let top = b.max()!, said = (0..<m).map { b[$0] > a[$0] * 0.3 && b[$0] > top * 0.003 && b[$0] > 0.0012 }
        let talk = (0..<m).map { k in (max(0, k - 5)...min(m - 1, k + 2)).contains { said[$0] } }; guard talk.contains(true) else { return (Array(l[0..<n]), Array(r[0..<n])) }   // a voice hangs in the room for a moment after the word
        var runs: [Range<Int>] = [], k = 0; while k < m { if talk[k] { k += 1; continue }; let from = k; while k < m, !talk[k] { k += 1 }; if k - from >= 6 { runs.append(from * w..<k * w) } }
        if runs.reduce(0, { $0 + $1.count }) >= 96000 { var x: [Float] = [], y = x; for q in runs { let c = min(3600, x.count); let o = x.count - c; for i in 0..<c { let f = Float(i) / Float(c), g = cos(.pi / 2 * f), h = sin(.pi / 2 * f); x[o + i] = x[o + i] * g + l[q.lowerBound + i] * h; y[o + i] = y[o + i] * g + r[q.lowerBound + i] * h }; x += l[(q.lowerBound + c)..<q.upperBound]; y += r[(q.lowerBound + c)..<q.upperBound] }; return (x, y) }
        var x = Array(l[0..<n]), y = Array(r[0..<n]), g: Float = 1; for i in 0..<n { let z = min(m - 1, i / w), to: Float = talk[z] ? 0.25 : 1; g += (to - g) * 0.0006; x[i] *= g; y[i] *= g }; return (x, y)
    }
    /// Knocks, clicks and claps are taken down to the level around them. Stretched and repeated they would tick like a broken record. Found by how suddenly it gets louder than it just was, not by how loud it is, so music keeps its shape.
    static func soften(_ l: inout [Float], _ r: inout [Float]) -> Int {
        let w = 96, m = min(l.count, r.count) / w; guard m > 200 else { return 0 }; var e = [Float](repeating: 0, count: m); for k in 0..<m { var p: Float = 0; for i in k * w..<(k + 1) * w { p = max(p, abs(l[i]), abs(r[i])) }; e[k] = p }   // steps of two thousandths of a second
        var g = [Float](repeating: 1, count: m), hits = 0, last = -100; for k in 0..<m { var near = Array(e[max(0, k - 45)..<max(1, k - 3)]) + Array(e[min(m - 1, k + 30)..<min(m, k + 75)]); near.sort(); let calm = max(0.002, near[near.count * 6 / 10]); if e[k] > calm * 2.4 { g[k] = calm * 1.3 / e[k]; if k - last > 20 { hits += 1 }; last = k } }
        guard hits > 0 else { return 0 }; let held = (0..<m).map { k in g[max(0, k - 3)...min(m - 1, k + 3)].min()! }; var x: Float = 1; for k in 0..<m { let to = held[k], from = x; x += (to - x) * (to < x ? 0.7 : 0.12); for i in 0..<w { let z = from + (x - from) * Float(i) / Float(w); l[k * w + i] *= z; r[k * w + i] *= z } }; return hits
    }
    func lift(_ x: [Float]) -> [Float] {
        waiting += x; var v: [Float] = []; v.reserveCapacity(waiting.count)
        while waiting.count >= Self.step { guard (try? engine.renderOffline(AVAudioFrameCount(Self.step), to: out)) == .success else { break }; let n = Int(out.frameLength), k = min(skip, n); skip -= k; v.append(contentsOf: UnsafeBufferPointer(start: out.floatChannelData![0] + k, count: n - k)) }
        return v
    }
}

/// The film's own sound between two places. Voices are never bent: whoever is speaking in the old scene goes on in their own voice, in step with their lips, and soon leaves the room to the music and the sounds around them. Everything around them keeps its pitch too and drifts away behind a closing door, softer and more muffled, until nothing is left to hear. In the new scene it is the same the other way round: voices are clear from the start, and the world around them comes into focus like the picture does, muffled at first, as if behind a door that opens. If it is ready early, the two melt into each other. The picture keeps its speed.
/// It runs exactly in step with the picture and is exactly as loud as the film, so once it is clear the film's normal sound takes over without a seam.
final class Tape {
    static let shared = Tape(); static let floor = 0.012, down = 1.5, up = 1.1, over = 0.25, mix = 0.9, said = 0.75, lead = 0.35; static let test = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private let q = DispatchQueue(label: "tape", qos: .userInteractive), lock = NSLock(); private var engine: AVAudioEngine?, stopping: DispatchWorkItem?, decks: [Deck] = [], spare: Voice?; private var latency = 0.0
    final class Deck { fileprivate var l: [Float] = [], r: [Float] = [], v: [Float] = [], voice: Voice?, start = 0.0, end = 0.0, plain = false, began = -1.0, pos = 0.0, said = 0.0, set = false, over = false, freed = -1.0, fade = 0.9, a = 0.0, b = 0.0, c = 0.0, d = 0.0; fileprivate let rising: Bool, film: () -> Double, lock: NSLock; private var heldL: [Float] = [], heldR: [Float] = [], first = true, centre = false
        fileprivate init(_ up: Bool, _ lock: NSLock, _ film: @escaping () -> Double) { rising = up; self.lock = lock; self.film = film; l.reserveCapacity(48000 * 6); r.reserveCapacity(48000 * 6); v.reserveCapacity(48000 * 6) }
        /// Everything collected so far, without the voices.
        func all() -> ([Float], [Float])? { guard let (a, b, c) = lock.withLock({ min(l.count, r.count, v.count) > 105600 ? (l, r, v) : nil }) else { return nil }; return Voice.still(a, b, c) }
        /// How much sound is here from a moment on.
        func reserve(_ t: Double) -> Double { lock.withLock { l.isEmpty || t < start - 0.05 ? 0 : start + Double(l.count) / 48000 - t } }
        var running: Bool { lock.withLock { began >= 0 && !over } }
        /// Folds the channels the way macOS does it when it plays a film, and takes the voices out: from the centre, where a film keeps them, or from the middle between left and right.
        fileprivate func add(_ t: Double, _ b: AVAudioPCMBuffer) { let n = Int(b.frameLength), c = b.floatChannelData!, wide = b.format.channelCount >= 6, half = Float(0.70710678); guard n > 0 else { return }
            var a = [Float](repeating: 0, count: n), d = a, m = a; if wide { for i in 0..<n { let x = c[2][i] * half; a[i] = c[0][i] + x + c[4][i] * half; d[i] = c[1][i] + x + c[5][i] * half } } else { for i in 0..<n { a[i] = c[0][i]; d[i] = c[1][i] } }
            if first { var x: Float = 0, y: Float = 0; if wide { for i in 0..<n { x += c[2][i] * c[2][i]; y += c[0][i] * c[0][i] + c[1][i] * c[1][i] } }; centre = wide && x > y * 0.02; lock.withLock { start = t }; first = false }
            if centre { for i in 0..<n { m[i] = c[2][i] * half } } else { for i in 0..<n { m[i] = (a[i] + d[i]) / 2 } }
            heldL += a; heldR += d; let w: [Float]; if let voice { w = voice.lift(m) } else { w = centre ? m : [Float](repeating: 0, count: n) }; let k = min(w.count, heldL.count); guard k > 0 else { return }
            for i in 0..<k { heldL[i] -= w[i]; heldR[i] -= w[i] }; lock.withLock { l += heldL[0..<k]; r += heldR[0..<k]; v += w[0..<k] }; heldL.removeFirst(k); heldR.removeFirst(k) } }
    var carries: Bool { lock.withLock { decks.contains { $0.plain && $0.set && !$0.over && $0.freed < 0 } } }   // tests ask whether sound out of memory is really playing
    private(set) var kept: [Float] = [], keptAt = 0.0, lost: [(Double, Double)] = [], slowest = 0.0   // tests look at what would be heard

    /// Gets the output ready while the pointer is in the player, so a click is answered at once.
    func warm() { q.async { self.stopping?.cancel(); let w = DispatchWorkItem { [weak self] in guard let self else { return }; if self.lock.withLock({ !self.decks.isEmpty }) { return self.warm() }; self.engine?.stop(); self.engine = nil; self.spare = nil; self.lock.withLock { self.decks = [] } }; self.stopping = w; self.q.asyncAfter(deadline: .now() + 8, execute: w)
        self.ready(); guard self.engine == nil else { return }; let e = AVAudioEngine(), j = Date(); let s = AVAudioSourceNode(format: Ear.out) { [unowned self] _, at, n, out in let b = UnsafeMutableAudioBufferListPointer(out); self.render(AVAudioTime.seconds(forHostTime: at.pointee.mHostTime), Int(n), b[0].mData!.assumingMemoryBound(to: Float.self), b[1].mData!.assumingMemoryBound(to: Float.self)); return noErr }
        e.attach(s); e.connect(s, to: e.mainMixerNode, format: Ear.out); e.mainMixerNode.outputVolume = Self.test ? 0 : Fader.house; e.prepare(); if (try? e.start()) != nil { self.engine = e; self.latency = e.outputNode.presentationLatency }; if Self.told { print(String(format: "tape: ready after %.0f ms, latency %.0f ms", -j.timeIntervalSinceNow * 1000, self.latency * 1000)) } } }
    /// As loud as the film, see `Loud`.
    func follow() { q.async { if !Self.test { self.engine?.mainMixerNode.outputVolume = Fader.house } } }
    /// One voice isolation is always ready, so a click never waits for it.
    private func ready() { if spare == nil { let j = Date(); spare = Voice(); if Self.told { print(String(format: "tape: voice isolation %@ after %.0f ms", spare == nil ? "missing" : "ready", -j.timeIntervalSinceNow * 1000)) } } }
    private func lend(_ k: Deck) { ready(); k.voice = spare; spare = nil; q.asyncAfter(deadline: .now() + 0.6) { if self.engine != nil { self.ready() } } }
    /// The old scene. `began` is called once the tape has taken over from the film's own sound.
    func leave(_ e: Engine, at now: Double, _ film: @escaping () -> Double, _ began: @escaping () -> Void) {
        warm(); if lock.withLock({ decks.contains { !$0.rising && !$0.over && $0.freed < 0 } }) { return began() }   // it still plays the scene last seen, and simply goes on
        let from = Date(), k = Deck(false, lock, film); e.sound(from: max(0, now - Self.lead), to: now + 2.2, wait: false) { [self] d in q.async { guard k.began < 0, let ear = Ear(e.ears) else { return }; self.lend(k); defer { k.voice = nil }
            let parts = d.compactMap { ear.hear($0, from: now - Self.lead, to: now + 2.2) }.flatMap { p in Self.slices(p.1).map { (p.0, $0) } }   // it begins with the first bit and works out the rest while that plays, so a busy Mac doesn't hold it up
            defer { if Self.told, k.began < 0 { print(String(format: "tape: old scene not taken over: %d pieces of film, %d of sound, %.2f s ahead, from %.2f, film at %.2f", d.count, parts.count, k.reserve(film()), k.start, film())) } }
            for (i, p) in parts.enumerated() { k.add(p.0, p.1); guard k.began < 0 else { continue }; let here = k.reserve(film()), late = -from.timeIntervalSinceNow
                if late > 0.4 || self.engine == nil { if Self.told { print(String(format: "tape: old scene too late, %.0f ms", late * 1000)) }; return }
                if here > 0.8 || i == parts.count - 1 && here > 0.7 { self.lock.withLock { self.decks.append(k); k.began = CACurrentMediaTime() + 0.01 }; if Self.told { print(String(format: "tape: old scene after %.0f ms, %.1f s of sound", late * 1000, here)) }; DispatchQueue.main.async(execute: began) } } } }
    }
    private static func slices(_ b: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] { let n = Int(b.frameLength), c = Int(b.format.channelCount)
        return stride(from: 0, to: n, by: 12000).compactMap { o in let k = min(12000, n - o); guard let x = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(k)) else { return nil }; x.frameLength = AVAudioFrameCount(k); for i in 0..<c { memcpy(x.floatChannelData![i], b.floatChannelData![i] + o, k * 4) }; return x }
    }
    /// The new scene. Its sound is collected as it arrives, and waits for the picture.
    func arrive(_ e: Engine, at t: Double, _ film: @escaping () -> Double) -> Deck {
        warm(); let k = Deck(true, lock, film); var ear: Ear?; e.sound(from: t, to: t + 3, wait: true) { [self] d in q.async { if ear == nil { ear = Ear(e.ears); self.lend(k) }; for x in d { if let (s, b) = ear?.hear(x, from: t - Self.lead, to: t + 3) { k.add(s, b) } } } }; return k
    }
    /// A few seconds left or right: the film's own sound out of memory, just as it is, from this moment until macOS plays it itself.
    func carry(_ e: Engine, at t: Double, _ film: @escaping () -> Double) -> Deck {
        warm(); let k = Deck(true, lock, film), j = Date(); k.plain = true; e.sound(from: t, to: t + 2.6, wait: false) { [self] d in q.async { guard !k.over, let ear = Ear(e.ears) else { return }
            for x in d { guard let (s, b) = ear.hear(x, from: t - 0.1, to: t + 2.6) else { continue }; for (i, p) in Self.slices(b).enumerated() { k.add(i == 0 ? s : 0, p); guard k.began < 0, k.reserve(film() + self.latency) > 0.1, self.engine != nil, !self.lock.withLock({ k.over }) else { continue }
                let now = CACurrentMediaTime(); self.lock.withLock { for o in self.decks where o.freed < 0 { o.freed = now; o.fade = 0.04 }; self.decks.append(k); k.began = now + 0.002 }; if Self.told { print(String(format: "tape: carries on after %.0f ms", -j.timeIntervalSinceNow * 1000)) } } } } }; return k
    }
    /// The film itself has joined. Both play the very same sound, so one hands over to the other.
    func hand(_ k: Deck?, over t: Double) { guard let k else { return }; lock.withLock { if k.began < 0 { k.over = true } else if k.freed < 0 { k.freed = CACurrentMediaTime(); k.fade = t } } }
    /// The picture runs. Now the sound winds up to meet it.
    func play(_ k: Deck) { q.async { self.warm(); guard self.engine != nil else { return }; let now = CACurrentMediaTime(); self.lock.withLock { for o in self.decks where o.freed < 0 { o.freed = now + 0.01; o.fade = Self.mix }; self.decks.append(k); k.began = now + 0.01 } } }
    /// Whatever still sounds lets go now, softly.
    func free(_ t: Double) { let now = CACurrentMediaTime(); lock.withLock { for o in decks where o.freed < 0 || o.freed + o.fade > now + t { let had = o.freed < 0 ? 1 : max(0.01, cos(.pi / 2 * min(1, max(0, (now - o.freed) / o.fade)))); o.fade = t / max(0.05, 1 - acos(had) / (.pi / 2)); o.freed = now - o.fade * acos(had) / (.pi / 2) } } }
    func drop(_ k: Deck?) { guard let k else { return }; lock.withLock { if k.began < 0 { k.over = true } else if k.freed < 0 { k.freed = CACurrentMediaTime(); k.fade = 0.3 } } }
    private static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil

    private func render(_ host: Double, _ n: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
        let clock = CACurrentMediaTime(); defer { if Self.test { slowest = max(slowest, (CACurrentMediaTime() - clock) * 48000 / Double(max(1, n))) } }; memset(l, 0, n * 4); memset(r, 0, n * 4); lock.lock(); defer { lock.unlock() }; let one = 1.0 / 48000
        for k in decks where !k.over && k.began >= 0 && !k.l.isEmpty { let count = k.l.count
            if !k.set, host + Double(n) * one > k.began { k.set = true; k.began = host; k.pos = k.film() + latency + (host - CACurrentMediaTime()); k.said = k.pos }
            var g1 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0, clear = 0.0
            guard k.set else { continue }
            k.l.withUnsafeBufferPointer { bl in k.r.withUnsafeBufferPointer { br in k.v.withUnsafeBufferPointer { bv in
            for i in 0..<n { let t = host - k.began + Double(i) * one; var g: Double, h: Double   // g is how much is heard of everything else, h how much of the voices
                if k.plain { g = min(1, max(0, t / 0.03)); h = g; clear = 1; a1 = 1 }   // the film's sound just as it is
                else if k.rising { let x = min(1, max(0, t / Self.up)), e = x * x * (3 - 2 * x); g = sin(.pi / 2 * min(1, max(0, t / Self.mix))); h = sin(.pi / 2 * min(1, max(0, (t - 0.3) / Self.mix))); if t > Self.up { g = max(0, 1 - (t - Self.up) / Self.over); h = g }
                    if i % 16 == 0 { g1 = tan(.pi * min(20000, 320 * pow(62, e)) / 48000); a1 = 1 / (1 + g1 * (g1 + 1.41421356)); a2 = g1 * a1; a3 = g1 * a2; clear = max(0, min(1, (e - 0.8) / 0.2)) } }
                else { let x = min(1, t / Self.down), left = max(0, Double(count) / 48000 - (k.pos - k.start)), e = x * x * (3 - 2 * x); if i % 16 == 0 { g1 = tan(.pi * 20000 * pow(Self.floor, e) / 48000); a1 = 1 / (1 + g1 * (g1 + 1.41421356)); a2 = g1 * a1; a3 = g1 * a2; clear = max(0, 1 - e / 0.12) }   // it goes out of focus like the picture, evenly in octaves
                    g = pow(max(0, 1 - x * x), 1.3) * min(1, t / 0.05) * min(1, left / 0.2)
                    let y = min(1, t / Self.said), rest = min(1, max(0, Double(count) / 48000 - 0.02 - (k.said - k.start)) / 0.4); h = (1 - y * y * (3 - 2 * y)) * min(1, t / 0.05) * rest * rest * (3 - 2 * rest) }
                if k.freed >= 0 { let f = (host + Double(i) * one - k.freed) / k.fade; if f >= 1 { k.over = true; break }; if f > 0, k.plain { g *= 1 - f; h = g } else if f > 0 { g *= cos(.pi / 2 * f); h *= cos(.pi / 2 * min(1, f * 1.5)) } }   // two people never talk at once for long
                if g <= 0, h <= 0, t > 0.1 { k.over = true; break }
                let p = (k.pos - k.start) * 48000, j = Int(p.rounded(.down)), p2 = (k.said - k.start) * 48000, j2 = Int(p2.rounded(.down)); k.pos += one; k.said += one; if j + 2 >= count, j2 + 2 >= count { if k.plain { if k.pos > k.start + Double(count) / 48000 + 1 { k.over = true; break }; continue }; k.over = true; break }
                func cubic(_ a: UnsafeBufferPointer<Float>, _ j: Int, _ f: Float) -> Float { let y0 = a[j - 1], y1 = a[j], y2 = a[j + 1], y3 = a[j + 2]; return y1 + 0.5 * f * (y2 - y0 + f * (2 * y0 - 5 * y1 + 4 * y2 - y3 + f * (3 * (y1 - y2) + y3 - y0))) }
                if j2 >= 1, j2 + 2 < count, h > 0 { let y = cubic(bv, j2, Float(p2 - Double(j2))) * Float(h * min(1, Double(count - 2 - j2) / 2400)); l[i] += y; r[i] += y }
                guard j >= 1, j + 2 < count else { continue }; g *= min(1, Double(count - 2 - j) / 2400); let f = Float(p - Double(j)), v = Float(g)
                if !k.plain {   // a gentle low pass that opens, or closes over the old scene
                    func open(_ y: Double, _ p: inout Double, _ q: inout Double) -> Float { let z = y - q, m = a1 * p + a2 * z, o = q + a2 * p + a3 * z; p = 2 * m - p; q = 2 * o - q; return Float(o + (y - o) * clear) }
                    l[i] += open(Double(cubic(bl, j, f)), &k.a, &k.b) * v; r[i] += open(Double(cubic(br, j, f)), &k.c, &k.d) * v
                } else { l[i] += cubic(bl, j, f) * v; r[i] += cubic(br, j, f) * v } }
            } } }
        }
        for p in [l, r] { for i in 0..<n where abs(p[i]) > 0.9 { p[i] = (p[i] < 0 ? -1 : 1) * (0.9 + 0.1 * tanh((abs(p[i]) - 0.9) * 10)) } }   // loud scenes round off instead of cracking
        decks.removeAll { $0.over }; if Self.test { if kept.isEmpty { keptAt = host } else { let off = host - keptAt - Double(kept.count) * one; if off > 0.002, off < 3 { lost.append((host, off)); kept.append(contentsOf: [Float](repeating: 0, count: Int(off * 48000))) } }; if kept.count < 48000 * 40 { kept.append(contentsOf: UnsafeBufferPointer(start: l, count: n)) } }
    }
    /// Tests keep what would be heard, and when it began.
    func save(_ url: URL, since: Double) { let k = lock.withLock { kept }; if !k.isEmpty { try? k.withUnsafeBytes { Data($0) }.write(to: url); print(String(format: "tape kept from %.2f s after the click", keptAt - since)) }; empty() }
    func levels(_ from: Double) -> [Int] { let k = lock.withLock { kept }, a = Int((from - keptAt) * 48000); defer { empty() }; guard !k.isEmpty else { return [] }; return (0..<26).map { i in let x = max(0, a + i * 2400), y = min(k.count, a + (i + 1) * 2400); guard x < y else { return 0 }; let r = x..<y; return r.count > 0 ? Int(sqrt(k[r].reduce(0) { $0 + $1 * $1 } / Float(r.count)) * 1000) : 0 } }
    func empty() { lock.withLock { kept = []; lost = []; slowest = 0 } }
}
