import SwiftUI

/// The film behind the ⓘ: a small page like the one on the phone, and behind its one button everything there is to choose.
@MainActor final class Cardroom: ObservableObject {
    enum Trait: String, CaseIterable, Identifiable { case picture = "Picture", sound = "Sound", source = "Source", size = "Size"; var id: String { rawValue } }
    @Published var deep = false { didSet { if !deep { open = nil } } }      // the choice of quality is open
    @Published var open: Trait?           // and in it, the list of one thing
    @Published private(set) var title: Title?; @Published private(set) var art: CGImage?; @Published private(set) var logo: CGImage?
    @Published private(set) var all: [Version] = []; @Published private(set) var now: Version?; @Published private(set) var looked = false
    @Published var over: Version?         // the one under the pointer
    @Published var front: CGFloat = 430; @Published var back: CGFloat = 430
    private var id = ""
    /// The glass opens. What is known already is there at once.
    func come(_ b: Better, _ net: Signal) {
        over = nil; if b.hand.goal == nil { deep = false; b.hand.quiet() }; guard let t = b.title else { title = nil; now = nil; all = []; return }; let e = b.episode, key = t.id + (e?.id ?? "")
        if key != id { id = key; title = t; art = nil; logo = nil; all = []; looked = false }; mark(b, net)
        Task { let x = await Catalog.details(t); if id == key { title = x }
            let u = e?.still ?? e?.thumbnail ?? x.background ?? "https://images.metahub.space/background/medium/\(t.id)/img"; if art == nil, let i = await Images.shared.load(u, 1100, now: true), id == key { withAnimation(Motion.travel) { art = i } } }
        Task { if logo == nil, let i = await Images.shared.load(t.logo ?? "https://images.metahub.space/logo/medium/\(t.id)/img", 700, now: true), id == key { withAnimation(Motion.travel) { logo = i } } }
        Task { let l = await b.list(); if id == key { all = l; looked = true; mark(b, net) } }
    }
    /// Which of them is playing. One that no list knows is described by the name of its file.
    func mark(_ b: Better, _ net: Signal) { now = all.first { b.plays($0) } ?? (net.file.isEmpty ? nil : Version(Raw(title: net.file, infoHash: "-"), source: "", order: 0)) }

    static func value(_ v: Version, _ t: Trait) -> String { switch t { case .picture: v.look.isEmpty ? "Standard" : v.look; case .sound: v.heard; case .source: v.make.short; case .size: v.size } }
    static let sharp = ["4K", "1080p", "720p", "SD"]
    /// The copy that has this one thing and leaves everything else as it is, as far as there is one. Among equals, the one that will run best.
    private func best(_ fits: (Version) -> Bool, _ skip: Trait?) -> Version? {
        guard let c = now else { return all.first(where: fits) }; if fits(c) { return c }
        func worth(_ v: Version) -> Int { var n = 0; if skip != nil, v.resolution == c.resolution { n += 80 }; for (t, k) in [(Trait.picture, 30), (.sound, 40), (.source, 20)] where t != skip && Self.value(v, t) == Self.value(c, t) { n += k }; if v.isTorrent { n += (v.bars ?? 1) * 6; if (v.peers ?? 0) < 3 { n -= 60 } } else { n += 30 }; return n * 1000 + min(999, max(0, v.score / 1000)) }
        return all.filter(fits).max { worth($0) < worth($1) }
    }
    private func alike(_ a: Version, _ b: Version) -> Bool { [Trait.picture, .sound, .source].allSatisfy { Self.value(a, $0) == Self.value(b, $0) } }
    var sizes: [(String, Version)] { Self.sharp.compactMap { r in best({ $0.resolution == r }, nil).map { (r, $0) } } }
    func options(_ t: Trait) -> [(String, Version)] {
        if t == .size { guard let c = now else { return [] }; var seen = Set<String>(), l: [Version] = []
            for v in [c] + all where v.bytes > 0 && v.resolution == c.resolution { if !alike(v, c) || !seen.insert(v.size).inserted { continue }; l.append(v); if l.count == 6 { break } }
            return l.sorted { $0.bytes > $1.bytes }.map { ($0.size, $0) } }
        let order: [String] = switch t { case .picture: ["Dolby Vision", "HDR10+", "HDR", "Standard"]; case .sound: ["Dolby Atmos", "7.1", "5.1", "Dolby Digital+", "Stereo"]; case .source: ["Remux", "Blu-ray", "Web", "TV", "DVD"]; case .size: [] }
        return order.compactMap { x in best({ Self.value($0, t) == x }, t).map { (x, $0) } }
    }
    /// What you would get, in a few words.
    func tell(_ v: Version) -> String {
        guard let c = now, v.id != c.id else { return "Playing now" }; let new = [Trait.picture, .sound, .source].compactMap { t in let x = Self.value(v, t); return x.isEmpty || x == Self.value(c, t) ? nil : x == "Standard" ? "no HDR" : x }, l = new.count < 2 ? new.joined() : new.dropLast().joined(separator: ", ") + " and " + new.last!
        let how = v.isTorrent ? v.bars.map { ["May stop to load", "May stop to load", "Should keep up", "Plays smoothly"][$0 - 1] } ?? "" : "Plays smoothly"; return [l.isEmpty ? "" : "With " + l, how].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}
extension Make { var short: String { switch self { case .remux: "Remux"; case .disc: "Blu-ray"; case .web: "Web"; case .tv: "TV"; case .dvd: "DVD"; case .cam, .screener: origin; case .plain: "" } } }

/// The glass it stands on. It is as tall as what it shows, and glides when that changes.
struct FilmGlass: View {
    @ObservedObject var model: PlayerModel; @ObservedObject var room: Cardroom; let right: CGFloat, tall: CGFloat
    var body: some View {
        Popout(open: model.tray == .net, right: right) { FilmCard(model: model, net: model.net, hand: model.better.hand, room: room) }.frame(width: 360, height: min(tall, room.deep ? room.back : room.front))
            .animation(Motion.travel, value: room.deep).animation(Motion.travel, value: room.back).animation(Motion.travel, value: room.front)
            .onChange(of: model.tray == .net) { _, on in if on { room.come(model.better, model.net) } }
    }
}
struct FilmCard: View {
    @ObservedObject var model: PlayerModel; @ObservedObject var net: Signal; @ObservedObject var hand: Turnover; @ObservedObject var room: Cardroom
    var body: some View {
        ZStack(alignment: .top) {
            front.fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room.front = $0 }.modifier(Turn(off: room.deep, near: 0.94))
            ScrollView { back.fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room.back = $0 } }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).modifier(Turn(off: !room.deep, near: 1.05))
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(LinearGradient(colors: [.black.opacity(0.34), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))   // dark glass, also over snow
    }
    /// One page goes out of focus while the other comes into it.
    private struct Turn: ViewModifier { let off: Bool, near: CGFloat; func body(content: Content) -> some View { content.scaleEffect(off ? near : 1).blur(radius: off ? 14 : 0).opacity(off ? 0 : 1).allowsHitTesting(!off).accessibilityHidden(off).animation(Motion.travel, value: off) } }

    private var source: String { let n = net.house.isEmpty ? model.stream == nil ? "" : net.crowd : net.house; return [n, net.speed > 50_000 ? net.rate : ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    private var front: some View {
        let t = room.title, e = model.better.episode, plot = (e?.overview ?? e?.description).flatMap { $0.isEmpty ? nil : $0 } ?? t?.description ?? "", c = room.now
        return ZStack(alignment: .bottom) {
            if t != nil { Color.clear.frame(height: 262).overlay { if let i = room.art { Image(decorative: i, scale: 2).resizable().scaledToFill().transition(.opacity) } }.clipped().mask(LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .black.opacity(0.65), location: 0.68), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)).frame(maxHeight: .infinity, alignment: .top) }
            VStack(spacing: 0) {
                if t != nil { Color.clear.frame(height: 150) }
                if let t {
                    Group { if let l = room.logo { Image(decorative: l, scale: 2).resizable().scaledToFit().frame(maxWidth: 230, maxHeight: 74).accessibilityLabel(t.name) } else { Text(t.name).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center).lineLimit(2) } }.frame(height: 78, alignment: .bottom).shadow(color: .black.opacity(0.5), radius: 12)
                    Text(e.map { "S\($0.season ?? 0), E\($0.index) · \($0.label)" } ?? t.kind).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 12)
                    if !plot.isEmpty { Text(plot).font(.system(size: 13)).lineSpacing(2.5).foregroundStyle(.white.opacity(0.74)).multilineTextAlignment(.center).lineLimit(4).padding(.top, 10) }
                    if !t.bare.isEmpty { Text(t.bare).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.52)).padding(.top, 9) }
                } else { Text(model.title).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center).lineLimit(2).padding(.top, 8) }
                if t != nil { Button { withAnimation(Motion.travel) { room.deep = true } } label: { HStack(spacing: 9) { Text("Quality").font(.system(size: 15, weight: .semibold)); Spacer(); Text(hand.goal.map { "To " + $0.resolution } ?? [c?.resolution ?? "", c?.look ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.74)); Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.6)) }
                    .padding(.horizontal, 20).frame(height: 48).background(.white.opacity(0.12), in: .capsule).overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)).contentShape(Capsule()) }.buttonStyle(Press()).padding(.top, 17) }
                else if !net.file.isEmpty { FileName(name: net.file, size: 12).multilineTextAlignment(.center).padding(.top, 12) }
            }.padding(.horizontal, 22).padding(.bottom, 20).padding(.top, t == nil ? 20 : 0)
        }
    }

    private var back: some View {
        let sizes = room.sizes, shown = room.over ?? hand.goal ?? room.now
        return VStack(spacing: 0) {
            ZStack { Text("Quality").font(.system(size: 15, weight: .semibold)); HStack { Button { withAnimation(Motion.travel) { if room.open != nil { room.open = nil } else { room.deep = false } } } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34).background(.white.opacity(0.12), in: .circle).contentShape(Circle()) }.buttonStyle(Press(deep: 0.88)).accessibilityLabel("Back"); Spacer() } }.frame(height: 34)
            if sizes.isEmpty { Text(room.looked ? "No other version was found" : "Looking for versions").font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).frame(height: 96) }
            else { HStack(alignment: .top, spacing: 0) { ForEach(Array(sizes.enumerated()), id: \.element.0) { i, x in if i > 0 { Spacer(minLength: 6) }
                choice(x.1) { VStack(spacing: 4) { Word(x.0, size: sizes.count > 3 ? 27 : 36, state: state(x.1), share: hand.share); Text(x.1.size + "\n" + reach(x.1)).font(.system(size: 12)).monospacedDigit().lineSpacing(2).multilineTextAlignment(.center).foregroundStyle(.white.opacity(state(x.1) == .on ? 0.74 : 0.5)).fixedSize() } } } }.frame(maxWidth: .infinity, alignment: sizes.count == 1 ? .center : .leading).padding(.horizontal, 8).padding(.top, 20) }
            ZStack { if hand.goal != nil, room.over == nil || room.over?.id == hand.goal?.id { HStack(spacing: 10) { Text(hand.words).contentTransition(.opacity); Button { hand.cancel() } label: { Text("Cancel").fontWeight(.semibold).foregroundStyle(.white).padding(.horizontal, 11).frame(height: 24).background(.white.opacity(0.16), in: .capsule).contentShape(Capsule()) }.buttonStyle(Press()) }.transition(.opacity) }
                else { Text(hand.fault ?? (shown.map { room.tell($0) + ($0.id == room.now?.id && !source.isEmpty ? " · " + source : "") } ?? "")).id(shown?.id.uuidString ?? "").transition(.opacity) } }
                .font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.white.opacity(0.74)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 26).padding(.top, 13).padding(.bottom, 11).animation(Motion.small, value: shown?.id).animation(Motion.small, value: hand.words)
            ForEach(Cardroom.Trait.allCases) { t in let l = room.options(t), on = room.open == t, v = room.now.map { Cardroom.value($0, t) } ?? ""
                if !l.isEmpty, room.open == nil || on { VStack(spacing: 0) { Rectangle().fill(.white.opacity(0.13)).frame(height: 0.5)
                    Button { withAnimation(Motion.travel) { room.open = on ? nil : t } } label: { HStack(spacing: 9) { Text(t.rawValue).font(.system(size: 14.5, weight: .medium)); Spacer(); Text(v).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).opacity(on ? 0 : 1); Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5)).rotationEffect(.degrees(on ? 90 : 0)).opacity(l.count > 1 ? 1 : 0) }.frame(height: 45).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(l.count < 2)
                    if on { VStack(spacing: 0) { ForEach(l, id: \.1.id) { x in choice(x.1) { HStack(alignment: .firstTextBaseline) { Word(x.0, size: 17, state: state(x.1), share: hand.share); Spacer(); Text([t == .size ? "" : x.1.size, reach(x.1)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.55)) }.frame(height: 37) } } }.padding(.bottom, 9).transition(.opacity) }
                }.transition(.opacity) } }
            if !net.file.isEmpty { Rectangle().fill(.white.opacity(0.13)).frame(height: 0.5); FileName(name: net.file, size: 11).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center).opacity(0.75).frame(maxWidth: .infinity).padding(.top, 12) }
        }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 18).onChange(of: net.file) { room.mark(model.better, net) }
    }
    private func reach(_ v: Version) -> String { if let h = v.held { return h }; guard v.isTorrent else { return v.id == room.now?.id && model.stream == nil ? "" : "Direct" }; return v.peers.map { $0 == 1 ? "1 peer" : "\($0) peers" } ?? "" }
    private func state(_ v: Version) -> Word.State { v.id == hand.goal?.id ? .coming : v.id == room.now?.id ? .on : .off }
    private func choice<C: View>(_ v: Version, @ViewBuilder _ c: () -> C) -> some View { Button { if v.id != room.now?.id { model.better.turn(to: v) } else if hand.goal != nil { hand.cancel() } } label: { c().contentShape(Rectangle()) }.buttonStyle(Press()).onHover { if $0 { hand.quiet(); room.over = v } else if room.over?.id == v.id { room.over = nil } }.help(v.id == hand.goal?.id ? "Cancel" : "") }

    /// What plays is bright, the rest is dim, and the one on its way fills with light from the left.
    struct Word: View { enum State { case on, off, coming }; let s: String, size: CGFloat, state: State, share: Double; init(_ s: String, size: CGFloat, state: State, share: Double) { self.s = s; self.size = size; self.state = state; self.share = share }
        private var text: some View { Text(s).font(.system(size: size, weight: .semibold)).tracking(size > 20 ? -size * 0.03 : 0).fixedSize() }
        var body: some View { text.foregroundStyle(.white.opacity(state == .on ? 1 : 0.42)).overlay { if state == .coming { text.foregroundStyle(.white).mask { GeometryReader { g in let w = g.size.width; LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).frame(width: w * 1.3).offset(x: w * (share * 1.3 - 1.3)).animation(.linear(duration: 0.3), value: share) } } } }.shadow(color: .white.opacity(state == .on && size > 20 ? 0.28 : 0), radius: 16).animation(Motion.small, value: state) } }
}
/// The sign in the bar. While another version is on its way, its ring fills.
struct FilmSign: View { @ObservedObject var hand: Turnover; let open: Bool, go: () -> Void
    var body: some View { let on = hand.goal != nil
        Button(action: go) { ZStack { Circle().strokeBorder(.white.opacity(on ? 0.3 : 1), lineWidth: 2); if on { Circle().inset(by: 1).trim(from: 0, to: hand.share).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.linear(duration: 0.3), value: hand.share) }; Image(systemName: "info").font(.system(size: 11.5, weight: .bold)) }.frame(width: 21, height: 21).opacity(open || on ? 1 : 0.45).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press()).help(on ? hand.words : "About this \(Word.film)").accessibilityLabel("About this film").accessibilityValue(on ? hand.words : "") }
    private enum Word { static let film = "film" }
}
