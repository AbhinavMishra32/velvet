import Foundation

// Dolby TrueHD, decoded to the samples that went into it. Apple has no decoder for it.
//
// A stream is a run of access units of 1/1200 s. Each holds up to four substreams, and each of
// those adds channels to the ones under it: stereo, then 5.1, then 7.1, then the sixteen
// channels of an Atmos mix. Only the substreams the chosen mix is built from are read.
//
// A substream goes from bits to samples in one pass: Huffman codes to residuals, residuals
// through each channel's prediction filters, and the channels through the matrices that undo
// the encoder's. Samples lie a channel at a time, so that the filters run along memory and the
// matrices four samples at a time. Nothing is allocated once a stream is running.
//
// The structure of the stream was learned from truehdd (Apache-2.0) and FFmpeg (LGPL).

/// Bits, most significant first, out of memory that can be read a little past its end.
struct Bits {
    let base: UnsafePointer<UInt8>
    var at: Int
    /// In bits. Reading past it gives zeros, and `over` tells.
    let end: Int
    static let slack = 128

    init(_ base: UnsafePointer<UInt8>, from: Int = 0, count: Int) { self.base = base; at = from * 8; end = (from + count) * 8 }

    /// The next 57 bits or more, at the top of the word.
    @inline(__always) var word: UInt64 {
        UInt64(bigEndian: UnsafeRawPointer(base + at >> 3).loadUnaligned(as: UInt64.self)) << UInt64(at & 7)
    }
    @inline(__always) var over: Bool { at > end }

    @inline(__always) mutating func u(_ n: Int) -> Int {
        guard n > 0, at <= end else { at += n; return 0 }
        let v = word >> UInt64(64 - n)
        at += n
        return Int(v)
    }
    @inline(__always) mutating func s(_ n: Int) -> Int {
        guard n > 0, at <= end else { at += n; return 0 }
        let v = Int64(bitPattern: word) >> Int64(64 - n)
        at += n
        return Int(v)
    }
    @inline(__always) mutating func flag() -> Bool { u(1) != 0 }
    mutating func skip(_ n: Int) { at += n }

    /// Groups of `n` bits, each followed by one that says whether another comes.
    mutating func more(_ n: Int, _ most: Int) -> Int {
        var v = 0
        for _ in 0..<most {
            v += u(n)
            if !flag() { break }
            v = (v + 1) << n
        }
        return v
    }

    /// The remainder of the bits from `from` on, as the format's headers are checked.
    func remainder(from: Int, count: Int, poly: UInt32, width: Int) -> UInt32 {
        var r: UInt32 = 0
        let top = UInt32(1) << UInt32(width - 1), mask = top | (top - 1)
        for i in from..<from + count {
            let bit = UInt32(base[i >> 3] >> UInt8(7 - i & 7)) & 1
            r = ((r << 1) ^ (r & top != 0 ? poly : 0)) & mask ^ bit
        }
        return r
    }
}

/// A place in the room a channel belongs to.
enum Seat: UInt8 {
    case l, r, c, lfe, ls, rs, lb, rb, tfl, tfr, tsl, tsr, tbl, tbr, lw, rw, lfe2
    case lsc, rsc, cb, tc, lsd, rsd, tfc
}

final class TrueHD {
    enum Fault: Error { case header, parity, checksum, value, length, unsupported }

    /// One access unit, decoded. The samples stay valid until the next one.
    struct Unit {
        /// Samples in each channel.
        var count = 0
        var rate = 48000
        var channels = 0
        /// Where each channel belongs. Empty for the channels of an Atmos mix, whose metadata says.
        var seats: [Seat] = []
        /// The object metadata that came with it, and how many samples in it starts to count.
        var objects: [(data: [UInt8], offset: Int)] = []
        /// Covers the time of the unit before it, as one does after a join between two clips.
        var again = false
        /// Samples missing before it.
        var gap = 0
        /// It starts with everything a decoder needs.
        var opens = false
    }

    static let most = 160
    private static let wide = 18

    /// The channels of the unit, `most` samples apart, as 24-bit integers.
    let out: UnsafeMutablePointer<Int32>
    /// Units whose samples proved to be exactly the encoder's, and stretches that did not.
    private(set) var proven = 0, unproven = 0
    /// Whether the mix is an Atmos one, with objects.
    private(set) var spatial = false
    private(set) var dialogue = 0

    /// Whether to decode the Atmos mix where there is one, or the 7.1 made from it.
    let wantsObjects: Bool

    private let rows: UnsafeMutablePointer<Int32>
    private let held: UnsafeMutablePointer<UInt8>
    private let acc: UnsafeMutablePointer<Int64>
    private let change: UnsafeMutablePointer<Int64>
    private let past: UnsafeMutablePointer<Int32>
    private let layers: [Layer]
    private var unit = Unit()

    // What the last major sync said.
    private var synced = false
    private var rate = 48000, per = 40, substreams = 0, mask = 0, top = 0, flags = 0, plain = false
    private var seats: [Seat] = []
    private var info = -1
    /// The time the last unit was to be heard, in samples, modulo 65536.
    private var clock = -1
    /// A join has just been crossed, where the running check starts over.
    private var joined = true

    init(objects: Bool = true) {
        wantsObjects = objects
        out = .allocate(capacity: 16 * Self.most); out.initialize(repeating: 0, count: 16 * Self.most)
        rows = .allocate(capacity: Self.wide * Self.most); rows.initialize(repeating: 0, count: Self.wide * Self.most)
        held = .allocate(capacity: 8192 + Bits.slack); held.initialize(repeating: 0, count: 8192 + Bits.slack)
        acc = .allocate(capacity: Self.most); acc.initialize(repeating: 0, count: Self.most)
        change = .allocate(capacity: Self.most); change.initialize(repeating: 0, count: Self.most)
        past = .allocate(capacity: 2 * (Self.most + 8)); past.initialize(repeating: 0, count: 2 * (Self.most + 8))
        layers = (0..<4).map { _ in Layer() }
    }
    deinit {
        out.deallocate(); rows.deallocate(); held.deallocate()
        acc.deallocate(); change.deallocate(); past.deallocate()
    }

    /// After a jump, or damage: nothing is decoded until a unit that opens.
    func reset() { synced = false; clock = -1; joined = true; info = -1 }

    /// How many bytes the access unit at the start of these takes, and whether it opens.
    static func measure(_ p: UnsafePointer<UInt8>, _ n: Int) -> (bytes: Int, opens: Bool)? {
        guard n >= 4 else { return nil }
        let bytes = (Int(p[0] & 15) << 8 | Int(p[1])) * 2
        guard bytes >= 4 else { return nil }
        return (bytes, n >= 8 && p[4] == 0xF8 && p[5] == 0x72 && p[6] == 0x6F && p[7] & 0xFE == 0xBA)
    }

    /// Decodes one access unit. Nil while waiting for one that opens. After a throw, so it is
    /// until the next that does.
    func decode(_ p: UnsafePointer<UInt8>, _ n: Int) throws -> Unit? {
        guard let (bytes, opens) = Self.measure(p, n), bytes <= n, bytes <= 8190 else { reset(); throw Fault.length }
        guard synced || opens else { return nil }
        held.update(from: p, count: bytes)
        (held + bytes).update(repeating: 0, count: Bits.slack)
        do { try read(bytes, opens) } catch { reset(); throw error }
        return unit
    }

    // MARK: The unit

    private func read(_ bytes: Int, _ opens: Bool) throws {
        var b = Bits(held, count: bytes)
        b.skip(32)
        unit.objects.removeAll(keepingCapacity: true)
        unit.opens = opens; unit.again = false; unit.gap = 0
        if opens { try sync(&b) }

        // Where each substream ends. The first four bytes and these make a check of their own.
        let directory = b.at
        for i in 0..<substreams {
            let extra = b.flag()
            b.skip(1)
            layers[i].checked = b.flag()
            b.skip(1)
            layers[i].end = b.u(12) * 2
            if extra { b.skip(16) }
        }
        guard !b.over else { throw Fault.length }
        var parity: UInt8 = 0
        for i in 0..<4 { parity ^= held[i] }
        for i in directory / 8..<b.at / 8 { parity ^= held[i] }
        guard (parity ^ parity >> 4) & 15 == 15 else { throw Fault.parity }

        let start = b.at / 8
        var from = 0
        for i in 0..<substreams {
            let to = layers[i].end
            guard to >= from, start + to <= bytes else { throw Fault.length }
            if mask >> i & 1 == 1 { try substream(i, start + from, to - from) }
            from = to
        }
        unit.count = max(0, per - layers[top].padding)
        unit.rate = rate
        unit.channels = layers[top].matrixed + 1
        if spatial, start + from + 2 <= bytes { metadata(start + from, bytes) }
    }

    private func sync(_ b: inout Bits) throws {
        let from = b.at
        plain = b.u(32) & 1 == 1
        var six = 0, eight = 0, code = 0
        if plain {
            b.skip(8); code = b.u(4); b.skip(4 + 4 + 4 + 3 + 5)
        } else {
            code = b.u(4); b.skip(2 + 2 + 2 + 2)
            six = b.u(5); b.skip(2); eight = b.u(13)
        }
        guard code & 7 <= 2, code < 3 || code >= 8, b.u(16) == 0xB752 else { throw Fault.header }
        rate = (code & 8 != 0 ? 44100 : 48000) << (code & 7)
        per = 40 << (code & 7)
        flags = b.u(16)
        b.skip(16 + 16)
        substreams = b.u(4)
        let extended = b.u(4), kinds = b.u(8)
        guard 1...4 ~= substreams else { throw Fault.header }

        var bed = 0, only = false, moving = false
        dialogue = 0
        if plain { b.skip(64) } else {
            b.skip(6 + 4 + 7 + 6 + 6 + 5 + 6 + 5 + 5 + 6 + 6 + 1)
            if b.flag() {
                let length = b.at
                let more = (b.u(4) + 1) * 16
                if kinds >> 7 != 0 {
                    dialogue = b.u(5)
                    b.skip(6 + 5)
                    if b.flag() { only = b.flag(); moving = true } else {
                        let what = b.u(4)
                        if what & 1 != 0 { b.skip(2); only = b.flag(); if !only { b.skip(1); bed = b.u(10) } }
                        moving = what & 4 != 0
                    }
                }
                b.at = length + more
            }
        }
        b.at = (b.at + 15) & ~15
        let sum = b.remainder(from: from, count: b.at - from, poly: 0x2D, width: 16)
        guard !b.over, b.u(16) == Int(sum) else { throw Fault.checksum }

        // The mixes, each a set of substreams, and the fullest of them.
        let mixes = plain ? [1, kinds & 8 != 0 ? 3 : 0, 0, 0]
            : [1, kinds >> 2 & 3, kinds >> 4 & 7, kinds >> 7 != 0 ? 8 | (7 ^ (7 >> (extended & 3))) : 0]
        var mix = 0
        top = 0
        for s in (0..<substreams).reversed() where s < 3 || wantsObjects {
            if let m = mixes.firstIndex(where: { $0 >> s == 1 }) { mix = m; top = s; break }
        }
        mask = mixes[mix]
        spatial = mix == 3 && moving
        switch mix {
        case 1 where !plain: seats = Self.six(six)
        case 2: seats = Self.eight(eight, flags)
        case 3: seats = only ? [.lfe] : Self.sixteen(bed)
        default: seats = []
        }
        let new = kinds | extended << 8 | substreams << 12 | (plain ? 1 << 16 : 0)
        if info >= 0, new != info { clock = -1; joined = true }
        info = new
        synced = true
    }

    private func substream(_ i: Int, _ from: Int, _ count: Int) throws {
        let l = layers[i]
        var n = count
        if l.checked {
            guard n >= 2 else { throw Fault.length }
            n -= 2
            let (parity, sum) = Self.sums(held + from, n)
            guard parity == held[from + n], sum == held[from + n + 1] else { throw Fault.checksum }
        }
        var b = Bits(held, from: from, count: n)
        l.done = 0; l.padding = 0
        repeat { try block(&b, l, i) } while !b.flag()
        guard l.done == per, !b.over else { throw Fault.length }
        b.at = (b.at + 15) & ~15
        if b.end - b.at >= 32, b.u(18) == 0x348D3, b.flag() { l.padding = min(per, b.u(13)) }
        if i == top { unit.seats = seats.count == l.matrixed + 1 || spatial ? seats : Self.usual(l.matrixed + 1) }
    }

    // MARK: A block

    private func block(_ b: inout Bits, _ l: Layer, _ index: Int) throws {
        if b.flag() {
            if b.flag() { try restart(&b, l, index) }
            guard l.ready else { throw Fault.header }
            try header(&b, l)
        }
        guard l.ready, l.done + l.size <= per else { throw Fault.length }
        let bitsStated = l.protected ? b.u(16) : -1
        let started = b.at
        try residuals(&b, l)
        if bitsStated >= 0 {
            guard b.at - started == bitsStated else { throw Fault.length }
            b.skip(8)
        }
        for ch in l.first..<l.last + 1 { try filter(l, ch) }
        if index == top { matrices(l); finish(l) }
        l.done += l.size
    }

    private func restart(_ b: inout Bits, _ l: Layer, _ index: Int) throws {
        let from = b.at
        let kind = b.u(14)
        guard 0x31EA...0x31EC ~= kind else { throw Fault.header }
        let time = b.u(16), first = b.u(4), last = b.u(4), matrixed = b.u(4)
        let shift = b.u(4), seed = b.u(23)
        b.skip(4)
        let lsbs = b.u(5)
        b.skip(10)
        let protected = b.flag(), check = b.u(8)
        b.skip(1 + 2 + 1 + 12)
        guard first <= last + 1, kind != 0x31EA || matrixed <= 13  else { throw Fault.header }
        var assign = [Int](repeating: 0, count: 16), seen = 0
        for i in 0...matrixed {
            assign[i] = b.u(6)
            guard assign[i] <= matrixed, seen >> assign[i] & 1 == 0 else { throw Fault.header }
            seen |= 1 << assign[i]
        }
        let sum = b.remainder(from: from, count: b.at - from, poly: 0x1D, width: 8)
        guard b.at <= b.end, b.u(8) == Int(sum), !b.over else { throw Fault.checksum }

        if index == top {
            // The samples since the last restart, folded into a byte, against the encoder's.
            // Across a join between two clips they were never the same samples.
            if clock >= 0, time != (clock + per) & 0xFFFF {
                joined = true
                let missing = (time - clock - per) & 0xFFFF
                if time == clock { unit.again = true } else if missing <= rate * 3 / 40 { unit.gap = missing }
            }
            var c = l.check
            c ^= c >> 16
            c ^= c >> 8
            if l.ready, !joined { if c & 0xFF == UInt32(check) { proven += 1 } else { unproven += 1 } }
            joined = false
            l.time = time
        }
        l.begin()
        l.ready = true
        l.kind = kind; l.first = first; l.last = last; l.matrixed = matrixed
        l.shift = shift; l.seed = UInt32(seed); l.lsbs = lsbs; l.protected = protected
        for i in 0..<16 { l.assign[i] = assign[i] }
    }

    private func header(_ b: inout Bits, _ l: Layer) throws {
        if l.guards & 1 != 0, b.flag() { l.guards = b.u(8) }
        if l.guards & 0x80 != 0, b.flag() {
            l.size = b.u(9)
            guard 8...Self.most ~= l.size else { throw Fault.value }
        }
        if l.guards & 0x40 != 0, b.flag() { try matrixing(&b, l) }
        if l.guards & 0x20 != 0, b.flag() { for i in 0...l.matrixed { l.outShift[i] = b.s(4) } }
        if l.guards & 0x10 != 0, b.flag() { for i in 0...l.last { l.step[i] = b.u(4) } }
        for ch in l.first..<l.last + 1 where b.flag() {
            if l.guards & 8 != 0, b.flag() { try coefficients(&b, l, ch, 0) }
            if l.guards & 4 != 0, b.flag() { try coefficients(&b, l, ch, 1) }
            if l.order[ch] == 0, l.order[16 + ch] != 0 { l.scale[ch] = l.scale[16 + ch] }
            if l.guards & 2 != 0, b.flag() { l.offset[ch] = b.s(15) }
            l.code[ch] = b.u(2)
            l.width[ch] = b.u(5)
            guard l.width[ch] <= (l.kind == 0x31EC ? 31 : 24) else { throw Fault.value }
        }
        guard !b.over else { throw Fault.length }
    }

    private func coefficients(_ b: inout Bits, _ l: Layer, _ ch: Int, _ which: Int) throws {
        let at = which * 16 + ch, order = b.u(4)
        guard order <= (which == 0 ? 8 : 4) else { throw Fault.value }
        l.order[at] = order
        guard order > 0 else { return }
        l.scale[at] = b.u(4)
        let bits = b.u(5), up = b.u(3)
        guard l.scale[at] >= 8, 1...16 ~= bits, bits + up <= 16 else { throw Fault.value }
        let c = l.taps + at * 8
        for i in 0..<8 { c[i] = i < order ? Int32(b.s(bits) << up) : 0 }
        guard b.flag() else { return }
        guard which == 1 else { throw Fault.value }
        let width = b.u(4), by = b.u(4)
        // The filters' memory lies oldest first.
        let m = l.memory + at * 8
        for i in 0..<8 { m[7 - i] = i < order ? Int32(truncatingIfNeeded: b.s(width) << by) : 0 }
    }

    private func matrixing(_ b: inout Bits, _ l: Layer) throws {
        let n = l.matrixed + 1
        guard l.kind == 0x31EC else {
            l.matrices = b.u(4)
            for m in 0..<l.matrices {
                l.dest[m] = b.u(4)
                let fraction = b.u(4)
                l.bypass[m] = b.u(1)
                guard l.dest[m] < n, fraction <= 14 else { throw Fault.value }
                let row = l.mix + m * 18
                for i in 0..<18 { row[i] = 0 }
                for i in 0..<(l.kind == 0x31EA ? n + 2 : n) where b.flag() { row[i] = Int32(b.s(fraction + 2) << (18 - fraction)) }
                if l.kind == 0x31EB { l.dither[m] = b.u(4) }
            }
            return
        }
        // The Atmos layer's matrices move: each is given with how far it goes in one unit.
        if b.flag() {
            if b.flag() {
                l.matrices = b.u(4) + 1
                for m in 0..<l.matrices {
                    l.dest[m] = b.u(4)
                    l.fraction[m] = b.u(4)
                    l.up[m] = b.u(3) - 1
                    l.bypass[m] = b.u(2)
                    l.dither[m] = b.u(4)
                    l.used[m] = b.u(n)
                    guard l.dest[m] < n, l.fraction[m] <= 14 else { throw Fault.value }
                }
            }
            for m in 0..<l.matrices {
                let by = 18 + l.up[m] - l.fraction[m]
                for i in 0..<n { l.mix[m * 18 + i] = l.used[m] >> i & 1 != 0 ? Int32(truncatingIfNeeded: b.s(l.fraction[m] + 2) << by) : 0 }
            }
        }
        if b.flag() {
            if b.flag() {
                if b.flag() { for m in 0..<l.matrices { l.deltaBits[m] = b.u(4); l.deltaFine[m] = b.u(2) } }
                for m in 0..<l.matrices {
                    let by = 18 + l.up[m] - l.fraction[m] - l.deltaFine[m]
                    for i in 0..<n {
                        let on = l.deltaBits[m] > 0 && l.used[m] >> i & 1 != 0
                        l.move[m * 18 + i] = on ? Int32(truncatingIfNeeded: b.s(l.deltaBits[m] + 1) << by) : 0
                    }
                }
            }
        } else {
            for i in 0..<l.matrices * 18 { l.move[i] = 0 }
        }
    }

    /// The Huffman codes and low bits of a block, a sample of every channel at a time.
    private func residuals(_ b: inout Bits, _ l: Layer) throws {
        let first = l.first, last = l.last, many = max(0, last + 1 - first)
        for k in 0..<many {
            let ch = first + k, low = l.width[ch] - l.step[ch], code = l.code[ch]
            guard low >= 0, l.width[ch] <= l.lsbs, low <= 31 else { throw Fault.value }
            var centre = 0
            if code != 0 { centre = low + 2 - code < 0 ? 0 : 1 << (low + 2 - code) } else if low > 0 { centre = 1 << (low - 1) }
            l.plan[k] = Plan(row: rows + ch * Self.most + l.done, codes: Self.codes + code * 512, low: UInt64(low),
                             bias: Int64(l.offset[ch] - centre), step: Int64(l.step[ch]))
        }
        var taken = 0
        for m in 0..<l.matrices where l.bypass[m] > 0 { l.takes[taken] = m; taken += 1 }
        // A window on the bits, its first at the top. At least 56 are good after a fill, and no
        // sample takes more than 40, so the next is looked up while the fill is on its way.
        let from = b.at, size = l.size, plan = l.plan, lows = l.lows
        var next = UnsafeRawPointer(b.base + from >> 3), window: UInt64 = 0, have: UInt64 = 0, spent = 0
        @inline(__always) func take(_ n: UInt64) {
            window &<<= n
            have &-= n
            window |= UInt64(bigEndian: next.loadUnaligned(as: UInt64.self)) &>> have
            next += Int((63 &- have) >> 3)
            have |= 56
        }
        take(0)
        take(UInt64(from & 7))
        for n in 0..<size {
            for t in 0..<taken {
                let m = l.takes[t], bits = UInt64(l.bypass[m])
                lows[m * Self.most + n] = Int32(window >> (64 - bits))
                take(bits)
                spent += Int(bits)
            }
            for k in 0..<many {
                let p = plan[k]
                let code = p.codes[Int(window >> 55)]
                let length = UInt64(truncatingIfNeeded: code & 15)
                let low = ((window &<< length) >> 1) &>> (63 &- p.low)
                let v = (Int64(low) &+ Int64(code >> 4) &<< Int64(p.low) &+ p.bias) &<< p.step
                p.row[n] = Int32(truncatingIfNeeded: v)
                take(length &+ p.low)
                spent += Int(length &+ p.low)
            }
            guard from + spent <= b.end else { throw Fault.length }
        }
        b.at = from + spent
    }

    /// One channel's prediction filters, from residuals to samples, in place.
    private func filter(_ l: Layer, _ ch: Int) throws {
        let row = rows + ch * Self.most + l.done, n = l.size
        let a = l.memory + ch * 8, c = l.memory + (16 + ch) * 8
        let fir = l.order[ch], iir = l.order[16 + ch]
        if fir == 0 && iir == 0 {
            // Nothing to predict: only remember the last samples.
            for i in 0..<8 { a[i] = row[n - 8 + i]; c[i] = row[n - 8 + i] }
            return
        }
        let x = past, y = past + Self.most + 8
        x.update(from: a, count: 8); y.update(from: c, count: 8)
        let f = l.taps + ch * 8, g = l.taps + (16 + ch) * 8
        let shift = Int64(l.scale[ch]), mask = ~((Int64(1) << Int64(l.step[ch])) - 1)
        let most: Int64 = l.kind == 0x31EC ? 1 << 31 : 1 << 23
        var wrong: Int64 = 0

        // Compiled for each length it is given as a number. Each sample needs the one before it:
        // the terms are summed oldest first, so that only the last of them has to wait.
        @inline(__always) func run(_ fir: Int, _ iir: Int) {
            for i in 0..<n {
                var sum: Int64 = 0
                var t = fir - 1
                while t > 0 { sum &+= Int64(f[t]) &* Int64(x[7 + i - t]); t -= 1 }
                t = iir - 1
                while t >= 0 { sum &+= Int64(g[t]) &* Int64(y[7 + i - t]); t -= 1 }
                sum &+= Int64(f[0]) &* Int64(x[7 + i])
                let guess = sum >> shift
                let v = Int64(row[i]) &+ (guess & mask)
                let e = v &- guess
                wrong |= (v &+ most) | (e &+ most)
                x[8 + i] = Int32(truncatingIfNeeded: v)
                y[8 + i] = Int32(truncatingIfNeeded: e)
                row[i] = Int32(truncatingIfNeeded: v)
            }
        }
        // Past its length a filter's terms are zeros, so the next longer loop does as well.
        switch (fir, iir) {
        case (0...2, 0): run(2, 0)
        case (3...4, 0): run(4, 0)
        case (5, 0): run(5, 0)
        case (6, 0): run(6, 0)
        case (7, 0): run(7, 0)
        case (_, 0): run(8, 0)
        case (0...4, 1...2): run(4, 2)
        case (_, 1...2): run(8, 2)
        default: run(8, 4)
        }
        // Anything outside the range has a bit past it.
        guard wrong & ~(2 * most - 1) == 0 else { throw Fault.value }
        a.update(from: x + n, count: 8); c.update(from: y + n, count: 8)
    }

    // MARK: The matrices

    /// Undoes the encoder's mixing, a matrix at a time over the whole block.
    private func matrices(_ l: Layer) {
        let n = l.size, done = l.done, here = rows + done
        if l.kind == 0x31EA {
            let p = here + (l.matrixed + 1) * Self.most, q = p + Self.most
            var s = l.seed
            for i in 0..<n {
                let t = s >> 7
                p[i] = Int32(Int8(truncatingIfNeeded: s >> 15)) << Int32(l.shift)
                q[i] = Int32(Int8(truncatingIfNeeded: t)) << Int32(l.shift)
                s = (t ^ t << 5 ^ s << 16) & 0x7FFFFF
            }
            l.seed = s
        } else if done == 0 {
            var s = l.seed
            for i in 0..<l.noiseCount(per) {
                let t = s >> 15
                l.noise[i] = Self.table[Int(t)]
                s = (s << 8 ^ t ^ t << 5) & 0x7FFFFF
            }
            l.seed = s
        }
        let terms = l.matrixed + (l.kind == 0x31EA ? 3 : 1)
        let around = l.noiseCount(per) - 1
        let slope = Int64(65536 / per) << 2
        for m in 0..<l.matrices {
            let to = l.dest[m], mix = l.mix + m * 18, move = l.move + m * 18
            var moving = false, begun = false
            for i in 0..<terms {
                let k = Int64(mix[i])
                if k != 0 {
                    let row = here + i * Self.most
                    if begun { for j in 0..<n { acc[j] &+= Int64(row[j]) &* k } } else { for j in 0..<n { acc[j] = Int64(row[j]) &* k } }
                    begun = true
                }
                if move[i] != 0 { moving = true }
            }
            if !begun { for j in 0..<n { acc[j] = 0 } }
            if l.kind == 0x31EC, moving {
                for j in 0..<n { change[j] = 0 }
                for i in 0..<terms where move[i] != 0 {
                    let row = here + i * Self.most, k = Int64(move[i])
                    for j in 0..<n { change[j] &+= Int64(row[j]) &* k }
                }
                for j in 0..<n { acc[j] &+= (change[j] >> 18) &* Int64(j + done) &* slope }
            }
            if l.kind != 0x31EA, l.dither[m] != 0 {
                let step = l.matrices - m, by = Int64(11 + l.dither[m])
                for j in 0..<n {
                    let i = j + done
                    acc[j] &+= Int64(l.noise[(step * (2 * i + 1) + i) & around]) << by
                }
            }
            let row = here + to * Self.most
            if l.bypass[m] > 0 {
                let low = l.lows + m * Self.most
                for j in 0..<n { row[j] = Int32(truncatingIfNeeded: acc[j] >> 18) &+ low[j] }
            } else {
                let mask = ~((Int32(1) << Int32(l.step[to])) - 1)
                for j in 0..<n { row[j] = Int32(truncatingIfNeeded: acc[j] >> 18) & mask }
            }
        }
        if l.kind == 0x31EC, done + n == per {
            for i in 0..<l.matrices * 18 { l.mix[i] &+= l.move[i] }
        }
    }

    /// Puts each channel in its place, and folds the samples into the running check.
    private func finish(_ l: Layer) {
        let n = l.size
        for ch in 0...l.matrixed {
            let from = rows + ch * Self.most + l.done, to = out + l.assign[ch] * Self.most + l.done
            let by = l.outShift[ch]
            var fold: Int32 = 0
            if by == 0 {
                for i in 0..<n { let v = from[i]; to[i] = v; fold ^= v }
            } else if by > 0 {
                let k = Int32(by)
                for i in 0..<n { let v = from[i] &<< k; to[i] = v; fold ^= v }
            } else {
                let k = Int32(-by)
                for i in 0..<n { let v = from[i] &>> k; to[i] = v; fold ^= v }
            }
            l.check ^= (UInt32(bitPattern: fold) & 0xFFFFFF) << UInt32(ch & 7)
        }
        if l.done + n == per { clock = l.time; l.time = (l.time + per) & 0xFFFF }
    }

    // MARK: What rides along

    /// The Atmos metadata, which follows the substreams. The sound does not depend on it.
    private func metadata(_ from: Int, _ bytes: Int) {
        let head = held[from] ^ held[from + 1]
        let count = (Int(held[from] & 15) << 8 | Int(held[from + 1])) * 2
        guard count >= 4, (head ^ head >> 4) & 15 == 15, from + 2 + count <= bytes, flags & 0x1000 != 0 else { return }
        var b = Bits(held, from: from + 2, count: count)
        let spare = UInt8(b.u(4)), length = b.u(12)
        guard length > 0, length + 3 <= count else { return }
        var parity: UInt8 = 0xA9 ^ (spare << 4 | spare)
        for i in from + 2..<from + 1 + count { parity ^= held[i] }
        guard parity == held[from + 1 + count] else { return }
        let end = b.at + length * 8
        if b.u(2) == 3 { _ = b.more(2, 16) }
        if b.u(3) == 7 { _ = b.more(3, 10) }
        while b.at < end {
            let id = b.u(5)
            if id == 0 { break }
            let timed = b.flag()
            let offset = timed ? b.more(11, 2) : 0
            if b.flag() { _ = b.more(11, 2) }
            if b.flag() { _ = b.more(2, 16) }
            if b.flag() { b.skip(8) }
            if !b.flag() {
                let aligned = timed ? false : b.flag()
                if aligned { b.skip(2) }
                if timed || aligned { b.skip(7) }
            }
            let size = b.more(8, 4)
            guard b.at + size * 8 <= end else { return }
            if id == 11 {
                var data = [UInt8](); data.reserveCapacity(size)
                for _ in 0..<size { data.append(UInt8(b.u(8))) }
                unit.objects.append((data, offset))
            } else { b.skip(size * 8) }
        }
    }

    // MARK: Tables

    private static func usual(_ n: Int) -> [Seat] {
        switch n {
        case 1: [.c]
        case 2: [.l, .r]
        case 6: [.l, .r, .c, .lfe, .ls, .rs]
        case 8: [.l, .r, .c, .lfe, .ls, .rs, .lb, .rb]
        default: Array([Seat.l, .r, .c, .lfe, .ls, .rs, .lb, .rb, .tfl, .tfr, .tsl, .tsr, .tbl, .tbr, .lw, .rw].prefix(n))
        }
    }
    private static func pick(_ bits: Int, _ groups: [[Seat]]) -> [Seat] {
        groups.enumerated().flatMap { bits >> $0.offset & 1 == 1 ? $0.element : [] }
    }
    private static func six(_ bits: Int) -> [Seat] { pick(bits, [[.l, .r], [.c], [.lfe], [.ls, .rs], [.tfl, .tfr]]) }
    private static func eight(_ bits: Int, _ flags: Int) -> [Seat] {
        flags & 0x800 != 0 ? pick(bits, [[.l, .r], [.c], [.lfe], [.ls, .rs], [.tsl, .tsr]])
            : pick(bits, [[.l, .r], [.c], [.lfe], [.ls, .rs], [.tfl, .tfr], [.lsc, .rsc], [.lb, .rb], [.cb], [.tc], [.lsd, .rsd], [.lw, .rw], [.tfc], [.lfe2]])
    }
    private static func sixteen(_ bits: Int) -> [Seat] {
        pick(bits, [[.l, .r], [.c], [.lfe], [.ls, .rs], [.lb, .rb], [.tfl, .tfr], [.tsl, .tsr], [.tbl, .tbr], [.lw, .rw], [.lfe2]])
    }

    /// Nine bits to a value and a length, for no code and for each of the three: value << 4 | length.
    private static let codes: UnsafePointer<Int16> = {
        let t = UnsafeMutablePointer<Int16>.allocate(capacity: 2048)
        t.initialize(repeating: 0, count: 2048)
        for (which, positive, small) in [(1, 4, 2), (2, 2, 1), (3, 1, 0)] {
            for bits in 0..<512 {
                var value = 0, length = 0
                if bits & 0x100 != 0 {
                    value = bits >> (8 - small) & (1 << small - 1); length = 1 + small
                } else {
                    let rest = UInt8(bits & 0x7F)
                    let zeros = min(6, rest == 0 ? 7 : rest.leadingZeroBitCount - 1)
                    length = zeros == 6 ? 9 : 3 + zeros
                    value = bits & 0x80 != 0 ? positive + zeros : -1 - zeros
                }
                t[which * 512 + bits] = Int16(value << 4 | length)
            }
        }
        return UnsafePointer(t)
    }()

    /// What a byte becomes when one to eight more have followed it.
    private static let steps: UnsafePointer<UInt8> = {
        let t = UnsafeMutablePointer<UInt8>.allocate(capacity: 8 * 256)
        for v in 0..<256 { t[v] = (0..<8).reduce(UInt8(v)) { r, _ in r << 1 ^ (r & 0x80 != 0 ? 0x63 : 0) } }
        for k in 1..<8 { for v in 0..<256 { t[k * 256 + v] = t[Int(t[(k - 1) * 256 + v])] } }
        return UnsafePointer(t)
    }()

    /// The parity and checksum of a substream, eight bytes at a time.
    private static func sums(_ p: UnsafePointer<UInt8>, _ n: Int) -> (UInt8, UInt8) {
        let t = steps
        var all: UInt64 = 0, sum: UInt8 = 0xA2, i = 0
        while i + 8 <= n {
            let w = UnsafeRawPointer(p + i).loadUnaligned(as: UInt64.self)
            all ^= w
            // Little-endian: the first byte is the lowest, and has the furthest to go.
            var v = UInt8(truncatingIfNeeded: w >> 56) ^ t[7 * 256 + Int(sum)]
            v ^= t[6 * 256 + Int(w & 255)] ^ t[5 * 256 + Int(w >> 8 & 255)] ^ t[4 * 256 + Int(w >> 16 & 255)]
            v ^= t[3 * 256 + Int(w >> 24 & 255)] ^ t[2 * 256 + Int(w >> 32 & 255)] ^ t[256 + Int(w >> 40 & 255)] ^ t[Int(w >> 48 & 255)]
            sum = v
            i += 8
        }
        all ^= all >> 32; all ^= all >> 16; all ^= all >> 8
        var parity = UInt8(truncatingIfNeeded: all) ^ 0xA9
        while i < n { parity ^= p[i]; sum = t[Int(sum)] ^ p[i]; i += 1 }
        return (parity, sum)
    }

    private static let table: [Int32] = [
        30, 51, 22, 54, 3, 7, -4, 38, 14, 55, 46, 81, 22, 58, -3, 2, 52, 31, -7, 51, 15, 44, 74, 30, 85, -17, 10, 33, 18, 80, 28, 62,
        10, 32, 23, 69, 72, 26, 35, 17, 73, 60, 8, 56, 2, 6, -2, -5, 51, 4, 11, 50, 66, 76, 21, 44, 33, 47, 1, 26, 64, 48, 57, 40,
        38, 16, -10, -28, 92, 22, -18, 29, -10, 5, -13, 49, 19, 24, 70, 34, 61, 48, 30, 14, -6, 25, 58, 33, 42, 60, 67, 17, 54, 17, 22, 30,
        67, 44, -9, 50, -11, 43, 40, 32, 59, 82, 13, 49, -14, 55, 60, 36, 48, 49, 31, 47, 15, 12, 4, 65, 1, 23, 29, 39, 45, -2, 84, 69,
        0, 72, 37, 57, 27, 41, -15, -16, 35, 31, 14, 61, 24, 0, 27, 24, 16, 41, 55, 34, 53, 9, 56, 12, 25, 29, 53, 5, 20, -20, -8, 20,
        13, 28, -3, 78, 38, 16, 11, 62, 46, 29, 21, 24, 46, 65, 43, -23, 89, 18, 74, 21, 38, -12, 19, 12, -19, 8, 15, 33, 4, 57, 9, -8,
        36, 35, 26, 28, 7, 83, 63, 79, 75, 11, 3, 87, 37, 47, 34, 40, 39, 19, 20, 42, 27, 34, 39, 77, 13, 42, 59, 64, 45, -1, 32, 37,
        45, -5, 53, -6, 7, 36, 50, 23, 6, 32, 9, -21, 18, 71, 27, 52, -25, 31, 35, 42, -1, 68, 63, 52, 26, 43, 66, 37, 41, 25, 40, 70]
}

private struct Plan {
    var row: UnsafeMutablePointer<Int32>
    var codes: UnsafePointer<Int16>
    var low: UInt64
    var bias: Int64
    var step: Int64
}

/// What one substream carries from block to block. Two filters a channel: the second of each
/// pair of tables starts at sixteen.
private final class Layer {
    var ready = false, protected = false, checked = false
    var end = 0
    var kind = 0, first = 0, last = 0, matrixed = 0, shift = 0, lsbs = 0, time = 0
    var seed: UInt32 = 0, check: UInt32 = 0
    var guards = 0xFF, size = 8, matrices = 0
    var done = 0, padding = 0

    private let ints = UnsafeMutablePointer<Int>.allocate(capacity: 16 * 24)
    private let words = UnsafeMutablePointer<Int32>.allocate(capacity: 256 * 2 + 288 * 2)
    let lows = UnsafeMutablePointer<Int32>.allocate(capacity: 16 * TrueHD.most)
    let noise = UnsafeMutablePointer<Int32>.allocate(capacity: 256)
    let plan = UnsafeMutablePointer<Plan>.allocate(capacity: 16)

    let assign, outShift, step, offset, code, width: UnsafeMutablePointer<Int>
    let order, scale: UnsafeMutablePointer<Int>
    let dest, fraction, up, bypass, dither, used, deltaBits, deltaFine, takes: UnsafeMutablePointer<Int>
    let taps, memory, mix, move: UnsafeMutablePointer<Int32>

    init() {
        let i = ints
        assign = i; outShift = i + 16; step = i + 32; offset = i + 48; code = i + 64; width = i + 80
        order = i + 96; scale = i + 128
        dest = i + 160; fraction = i + 176; up = i + 192; bypass = i + 208; dither = i + 224; used = i + 240
        deltaBits = i + 256; deltaFine = i + 272; takes = i + 288
        taps = words; memory = words + 256; mix = words + 512; move = words + 800
        lows.initialize(repeating: 0, count: 16 * TrueHD.most)
        noise.initialize(repeating: 0, count: 256)
        begin()
    }
    deinit { ints.deallocate(); words.deallocate(); lows.deallocate(); noise.deallocate(); plan.deallocate() }

    /// Everything as a restart leaves it.
    func begin() {
        ints.initialize(repeating: 0, count: 16 * 24)
        words.initialize(repeating: 0, count: 256 * 2 + 288 * 2)
        for ch in 0..<16 { width[ch] = 24 }
        guards = 0xFF; size = 8; matrices = 0; check = 0
    }

    func noiseCount(_ per: Int) -> Int { per <= 64 ? 64 : per <= 128 ? 128 : 256 }
}
