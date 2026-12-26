import SwiftUI

/// A series, within reach while its film runs on: which episode is in front, and where the strip stands. The seasons are the same ones the series' page has.
@MainActor final class Reach: ObservableObject {
    let g = Guide(); weak var owner: Onward?
    @Published private(set) var here = false; @Published private(set) var up = false   // built, and risen
    @Published private(set) var at = 0                     // the episode in front, in the season in view
    @Published private(set) var pos: CGFloat = 0           // which one stands at the left edge
    @Published private(set) var now: Episode?; @Published private(set) var word: String?   // the one that is playing, and why another couldn't be had
    @Published private(set) var haze: CGImage?             // the series' own picture as nothing but its light, for episodes that have none
    private(set) var title: Title?; private var away: Task<Void, Never>?, rest: Task<Void, Never>?, quiet: Task<Void, Never>?, drag: CGFloat?; let lean = Lean()
    var step: CGFloat = 200, fit: CGFloat = 4               // from one to the next, and how many fit: the view says so
    private var most: CGFloat { max(0, CGFloat(list.count) - fit) }
    /// The shelf only moves when the one in front would not be all in view.
    private func lead(_ i: Int, fresh: Bool = false) -> CGFloat { let x = CGFloat(i); return min(most, max(0, fresh ? x : x < pos ? x : x > pos + fit - 1 ? (x - fit + 1).rounded(.up) : pos)) }
    var list: [Episode] { g.part?.list ?? [] }; var line: [Episode] { g.parts.flatMap(\.list) }; var many: Bool { line.count > 1 }; var front: Episode? { list.indices.contains(at) ? list[at] : nil }
    func fill(_ t: Title, _ all: [Episode], _ e: Episode) { title = t; now = all.first { $0.id == e.id } ?? e; g.fill(all, now); home() }
    func name(_ n: [Int: String], _ x: [String: Seasons.Extra]) { if !n.isEmpty { g.name(n) }; if !x.isEmpty { g.fill(x) }; objectWillChange.send() }
    func playing(_ e: Episode) { now = line.first { $0.id == e.id } ?? e; if !here { home() } }
    func clear() { turn(false); g.clear(); title = nil; now = nil; haze = nil; at = 0; pos = 0 }
    /// Back to the episode that is playing.
    private func home() { if let n = now, let i = g.parts.firstIndex(where: { $0.list.contains { $0.id == n.id } }) { g.turn(to: i); at = g.parts[i].list.firstIndex { $0.id == n.id } ?? 0 } else { at = 0 }; pos = lead(at, fresh: true); lean.v = .zero }
    /// The strip is built first and rises with the next picture, so building it never makes the movement stutter. Once it is down, all of it goes, its pictures too.
    func turn(_ on: Bool) {
        away?.cancel(); rest?.cancel(); if on { word = nil; home(); here = true; light(); away = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(34)); if !Task.isCancelled { self?.up = true } } }
        else if here { up = false; drag = nil; away = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(620)); if !Task.isCancelled { self?.here = false; self?.owner?.forget() } } }
    }
    private func light() { guard haze == nil, let l = title?.background else { return }; Task { @MainActor [weak self] in guard let i = await Images.shared.load(l, 480) else { return }; let h = await Task.detached(priority: .utility) { i.glow }.value; self?.haze = h } }
    func say(_ s: String) { quiet?.cancel(); withAnimation(Motion.travel) { word = s }; quiet = Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { withAnimation(Motion.travel) { self?.word = nil } } } }
    // MARK: moving
    func point(_ i: Int) { guard list.indices.contains(i), i != at, drag == nil else { return }; withAnimation(Motion.reach) { at = i; word = nil }; settle() }
    private func settle() { rest?.cancel(); rest = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(450)); if !Task.isCancelled, let self, let e = self.front { self.owner?.consider(e) } } }
    func go(_ d: Int) { let i = at + d; guard list.indices.contains(i) else { if g.parts.indices.contains(g.at + d) { season(g.at + d, end: d < 0) }; return }; lean.v = .zero; withAnimation(Motion.reach) { at = i; pos = lead(i); word = nil }; settle() }
    /// Another season comes from its side, with the episode in front that one would want: the playing one, else the first not yet seen.
    func season(_ i: Int, end: Bool = false) { guard g.parts.indices.contains(i), i != g.at else { return }; let l = g.parts[i].list, seen = Self.seen
        let k = end ? l.count - 1 : l.firstIndex { $0.id == now?.id } ?? l.firstIndex { !(seen[$0.id]?.done ?? false) && !$0.upcoming } ?? 0; g.turn(to: i); lean.v = .zero; withAnimation(Motion.travel) { word = nil; at = k; pos = lead(k, fresh: true) }; settle() }
    /// The latest sitting with each episode.
    static var seen: [String: Visit] { Dictionary(Diary.shared.visits.compactMap { v in v.episode.map { ($0.id, v) } }, uniquingKeysWith: { a, _ in a }) }
    func play(_ i: Int? = nil) { guard let e = i.map({ list.indices.contains($0) ? list[$0] : nil }) ?? front else { return }; if let i, i != at { point(i) }; guard !e.upcoming else { return }; if e.id == now?.id { owner?.close() } else { owner?.go(e) } }
    func key(_ k: UInt16) -> Bool { switch k { case 123: go(-1); case 124: go(1); case 126: season(g.at - 1); case 125: season(g.at + 1); case 36, 76: play(); case 14: owner?.close(); default: return false }; return true }
    /// Two fingers push the shelf itself; let go, and it comes to rest with an episode at its edge.
    func scroll(_ e: NSEvent) -> Bool {
        guard up, !list.isEmpty else { return false }; let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.phase.isEmpty && e.momentumPhase.isEmpty ? e.scrollingDeltaY * 6 : 0
        if e.phase.contains(.ended) && e.momentumPhase.isEmpty || e.momentumPhase.contains(.ended) || e.phase.contains(.cancelled) { let n = e.momentumPhase.contains(.ended); if n || abs(d) < 1 { rest(on: true) }; return true }
        guard d != 0 else { return true }; let x = min(most + 0.35, max(-0.35, (drag ?? pos) - d / step)); drag = x; let i = min(list.count - 1, max(0, min(max(at, Int(x.rounded(.up))), max(Int(x.rounded(.up)), Int((x + fit - 1).rounded(.down)))))); if i != at { withAnimation(Motion.reach) { at = i; word = nil } }; pos = x; rest(on: false); return true
    }
    private func rest(on now: Bool) { rest?.cancel(); rest = Task { @MainActor [weak self] in if !now { try? await Task.sleep(for: .milliseconds(140)) }; guard !Task.isCancelled, let self else { return }; self.drag = nil; withAnimation(Motion.travel) { self.pos = min(self.most, max(0, self.pos.rounded())) }; self.settle() } }
}
/// How the one in front leans towards the pointer. Apart from the rest, so nothing else is drawn again for it.
@MainActor final class Lean: ObservableObject { @Published var v = CGSize.zero }

/// The shelf, as on an Apple TV: from the left edge on, all pictures alike and bright, each with its own words beneath. The one in front rises off the film and leans with the pointer. The seasons stand above it as plain words.
struct Episodes: View {
    @ObservedObject var r: Reach; @ObservedObject var g: Guide; let model: PlayerModel
    init(_ m: PlayerModel) { model = m; r = m.onward.reach; g = m.onward.reach.g }
    static let edge: CGFloat = 48, gap: CGFloat = 30, words: CGFloat = 133
    static func high(_ h: CGFloat) -> CGFloat { min(236, max(112, h * 0.25)).rounded() }
    static func tall(_ h: CGFloat) -> CGFloat { high(h) + words + 114 }   // everything from the bottom of the window up to the seasons
    var body: some View { GeometryReader { z in if r.here { stand(z.size) } } }
    private func stand(_ z: CGSize) -> some View {
        let high = Self.high(z.height), full = (high * 16 / 9).rounded(), tall = Self.tall(z.height), far = tall + 40, step = full + Self.gap, seen = Reach.seen; let _ = r.step = step, _ = r.fit = max(1, (z.width - 2 * Self.edge + Self.gap) / step)
        return ZStack(alignment: .bottom) {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.45), location: 0.3), .init(color: .black.opacity(0.82), location: 0.6), .init(color: .black.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom).frame(height: tall * 1.45).modifier(Rise(on: r.up, order: 0, far: tall * 1.6)).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                if g.parts.count > 1 { seasons(z.width).frame(height: 30).modifier(Rise(on: r.up, order: 1, far: far)) }
                ZStack { if let p = g.part { shelf(p, z.width, high, full, step, far, seen).id(p.id).transition(.asymmetric(insertion: .offset(x: g.way * (z.width + 4 * step)), removal: .offset(x: -g.way * (z.width + 4 * step)))) } }.frame(width: z.width, height: high + Self.words).padding(.top, 20)
            }.padding(.bottom, 20)
        }.frame(width: z.width, height: z.height, alignment: .bottom)
    }
    private func seasons(_ w: CGFloat) -> some View {
        ScrollViewReader { s in ScrollView(.horizontal) { HStack(spacing: 30) { ForEach(g.parts) { p in
            Button { r.season(p.id) } label: { Text(p.name).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(.white.opacity(p.id == g.at ? 1 : 0.5)).frame(height: 30).contentShape(Rectangle()) }.buttonStyle(Press()).id(p.id).accessibilityAddTraits(p.id == g.at ? .isSelected : []) } }.padding(.leading, Self.edge).padding(.trailing, 100) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .onAppear { s.scrollTo(g.at, anchor: .center) }.onChange(of: g.at) { _, i in withAnimation(Motion.travel) { s.scrollTo(i, anchor: .center) } } }.shadow(color: .black.opacity(0.6), radius: 8)
    }
    private func x(_ i: Int, _ full: CGFloat, _ step: CGFloat) -> CGFloat { Self.edge + full / 2 + (CGFloat(i) - r.pos) * step }
    private func shelf(_ p: Guide.Part, _ w: CGFloat, _ high: CGFloat, _ full: CGFloat, _ step: CGFloat, _ far: CGFloat, _ seen: [String: Visit]) -> some View {
        let first = Int(r.pos.rounded(.down)), near = max(0, min(p.list.count, first - 2))..<max(0, min(p.list.count, first + Int(w / step) + 4))
        return ZStack { ForEach(near, id: \.self) { i in let e = p.list[i], on = i == r.at
            Cell(e: e, on: on, playing: e.id == r.now?.id, visit: seen[e.id], word: on ? r.word : nil, haze: r.haze, place: i, full: full, high: high, model: model, lean: r.lean)
                .modifier(Rise(on: r.up, order: 1 + min(5, max(0, i - first)), far: far)).position(x: x(i, full, step), y: (high + Self.words) / 2).zIndex(on ? 1 : 0)
                .accessibilityElement().accessibilityLabel("Episode \(e.index), \(e.label)" + (e.id == r.now?.id ? ", playing" : e.upcoming ? ", not out yet" : "")).accessibilityAddTraits(.isButton).accessibilityAction { r.play(i) } } }
            .frame(width: w, height: high + Self.words).contentShape(Rectangle())
            .onContinuousHover { if case .active(let q) = $0, let i = hit(q.x, near, full, step) { r.point(i); if !Motion.calm, i == r.at { r.lean.v = CGSize(width: min(1, max(-1, (q.x - x(i, full, step)) / full * 2)), height: min(1, max(-1, q.y / high * 2 - 1))) } } else { r.lean.v = .zero } }
            .onTapGesture { q in if let i = hit(q.x, near, full, step) { r.play(i) } else { model.show(.none) } }
    }
    private func hit(_ q: CGFloat, _ all: Range<Int>, _ full: CGFloat, _ step: CGFloat) -> Int? { all.first { abs(q - x($0, full, step)) <= full / 2 + 6 } }
}

/// An episode on the shelf: its picture, and beneath it which one it is, its title, its story, and how long it is.
private struct Cell: View {
    let e: Episode, on: Bool, playing: Bool, visit: Visit?, word: String?, haze: CGImage?, place: Int, full: CGFloat, high: CGFloat, model: PlayerModel, lean: Lean
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Still(e: e, on: on, playing: playing, visit: visit, haze: haze, place: place, full: full, high: high, model: model).modifier(Lifted(on: on, lean: lean)).zIndex(1)
            VStack(alignment: .leading, spacing: 2) {
                let own = "Episode \(e.index)"
                Text(e.label == own ? " " : own.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(on ? 0.7 : 0.5))
                Text(e.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.8)).lineLimit(1)
                Text(word ?? e.story).font(.system(size: 12.5, weight: word == nil ? .regular : .semibold)).lineSpacing(1.5).lineLimit(3).foregroundStyle(.white.opacity(word != nil ? 1 : on ? 0.8 : 0.5)).fixedSize(horizontal: false, vertical: true)
                Facts(playing: playing, e: e, visit: visit, model: model).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(on ? 0.7 : 0.45)).lineLimit(1).padding(.top, 2)
            }.shadow(color: .black.opacity(0.5), radius: 5).padding(.top, 12).offset(y: on ? high * 0.04 : 0).frame(width: full, height: Episodes.words, alignment: .topLeading)
        }.frame(width: full, height: high + Episodes.words)
    }
    private struct Facts: View { let playing: Bool, e: Episode, visit: Visit?; @ObservedObject var model: PlayerModel
        var body: some View {
            let day = e.date.map { $0.formatted(e.upcoming ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.abbreviated).year()) }
            let long = playing && model.duration > 0 ? Resume.short(max(60, model.duration - model.time)) + " left" : visit.flatMap { $0.long > 0 && !$0.done && $0.at > 30 ? Resume.short($0.long - $0.at) + " left" : nil } ?? e.minutes.map { "\($0) min" } ?? visit.flatMap { $0.long > 0 ? Resume.short($0.long) : nil }
            Text([day, e.upcoming ? nil : long].compactMap { $0 }.joined(separator: "  ·  ")).monospacedDigit() } }
}
/// In front: nearer, with a deeper shadow, and turned a little towards the pointer, with light passing over it.
private struct Lifted: ViewModifier { let on: Bool; @ObservedObject var lean: Lean
    func body(content: Content) -> some View { let v = on ? lean.v : .zero
        content.overlay { if on { RadialGradient(colors: [.white.opacity(v == .zero ? 0 : 0.2), .clear], center: UnitPoint(x: 0.5 + v.width * 0.5, y: 0.5 + v.height * 0.5), startRadius: 0, endRadius: 190).blendMode(.plusLighter).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).allowsHitTesting(false) } }
            .rotation3DEffect(.degrees(Double(v.width) * 5), axis: (0, 1, 0), perspective: 0.5).rotation3DEffect(.degrees(Double(-v.height) * 4), axis: (1, 0, 0), perspective: 0.5)
            .scaleEffect(on ? 1.08 : 1).shadow(color: .black.opacity(on ? 0.6 : 0.3), radius: on ? 26 : 8, y: on ? 16 : 4).animation(Motion.reach, value: v) } }

/// One episode as its picture. Without one it is a window onto the light of the series, with its number, or the day it comes out.
private struct Still: View {
    let e: Episode, on: Bool, playing: Bool, visit: Visit?, haze: CGImage?, place: Int, full: CGFloat, high: CGFloat, model: PlayerModel; @StateObject private var box = ImageBox(); @StateObject private var spare = ImageBox()
    var body: some View {
        let i = box.image ?? spare.image, shape = RoundedRectangle(cornerRadius: 12, style: .continuous), done = visit?.done == true && !playing, share = visit.map { !$0.done && $0.at > 30 ? $0.share : 0 } ?? 0, marks = playing || share > 0 || done
        ZStack {
            Color(white: 0.12)
            if let i { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: full, height: high).clipped() }
            else { if let haze { Image(decorative: haze, scale: 1).resizable().frame(width: full * 2.2, height: high * 2.2).offset(x: full * (0.5 - CGFloat((place * 3) % 5) / 4), y: high * 0.2).frame(width: full, height: high).clipped().brightness(0.07) }
                if e.upcoming, let d = e.date { VStack(spacing: -2) { Text(d.formatted(.dateTime.day())).font(.system(size: high * 0.36, weight: .bold)); Text(d.formatted(.dateTime.month(.wide))).font(.system(size: high * 0.105, weight: .semibold)).opacity(0.8) } } else { Text("\(e.index)").font(.system(size: high * 0.44, weight: .bold)).monospacedDigit() } }
            if marks { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom) }
            HStack { Spacer(minLength: 0)
                if playing { Image(systemName: "waveform").font(.system(size: 16, weight: .bold)).symbolEffect(.variableColor.iterative, options: .repeating, isActive: on && !Motion.calm) } else if done { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
            }.padding(.horizontal, 14).padding(.bottom, playing || share > 0 ? 22 : 12).frame(maxHeight: .infinity, alignment: .bottom)
            if playing { Going(model: model, wide: full - 28).padding(.bottom, 12).frame(maxHeight: .infinity, alignment: .bottom) } else if share > 0 { Going.bar(share, full - 28).padding(.bottom, 12).frame(maxHeight: .infinity, alignment: .bottom) }
        }.frame(width: full, height: high).clipShape(shape)
            .task(id: "\(e.thumbnail ?? "")\(e.still ?? "")") { await box.load(e.thumbnail, 800, clear: true); if box.image == nil, let s = e.still { await spare.load(s, 800, clear: true) } }
            .onDisappear { Images.shared.forget([e.thumbnail, e.still], 800) }
    }
}
/// How far it is, and for the playing one: where it is right now.
private struct Going: View { @ObservedObject var model: PlayerModel; let wide: CGFloat
    var body: some View { Self.bar(model.duration > 0 ? model.time / model.duration : 0, wide) }
    static func bar(_ x: Double, _ w: CGFloat) -> some View { Capsule().fill(.white.opacity(0.32)).frame(width: w, height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(4, w * min(1, max(0, x)))) } }
}

/// The way in and out: the same button, which rides up with the shelf to the end of the seasons' line.
struct Door: View {
    @ObservedObject var model: PlayerModel; let shown: Bool
    var body: some View { GeometryReader { z in door(z.size.height) } }
    private func door(_ h: CGFloat) -> some View { let open = model.tray == .episodes
        return Button { model.show(.episodes) } label: { Image(systemName: open ? "chevron.down" : "rectangle.stack").font(.system(size: 20, weight: .semibold)).contentTransition(.symbolEffect(.replace.downUp)).opacity(model.tray == .none || open ? 1 : 0.45).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press()).shadow(color: .black.opacity(0.5), radius: 8).help(open ? "Close (Esc)" : "Episodes (E)").accessibilityLabel(open ? "Close episodes" : "Episodes")
            .modifier(Rise(on: shown, order: 1, far: 134)).padding(.trailing, open ? Episodes.edge - 8 : 32).padding(.bottom, open ? Episodes.high(h) + Episodes.words + 38 : 72).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }
}
