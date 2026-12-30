import AVFoundation
import SwiftUI

/// What is left when the evening is over. The lights don't go on again: the film stays, and it is the room you talk in. Its picture goes on, its own music plays on softly. The other films are only names in the dark. Look at one of them, and the lens moves over to it, and so does the music.
@MainActor final class Foyer: ObservableObject {
    static let shared = Foyer()
    // These say that they have changed, not that they are about to: a page drawn in between would keep the old state for good
    private(set) var on = false { didSet { objectWillChange.send() } }                      // a film is the room
    private(set) var lot: UUID? { didSet { objectWillChange.send() } }                      // the answer it belongs to
    private(set) var chosen: [UUID: String] = [:] { didSet { objectWillChange.send() } }    // for every answer, the film that was looked at last
    @Published private(set) var hush = UserDefaults.standard.bool(forKey: "talk.quiet")
    private var picks: [Usher.Pick] = [], reels: [String: Screening.Reel] = [:], fades: [String: Task<Void, Never>] = [:], aims: [String: Float] = [:], shut = false, arts: [String: Projector.Stay] = [:], stay: Projector.Stay?, clock: Task<Void, Never>?, turn = 0, part = 0, moving = false, away = false, asleep = false
    private static let test = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private init() {
        #if canImport(UIKit)
        let out = UIApplication.didEnterBackgroundNotification, back = UIApplication.willEnterForegroundNotification
        #else
        let out = NSApplication.didResignActiveNotification, back = NSApplication.didBecomeActiveNotification
        #endif
        for (n, off) in [(out, true), (back, false)] { NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { let f = Foyer.shared; f.asleep = off; f.sing() } } }
    }
    func pick(_ x: Usher.Exchange) -> Usher.Pick? { x.picks.first { $0.id == chosen[x.id] } ?? x.picks.first { $0.id == x.evening?.parts.last?.id } ?? x.picks.first }
    func has(_ id: String) -> Bool { reels[id] != nil }

    // MARK: coming and going
    /// Straight out of the evening: the film that ran last stays where it is.
    func enter(_ x: Usher.Exchange, _ l: [Screening.Reel], _ at: String?, dark: Bool) {
        drop(); picks = x.picks; for r in l { reels[r.title.id] = r; }
        lot = x.id; if let at, picks.contains(where: { $0.id == at }) { chosen[x.id] = at }; part = 0; let was = at.flatMap { reels[$0] }.map { Projector.Stay($0.show) }; go(pick(x), from: dark ? nil : was) }
    /// A film that was ready only after the evening. If it is the one in the lens, it begins to move.
    func add(_ r: Screening.Reel) { guard lot != nil, reels[r.title.id] == nil else { r.close(); return }; reels[r.title.id] = r; if now == r.title.id, let p = picks.first(where: { $0.id == r.title.id }) { go(p) } }
    /// An answer is looked at, now or again later.
    func show(_ x: Usher.Exchange) { guard !x.picks.isEmpty, lot != x.id || !on else { return }; picks = x.picks; lot = x.id; go(pick(x)) }
    /// The lens moves over to another film.
    func look(_ p: Usher.Pick, in x: Usher.Exchange) { guard lot != x.id || pick(x)?.id != p.id else { return }; picks = x.picks; lot = x.id; withAnimation(Motion.travel) { chosen[x.id] = p.id }; go(p) }
    func step(_ d: Int) { guard on, let lot, let i = picks.firstIndex(where: { $0.id == now }) else { return }; let k = min(picks.count - 1, max(0, i + d)); guard k != i else { return }; withAnimation(Motion.travel) { chosen[lot] = picks[k].id }; go(picks[k]) }
    private var now: String? { stay?.id }
    /// Something new was asked: the film goes, and the room belongs to the search again.
    func leave() { Screening.shared.drop(); guard on || !reels.isEmpty else { return }; turn += 1; let mine = turn; clock?.cancel(); lot = nil; if on { lens(nil) }; stay = nil; sing()
        Task { try? await Task.sleep(for: .milliseconds(450)); guard mine == turn else { return }; withAnimation(.easeInOut(duration: 0.6)) { on = false }; try? await Task.sleep(for: .milliseconds(900)); if mine == turn { drop() } } }
    private func drop() { clock?.cancel(); for (_, f) in fades { f.cancel() }; fades = [:]; aims = [:]; for (_, r) in reels { r.close() }; reels = [:]; arts = [:]; stay = nil }
    /// Another page lies on top.
    func pause(_ yes: Bool) { guard away != yes else { return }; away = yes; if !Album.shared.on { Projector.shared.sleep(yes && on) }; if let id = now, let r = reels[id] { if yes { r.show.player.pause() } else if on { r.show.player.play() } }; sing() }
    func quiet() { withAnimation(Motion.small) { hush.toggle() }; if !Self.test { UserDefaults.standard.set(hush, forKey: "talk.quiet") }; sing() }

    /// From a film's page back into the room: the same film stays in it.
    func back(_ x: Usher.Exchange, _ p: Usher.Pick, from: Projector.Stay?) { picks = x.picks; lot = x.id; chosen[x.id] = p.id; go(p, from: from) }
    /// While a page lies over the room, the lens belongs to the page.
    private func lens(_ s: Projector.Stay?, from: Projector.Stay? = nil, waits: Bool = false) { if !Album.shared.on { Projector.shared.rest(s, from: from, waits: waits) } }

    // MARK: the film in the lens
    private func go(_ p: Usher.Pick?, from: Projector.Stay? = nil) { guard let p else { return }; turn += 1; let mine = turn, old = now.flatMap { reels[$0] }; clock?.cancel(); if !on { withAnimation(.easeInOut(duration: 0.9)) { on = true } }; Lantern.shared.shine(p.title)
        if let r = reels[p.id] { let s = Projector.Stay(r.show); stay = s; part = 0; lens(s, from: from, waits: !Self.clear(r.show.cut).isEmpty); run(r, mine, soon: from == nil && old == nil, was: old) }
        else { Task { let s: Projector.Stay; if let k = arts[p.id] { s = k } else { let i = await Images.shared.load(p.title.view ?? "", 1600, now: true); s = Projector.Stay(p.id, i); if i != nil { arts[p.id] = s } }; guard mine == turn else { return }; stay = s; lens(s, from: from); sing(); await Projector.shared.deep(); if mine == turn { old?.show.player.pause() } } }
        sing() }
    /// The stretches of a piece in which nothing is written on the picture.
    private static func clear(_ c: Splice.Cut) -> [(Double, Double)] { c.clear.reversed().map { ($0.lowerBound, $0.upperBound) }.filter { $0.1 - $0.0 > 2 } }
    /// They run one after the other, and in between the lens closes for a moment.
    private func run(_ r: Screening.Reel, _ mine: Int, soon: Bool, was: Screening.Reel?) {
        let l = Self.clear(r.show.cut), p = r.show.player; guard !l.isEmpty else { return }; if was?.title.id != r.title.id || soon { p.volume = 0; aims[r.title.id] = 0 }; shut = true; sing(); p.isMuted = false
        clock = Task { var first = true; while !Task.isCancelled, mine == turn {
            if !first { shut = true; sing(); lens(stay, waits: true) }; if !(first && soon) { await Projector.shared.deep() }; guard mine == turn, !Task.isCancelled else { return }; if first, was?.title.id != r.title.id { was?.show.player.pause() }
            let (a, b) = l[part % l.count]; part += 1; first = false; p.pause(); await p.seek(to: CMTime(seconds: a, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); guard mine == turn, !Task.isCancelled else { return }; if !Album.shared.on { Projector.shared.arrived() }; if !away { p.play() }; shut = false; sing()
            while mine == turn, !Task.isCancelled, p.currentTime().seconds < b - 0.6 { try? await Task.sleep(for: .milliseconds(60)) } } } }
    /// One hears what one sees: the sound of the very picture that is running, and of no other.
    private func sing() { let id = now, off = away || asleep || hush || !Chime.on || Self.test; for (k, r) in reels { voice(k, r.show.player, k == id && !off && !shut ? 0.8 : 0) } }
    private func voice(_ k: String, _ p: AVPlayer, _ to: Float) { guard aims[k] != to else { return }; aims[k] = to; fades[k]?.cancel(); fades[k] = Task { let v = p.volume, n = to > v ? 24 : 14; for i in 1...n { p.volume = v + (to - v) * Float(i) / Float(n); try? await Task.sleep(for: .milliseconds(25)); if Task.isCancelled { return } } } }

    /// For the tests: which films have a sound now, and where their picture is.
    var heard: String { reels.map { "\($0.value.title.name) \(aims[$0.key] ?? 0) muted \($0.value.show.player.isMuted) runs \($0.value.show.player.rate) at \(Int($0.value.show.player.currentTime().seconds))" }.sorted().joined(separator: " | ") }
    /// With nothing written in the field, the arrows go through the films and Return opens one.
    func key(_ c: UInt16) -> Bool { guard on, let id = now else { return false }; switch c { case 125: step(1); case 126: step(-1); case 36, 76: if let p = picks.first(where: { $0.id == id }) { Usher.shared.open?(p.title) }; default: return false }; return true }
}

/// What is written goes out of focus and away while the films run, and comes back the same way.
struct Dims: ViewModifier { let out: Bool; func body(content: Content) -> some View { content.blur(radius: out && !Motion.calm ? 40 : 0).opacity(out ? 0 : 1) } }

/// The film behind the conversation. While you write, it goes a little out of focus: what is sharp is what counts.
struct Backdrop: View {
    @ObservedObject private var f = Foyer.shared; @ObservedObject private var evening = Screening.shared; @ObservedObject private var album = Album.shared; let on: Bool, wide: Bool, writing: Bool
    var body: some View {
        ZStack { Veil(wide: wide, live: f.on && !evening.on && !album.on).overlay { LinearGradient(stops: [.init(color: .black.opacity(0.66), location: 0), .init(color: .black.opacity(0.34), location: 0.2), .init(color: .clear, location: 0.42), .init(color: .black.opacity(0.18), location: 0.6), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay { LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)) }.opacity(f.on ? 1 : 0) }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: on, initial: true) { _, yes in f.pause(!yes) }.onChange(of: writing) { _, w in Projector.shared.haze(w ? 1 : 0) }
    }
}

/// The films of one answer: the one in the lens with its own lettering, the others as names.
struct Threshold: View {
    let x: Usher.Exchange, size: CGSize, last: Bool; @ObservedObject private var f = Foyer.shared; @StateObject private var hand = Hand(); final class Hand: ObservableObject { var wait: Task<Void, Never>? }
    var body: some View { let p = f.pick(x)
        VStack(alignment: .leading, spacing: 0) { Spacer(minLength: 24)
            if slim { if let p { Front(p: p, most: size.width, high: 104).id(p.id).transition(.focus).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).simultaneousGesture(swipe) }; row(p?.id).padding(.top, 18) }
            else { HStack(alignment: .bottom, spacing: 36) { if let p { Front(p: p, most: min(400, size.width * 0.44), high: 132).id(p.id).transition(.focus) }; Spacer(minLength: 0); if x.picks.count > 1 || last { names(p?.id) } } }
        }.frame(height: max(330, size.height - 176)).frame(maxWidth: .infinity)
    }
    /// A phone held upright: the film has the whole width, and the names stand in one line beneath it.
    private var slim: Bool { size.width < 600 }
    private var swipe: some Gesture { DragGesture(minimumDistance: 24).onEnded { d in let w = d.translation.width; guard abs(w) > 56, abs(w) > 1.8 * abs(d.translation.height), let i = x.picks.firstIndex(where: { $0.id == f.pick(x)?.id }), x.picks.indices.contains(i + (w < 0 ? 1 : -1)) else { return }; f.look(x.picks[i + (w < 0 ? 1 : -1)], in: x) } }
    private func row(_ at: String?) -> some View {
        HStack(spacing: 10) {
            ScrollViewReader { r in ScrollView(.horizontal) { HStack(spacing: 20) { if x.picks.count > 1 { ForEach(x.picks, id: \.id) { p in let here = p.id == at
                Button { if here { Usher.shared.open?(p.title) } else { f.look(p, in: x) } } label: { Text(p.title.name).font(.system(size: 17, weight: here ? .bold : .semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(here ? 1 : 0.56)).shadow(color: .black.opacity(0.55), radius: 8).frame(height: 44).contentShape(Rectangle()) }
                    .buttonStyle(Press(deep: 0.98)).id(p.id).accessibilityLabel("\(p.title.name). \(p.why)").accessibilityAddTraits(here ? .isSelected : []) } } }.padding(.trailing, 28) }
                .scrollIndicators(.hidden).mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
                .onChange(of: at) { _, id in withAnimation(Motion.travel) { r.scrollTo(id, anchor: .leading) } } }
            if x.evening != nil, last { round("play.fill", "Short trailers") { Usher.shared.replay(x) } }
            if !x.picks.isEmpty { round("rectangle.stack.fill", "Film pages") { Album.shared.open(x, at: at) } }
            round(f.hush ? "speaker.slash.fill" : "speaker.wave.2.fill", f.hush ? "Music on" : "Music off") { f.quiet() }
        }.frame(height: 44).modifier(Surface(place: 2, live: x.live))
    }
    private func round(_ i: String, _ n: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: i).font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).accessibilityLabel(n) }
    private func names(_ at: String?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if x.picks.count > 1 { ForEach(Array(x.picks.enumerated()), id: \.element.id) { i, p in let here = p.id == at
                Button { if here { Usher.shared.open?(p.title) } else { f.look(p, in: x) } } label: { Text(p.title.name).font(.system(size: size.width > 760 ? 25 : 20, weight: here ? .bold : .semibold)).tracking(-0.3).lineLimit(1).foregroundStyle(.white.opacity(here ? 1 : 0.56)).shadow(color: .black.opacity(0.55), radius: 9).scaleEffect(here ? 1.06 : 1, anchor: .trailing).padding(.vertical, 5).padding(.leading, 30).contentShape(Rectangle()) }
                    .buttonStyle(Press(deep: 0.98)).onHover { h in hand.wait?.cancel(); if h, !here { hand.wait = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { f.look(p, in: x) } } } }
                    .contextMenu { Button(p.title.type == "series" ? "Go to Show" : "Go to Film") { Usher.shared.open?(p.title) }; Button("Ask About This") { Usher.shared.call(about: p.title) }; Button("More Like This") { Usher.shared.about = p.title; Usher.shared.ask("More like this one") } }
                    .modifier(Surface(place: i + 2, live: x.live)).accessibilityLabel("\(p.title.name). \(p.why)").accessibilityAddTraits(here ? .isSelected : []) } }
            HStack(spacing: 10) {
                if x.evening != nil, last { Button { Usher.shared.replay(x) } label: { Label("Short Trailers", systemImage: "play.fill").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).contentShape(Capsule()) }.modifier(Smoke(shape: Capsule())).buttonStyle(Press()) }
                if !x.picks.isEmpty { Button { Album.shared.open(x, at: at) } label: { Label("Film Pages", systemImage: "rectangle.stack.fill").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).contentShape(Capsule()) }.modifier(Smoke(shape: Capsule())).buttonStyle(Press()) }
                Button { f.quiet() } label: { Image(systemName: f.hush ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 13, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 36, height: 36).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help(f.hush ? "Music On" : "Music Off").accessibilityLabel(f.hush ? "Music on" : "Music off")
            }.padding(.top, 14).modifier(Surface(place: x.picks.count + 3, live: x.live))
        }.frame(maxWidth: size.width * 0.42, alignment: .trailing)
    }
    /// The film in the lens.
    private struct Front: View { let p: Usher.Pick, most: CGFloat, high: CGFloat; @StateObject private var sign = ImageBox()
        var body: some View { let t = p.title, W = most
            VStack(alignment: .leading, spacing: 16) {
                Group { if let l = sign.image { let r = CGFloat(l.width) / CGFloat(max(1, l.height)), h = min(high, W * 0.86 / r); Image(decorative: l, scale: 1).renderingMode(l.isDark || Projector.dim(l) ? .template : .original).resizable().frame(width: h * r, height: h).shadow(color: .black.opacity(0.45), radius: 12) } else { Text(t.name).font(.system(size: 44, weight: .bold)).tracking(-0.8).lineLimit(2).shadow(color: .black.opacity(0.5), radius: 12) } }.accessibilityLabel(t.name)
                Text(p.why).font(.system(size: 19, weight: .medium)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).shadow(color: .black.opacity(0.6), radius: 9)
                HStack(spacing: 10) { if let r = t.imdbRating, let v = Double(r), v > 0 { Imdb(v: r) }; Text([t.year > 0 ? String(t.year) : "", t.minutes > 0 ? "\(t.minutes / 60) hr \(t.minutes % 60) min" : "", (t.genres ?? []).first ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }.shadow(color: .black.opacity(0.6), radius: 7)
                HStack(spacing: 10) { Button { Usher.shared.open?(t) } label: { Text(t.type == "series" ? "Go to Show" : "Go to Film").modifier(White()) }.buttonStyle(Give()); Plus(title: t); Talk(title: t) { Usher.shared.call(about: t) } }.padding(.top, 4)
                Whence(id: t.id)
            }.frame(width: W, alignment: .leading).task { await sign.load(t.logo ?? "https://images.metahub.space/logo/medium/\(t.id)/img", 900, clear: false) } } }
}
/// IMDb's sign, in its own yellow.
struct Imdb: View { let v: String; var body: some View { HStack(spacing: 6) { Text("IMDb").font(.system(size: 11, weight: .black)).tracking(-0.4).foregroundStyle(.black).padding(.horizontal, 5).frame(height: 17).background(Color(red: 0.961, green: 0.773, blue: 0.094), in: .rect(cornerRadius: 3.5, style: .continuous)); Text(v).font(.system(size: 13, weight: .semibold)).monospacedDigit() }.accessibilityElement(children: .ignore).accessibilityLabel("IMDb \(v)") } }
