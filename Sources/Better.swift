import SwiftUI

/// When a film keeps running dry, another version of it may do better. This looks for one on its own, opens it out of sight at the very second the film stands at, and only speaks up once that version really delivers. Nothing changes by itself: you press Switch, or choose any other one, and the picture melts into it at the same place.
@MainActor final class Better: ObservableObject {
    @Published private(set) var offer: Version?          // proven: it stands ready at this second
    @Published private(set) var others: [Version] = []
    @Published var open = false { didSet { if open { stay = Date() } } }   // the list of all of them
    private(set) var ready: Ahead?; private weak var player: PlayerModel?; let hand = Turnover(); private(set) var title: Title?, episode: Episode?; private var find: (() async -> [Version])?, taken: ((Last, Version) -> Void)?, work: Task<Void, Never>?, bad = Set<String>(), all: [Version] = [], stay = Date.distantPast
    private static let trace = ProcessInfo.processInfo.environment["TEST_PULSE"] == "better"
    var shows: Bool { offer != nil }

    func know(_ t: Title, _ e: Episode?, _ p: PlayerModel, find f: @escaping () async -> [Version], taken g: @escaping (Last, Version) -> Void) {
        if title?.id != t.id || episode?.id != e?.id { bad = []; all = [] }; clear(); title = t; episode = e; player = p; find = f; taken = g
        work = Task { @MainActor [weak self, weak p] in var stood = 0.0, stops = 0, was = false, calm = 0.0
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)); guard let self, let p, !Task.isCancelled else { return }; if self.hand.goal != nil { stood = 0; continue }; let c = p.cushion, on = c.on && !c.full
                if on, !was { stops += 1 }; was = on; if on { stood += 0.25; calm = 0; self.stay = Date() } else if p.playing, p.player.timeControlStatus == .playing { calm += 0.25; if calm > 90 { stops = 0; stood = 0 } }
                if self.offer != nil || self.ready != nil { if !on, !self.open, p.crossing == nil, -self.stay.timeIntervalSinceNow > 7 { self.rest() }; continue }   // the film runs well again: the offer goes, and gives the line back
                guard on, p.crossing == nil, stood >= (stops > 1 ? 1 : 3) else { continue }; await self.look(p); if self.offer == nil { stood = -12 } }   // nothing better now: it looks again later
        }
    }
    func clear() { hand.cancel(); hand.quiet(); work?.cancel(); work = nil; rest(); player = nil }
    private func rest() { ready?.drop(); ready = nil; if offer != nil { withAnimation(Motion.travel) { offer = nil; open = false } } else if open { open = false } }

    private static func key(_ v: Version) -> String { v.infoHash.map { "\($0)/\(v.fileIndex ?? -1)" } ?? v.url ?? "" }
    private func key(_ l: Last?) -> String { l?.hash.map { "\($0)/\(l?.file ?? -1)" } ?? l?.url ?? "" }
    /// Bytes for one second of film. Where the size isn't told, what is usual.
    private static func rate(_ v: Version, _ long: Double) -> Double { v.bytes > 0 ? v.bytes / max(600, long) : ["4K": 3.2e6, "1080p": 1.1e6, "720p": 5e5][v.resolution] ?? 6e5 }
    /// Which one is worth trying first: the picture and sound you have now or as close to them as can be had smoothly. `line`: what the connection itself can do, if that is what holds the film up.
    static func rank(_ all: [Version], long: Double, line: Double?) -> [Version] {
        func good(_ v: Version) -> Double { (["4K": 300, "1080p": 210, "720p": 90][v.resolution] ?? 0) + (["Dolby Vision": 30, "HDR10+": 25, "HDR10": 22, "HDR": 20][v.picture] ?? 0) + (v.sound == "Atmos" ? 25 : v.sound == "Surround" ? 12 : 0) }
        func sure(_ v: Version) -> Double { let need = rate(v, long); if let line, need > line * 0.75 { return -400 }; guard v.isTorrent else { return 150 }; guard let p = v.peers else { return -20 }; let r = Double(p) * 60_000 / need; return p < 3 ? -400 : r > 3 ? 120 : r > 1.3 ? 60 : -150 }
        return all.map { ($0, good($0) + sure($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    private func look(_ p: PlayerModel) async {
        if all.isEmpty, let f = find { all = await f() }; guard !Task.isCancelled, p.visible else { return }; let now = key(p.last), long = p.duration, spot = p.place, x = p.stream?.status
        var line: Double?; if let x, x.peers >= 25, x.speed > 50_000, let v = all.first(where: { Self.key($0) == now }), Double(x.speed) < Self.rate(v, long) { line = Double(x.speed) }   // many share it and it is still slow: then it is the line
        let l = Self.rank(all.filter { $0.blocked == nil && Self.key($0) != now && !bad.contains(Self.key($0)) }, long: long, line: line); if Self.trace { print("BETTER \(all.count) versions, worth trying:", l.prefix(4).map { $0.labels.joined(separator: " ") }) }
        for v in l.prefix(3) { let a = make(v, spot, p); ready = a; a.load(); let from = Date(); var moved = Date.distantPast
            while !Task.isCancelled, a.failed == nil, hand.goal == nil, -from.timeIntervalSinceNow < 18 { if a.ready, proven(a, p) { if abs(p.place - a.at) > 1.5, -moved.timeIntervalSinceNow > 4 { moved = Date(); a.move(to: p.place) } else { break } }; try? await Task.sleep(for: .milliseconds(150)); if p.crossing != nil { return } }
            guard !Task.isCancelled, hand.goal == nil, p.visible, ready === a else { return }
            if a.ready, a.failed == nil, proven(a, p) { stay = Date(); others = Array(l.filter { $0.id != v.id }.reduce(into: [Version]()) { o, x in if !o.contains(where: { $0.labels == x.labels }), x.labels != v.labels { o.append(x) } }.prefix(4)); withAnimation(Motion.travel) { offer = v }; if Self.trace { print(String(format: "BETTER ready after %.1f s: ", -from.timeIntervalSinceNow) + v.labels.joined(separator: " ")) }; return }
            if Self.trace { print("BETTER not good enough:", v.labels.joined(separator: " "), a.failed ?? "too slow") }; bad.insert(Self.key(v)); a.drop(); ready = nil }
    }
    /// Every version there is, the best first. Asked when somebody wants to see them; the answers are kept for a while anyway.
    func list() async -> [Version] { if all.isEmpty, let f = find { all = await f() }; return all.filter { $0.blocked == nil && !$0.missed }.sorted { $0.score > $1.score } }
    func plays(_ v: Version) -> Bool { Self.key(v) == key(player?.last) }
    /// Chosen by hand: it gets ready for where the film will be by then, see `Turnover`. Chosen again, it is called off.
    func turn(to v: Version) {
        guard let p = player, let t = title, p.ready, p.crossing == nil else { return }; if let g = hand.goal { hand.cancel(); if Self.key(g) == Self.key(v) { return } }; if plays(v) { return }; rest()
        let e = episode, long = p.duration, thing = p.thing, done = taken, sub = p.texts.first { $0.id == p.text } ?? p.found.first { $0.id == p.text }, shift = p.captions.shift
        hand.begin(v, p, make: { Ahead(t, e, v, long: long, thing: thing, aim: $0) }) { [weak p] a in guard let p else { return }; let lag = (a.at - p.left0); p.thing = thing; if let l = a.last { done?(l, v) }
            if let s = sub, s.link != nil { p.read(s, remember: false); p.captions.shift = shift + (abs(lag) > 0.1 ? lag : 0) } }   // subtitles from elsewhere stay, in step with this copy
    }
    private func make(_ v: Version, _ spot: Double, _ p: PlayerModel) -> Ahead { Ahead(title!, episode, v, at: spot, long: p.duration, thing: p.thing) }
    /// The next seconds of it are really here, not only its first picture.
    private func proven(_ a: Ahead, _ p: PlayerModel) -> Bool {
        guard let s = a.stream, a.long > 0 else { return true }; let size = Double(s.status.size), b = size / a.long, n = min(10, 40e6 / max(1, b)), from = Int64(max(0, a.at) * b); return (s.have([from, min(Int64(size), from + Int64(n * b))]).first ?? 0) > 0.9
    }
    /// Return, or a press: into the one that stands ready, or into any other.
    func accept(_ v: Version? = nil) {
        guard let p = player, let o = offer, p.crossing == nil else { return }; hand.cancel(); let v = v ?? o, a: Ahead; if v.id == o.id, let r = ready { a = r; if abs(p.place - r.at) > 0.7 { r.move(to: p.place) } } else { ready?.drop(); a = make(v, p.place, p) }
        ready = nil; withAnimation(Motion.travel) { offer = nil; open = false }; a.load(); let old = key(p.last), done = taken, thing = p.thing
        p.cross(a, taken: { [weak self] in p.thing = thing; self?.bad.insert(old); if let l = a.last { done?(l, v) } }, back: { why in a.drop(); if why != nil { p.onward.say("That version can't be played right now.") } })
    }
}

/// The part of the glass that offers it: what you would see and hear, one button, and the way to all the others.
struct Offered: View {
    @ObservedObject var b: Better; let v: Version
    static func name(_ v: Version) -> String { v.labels.joined(separator: " · ") }
    var body: some View {
        HStack(spacing: 6) {
            Text(Self.name(v)).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize().padding(.trailing, 6)
            Button { b.accept() } label: { Text("Switch").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 13).frame(height: 26).background(.white, in: .capsule).contentShape(Capsule()) }.buttonStyle(Press()).help("Continue in this version, from this second (Return)")
            if !b.others.isEmpty { Button { withAnimation(Motion.travel) { b.open.toggle() } } label: { Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(b.open ? 180 : 0)).frame(width: 26, height: 26).background(.white.opacity(0.16), in: .circle).contentShape(Circle()) }.buttonStyle(Press()).help("Other versions").accessibilityLabel("Other versions") }
        }
    }
}
struct OtherOnes: View {
    @ObservedObject var b: Better
    var body: some View { VStack(spacing: 2) { ForEach(b.others) { v in Row(v: v) { b.accept(v) } } }.padding(.horizontal, 6).padding(.bottom, 7) }
    private struct Row: View { let v: Version, act: () -> Void; @StateObject private var h = Hover(); final class Hover: ObservableObject { @Published var on = false }
        var body: some View { Button(action: act) { HStack { Text(Offered.name(v)).font(.system(size: 13, weight: .medium)); Spacer(minLength: 24); Text(v.reach).font(.system(size: 12)).opacity(0.7) }.lineLimit(1).padding(.horizontal, 12).frame(height: 34).background(.white.opacity(h.on ? 0.18 : 0), in: .rect(cornerRadius: 12)).contentShape(Rectangle()) }.buttonStyle(Press()).onHover { h.on = $0 }.animation(Motion.small, value: h.on) } }
}
