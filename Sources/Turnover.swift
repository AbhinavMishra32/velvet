import AVFoundation
import SwiftUI

/// You choose another version while the film runs. It is not loaded from where you are now, because by the time it can play you would be somewhere else. Instead this works out how long it will take, sees where the film will be by then, loads the new one from exactly there, and turns into it when the film arrives. What comes in lies ahead of that place, so when it takes longer than thought the place moves on inside what is already here, and nothing is fetched twice.
@MainActor final class Turnover: ObservableObject {
    @Published private(set) var goal: Version?       // the one that is on its way
    @Published private(set) var share = 0.0          // how far along, as one line that ends exactly when the picture turns
    @Published private(set) var words = ""
    @Published private(set) var fault: String?       // why it stayed with this one
    private(set) var meet: Double?, lag = 0.0; private var a: Ahead?, work: Task<Void, Never>?
    static let trace = ProcessInfo.processInfo.environment["TEST_PULSE"] == "turn"
    private func told(_ s: @autoclosure () -> String) { if Self.trace { print("TURN", s()) } }

    /// What the picture takes to go out of focus. It starts this much early, so the new one takes over at the place they meet.
    static private(set) var lens = Motion.calm ? 0.3 : 1.5
    /// How long it really took this time. A slower or busier Mac starts earlier the next time.
    static func took(_ s: Double) { lens = max(Motion.calm ? 0.3 : 1.35, min(7, s + 0.15)) }
    /// Seconds of film that must lie ready: few when it comes in much faster than it plays, more when only just.
    static func wants(_ speed: Double, _ rate: Double) -> Double { let r = speed / max(1, rate); return r > 2.5 ? 4 : r > 1.5 ? 7 : r > 1.15 ? 12 : 20 }
    /// How far ahead of the film to aim. `here`: seconds that are there already.
    static func lead(speed: Double, rate: Double, here: Double = 0, open: Double) -> Double { min(45, lens + open + max(0, wants(speed, rate) - here) * rate / max(1, speed)) }   // rather a little too soon: being late costs nothing

    func cancel() { guard goal != nil else { return }; told("called off"); end() }
    func quiet() { if fault != nil { fault = nil } }
    private func end(_ why: String? = nil) { work?.cancel(); work = nil; a?.drop(); a = nil; meet = nil; lag = 0; withAnimation(Motion.small) { goal = nil; share = 0; words = ""; fault = why } }

    /// `make`: this version, got ready out of sight at the place it is told. `done`: it is the film now.
    func begin(_ v: Version, _ p: PlayerModel, make: (@escaping (Ahead) -> Double) -> Ahead, done: @escaping (Ahead) -> Void) {
        end(); withAnimation(Motion.small) { goal = v; words = v.isTorrent ? "Finding peers" : "Connecting" }
        let from = Date(), long = p.duration, began = p.place, rate = v.bytes > 0 ? v.bytes / max(600, long) : ["4K": 3.2e6, "1080p": 1.1e6, "720p": 5e5][v.resolution] ?? 8e5
        let crowd = v.isTorrent ? min(6e6, Double(v.peers ?? 12) * 60_000) : 6e6   // before anything is measured: what so many people usually give
        let pace = Pace(rate: rate, guess: max(crowd, rate * 0.6))
        // Asked once, when the file is open and its first place is about to be loaded. The time until then says how quickly this source answers.
        let n = make { [weak self, weak p] x in guard let self, let p else { return 0 }; let took = -from.timeIntervalSinceNow; if let m = x.media?.marks.last, m.0 > 60, m.1 > 0 { pace.rate = Double(m.1) / m.0 } else if let s = x.stream?.status.size, s > 0 { pace.rate = Double(s) / max(1, x.long) }; pace.feel(x)   // what the file says itself. The size in a name can be that of a whole season
            let l = max(5, Self.lead(speed: pace.speed, rate: pace.rate, open: 1.2 + min(4, took * 0.35))), t = min(p.place + l, max(0, long - 3)); self.meet = t; self.told(String(format: "open after %.2f s, film at %.2f, aims for %.2f (%.1f s ahead), %.1f MB/s for %.1f", took, p.place, t, l, pace.speed / 1e6, pace.rate / 1e6)); return t }
        a = n; n.load()
        work = Task { @MainActor [weak self, weak p] in
            var last = p?.place ?? 0, seen = Date(), heard = false, tries = 0, stood = 0.0, grew = Date(), most = 0.0, moves = 0, since: Date?, hop = false
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)); guard !Task.isCancelled, let self, let p, self.a === n else { return }
                guard p.visible, p.crossing == nil else { return self.end() }
                if let f = n.failed { self.told("failed \(f)"); return self.stop(n.cut ? "That version is a different cut of the \(p.thing)." : "That version can't be played right now.", p) }
                let now = p.place, step = -seen.timeIntervalSinceNow; seen = Date(); pace.feel(n); if abs(now - last) > 1.5 + step * 2 { hop = true }; last = now
                guard let t = self.meet else { let w = -from.timeIntervalSinceNow; self.show(0.14 * (1 - exp(-w / 5))); if w > (v.isTorrent ? 50 : 30) { return self.stop(v.isTorrent ? "Nobody who has that version answered." : "That version can't be played right now.", p) }; continue }
                if since == nil { since = Date() }
                let left = t - now, have = n.cushion(pace.rate), full = have >= long - n.at - 1.5; let want = Self.wants(pace.speed, pace.rate); if have > most + 0.2 { most = have; grew = Date() }
                n.item?.preferredForwardBufferDuration = want + 5; let idle = -grew.timeIntervalSinceNow, enough = n.ready && (have >= want || full || n.stream == nil && have >= 3 && idle > 2.5)   // the player itself may stop loading a little early
                if !p.playing { self.say("Switches when you press play") } else { let s = max(left, enough ? 0 : Self.lead(speed: pace.speed, rate: pace.rate, here: have, open: 0)); self.say(s < 2 ? "Switching" : s < 8 ? "Switches in a few seconds" : s < 53 ? "Switches in about \(Int((s / 5).rounded(.up)) * 5) seconds" : "Switches in about a minute") }
                if p.playing { self.show(0.14 + 0.86 * min(enough ? 1 : 0.95, max(0, (now - began) / max(1, t - Self.lens - began)))) }
                guard n.ready, !p.seeking else { if -grew.timeIntervalSinceNow > 45, -since!.timeIntervalSinceNow > 45 { return self.stop("That version loads too slowly.", p) }; continue }

                // Two copies can begin a few seconds apart, with another logo in front. Their sound says by how much.
                if !heard, have > 3, tries < 6 { tries += 1
                    if p.engine == nil || n.engine == nil { heard = true } else if let e = p.engine, let g = n.engine, let (d, sure) = await Match.find(film: e, around: t, other: g, from: n.at) { guard self.a === n, !Task.isCancelled else { return }; heard = true; self.told(String(format: "sounds match %.2f, %.3f s apart", sure, d))
                        let to = t + d; if abs(d - self.lag) > 0.03, to > 0, to < n.long - 3 { self.lag = d; n.move(to: to); most = 0; grew = Date(); continue } } else { self.told("sounds: no answer"); try? await Task.sleep(for: .milliseconds(150)) } }

                // You went somewhere else, or the film had to stop and the new one is ready: it follows. Or it came too late for the place: the next one, inside what is here.
                stood = p.cushion.on ? stood + step : 0; let behind = left < Self.lens - 0.12, off = hop && (left > 25 || behind) || left > 95 || stood > 2 && enough && left > Self.lens + 1.5
                hop = false; if off || behind { let there = off ? 0 : max(0, have - (now + Self.lens + 1 - t)), l = max(Self.lens + 1, Self.lead(speed: pace.speed, rate: pace.rate, here: there, open: 0.9)), to = now + l; moves += off ? 0 : 1
                    if moves > 3, pace.speed < pace.rate * 1.02 { return self.stop("That version loads slower than it plays.", p) }; if moves > 8 { return self.stop("That version loads too slowly.", p) }
                    guard to < long - 3 else { return self.stop("The \(p.thing) is almost over.", p) }; self.told(String(format: off ? "the film is at %.2f now, follows to %.2f" : "too late for it at %.2f, moves on to %.2f, %.1f s are here", now, to, there)); self.meet = to; most = 0; grew = Date(); n.move(to: to + self.lag); continue }
                guard p.playing, left <= Self.lens + 0.02 else { continue }
                guard enough, heard || tries >= 6 else { continue }   // a moment later it counts as too late and moves on
                let lag = self.lag; self.told(String(format: "turns at %.2f to meet at %.2f, %.1f s are here", now, t, have)); self.show(1)
                p.cross(n, meet: t, taken: { [weak self] in self?.told(String(format: "MET film %.3f, other one %.3f, apart %.0f ms", p.left0, n.at, (n.at - lag - p.left0) * 1000)); self?.a = nil; self?.end(); done(n) }, back: { [weak self] why in self?.told("back: \(why ?? "called off")"); self?.end(why == nil ? nil : "That version can't be played right now.") })
                if p.crossing !== n { self.meet = now + Self.lens + 2; n.move(to: now + Self.lens + 2 + lag); continue }; return
            }
        }
    }
    private func stop(_ s: String, _ p: PlayerModel) { told("stays: " + s); end(s); if p.tray != .net { p.onward.say(s) } }
    private func show(_ x: Double) { if x > share + 0.004 || x == 1 { share = x } }
    private func say(_ s: String) { if s != words { words = s } }

    /// How fast it really comes in. Until that is known, a guess.
    final class Pace { var rate: Double; private let guess: Double; private var at: (Date, Int64)?, best: [(Date, Double)] = []; init(rate r: Double, guess g: Double) { rate = r; guess = g }
        var speed: Double { let b = best.map(\.1).max() ?? 0; return best.count < 4 ? max(b, guess) : b }
        @MainActor func feel(_ a: Ahead) { let now = Date(); if let s = a.stream { let x = s.status; if x.speed > 0, at.map({ now.timeIntervalSince($0.0) > 0.4 }) ?? true { at = (now, 0); best.append((now, Double(x.speed))) } }
            else if let k = a.kept { let n = k.stats.fetched; if let (d, m) = at { let s = now.timeIntervalSince(d); if s > 0.5 { at = (now, n); if n > m { best.append((now, Double(n - m) / s)) } } } else { at = (now, n) } }   // a full buffer reads nothing for a while: that says nothing about the line
            if best.count > 4 { best.removeAll { now.timeIntervalSince($0.0) > 10 } } } }
}

/// Finds out how far two copies of the same film lie apart, by their sound.
enum Match {
    static let hop = 0.005
    private static func sound(_ e: Engine, _ a: Double, _ b: Double) async -> [(Double, [Float])] {
        final class Once { let l = NSLock(); var c: CheckedContinuation<[(Double, [Float])], Never>?; func give(_ x: [(Double, [Float])]) { l.withLock { c?.resume(returning: x); c = nil } } }; let o = Once()
        return await withCheckedContinuation { c in o.c = c; DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { o.give([]) }
            e.sound(from: a, to: b, wait: false) { d in DispatchQueue.global(qos: .utility).async { guard let ear = Ear(e.ears) else { return o.give([]) }
                o.give(d.compactMap { x in guard let (t, p) = ear.hear(x, from: a, to: b), let f = p.floatChannelData else { return nil }; let n = Int(p.frameLength), k = Int(p.format.channelCount); return (t, (0..<n).map { i in var s: Float = 0; for c in 0..<min(k, 3) { s += f[c][i] }; return s }) }) } } }
    }
    /// How loud it is, 200 times a second, without what only changes slowly. Nil where nothing is known.
    static func line(_ parts: [(Double, [Float])], _ a: Double, _ b: Double) -> [Float?] {
        let n = max(0, Int((b - a) / hop)), w = Int(48000 * hop); var l = [Float?](repeating: nil, count: n)
        for (t, x) in parts { var i = Int(((t - a) / hop).rounded(.up)); while i < n { let o = Int(((a + Double(i) * hop - t) * 48000).rounded()); if o + w > x.count { break }; if i >= 0, o >= 0 { var s: Float = 0; for k in o..<(o + w) { s += x[k] * x[k] }; l[i] = log(s / Float(w) + 1e-7) }; i += 1 } }
        var sum = [Float](repeating: 0, count: n + 1), cnt = sum; for i in 0..<n { sum[i + 1] = sum[i] + (l[i] ?? 0); cnt[i + 1] = cnt[i] + (l[i] == nil ? 0 : 1) }
        return (0..<n).map { i in guard let v = l[i] else { return nil }; let p = max(0, i - 60), q = min(n, i + 61); return v - (sum[q] - sum[p]) / max(1, cnt[q] - cnt[p]) }
    }
    /// `film` starts at `a`, `other` at `b`. Positive: every moment comes that much later in the other one. Only an answer that stands out clearly counts.
    static func compare(_ film: [Float?], _ a: Double, _ other: [Float?], _ b: Double, reach: Double = 12) -> (Double, Double)? {
        let base = Int(((b - a) / hop).rounded()), m = Int(reach / hop); var all: [(Int, Double)] = []
        for d in -m...m { var n = 0, xy = 0.0, xx = 0.0, yy = 0.0; for j in stride(from: 0, to: other.count, by: 2) { let i = j + base - d; guard i >= 0, i < film.count, let x = film[i], let y = other[j] else { continue }; n += 1; xy += Double(x * y); xx += Double(x * x); yy += Double(y * y) }
            if Double(n) * 2 * hop >= 3, xx / Double(n) > 0.01, yy / Double(n) > 0.01 { all.append((d, xy / (xx * yy).squareRoot())) } }
        guard let top = all.max(by: { $0.1 < $1.1 }), top.1 > 0.5 else { return nil }; let next = all.filter { abs($0.0 - top.0) > 40 }.map(\.1).max() ?? 0
        return top.1 - next > 0.15 ? (Double(top.0) * hop, top.1) : nil
    }
    static func find(film: Engine, around t: Double, other: Engine, from s: Double) async -> (Double, Double)? {
        let a = max(0, t - 14), b = t + 20; async let x = sound(film, a, b); async let y = sound(other, s, s + 8); let (f, o) = await (x, y); guard !f.isEmpty, !o.isEmpty else { return nil }
        return await Task.detached(priority: .utility) { guard let (d, sure) = compare(line(f, a, b), a, line(o, s, s + 8), s) else { return nil }; return (d, sure) }.value
    }
}
