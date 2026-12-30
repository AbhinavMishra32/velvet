import Foundation

// Where the sounds of an Atmos mix are, and the room they are played into.
//
// A mix is a dozen or so sounds, each with a place that moves. Apple takes no moving sounds from
// an app, only speakers, so every sound is placed between the speakers of a room: 9.1.6 for
// Apple's player, 7.1.4 for Velvet's own stage. How is laid down in ETSI TS 103 420 (what the
// metadata says) and TS 103 448 (how to place it), and was checked against
// SpatialAudioBridge and truehdd's oamd (both Apache-2.0).

/// What one packet of object metadata says.
struct Placing {
    struct Spot: Equatable {
        var at = SIMD3<Float>(0.5, 0.5, 0)   // left to right, front to back, floor to ceiling
        var size = SIMD3<Float>.zero
        var zone = 0, raised = true, snaps = false, screen = false
        var parted: Float = 0
    }
    struct Moment { var active = false, gain = -128, spot = Spot() }
    struct Trim { var usual = true, off = false, surround: Float = 0, height: Float = 0 }

    var starts = 0
    /// When each moment begins, and how long the way to it takes.
    var moments: [(at: Int, ramp: Int)] = []
    var beds: [Seat] = []
    var objects: [[Moment]] = []
    var trimming = 0, trims: [Trim] = [], untrimmed: [Bool] = []

    /// Nil when it cannot be read, or places sounds in a way nothing here knows.
    init?(_ data: [UInt8], offset: Int) {
        let padded = data + [UInt8](repeating: 0, count: Bits.slack)
        guard padded.withUnsafeBufferPointer({ p in
            var b = Bits(p.baseAddress!, count: data.count)
            return read(&b, offset)
        }) else { return nil }
    }

    private mutating func read(_ b: inout Bits, _ offset: Int) -> Bool {
        guard b.u(2) == 0 else { return false }
        var count = b.u(5)
        if count == 31 { count += b.u(7) }
        count += 1
        // Which of them are speakers.
        if b.flag() { if b.flag() { beds = [.lfe] } } else {
            let what = b.u(4)
            if what & 1 != 0 {
                b.skip(1)
                for _ in 0..<(b.flag() ? b.u(3) + 2 : 1) {
                    if b.flag() { beds.append(.lfe) } else if b.flag() {
                        let bits = b.u(10)
                        for (i, group) in [[0, 1], [2], [3], [4, 5], [6, 7], [8, 9], [10, 11], [12, 13], [14, 15], [16]].enumerated() where bits >> i & 1 == 1 {
                            beds += group.compactMap { Seat(rawValue: UInt8($0)) }
                        }
                    } else {
                        let bits = b.u(17)
                        beds += (0..<17).filter { bits >> $0 & 1 == 1 }.compactMap { Seat(rawValue: UInt8($0)) }
                    }
                }
            }
            if what & 2 != 0 { return false }   // a sound field, not sounds
            if what & 4 != 0 { if b.u(5) == 31 { b.skip(7) } }
            if what & 8 != 0 { b.skip((b.u(4) + 1) * 8) }
        }
        let alternate = b.flag()
        var elements = b.u(4)
        if elements == 15 { elements += b.u(5) }
        for _ in 0..<elements {
            let kind = b.u(4), size = (b.more(4, 4) + 1) * 8, end = min(b.at + size, b.end)
            if alternate { b.skip(4) }
            b.skip(1)
            switch kind {
            case 1: guard sounds(&b, count, offset) else { return false }
            case 2: trim(&b, count)
            case 5: finer(&b)
            default: break
            }
            if b.over { return false }
            b.at = max(b.at, end)
        }
        return !objects.isEmpty
    }

    private mutating func sounds(_ b: inout Bits, _ count: Int, _ offset: Int) -> Bool {
        switch b.u(2) {
        case 0: starts = offset
        case 1: starts = offset + [8, 16, 18, 24][b.u(2)]
        case 2: starts = offset + b.u(5)
        default: return false
        }
        moments = []
        let blocks = b.u(3) + 1
        for _ in 0..<blocks {
            let at = b.u(6) * 32
            let ramp: Int
            switch b.u(2) {
            case 0: ramp = 0
            case 1: ramp = 512
            case 2: ramp = 1536
            default: ramp = b.flag() ? [32, 64, 128, 256, 320, 480, 1000, 1001, 1024, 1600, 1601, 1602, 1920, 2000, 2002, 2048][b.u(4)] : b.u(11)
            }
            moments.append((at, ramp))
        }
        if !b.flag() { b.skip(5) }
        objects = []
        var before = [Int](repeating: 0, count: blocks)
        for o in 0..<count {
            var line: [Moment] = []
            for k in 0..<blocks {
                var m = Moment()
                m.active = !b.flag()
                let last = line.last ?? Moment()
                // One: said in full. Two: as before. Three: what has changed.
                let basic = !m.active ? 0 : k == 0 ? 1 : b.u(2)
                if basic == 2 { m.gain = last.gain } else if basic != 0 {
                    m.gain = last.gain
                    let said = basic == 1 ? 3 : b.u(2)
                    if said & 1 != 0 {
                        switch b.u(2) {
                        case 0: m.gain = 0
                        case 1: m.gain = -128
                        case 2: let i = b.u(6); m.gain = i <= 14 ? 15 - i : 14 - i
                        default: m.gain = o == 0 ? 0 : before[k]
                        }
                    }
                    if said & 2 != 0, !b.flag() { b.skip(5) }
                }
                before[k] = m.gain
                let place = !m.active || o < beds.count ? 0 : k == 0 ? 1 : b.u(2)
                if place == 2 { m.spot = last.spot } else if place != 0 { m.spot = spot(&b, last.spot, place == 1 ? 15 : b.u(4), k > 0) }
                if b.flag() { b.skip((b.u(4) + 1) * 8) }
                line.append(m)
                if b.over { return false }
            }
            objects.append(line)
        }
        return true
    }

    private func spot(_ b: inout Bits, _ last: Spot, _ said: Int, _ later: Bool) -> Spot {
        var s = last
        if said & 1 != 0 {
            if later, b.flag() {
                s.at += SIMD3(Float(b.s(3)) / 62, 0, 0)
                s.at += SIMD3(0, Float(b.s(3)) / 62, 0)
                s.at += SIMD3(0, 0, Float(b.s(3)) / 15)
            } else {
                let x = Float(b.u(6)) / 62, y = Float(b.u(6)) / 62, up: Float = b.flag() ? 1 : -1
                s.at = SIMD3(x, y, Float(b.u(4)) / 15 * up)
            }
            s.at = s.at.clamped(lowerBound: SIMD3(0, 0, -1), upperBound: SIMD3(1, 1, 1))
            if b.flag(), !b.flag() { b.skip(4) }   // how far outside the room: it plays from the wall
        }
        if said & 2 != 0 { let z = b.u(3); s.zone = z == 7 ? 0 : z; s.raised = b.flag() }
        if said & 4 != 0 {
            switch b.u(2) {
            case 1: s.size = SIMD3(repeating: Float(b.u(5)) / 31)
            case 2: let w = Float(b.u(5)), d = Float(b.u(5)), h = Float(b.u(5)); s.size = SIMD3(w, d, h) / 31
            default: s.size = .zero
            }
        }
        if said & 8 != 0 { s.screen = b.flag(); if s.screen { b.skip(5) } }
        s.snaps = b.flag()
        return s
    }

    private mutating func trim(_ b: inout Bits, _ count: Int) {
        b.skip(4)
        trimming = b.u(2)
        let steps: [Float] = [6, 3, 1.5, 0.75, -0.75, -1.5, -3, -4.5, -6, -7.5, -9, -10.5, -12, -13.5, -15, -36]
        if trimming == 2 {
            trims = (0..<9).map { _ in
                var t = Trim()
                t.usual = b.flag()
                if t.usual { return t }
                t.off = b.flag()
                if t.off { return t }
                let has = b.u(5)
                if has & 1 != 0 { b.skip(4) }
                if has & 2 != 0 { t.surround = steps[b.u(4)] }
                if has & 4 != 0 { t.height = steps[b.u(4)] }
                if has & 8 != 0 { b.skip(5) }
                if has & 16 != 0 { b.skip(5) }
                return t
            }
        }
        if b.flag() { untrimmed = (0..<count).map { _ in b.flag() } }
    }

    /// Sounds split in two, and places said more finely.
    private mutating func finer(_ b: inout Bits) {
        func each(_ body: (Int, Int) -> Void) {
            for o in objects.indices where o >= beds.count { for k in objects[o].indices where objects[o][k].active { body(o, k) } }
        }
        if b.flag() {
            var r = b, parts: [(Int, Int, Float)] = []
            each { o, k in
                guard r.flag() else { return }
                switch r.u(2) {
                case 0: parts.append((o, k, [0.500755, 0.608529, 0.704833, 1][r.u(2)]))
                case 1: if let p = parts.last, p.0 == o { parts.append((o, k, p.2)) }
                case 2: parts.append((o, k, Self.parting[r.u(6)]))
                default: r.skip(6)
                }
            }
            for (o, k, v) in parts { objects[o][k].spot.parted = v }
            b = r
        }
        if b.flag() {
            var r = b, moves: [(Int, Int, SIMD3<Float>)] = []
            let step: [Float] = [1, 2, -1, -2]
            each { o, k in
                guard r.flag() else { return }
                let has = r.u(3)
                var d = SIMD3<Float>.zero
                if has & 1 != 0 { d.x = step[r.u(2)] / 310 }
                if has & 2 != 0 { d.y = step[r.u(2)] / 310 }
                if has & 4 != 0 { d.z = step[r.u(2)] / 75 }
                moves.append((o, k, d))
            }
            for (o, k, d) in moves { objects[o][k].spot.at = (objects[o][k].spot.at + d).clamped(lowerBound: SIMD3(0, 0, -1), upperBound: SIMD3(1, 1, 1)) }
            b = r
        }
    }

    private static let parting: [Float] = [
        0, 0, 0.004026, 0.00716, 0.012731, 0.020173, 0.028485, 0.04021, 0.050582, 0.063601, 0.079914, 0.100299, 0.125666, 0.140532, 0.157027, 0.175282,
        0.195417, 0.217536, 0.241718, 0.268002, 0.296377, 0.326766, 0.359017, 0.392895, 0.428081, 0.464184, 0.500755, 0.537316, 0.573389, 0.608529, 0.642346, 0.674524,
        0.704833, 0.733123, 0.75932, 0.783416, 0.805451, 0.825506, 0.843686, 0.860112, 0.874914, 0.888222, 0.900168, 0.910875, 0.920461, 0.929035, 0.936698, 0.943544,
        0.949656, 0.955112, 0.95998, 0.964322, 0.968195, 0.974729, 0.979923, 0.98405, 0.98733, 0.989935, 0.992874, 0.994955, 0.996817, 0.99821, 0.998993, 1]
}

/// A room of speakers, and how loud each plays a sound that is somewhere in it.
struct Speakers {
    /// In Apple's order for each layout.
    static let twelve: [Seat] = [.l, .r, .c, .lfe, .ls, .rs, .lb, .rb, .tfl, .tfr, .tbl, .tbr]
    static let sixteen: [Seat] = [.l, .r, .c, .lfe, .ls, .rs, .lb, .rb, .lw, .rw, .tfl, .tfr, .tsl, .tsr, .tbl, .tbr]

    let seats: [Seat]
    private struct Place { var channel: Int, at: SIMD3<Float>, kind: Int }
    private let places: [Place]
    private static let front = 1, centre = 2, wide = 4, side = 8, back = 16, above = 32

    init(_ seats: [Seat]) {
        self.seats = seats
        places = seats.enumerated().compactMap { i, s in Self.place(s).map { Place(channel: i, at: $0.0, kind: $0.1) } }
    }

    private static func place(_ s: Seat) -> (SIMD3<Float>, Int)? {
        switch s {
        case .l: (SIMD3(0, 0, 0), front)
        case .r: (SIMD3(1, 0, 0), front)
        case .c: (SIMD3(0.5, 0, 0), centre)
        case .ls: (SIMD3(0, 0.5, 0), side)
        case .rs: (SIMD3(1, 0.5, 0), side)
        case .lb: (SIMD3(0, 1, 0), back)
        case .rb: (SIMD3(1, 1, 0), back)
        case .lw: (SIMD3(0, 0.2929, 0), wide)
        case .rw: (SIMD3(1, 0.2929, 0), wide)
        case .tfl: (SIMD3(0.25, 0.25, 1), above)
        case .tfr: (SIMD3(0.75, 0.25, 1), above)
        case .tsl: (SIMD3(0.25, 0.5, 1), above)
        case .tsr: (SIMD3(0.75, 0.5, 1), above)
        case .tbl: (SIMD3(0.25, 0.75, 1), above)
        case .tbr: (SIMD3(0.75, 0.75, 1), above)
        default: nil
        }
    }

    /// A channel made for a speaker: that one, or the ones around where it would be.
    func bed(_ s: Seat) -> [Float] {
        var g = [Float](repeating: 0, count: seats.count)
        if let i = seats.firstIndex(of: s) { g[i] = 1; return g }
        let near: [Seat] = switch s {
        case .lfe2: [.lfe]
        case .lw: [.l]
        case .rw: [.r]
        case .tsl: [.tfl, .tbl]
        case .tsr: [.tfr, .tbr]
        case .lsc: [.l, .c]
        case .rsc: [.r, .c]
        case .cb: [.lb, .rb]
        case .tfc: [.tfl, .tfr]
        case .tc: [.tfl, .tfr, .tbl, .tbr]
        case .lsd: [.ls]
        case .rsd: [.rs]
        default: []
        }
        // A wide speaker of its own is quieter when the front one has to stand in for it.
        let level: Float = s == .lw || s == .rw ? Float(0.5).squareRoot() : 1 / Float(max(1, near.count)).squareRoot()
        for n in near { if let i = seats.firstIndex(of: n) { g[i] = level } }
        return g
    }

    private static func shut(_ s: Placing.Spot) -> Int {
        let zone = switch s.zone {
        case 1: back
        case 2: side | wide
        case 3: front | wide | side
        case 4: side | wide | back
        case 5: front | centre | wide
        default: 0
        }
        return s.raised ? zone : zone | above
    }

    /// The places a sound may jump to, nearest first where two are as near.
    private static let stops: [(SIMD3<Float>, Int)] = {
        let all: [(SIMD3<Float>, Int)] = [
            (SIMD3(0.5, 0, 0), centre), (SIMD3(0.5, 0, -1), above),
            (SIMD3(0.25, 0.75, 1), above), (SIMD3(0.5, 0.75, 1), above), (SIMD3(0.75, 0.75, 1), above),
            (SIMD3(0.25, 0.5, 1), above), (SIMD3(0.5, 0.5, 1), above), (SIMD3(0.75, 0.5, 1), above),
            (SIMD3(0.25, 0.25, 1), above), (SIMD3(0.5, 0.25, 1), above), (SIMD3(0.75, 0.25, 1), above),
            (SIMD3(0, 1, 0), back), (SIMD3(0.5, 1, 0), back), (SIMD3(1, 1, 0), back),
            (SIMD3(0, 0.5, 0), side), (SIMD3(1, 0.5, 0), side), (SIMD3(0, 0.2929, 0), wide), (SIMD3(1, 0.2929, 0), wide),
            (SIMD3(0, 0, 0), front), (SIMD3(1, 0, 0), front), (SIMD3(0, 0, -1), above), (SIMD3(1, 0, -1), above)]
        return all
    }()

    /// How loud each speaker plays the sound `o` of a mix.
    func gains(_ spot: Placing.Spot, _ o: Int, _ said: Placing) -> [Float] {
        var s = spot
        if !s.raised { s.at.z = 0 }
        let shut = Self.shut(s)
        if s.snaps, !s.screen {
            var best = Float.infinity, to = s.at
            for (p, kind) in Self.stops where kind & shut == 0 {
                let d = s.at - p, far = d.x * d.x / 16 + 4 * d.y * d.y + 32 * d.z * d.z
                if far < best { best = far; to = p }
            }
            s.at = to; s.size = .zero; s.parted = 0
        }
        let open = places.filter { $0.kind & shut == 0 }
        var g = [Float](repeating: 0, count: seats.count)
        let level = s.parted > 0 ? split(open, s) : s.size != .zero ? wide(open, s) : point(open, s.at)
        let trim = powf(10, trim(s.at, open, o, said) / 20)
        for (p, v) in zip(open, level) { g[p.channel] = v * trim }
        return g
    }

    private func trim(_ at: SIMD3<Float>, _ open: [Place], _ o: Int, _ said: Placing) -> Float {
        let around = open.count { $0.kind & (Self.wide | Self.side | Self.back) != 0 }, over = open.count { $0.kind == Self.above }
        func part(_ n: Int) -> Float { min(1, Float(n) / 4) }
        let most = min(0, -4.5 + 3 * part(around) + 1.5 * part(over))
        let usual = most * min(1, max(0, min(1, at.y / 0.6)) + max(0, min(1, (abs(at.z) - 0.2) / 0.8)))
        if o < said.untrimmed.count, said.untrimmed[o] { return 0 }
        guard said.trimming == 2 else { return said.trimming == 1 ? 0 : usual }
        let t = said.trims[(around == 0 ? 0 : around < 4 ? 1 : 2) + (over == 0 ? 0 : over < 3 ? 3 : 6)]
        if t.usual { return usual }
        return t.off ? 0 : (at.y >= 0.5 ? t.surround : t.surround * 2 * at.y) + t.height * abs(at.z)
    }

    // MARK: Between speakers

    /// How much of a sound at `at` a speaker at `here` plays, with others along the same line.
    private func share(_ here: Float, _ at: Float, _ others: some Sequence<Float>) -> Float {
        var next: Float?
        for v in others where here >= at ? v < here : v > here { next = next.map { here >= at ? max($0, v) : min($0, v) } ?? v }
        guard let next else { return 1 }
        // Another stands between it and the sound.
        if (next > at && here > at) || (next < at && here < at) || (next == at && here == at) { return 0 }
        return max(0, cosf((here - at) / (next - here) * .pi / 2))
    }
    private func x(_ p: [Place], _ v: Float) -> [Float] {
        p.map { t in share(t.at.x, v, p.lazy.filter { $0.at.z == t.at.z && $0.at.y == t.at.y }.map(\.at.x)) }
    }
    private func y(_ p: [Place], _ v: Float) -> [Float] {
        p.map { t in share(t.at.y, v, p.lazy.filter { $0.at.z == t.at.z }.map(\.at.y)) }
    }
    private func z(_ p: [Place], _ v: Float) -> [Float] { p.map { t in share(t.at.z, v, p.lazy.map(\.at.z)) } }

    private func point(_ p: [Place], _ at: SIMD3<Float>) -> [Float] {
        let a = x(p, at.x), b = y(p, at.y), c = z(p, at.z)
        return p.indices.map { a[$0] * b[$0] * c[$0] }
    }

    private func split(_ p: [Place], _ s: Placing.Spot) -> [Float] {
        let by = min(s.parted, 1 - abs(s.at.x - 0.5) * 2) / 2
        let l = x(p, s.at.x - by), r = x(p, s.at.x + by), b = y(p, s.at.y), c = z(p, s.at.z)
        return Self.even(p.indices.map { Double((l[$0] + r[$0]) * b[$0] * c[$0]) }).map(Float.init)
    }

    private static func even(_ g: [Double]) -> [Double] {
        let all = max(1e-5, g.reduce(0) { $0 + $1 * $1 }.squareRoot())
        return g.map { $0 / all }
    }

    /// A sound with a size is many, spread over the room around where it is, and along the walls.
    private func wide(_ p: [Place], _ s: Placing.Spot) -> [Float] {
        let many = [20, 20, 8], at = [Double(s.at.x), Double(s.at.y), Double(max(0, s.at.z))]
        let size = [s.size.x, s.size.y, s.size.z].map { v -> Double in
            let w = Double(v)
            return w < 1e-5 ? 0 : w <= 0.2 ? 1.5 * w : w <= 0.5 ? 7 / 3 * w - 1 / 6 : w <= 0.75 ? 3.2 * w - 0.6 : 4 * w - 1.2
        }
        let reach = (0..<3).map { max(size[$0], 2 / Double(many[$0] - 1)) }
        let sorted = size.sorted(by: >), whole = 2 / 3 * sorted[0] + 2 / 9 * sorted[1] + 1 / 9 * sorted[2]
        let power = whole > 0.5 ? 6 - (whole - 0.5) * 4 / 2.3 : 6
        func weight(_ v: Double, _ axis: Int) -> Double { pow(10, -pow(1.5 * (v - at[axis]) / reach[axis], 4)) }
        func pan(_ axis: Int, _ v: Double) -> [Float] { axis == 0 ? x(p, Float(v)) : axis == 1 ? y(p, Float(v)) : z(p, Float(v)) }
        func raise(_ v: Double) -> Double { if power == 6 { let c = v * v * v; return c * c }; return pow(v, power) }

        let sums = (0..<3).map { axis -> [Double] in
            var sum = [Double](repeating: 0, count: p.count)
            for k in 0..<many[axis] {
                let v = Double(k) / Double(many[axis] - 1), w = weight(v, axis)
                if w < 1e-9 { continue }
                for (j, g) in pan(axis, v).enumerated() where g > 0 { sum[j] += raise(Double(g) * w) }
            }
            return sum
        }
        let inside = Self.even(p.indices.map { pow(sums[0][$0] * sums[1][$0] * sums[2][$0], 1 / power) })
        var walls = [Double](repeating: 0, count: p.count)
        for axis in 0..<3 { for v in [0.0, 1] {
            let w = weight(v, axis)
            for (j, g) in pan(axis, v).enumerated() where g > 0 { walls[j] += raise(Double(g) * w) * sums[(axis + 1) % 3][j] * sums[(axis + 2) % 3][j] }
        } }
        walls = Self.even(walls)
        let within = (0..<3).reduce(1.0) { r, a in
            let d = min(at[a], 1 - at[a])
            return r * (d < reach[a] || d < 0.2 ? d / max(reach[a], 0.2) : 1)
        }
        let spread = Self.even(p.indices.map { pow(walls[$0] + within * inside[$0], 1 / power) })
        // A small one is still mostly a point.
        let turn = min(1, whole / 0.2) * .pi / 2, one = point(p, s.at)
        return Self.even(p.indices.map { cos(turn) * Double(one[$0]) + sin(turn) * spread[$0] }).map(Float.init)
    }
}

/// Plays the channels of a decoder into a hall: the sounds where they are, moving smoothly
/// between the places they are given, and never louder than the format can hold.
final class Mixer {
    let hall: Speakers
    /// What is ready: whole frames, a sample of each speaker after the other.
    var ready: [Float] = []
    /// Object metadata that could not be used.
    private(set) var strange = 0
    /// Whether a mix of objects has been given no places for longer than one may wait.
    private(set) var lost = false
    /// The least the limiter has let through.
    private(set) var lowest: Float = 1

    private let n: Int
    private struct Event { var at: Int, channel: Int, gains: [Float], ramp: Int }
    private var events: [Event] = []
    private var clock = 0, placed = false
    private var seats: [Seat] = []
    private let gains, steps, aims: UnsafeMutablePointer<Float>
    private var left = [Int](repeating: 0, count: 16)
    private var known: [(spot: Placing.Spot, gains: [Float])?] = Array(repeating: nil, count: 16)
    private let sound, mix: UnsafeMutablePointer<Float>
    private var held: [(samples: [Float], count: Int)] = [], heldCount = 0

    init(_ seats: [Seat]) {
        hall = Speakers(seats); n = seats.count
        gains = .allocate(capacity: 16 * n); gains.initialize(repeating: 0, count: 16 * n)
        steps = .allocate(capacity: 16 * n); steps.initialize(repeating: 0, count: 16 * n)
        aims = .allocate(capacity: 16 * n); aims.initialize(repeating: 0, count: 16 * n)
        sound = .allocate(capacity: 16 * TrueHD.most); sound.initialize(repeating: 0, count: 16 * TrueHD.most)
        mix = .allocate(capacity: n * TrueHD.most); mix.initialize(repeating: 0, count: n * TrueHD.most)
        late = [Float](repeating: 0, count: Self.ahead * n)
    }
    deinit { gains.deallocate(); steps.deallocate(); aims.deallocate(); sound.deallocate(); mix.deallocate() }

    /// One unit of a decoder's, up to 160 samples of each channel, that many apart.
    func add(_ samples: UnsafePointer<Int32>, _ unit: TrueHD.Unit, spatial: Bool) {
        let count = unit.count, channels = min(16, unit.channels)
        for c in 0..<channels {
            let from = samples + c * TrueHD.most, to = sound + c * TrueHD.most
            for i in 0..<count { to[i] = Float(from[i]) * (1 / 8_388_608) }
        }
        if spatial { place(unit) } else if unit.seats != seats || !placed {
            seats = unit.seats
            for i in 0..<16 * n { gains[i] = 0 }
            for (c, s) in seats.enumerated().prefix(16) { set(c, hall.bed(s), 0) }
            placed = true
        }
        guard placed else {
            // The places come a few units after the sound does: it waits for them, whole.
            if lost { return }   // nobody has said where they are, and more of them wouldn't help
            held.append((Array(UnsafeBufferPointer(start: sound, count: channels * TrueHD.most)), count))
            heldCount += count
            if heldCount > 24000 { lost = true }
            return
        }
        if !held.isEmpty {
            let now = Array(UnsafeBufferPointer(start: sound, count: channels * TrueHD.most))
            let waiting = held + [(now, count)]
            held = []; clock -= heldCount; heldCount = 0
            for w in waiting { w.samples.withUnsafeBufferPointer { sound.update(from: $0.baseAddress!, count: $0.count) }; play(w.count, channels) }
        } else { play(count, channels) }
    }

    /// Silence, where the stream is missing or broken. What moves goes on moving.
    func quiet(_ count: Int) {
        var left = count
        guard placed else {   // it waits its turn behind the sound that waits
            while left > 0, !lost { let k = min(left, TrueHD.most); held.append(([Float](repeating: 0, count: 16 * TrueHD.most), k)); heldCount += k; left -= k; if heldCount > 24000 { lost = true } }
            return
        }
        while left > 0 { let k = min(left, TrueHD.most); play(k, 0); left -= k }
    }

    private func set(_ c: Int, _ g: [Float], _ ramp: Int) {
        for s in 0..<n {
            aims[c * n + s] = g[s]
            if ramp == 0 { gains[c * n + s] = g[s]; steps[c * n + s] = 0 } else { steps[c * n + s] = (g[s] - gains[c * n + s]) / Float(ramp + 1) }
        }
        left[c] = ramp == 0 ? 0 : ramp + 1
    }

    private func place(_ unit: TrueHD.Unit) {
        let now = clock + heldCount
        for o in unit.objects {
            guard let p = Placing(o.data, offset: o.offset) else { strange += 1; continue }
            for c in 0..<min(16, unit.channels, p.objects.count) {
                for (k, m) in p.objects[c].enumerated() {
                    var g: [Float]
                    if !m.active || m.gain == -128 { g = [Float](repeating: 0, count: n) } else {
                        if c < p.beds.count { g = hall.bed(p.beds[c]) } else if let old = known[c], old.spot == m.spot, p.trimming == 0, p.untrimmed.isEmpty { g = old.gains } else {
                            g = hall.gains(m.spot, c, p)
                            known[c] = p.trimming == 0 && p.untrimmed.isEmpty ? (m.spot, g) : nil
                        }
                        if m.gain != 0 { let v = powf(10, Float(m.gain) / 20); for i in 0..<n { g[i] *= v } }
                    }
                    if !placed, k == 0 { set(c, g, 0) } else {
                        let e = Event(at: now + p.starts + p.moments[k].at, channel: c, gains: g, ramp: p.moments[k].ramp)
                        events.insert(e, at: (events.lastIndex { $0.at <= e.at } ?? -1) + 1)
                    }
                }
            }
            placed = true
        }
    }

    /// Mixes in runs: nothing begins or ends within one.
    private func play(_ count: Int, _ channels: Int) {
        for i in 0..<n * TrueHD.most { mix[i] = 0 }
        var at = 0
        while at < count {
            var used = 0
            while used < events.count, events[used].at <= clock { let e = events[used]; set(e.channel, e.gains, e.ramp); used += 1 }
            if used > 0 { events.removeFirst(used) }
            var run = count - at
            if let e = events.first { run = min(run, e.at - clock) }
            for c in 0..<16 where left[c] > 0 { run = min(run, left[c]) }
            for c in 0..<16 {
                let g = gains + c * n, d = steps + c * n, moving = left[c] > 0
                if c < channels {
                    let from = sound + c * TrueHD.most + at
                    for s in 0..<n {
                        let to = mix + s * TrueHD.most + at, v = g[s]
                        if moving, d[s] != 0 {
                            let by = d[s]
                            for i in 0..<run { let g: Float = v + by * Float(Int32(truncatingIfNeeded: i + 1)); to[i] += from[i] * g }
                        } else if v != 0 { for i in 0..<run { to[i] += from[i] * v } }
                    }
                }
                if moving {
                    left[c] -= run
                    if left[c] == 0 { for s in 0..<n { g[s] = aims[c * n + s]; d[s] = 0 } } else { for s in 0..<n { g[s] += d[s] * Float(run) } }
                }
            }
            at += run; clock += run
        }
        limit(count)
    }

    // MARK: Never too loud

    // Sounds that meet in one speaker can be more than it holds. The whole room is turned down a
    // moment before, by the same amount, and comes back slowly, so that nothing changes place.
    private static let ahead = 96, ceiling: Float = 0.98855, back: Float = 1 / 4800
    private var late: [Float]
    private var turn = [Float](repeating: 1, count: ahead)
    private var tail: Float = 1, first = true, begun = 0

    private func limit(_ count: Int) {
        let base = late.count
        late.reserveCapacity(base + count * n)
        for i in 0..<count { for s in 0..<n { late.append(mix[s * TrueHD.most + i]) } }
        var loud: Float = 0
        for s in 0..<n { let m = mix + s * TrueHD.most; for i in 0..<count { loud = max(loud, abs(m[i])) } }
        if loud <= Self.ceiling, tail == 1 { for _ in 0..<count { turn.append(1) } } else {
            for i in 0..<count {
                tail += (1 - tail) * Self.back
                if tail > 0.9999 { tail = 1 }
                var peak: Float = 0
                for s in 0..<n { peak = max(peak, abs(mix[s * TrueHD.most + i])) }
                let need = peak > Self.ceiling ? Self.ceiling / peak : 1
                turn.append(min(tail, need))
                if need < tail {
                    tail = need; lowest = min(lowest, need)
                    let end = turn.count - 1
                    for k in 1..<Self.ahead { let v = need + (1 - need) * Float(k) / Float(Self.ahead); if turn[end - k] > v { turn[end - k] = v } }
                }
            }
        }
        release(count)
    }

    private func release(_ count: Int) {
        var skip = 0
        if begun < Self.ahead { skip = min(count, Self.ahead - begun); begun += skip }   // the wait itself is not sound
        for i in skip..<max(skip, count) {
            let v = turn[i]
            if v == 1 { ready.append(contentsOf: late[i * n..<(i + 1) * n]) } else { for s in 0..<n { ready.append(late[i * n + s] * v) } }
        }
        late.removeFirst(count * n); turn.removeFirst(count)
    }

    /// The last of it, held back until it was known what follows.
    func finish() {
        if !placed, !held.isEmpty { return }
        for i in 0..<n * TrueHD.most { mix[i] = 0 }
        limit(Self.ahead)
    }
}
