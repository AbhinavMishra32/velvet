import AVFoundation
import OSLog

// The sound of a disc, for Apple's player.
//
// Apple cannot open TrueHD. So the film's own sound comes out of the film untouched, is decoded
// here, placed in a room of speakers, and goes on in Apple's spatial format, a second at a time,
// next to the picture. What Apple does with it, the room around the head and the way it turns
// with it, is the same as for any film of its own.

/// Apple's spatial sound, made a packet at a time, and the small files it travels in.
final class Spatial {
    static let frame = 1024, lead = 2048
    /// Packets in a piece. The first of each can be played without the ones before.
    static let many = 48, piece = many * frame

    let seats: [Seat], input: AVAudioFormat
    private let output: AVAudioFormat, machine: AVAudioConverter, box: AVAudioCompressedBuffer
    private var pcm: AVAudioPCMBuffer
    /// What Apple's player has to know before the first piece.
    let head: Data

    static func seats(_ channels: Int, atmos: Bool) -> [Seat] {
        atmos ? Speakers.sixteen : channels > 6 ? [.l, .r, .c, .lfe, .ls, .rs, .lb, .rb] : channels > 2 ? [.l, .r, .c, .lfe, .ls, .rs] : [.l, .r]
    }

    init?(_ s: [Seat]) {
        seats = s
        let (tag, rate): (AudioChannelLayoutTag, Int) = switch s.count {
        case 16: (kAudioChannelLayoutTag_Atmos_9_1_6, 1_280_000)
        case 12: (kAudioChannelLayoutTag_Atmos_7_1_4, 1_280_000)
        case 8: (kAudioChannelLayoutTag_MPEG_7_1_C, 1_024_000)
        case 6: (kAudioChannelLayoutTag_MPEG_5_1_A, 768_000)
        default: (kAudioChannelLayoutTag_Stereo, 320_000)
        }
        guard let l = AVAudioChannelLayout(layoutTag: tag) else { return nil }
        input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: true, channelLayout: l)
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatAPAC, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 1024,
                                            mBytesPerFrame: 0, mChannelsPerFrame: UInt32(s.count), mBitsPerChannel: 0, mReserved: 0)
        guard let o = AVAudioFormat(streamDescription: &d, channelLayout: l) as AVAudioFormat? else { return nil }
        output = o
        guard let m = AVAudioConverter(from: input, to: output), let p = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 1024) else { return nil }
        // As it is: nothing measured, nothing turned down, and the first packet at once.
        m.contentSource = .passthrough
        m.dynamicRangeControlConfiguration = .none
        m.bitRate = rate
        m.audioSyncPacketFrequency = Self.many
        machine = m; pcm = p
        box = AVAudioCompressedBuffer(format: output, packetCapacity: 1, maximumPacketSize: max(4096, m.maximumOutputPacketSize))
        guard let h = Self.head(output, m) else { return nil }
        head = h
    }

    /// One packet from 1024 frames.
    func pack(_ samples: UnsafePointer<Float>) -> Data? {
        pcm.frameLength = 1024
        pcm.floatChannelData![0].update(from: samples, count: 1024 * seats.count)
        var given = false, e: NSError?
        box.packetCount = 0; box.byteLength = 0
        let s = machine.convert(to: box, error: &e) { [pcm] _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true; state.pointee = .haveData; return pcm
        }
        guard s != .error, box.packetCount > 0 else { return nil }
        return Data(bytes: box.data, count: Int(box.byteLength))
    }

    // MARK: Boxes

    private static func w(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).bigEndian) { Data($0) } }
    private static func box(_ k: String, _ parts: Data...) -> Data { let n = parts.reduce(8) { $0 + $1.count }; var d = Data(capacity: n); d += w(n); d += Data(k.utf8); parts.forEach { d += $0 }; return d }

    private static func head(_ f: AVAudioFormat, _ m: AVAudioConverter) -> Data? {
        var d: CMAudioFormatDescription?, a = f.streamDescription.pointee
        let c = m.magicCookie ?? Data(), l = f.channelLayout!
        a.mFramesPerPacket = 1024
        guard c.withUnsafeBytes({ CMAudioFormatDescriptionCreate(allocator: nil, asbd: &a, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: l.layout, magicCookieSize: c.count, magicCookie: $0.baseAddress, extensions: nil, formatDescriptionOut: &d) }) == noErr, let d else { return nil }
        var b: CMBlockBuffer?
        guard CMAudioFormatDescriptionCopyAsBigEndianSoundDescriptionBlockBuffer(allocator: nil, audioFormatDescription: d, flavor: .isoFamily, blockBufferOut: &b) == noErr, let b else { return nil }
        var entry = Data(count: b.dataLength)
        guard entry.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: $0.baseAddress!) }) == noErr else { return nil }
        let z = { (n: Int) in Data(count: n) }, unity = w(0x10000) + z(12) + w(0x10000) + z(12) + w(0x40000000)
        let table = box("stbl", box("stsd", z(4), w(1), entry), box("stts", z(8)), box("stsc", z(8)), box("stsz", z(12)), box("stco", z(8)))
        let media = box("mdia", box("mdhd", z(12), w(48000), w(0), Data([0x55, 0xC4]), z(2)), box("hdlr", z(8), Data("soun".utf8), z(12), Data("Sound\0".utf8)),
                        box("minf", box("smhd", z(8)), box("dinf", box("dref", z(4), w(1), box("url ", w(1)))), table))
        let track = box("trak", box("tkhd", w(7), z(8), w(1), z(4), w(0), z(8), z(4), Data([1, 0]), z(2), unity, z(8)), media)
        return box("ftyp", Data("iso6".utf8), w(1), Data("iso6mp41".utf8))
            + box("moov", box("mvhd", z(12), w(48000), w(0), w(0x10000), Data([1, 0]), z(10), unity, z(24), w(2)), track, box("mvex", box("trex", z(4), w(1), w(1), w(1024), w(0), w(0x01010000))))
    }

    /// Packets as a fragment. `at`: when the first is heard, in samples.
    static func fragment(_ packets: [Data], at: Int, number: Int, opens: Bool) -> Data {
        var sizes = Data()
        for p in packets { sizes += w(p.count) }
        func moof(_ offset: Int) -> Data {
            // Sizes for each, an offset to the first, and the first marked as one to begin with.
            let run = box("trun", w(0x201 | (opens ? 4 : 0)), w(packets.count), w(offset), opens ? w(0x02000000) : Data(), sizes)
            return box("moof", box("mfhd", z4, w(number)), box("traf", box("tfhd", w(0x020000), w(1)), box("tfdt", w(0x01000000), w(at >> 32), w(at)), run))
        }
        var d = moof(moof(0).count + 8)
        d += w(packets.reduce(8) { $0 + $1.count }); d += Data("mdat".utf8)
        packets.forEach { d += $0 }
        return d
    }
    private static let z4 = Data(count: 4)
}

/// Takes the packets of one track out of the fragments it comes in.
struct Unpack {
    private(set) var scale = 48000.0
    private var usual = (length: 0, size: 0), track = 0   // the sound's own track: a film with chapters brings a second one, with another clock
    private static func u(_ d: UnsafeRawBufferPointer, _ i: Int) -> Int { i >= 0 && i + 4 <= d.count ? Int(UInt32(bigEndian: d.loadUnaligned(fromByteOffset: i, as: UInt32.self))) : 0 }
    private static func each(_ d: UnsafeRawBufferPointer, _ r: Range<Int>, _ body: (Int, Range<Int>) -> Void) {
        var o = r.lowerBound
        while o + 8 <= r.upperBound { let z = u(d, o); guard z >= 8, o + z <= r.upperBound else { return }; body(u(d, o + 4), (o + 8)..<(o + z)); o += z }
    }
    private static func four(_ s: StaticString) -> Int { s.withUTF8Buffer { $0.reduce(0) { $0 << 8 | Int($1) } } }

    mutating func learn(_ head: Data) {
        var s = scale, u0 = usual, mine = track, defaults: [Int: (Int, Int)] = [:]
        head.withUnsafeBytes { d in
            Self.each(d, 0..<d.count) { k, moov in guard k == Self.four("moov") else { return }
                Self.each(d, moov) { k, r in
                    if k == Self.four("mvex") { Self.each(d, r) { k, x in if k == Self.four("trex") { defaults[Self.u(d, x.lowerBound + 4)] = (Self.u(d, x.lowerBound + 12), Self.u(d, x.lowerBound + 16)) } } }
                    if k == Self.four("trak") {
                        var id = 0, clock = 0, sound = false
                        Self.each(d, r) { k, m in
                            if k == Self.four("tkhd") { id = Self.u(d, m.lowerBound + (d[m.lowerBound] == 1 ? 20 : 12)) }
                            if k == Self.four("mdia") { Self.each(d, m) { k, h in
                                if k == Self.four("mdhd") { clock = Self.u(d, h.lowerBound + (d[h.lowerBound] == 1 ? 20 : 12)) }
                                if k == Self.four("hdlr") { sound = Self.u(d, h.lowerBound + 8) == Self.four("soun") }
                            } }
                        }
                        if sound, clock > 0 { mine = id; s = Double(clock) }
                    }
                }
            }
        }
        if let x = defaults[mine] { u0 = x }
        scale = s; usual = u0; track = mine
    }

    /// Each packet with its time, in samples at 48 kHz.
    func packets(_ body: Data) -> [(at: Int, data: Data)] {
        var out: [(Int, Data)] = []
        body.withUnsafeBytes { d in
            var o = 0
            while o + 8 <= d.count {
                let z = Self.u(d, o); guard z >= 8, o + z <= d.count else { return }
                defer { o += z }
                guard Self.u(d, o + 4) == Self.four("moof") else { continue }
                Self.each(d, (o + 8)..<(o + z)) { k, traf in guard k == Self.four("traf") else { return }
                    var length = usual.length, size = usual.size, now = 0, place = o + z + 8, other = false
                    Self.each(d, traf) { k, r in
                        let b = r.lowerBound, f = Self.u(d, b) & 0xFFFFFF
                        if other { return }
                        if k == Self.four("tfhd") {
                            if track != 0, Self.u(d, b + 4) != track { other = true; return }
                            var p = b + 8
                            if f & 1 != 0 { p += 8 }; if f & 2 != 0 { p += 4 }
                            if f & 8 != 0 { length = Self.u(d, p); p += 4 }
                            if f & 16 != 0 { size = Self.u(d, p) }
                        } else if k == Self.four("tfdt") { now = d[b] == 1 ? Self.u(d, b + 4) << 32 | Self.u(d, b + 8) : Self.u(d, b + 4) } else if k == Self.four("trun") {
                            let n = Self.u(d, b + 4); var p = b + 8
                            if f & 1 != 0 { place = o + Int(Int32(truncatingIfNeeded: Self.u(d, p))); p += 4 }
                            if f & 4 != 0 { p += 4 }
                            for _ in 0..<n {
                                var l = length, s = size
                                if f & 0x100 != 0 { l = Self.u(d, p); p += 4 }; if f & 0x200 != 0 { s = Self.u(d, p); p += 4 }
                                if f & 0x400 != 0 { p += 4 }; if f & 0x800 != 0 { p += 4 }
                                if place >= 0, s > 0, place + s <= d.count { out.append((Int((Double(now) / scale * 48000).rounded()), Data(bytes: d.baseAddress! + place, count: s))) }
                                now += l; place += s
                            }
                        }
                    }
                }
            }
        }
        return out
    }
}

/// Turns a film's own sound into speakers, from one place on, in order.
private final class Render {
    let seats: [Seat], format: AVAudioFormat?
    var stretch: Int, last = Int.min
    /// Whole frames, and the moment of the one after the last. At 48 kHz.
    var spare: [Float] = [], out: Int
    private(set) var found = 0
    var lost: Bool { mixer.lost }
    private let decoder: TrueHD, mixer: Mixer
    private var torn = false, into: Int?, skip = 0, rate = 48000, slower: AVAudioConverter?

    init(_ s: [Seat], from: Int, stretch k: Int, objects: Bool, format f: AVAudioFormat?) {
        seats = s; out = from; stretch = k; format = f
        mixer = Mixer(s); decoder = TrueHD(objects: objects)
    }

    /// Sound that lies further on than a moment. Up to there it is silent, and that silence is made
    /// a little at a time, only as far as somebody listens: a hole can be hours long.
    private(set) var held: (at: Int, data: Data)?
    private static let little = 4800

    func take(_ p: (at: Int, data: Data)) {
        held = nil
        if p.at - (into ?? out) > 2 * Self.little {
            held = p; _ = hush(to: p.at)
            return
        }
        p.data.withUnsafeBytes { r in
            let b = r.bindMemory(to: UInt8.self); var o = 0, at = p.at
            while o + 4 <= b.count, let (n, _) = TrueHD.measure(b.baseAddress! + o, b.count - o), o + n <= b.count {
                defer { o += n }
                guard let u = (try? decoder.decode(b.baseAddress! + o, n)) ?? nil else { torn = into != nil; continue }   // how long the hole is shows in the time of what comes next
                if found == 0, let f = u.objects.first, let s = Placing(f.data, offset: 0) { found = s.objects.count - s.beds.count }
                if u.rate != rate { rate = u.rate; slower = Self.slower(u.rate, format) }
                let length = u.count * 48000 / u.rate
                if let i = into {
                    // Only what cannot be rounding is a gap, or sound given twice.
                    if at - i > 1200 || at - i > 60 && torn { mixer.quiet((at - i) * u.rate / 48000); into = at }
                    else if i - at > 1200 || i - at > 20 && u.again { at += length; continue }
                } else {
                    if at > out { silence(at - out) } else { skip = out - at }
                    into = at
                }
                torn = false
                mixer.add(decoder.out, u, spatial: decoder.spatial)
                into! += length; at += length
            }
        }
        drain()
    }
    /// Nothing will come before this moment: silence, a little at a time. False once it is reached.
    func hush(to end: Int) -> Bool {
        guard end - (into ?? out) > 2 * Self.little else { return false }
        torn = into != nil
        if let i = into { mixer.quiet(Self.little * rate / 48000); into = i + Self.little; drain() } else { silence(Self.little) }
        return true
    }
    /// The end: what the mixer held back.
    func finish() { mixer.finish(); drain() }
    func silence(_ n: Int) { spare.append(contentsOf: repeatElement(0, count: n * seats.count)); out += n }

    private func drain() {
        guard !mixer.ready.isEmpty else { return }
        let n = seats.count, slow = slower.map { self.slow(mixer.ready, $0) }
        let have = (slow ?? mixer.ready).count / n, from = min(skip, have)
        skip -= from
        if from < have { if let slow { spare += slow[from * n..<have * n] } else { spare += mixer.ready[from * n..<have * n] }; out += have - from }
        mixer.ready.removeAll(keepingCapacity: true)
    }
    private static func slower(_ rate: Int, _ to: AVAudioFormat?) -> AVAudioConverter? {
        guard rate != 48000, let to else { return nil }
        let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), interleaved: true, channelLayout: to.channelLayout!)
        let c = AVAudioConverter(from: from, to: to); c?.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        return c
    }
    private func slow(_ x: [Float], _ c: AVAudioConverter) -> [Float] {
        let n = seats.count, frames = x.count / n
        guard let a = AVAudioPCMBuffer(pcmFormat: c.inputFormat, frameCapacity: AVAudioFrameCount(frames)), let b = AVAudioPCMBuffer(pcmFormat: c.outputFormat, frameCapacity: AVAudioFrameCount(frames)) else { return [] }
        a.frameLength = AVAudioFrameCount(frames); x.withUnsafeBufferPointer { a.floatChannelData![0].update(from: $0.baseAddress!, count: frames * n) }
        var given = false, e: NSError?
        c.convert(to: b, error: &e) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return a }
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength) * n))
    }
}

/// Makes the sound of a film as it is asked for, a second at a time.
final class Disc {
    enum Bit { case data(Data), done, fail }

    let head: Data, channels: Int
    private let q = DispatchQueue(label: "disc", qos: .userInitiated), seats: [Seat], cuts: [Int], end: Int
    /// Asks for a stretch of the film to be fetched, by its number.
    private let want: (Int) -> Void

    // The film's own sound, stretch by stretch, as it came.
    private var raw: [Int: [(at: Int, data: Data)]] = [:], whole = Set<Int>(), dead = Set<Int>()
    // What was made of it. `thin`: begins in silence, because the film before it was not there.
    private var made: [Int: Data] = [:], order: [Int] = [], thin = Set<Int>()
    private var jobs: [Job] = [], listeners: [Listener] = [], closed = false, soon = false, busy = false, found = 0
    private static let keep = 48 << 20; private let heavy: Int

    /// One place in the film being made into sound. There can be two: a second player may be somewhere else.
    private final class Job {
        var piece: Int, goal: Int, used = Date(), asked = Date()
        /// The first that is worth keeping. The one before it only brings the encoder up to speed.
        let first: Int
        let room: Render, coder: Spatial
        var packets: [Data] = [], sent = 0, number = 0
        var growing = Data(), taps: [Int: [(Bit) -> Void]] = [:]
        init?(_ k: Int, from: Int, _ s: Int, _ seats: [Seat], objects: Bool) {
            guard let c = Spatial(seats) else { return nil }
            piece = from; first = k; goal = k + 1; coder = c
            room = Render(seats, from: from * Spatial.piece + Spatial.lead, stretch: s, objects: objects, format: c.input)
        }
    }

    init?(channels n: Int, atmos: Bool, cuts c: [Double], long: Double, room: Int = 128 << 20, want w: @escaping (Int) -> Void) {
        seats = Spatial.seats(n, atmos: atmos); channels = seats.count
        guard let s = Spatial(seats) else { return nil }
        head = s.head; cuts = c.map { Int($0 * 48000) }; end = Int(long * 48000); want = w; heavy = min(128 << 20, max(64 << 20, room))
    }
    static func opens(_ codec: String) -> Bool { codec == "truehd" }
    /// How Apple names the layout, as its encoder writes it into the header.
    var codec: String { "apac.31.0\(channels == 16 ? 4 : channels == 12 ? 3 : channels == 8 ? 2 : channels == 6 ? 1 : 0)" }

    static let step = Double(Spatial.piece) / 48000
    static func piece(_ t: Double) -> Int { max(0, Int(t / step)) }
    var count: Int { max(1, (end + Spatial.piece - 1) / Spatial.piece) }
    /// Sounds that move, as the film's mix says.
    var moving: Int { q.sync { found } }
    var playlist: String {
        "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:2\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"sound.mp4\"\n"
            + (0..<count).map { String(format: "#EXTINF:%.5f,\ns%d.m4s\n", Self.step, $0) }.joined() + "#EXT-X-ENDLIST\n"
    }

    private func stretch(_ sample: Int) -> Int {
        var a = 0, b = cuts.count
        while a < b { let m = (a + b) / 2; if cuts[m] > sample { b = m } else { a = m + 1 } }
        return max(0, a - 1)
    }

    // MARK: In

    /// Sound out of the film, in its order, from a reading that began at a cut. Two readings overlap a
    /// little, and the times in a file are rounded, so what is there already is known by what is in it.
    /// What lies far from the stretches that were read is not theirs: a file that isn't whole yet can answer with another place.
    func arrive(_ all: [(at: Int, data: Data)], from cut: Int, to last: Int, since: Date) { q.async { [self] in
        let low = cuts[cut] - 240_000, high = (last < cuts.count ? cuts[last] : max(end, cuts[cuts.count - 1])) + 240_000
        let packets = all.filter { $0.at >= low && $0.at <= high }
        if packets.count < all.count { odd += all.count - packets.count; if odd == all.count - packets.count { Self.diary.notice("sound from another place was refused: \((all.first?.at ?? 0) / 48000) s for \(self.cuts[cut] / 48000) s") } }
        guard !closed, let final = packets.last else { return }
        for p in packets {
            let s = stretch(p.at)
            guard !known(p, s) else { continue }
            if let l = raw[s]?.last, l.at > p.at { raw[s]!.insert(p, at: raw[s]!.before(p.at + 1)) } else { raw[s, default: []].append(p) }
        }
        let now = stretch(final.at)
        if now > cut { settle(cut..<now, since) }
        pump()
    } }
    private func known(_ p: (at: Int, data: Data), _ s: Int) -> Bool {
        for s in s - 1...s + 1 {
            guard let l = raw[s], let f = l.first, let e = l.last, p.at > f.at - 200, p.at < e.at + 200 else { continue }
            var i = l.before(p.at - 200)
            while i < l.count, l[i].at < p.at + 200 { if l[i].data == p.data { return true }; i += 1 }
        }
        return false
    }
    /// These stretches have been read to their end, or nothing will come of them.
    func complete(_ s: Range<Int>, since: Date = .distantFuture, failed: Bool = false) { q.async { [self] in
        if failed { dead.formUnion(s.filter { !whole.contains($0) }); Self.diary.notice("no sound to be had at \(self.cuts[s.lowerBound] / 48000) s") } else { settle(s, since) }
        pump()
    } }
    /// Read to the end, unless some of it was let go again while it was being read, or there is nothing of it at all.
    private func settle(_ s: Range<Int>, _ since: Date) { for k in s where raw[k]?.isEmpty == false && gone[k].map({ $0 < since }) ?? true { whole.insert(k); dead.remove(k); gone[k] = nil } }
    private var gone: [Int: Date] = [:], odd = 0
    private static let diary = Logger(subsystem: "local.atmoscinema", category: "disc")   // only moments, never what is played
    func has(_ s: Int) -> Bool { q.sync { whole.contains(s) } }

    // MARK: Out

    func ask(_ k: Int, _ tap: @escaping (Bit) -> Void) { q.async { [self] in
        guard !closed, k >= 0, k < count else { return tap(.fail) }
        if thin.contains(k), whole.contains(stretch(k * Spatial.piece)) { forget(k) }
        if let d = made[k] {
            order.removeAll { $0 == k }; order.append(k); tap(.data(d)); tap(.done)
            // While it warms up on the piece before its first, it stands before the first.
            if let j = jobs.first(where: { k + 1 >= $0.first && k + 1 <= max($0.first, $0.piece) }) { j.goal = max(j.goal, k + 1); j.used = Date() }
            return pump()
        }
        let j: Job
        if let x = jobs.first(where: { k >= max($0.first, $0.piece) && k <= $0.piece + 2 }) { j = x } else { guard let x = begin(k) else { return tap(.fail) }; j = x }
        if k == j.piece, !j.growing.isEmpty { tap(.data(j.growing)) }
        j.taps[k, default: []].append(tap); j.goal = max(j.goal, k + 1); j.used = Date()
        pump()
    } }

    func made(_ k: Int) -> Bool { q.sync { made[k] != nil } }
    /// The film is left where it was. What was still being made there would only stand in the way.
    func jump(to k: Int) { q.async { [self] in
        guard !closed else { return }
        for j in jobs where !(j.first - 1...j.piece + 2).contains(k) { jobs.removeAll { $0 === j }; drop(j) }
        ask(k) { _ in }
    } }

    // MARK: The sound itself, for Velvet's own ears and its own stage. Never packed.

    /// Someone who wants a stretch of it as numbers, as it comes.
    private final class Listener {
        let room: Render, end: Int, wait: Bool, take: (Int, [Float]) -> Void; let until = Date() + 12
        init(_ r: Render, _ e: Int, _ w: Bool, _ t: @escaping (Int, [Float]) -> Void) { room = r; end = e; wait = w; take = t }
    }
    static let six: [Seat] = [.l, .r, .c, .lfe, .ls, .rs]

    /// The sound between two moments, in 5.1: what is here, and with `wait` also what is still on its way.
    func listen(from a: Double, to b: Double, wait: Bool, _ take: @escaping (Int, [Float]) -> Void) { q.async { [self] in
        guard !closed else { return }
        let from = max(0, Int(a * 48000)); var s = stretch(from)
        if !wait { while raw[s] == nil, s + 1 < cuts.count, cuts[s + 1] < Int(b * 48000) { s += 1 } }
        let r = Render(Self.six, from: from, stretch: s, objects: false, format: Self.layout(kAudioChannelLayoutTag_MPEG_5_1_A))
        r.last = from - 9600   // a little before, or the first tenth of a second would have to wait for a place to begin
        listeners.append(Listener(r, Int(b * 48000), wait, take)); hearken()
    } }
    private static func layout(_ t: AudioChannelLayoutTag) -> AVAudioFormat? { AVAudioChannelLayout(layoutTag: t).map { AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: true, channelLayout: $0) } }
    private func hearken() {
        listeners.removeAll { l in
            let r = l.room, was = r.out - r.spare.count / r.seats.count
            step(r, to: l.end)
            if !r.spare.isEmpty { let n = min(r.spare.count / r.seats.count, max(0, l.end - was)); if n > 0 { l.take(was, Array(r.spare.prefix(n * r.seats.count))) }; r.spare.removeAll() }
            return r.out >= l.end || !l.wait || l.until.timeIntervalSinceNow < 0
        }
    }
    /// Goes on up to a moment, as far as the film is here.
    private func step(_ r: Render, to end: Int) {
        while r.out < end {
            if let p = next(r) { r.take(p) } else if whole.contains(r.stretch), r.stretch < cuts.count - 1 { r.stretch += 1 } else { return }
        }
    }

    private var stage: (room: Render, at: Int)?
    /// Frames for the stage: 7.1.4, one after the other, from a moment on. Nil while the film isn't here.
    func frames(at a: Int, count n: Int) -> [Float]? { q.sync {
        guard !closed else { return nil }
        if stage == nil || a < stage!.at || a > stage!.room.out + 48000 {
            let from = max(0, a - 4800), r = Render(Speakers.twelve, from: from, stretch: stretch(max(0, from - 9600)), objects: true, format: Self.layout(kAudioChannelLayoutTag_Atmos_7_1_4))
            if raw[r.stretch] == nil, !whole.contains(r.stretch) { r.stretch = stretch(from) }
            r.last = from - 9600; stage = (r, from)
        }
        let r = stage!.room, z = r.seats.count
        step(r, to: a + n)
        if r.out < a + n, r.stretch >= cuts.count - 1, whole.contains(r.stretch) { r.finish(); if r.out < a + n { r.silence(a + n - r.out) } }
        let behind = min(a - stage!.at, r.spare.count / z)
        if behind > 0 { r.spare.removeFirst(behind * z); stage!.at += behind }
        guard stage!.at == a, r.spare.count >= n * z else { return nil }
        let d = Array(r.spare.prefix(n * z)); r.spare.removeFirst(n * z); stage!.at += n
        return d
    } }

    func close() { q.async { [self] in closed = true; let l = jobs; jobs = []; listeners = []; stage = nil; raw = [:]; made = [:]; l.forEach(drop) } }

    private func forget(_ k: Int) { made[k] = nil; thin.remove(k); order.removeAll { $0 == k } }
    private func drop(_ j: Job) { let t = j.taps.values.flatMap { $0 }; j.taps = [:]; t.forEach { $0(.fail) } }

    private func begin(_ k: Int, objects: Bool = true) -> Job? {
        while jobs.count >= 2 { let i = jobs.indices.min { jobs[$0].used < jobs[$1].used }!; drop(jobs.remove(at: i)) }
        dead = []
        let start = k * Spatial.piece, s = stretch(start), after = stretch(start + Spatial.piece - 1)
        var from = k, at = s
        if k > 0, whole.contains(stretch(start - Spatial.piece)), whole.contains(s) || raw[s] != nil {
            from = k - 1; at = stretch(start - Spatial.piece)
        } else if s != after, raw[s] == nil {
            // After a jump the film is there from the cut, and a second of sound can begin a little
            // sooner than that. It is silent up to the cut, rather than wait for more film.
            at = after; thin.insert(k)
        }
        guard let j = Job(k, from: from, at, seats, objects: objects && seats.count > 8) else { return nil }
        jobs.append(j)
        return j
    }

    /// Goes on as far as someone wants it, and as the film is here. A little at a time, so that whoever asks meanwhile is heard.
    private func pump() {
        guard !closed else { return }
        if !listeners.isEmpty { hearken() }
        guard !busy else { return }
        var more = false
        for j in jobs where jobs.contains(where: { $0 === j }) {
            let was = j.number
            while j.piece <= j.goal, j.piece < count, j.number == was {
                guard let p = next(j.room) else {
                    let last = j.room.stretch >= cuts.count - 1
                    if whole.contains(j.room.stretch) || dead.contains(j.room.stretch) {
                        if last { finish(j); break }
                        if !whole.contains(j.room.stretch), j.room.hush(to: cuts[j.room.stretch + 1]) { code(j); continue }
                        j.room.stretch += 1; continue
                    }
                    if -j.asked.timeIntervalSinceNow > 0.4 { j.asked = Date(); want(j.room.stretch) }
                    if !soon { soon = true; q.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.soon = false; self?.pump() } }
                    break
                }
                j.room.take(p); code(j)
                if j.room.found > found { found = j.room.found }
                if j.room.lost { again(j); break }
            }
            if j.number != was, j.piece <= j.goal, j.piece < count { more = true }
        }
        if more { busy = true; q.async { [weak self] in self?.busy = false; self?.pump() } }
    }
    private func next(_ j: Render) -> (at: Int, data: Data)? {
        if let h = j.held { return h }
        guard let l = raw[j.stretch] else { return nil }
        let i = l.before(j.last + 1)
        guard i < l.count else { return nil }
        j.last = l[i].at
        return l[i]
    }
    /// A mix of objects that never says where they are: the film's own 7.1 is played instead.
    private func again(_ j: Job) {
        jobs.removeAll { $0 === j }
        guard let n = begin(max(j.first, j.piece), objects: false) else { return drop(j) }
        n.taps = j.taps; n.goal = max(n.goal, j.goal); found = 0; pump()
    }

    /// Whole packets out of what is ready, and whole pieces out of those.
    private func code(_ j: Job) {
        let z = Spatial.frame * seats.count; var o = 0
        while j.room.spare.count - o >= z, j.piece < count {
            let d = j.room.spare.withUnsafeBufferPointer { j.coder.pack($0.baseAddress! + o) }
            o += z
            guard let d else { continue }
            j.packets.append(d)
            let full = j.sent + j.packets.count == Spatial.many
            if full || j.packets.count == 12 { send(j); if full { close(j) } }
        }
        if o > 0 { j.room.spare.removeFirst(o) }
    }
    private func send(_ j: Job) {
        j.number += 1
        defer { j.sent += j.packets.count; j.packets = [] }
        guard j.piece >= j.first else { return }
        let d = Spatial.fragment(j.packets, at: (j.piece * Spatial.many + j.sent) * Spatial.frame, number: j.number, opens: j.sent == 0)
        j.growing += d
        j.taps[j.piece]?.forEach { $0(.data(d)) }
    }
    private func close(_ j: Job) {
        let k = j.piece
        j.piece += 1; j.sent = 0
        guard k >= j.first else { return }
        made[k] = j.growing; j.growing = Data(); order.removeAll { $0 == k }; order.append(k)
        j.taps.removeValue(forKey: k)?.forEach { $0(.done) }
        var total = made.values.reduce(0) { $0 + $1.count }
        while total > Self.keep, order.count > 4 { total -= made.removeValue(forKey: order.removeFirst())?.count ?? 0 }
        // The film's own sound is large. What lies behind goes first, then what is furthest ahead.
        func size(_ s: Int) -> Int { raw[s]!.reduce(0) { $0 + $1.data.count } }
        var sum = raw.keys.reduce(0) { $0 + size($1) }
        let all = jobs.map(\.room.stretch) + listeners.map(\.room.stretch), near = Set(all.flatMap { [$0, $0 + 1] }), back = all.min() ?? 0
        while sum > heavy, let s = raw.keys.filter({ $0 < back }).min() ?? raw.keys.filter({ !near.contains($0) }).max() { sum -= size(s); raw[s] = nil; whole.remove(s); gone[s] = Date() }
    }
    /// The end of the film: what was held back, and silence to the end of the last piece.
    private func finish(_ j: Job) {
        j.room.finish(); code(j)
        while j.piece <= j.goal, j.piece < count { j.room.silence(Spatial.frame); code(j) }
    }
}

private extension Array where Element == (at: Int, data: Data) {
    /// How many come before a moment.
    func before(_ t: Int) -> Int {
        var a = 0, b = count
        while a < b { let m = (a + b) / 2; if self[m].at < t { a = m + 1 } else { b = m } }
        return a
    }
}
