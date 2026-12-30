import SwiftUI

/// A row on Home. Its form says what it is about: numbers for what everybody watches, sizes for how close a film is, one band for the films of one person, years for a decade, the hour for how long a film takes, and once in a while a single film as wide as the window. Posters are the calm rows in between.
struct Row: Identifiable {
    enum Look { case poster, ten, grand, near, maker, time, clock, single, house }
    let id: String; var titles: [Title], look = Look.poster, name = "", years: [String: Int] = [:], like: Title? = nil
    var title: String { name.isEmpty ? id : name }
    /// Where each film stands, counted from the start of the row.
    struct Plan { var spots: [CGRect] = [], wide: CGFloat = 0, high: CGFloat = 0, below: CGFloat = 0 }
    static let gap: CGFloat = 16, cover: CGFloat = 236
    func plan(_ room: CGSize) -> Plan {
        var x: CGFloat = 0, p = Plan(); let g = Self.gap; func put(_ w: CGFloat, _ h: CGFloat, after: CGFloat) { p.spots.append(CGRect(x: x, y: 0, width: w, height: h)); x += w + after }
        switch look {
        case .poster: for _ in titles { put(152, 228, after: g) }; p.high = 228
        case .ten: for _ in titles { put(152, 228, after: g) }; p.high = 228; p.below = 45
        case .grand: for _ in titles { put(392, 220, after: g) }; p.high = 220
        case .clock: for _ in titles { put(256, 144, after: g) }; p.high = 144; p.below = 45
        case .maker: x = Self.cover; for _ in titles { put(168, 252, after: 0) }; p.high = 252; p.below = 26
        case .time: for (i, t) in titles.enumerated() { let last = i == titles.count - 1 || titles[i + 1].year != t.year; put(152, 228, after: last ? 40 : 8) }; p.high = 228; p.below = 48
        case .near:   // the film itself, and the closer another one is to it, the larger it stands and the nearer
            p.high = 256; for i in titles.indices { if i == 0 { put(455, 256, after: g); continue }; let k = (i - 1) % 3; if k == 0 { put(171, 256, after: g) } else { let r = CGRect(x: x, y: k == 1 ? 0 : 136, width: 213, height: 120); p.spots.append(r); if k == 2 || i == titles.count - 1 { x += 213 + g } } }
        case .house: x = Self.cover; for _ in titles { put(288, 162, after: g) }; p.high = 162
        case .single: break }
        p.wide = x; return p
    }
    /// Whether a film is shown as a wide picture instead of its poster.
    func wide(_ i: Int) -> Bool { switch look { case .grand, .clock, .single, .house: true; case .near: i == 0 || (i - 1) % 3 != 0; default: false } }
}
extension Title { var year: Int { Int((releaseInfo ?? "").prefix(4)) ?? 0 }; var minutes: Int { let r = runtime ?? "", n = r.split { !$0.isNumber }.compactMap { Int($0) }; return r.contains("h") ? (n.first ?? 0) * 60 + (n.count > 1 ? n[1] : 0) : n.first ?? 0 }
    var poster2: String { id.hasPrefix("tt") ? "https://images.metahub.space/poster/medium/\(id)/img" : poster ?? "" }; var art: String { id.hasPrefix("tt") ? "https://images.metahub.space/background/medium/\(id)/img" : background ?? "" }; var sign: String { id.hasPrefix("tt") ? "https://images.metahub.space/logo/medium/\(id)/img" : logo ?? "" } }

/// Nothing in a row moves for the pointer: what the pointer wants rises above it.
struct Shelf: View {
    let row: Row, left: CGFloat, room: CGSize, open: (Hall.Seat) -> Void; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var at = ScrollPosition(edge: .leading); @Published var from: CGFloat = 0 }
    var body: some View {
        let p = row.plan(room), seen = row.titles.indices.filter { p.spots[$0].maxX > o.from - 320 && p.spots[$0].minX < o.from + room.width + 560 }
        VStack(alignment: .leading, spacing: 13) {
            if row.look != .maker, row.look != .house { Text(row.title).font(.system(size: 18, weight: .bold)).foregroundStyle(Paper.ink).padding(.leading, left).accessibilityAddTraits(.isHeader) }
            ScrollView(.horizontal) { ZStack(alignment: .topLeading) { Color.clear
                ZStack(alignment: .topLeading) {
                    if row.look == .maker || row.look == .house { Cover(row: row, high: p.high) }
                    if row.look == .time { Years(row: row, spots: p.spots) }
                    ForEach(seen, id: \.self) { i in let t = row.titles[i], r = p.spots[i]
                        Plaque(t: t, size: r.size, wide: row.wide(i), corners: corners(i), prize: row.years[t.id]).contentShape(Rectangle()).onTapGesture { if let s = Hall.shared.seat(row.id, i) { open(s) } }.accessibilityElement(children: .ignore).accessibilityLabel(t.name).accessibilityAddTraits(.isButton)
                            .overlay(alignment: .bottomLeading) { caption(i, t, r.width).foregroundStyle(Paper.ink).offset(y: p.below).allowsHitTesting(false) }.offset(x: r.minX, y: r.minY).id(t.id) }
                }.offset(x: left) }.frame(width: left + p.wide - Row.gap + Lobby.inset, height: p.high + p.below, alignment: .topLeading) }
                .scrollPosition($o.at).scrollTargetBehavior(Snap(stops: Array(Set([0] + p.spots.map(\.minX))).sorted())).scrollIndicators(.never).scrollClipDisabled().frame(height: p.high + p.below)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in line { $0.x = x }; if abs(x - o.from) > 200 { o.from = x }; Perch.shared.slid(row.id) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in line { l in l.frame = f; l.show = { [o] i in withAnimation(Motion.travel) { o.at.scrollTo(x: p.spots[min(i, p.spots.count - 1)].minX) } } } }
                .onChange(of: row.titles) { _, _ in line { _ in } }.onChange(of: left) { _, _ in line { _ in } }.onDisappear { Hall.shared.lines[row.id] = nil }
        }
    }
    private func line(_ f: (inout Hall.Line) -> Void) { var l = Hall.shared.lines[row.id] ?? .init(row: row); l.row = row; l.left = left; l.spots = row.plan(room).spots; f(&l); Hall.shared.lines[row.id] = l }
    /// The films of one person stand side by side as one band, rounded only at its ends.
    private func corners(_ i: Int) -> RectangleCornerRadii { guard row.look == .maker else { return .init(topLeading: 12, bottomLeading: 12, bottomTrailing: 12, topTrailing: 12) }; let a: CGFloat = i == 0 ? 14 : 0, b: CGFloat = i == row.titles.count - 1 ? 14 : 0; return .init(topLeading: a, bottomLeading: a, bottomTrailing: b, topTrailing: b) }
    /// The number under a film always means something: its place, its year, or the time it ends.
    @ViewBuilder private func caption(_ i: Int, _ t: Title, _ w: CGFloat) -> some View {
        switch row.look {
        case .ten: HStack(spacing: 10) { Text("\(i + 1)").font(.system(size: 32, weight: .bold)).tracking(-1); two(t.name, t.genres?.first ?? "") }.frame(width: w, height: 36, alignment: .leading)
        case .clock: TimelineView(.everyMinute) { c in let end = c.date.addingTimeInterval(Double(t.minutes) * 60); HStack(spacing: 10) { HStack(alignment: .firstTextBaseline, spacing: 3) { Text(end.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())).font(.system(size: 26, weight: .bold)).tracking(-0.6); if let h = Self.half(end) { Text(h).font(.system(size: 12, weight: .semibold)) } }.monospacedDigit().contentTransition(.numericText()); two(t.name, t.runtime.map(Page.long) ?? "") }.frame(width: w, height: 36, alignment: .leading) }
        case .maker: Text(String(t.year)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Paper.soft).frame(width: w, height: 18)
        default: EmptyView() }
    }
    private static func half(_ d: Date) -> String? { let s = d.formatted(.dateTime.hour().minute()); return s.uppercased().contains("AM") ? "AM" : s.uppercased().contains("PM") ? "PM" : nil }
    private func two(_ a: String, _ b: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(a).font(.system(size: 12, weight: .medium)); Text(b).font(.system(size: 12)).foregroundStyle(Paper.soft) }.lineLimit(1) }
}
/// A row comes to rest with a film at its start.
private struct Snap: ScrollTargetBehavior { let stops: [CGFloat]; func updateTarget(_ t: inout ScrollTarget, context c: TargetContext) { let most = c.contentSize.width - c.containerSize.width, x = t.rect.minX; guard x > 1, x < most - 1, let n = stops.min(by: { abs($0 - x) < abs($1 - x) }) else { return }; t.rect.origin.x = min(n, most) } }

/// Whose films these are, or where they run.
private struct Cover: View {
    let row: Row, high: CGFloat
    var body: some View { let y = row.titles.map(\.year).filter { $0 > 0 }, house = row.look == .house
        VStack(alignment: .leading, spacing: 6) { Text(house ? "This Week on" : "Directed by").font(.system(size: 13, weight: .medium)).foregroundStyle(Paper.soft); Text(row.title).font(.system(size: 30, weight: .bold)).tracking(-0.4).lineLimit(3).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true); Text(house ? "What people watch most" : "\(row.titles.count) films, \(String(y.min() ?? 0)) to \(String(y.max() ?? 0))").font(.system(size: 13)).foregroundStyle(Paper.soft).padding(.top, 2) }.foregroundStyle(Paper.ink).frame(width: Row.cover - 36, height: high, alignment: .leading).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader) }
}
/// A decade from left to right: every year with what was best in it.
private struct Years: View {
    let row: Row, spots: [CGRect]
    var body: some View {
        let first = row.titles.indices.filter { $0 == 0 || row.titles[$0 - 1].year != row.titles[$0].year }
        ForEach(first, id: \.self) { i in let last = (first.first { $0 > i } ?? row.titles.count) - 1, w = spots[last].maxX - spots[i].minX
            HStack(spacing: 12) { Text(String(row.titles[i].year)).font(.system(size: 26, weight: .bold)).monospacedDigit().tracking(-0.6).foregroundStyle(Paper.ink).fixedSize(); Rectangle().fill(Paper.line).frame(height: 1) }.frame(width: w, height: 32).offset(x: spots[i].minX, y: 240) }
    }
}

/// A film in a row: its poster, or its picture with its name on it.
struct Plaque: View {
    let t: Title, size: CGSize, wide: Bool, corners: RectangleCornerRadii, prize: Int?, mute: Bool; @StateObject private var box: ImageBox; @StateObject private var logo: ImageBox; @StateObject private var own = Own(); final class Own: ObservableObject { @Published var written = false }
    init(t: Title, size: CGSize, wide: Bool, corners: RectangleCornerRadii, prize: Int?, mute: Bool = false) { self.mute = mute; self.t = t; self.size = size; self.wide = wide; self.corners = corners; self.prize = prize; _box = StateObject(wrappedValue: wide && Self.big(size.width) ? ImageBox(melted: t.art, size) : ImageBox(wide ? t.art : t.poster2, Self.px)); _logo = StateObject(wrappedValue: wide ? ImageBox(t.sign, 420) : ImageBox()) }   // what is known already is there at once
    static let px = 520
    /// A large card says what its film is, and its picture makes room for that. A small one is its picture, untouched.
    static func big(_ w: CGFloat) -> Bool { w > 300 }
    /// Its name on a wide picture: how large, and how far from the corner.
    static func name(_ w: CGFloat) -> (box: CGSize, pad: CGFloat) { w > 300 ? (CGSize(width: 180, height: 58), 18) : (CGSize(width: 116, height: 38), 12) }
    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: corners, style: .continuous), big = Self.big(size.width), name = Self.name(size.width)
        ZStack(alignment: .bottomLeading) {
            Paper.empty; if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped().transition(.settle) }
            if wide {
                if !big, box.image != nil { LinearGradient(stops: [.init(color: .clear, location: 0.42), .init(color: .black.opacity(0.18), location: 0.68), .init(color: .black.opacity(0.52), location: 1)], startPoint: .top, endPoint: .bottom) }
                HStack(alignment: .bottom) { if !mute { VStack(alignment: .leading, spacing: 8) { if own.written { EmptyView() } else if let l = logo.image { let f = Lines.fit(t, l, name.box, 18); Image(decorative: l, scale: 2).renderingMode(l.isDark ? .template : .original).resizable().frame(width: f.width, height: f.height) } else { Text(t.name).font(.system(size: big ? 18 : 13, weight: .semibold)).lineLimit(2) }; if big { Text(t.kind).font(.system(size: 13)).foregroundStyle(box.image == nil ? Paper.soft : Lines.first).lineLimit(1).frame(height: 18) } }.foregroundStyle(box.image == nil ? Paper.ink : .white) }; Spacer(minLength: 0)
                    if let prize { HStack(spacing: 5) { Image(systemName: "laurel.leading"); Text("Best Picture\n\(String(prize))").font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center); Image(systemName: "laurel.trailing") }.font(.system(size: 24)).foregroundStyle(.white.opacity(0.95)) } }.padding(big ? 18 : 12) }
            else if box.image == nil { Text(t.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Paper.soft).padding(14) }
        }.frame(width: size.width, height: size.height).clipShape(shape).overlay { shape.strokeBorder(Paper.edge, lineWidth: 0.5) }
            .task(id: t.id) { if wide { async let a: Void = big ? box.melt(t.art, size) : box.load(t.art, Self.px, clear: false); async let l: Void = logo.load(t.sign, 420, clear: false); own.written = Written.has(t) ?? false; _ = await (a, l); if Written.has(t) == nil { let i = await Images.shared.load(t.art, 960), w = await Written.read(t, i); withAnimation(Motion.small) { own.written = w } } } else { await box.load(t.poster2, Self.px, clear: false) } }
    }
}

/// Once in a while a single film has the whole width of the page: a large card as Apple has them. Its picture stands on the right and melts into its own colours, and on those stand the words, so nothing is ever written over a picture. Its trailer runs while it is in the middle of the window.
struct Solo: View {
    @ObservedObject var b: Browser; let row: Row, side: CGFloat, room: CGSize, start: (Title, Hall.Seat?) -> Void; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var veil: CGImage? }
    static let inset: CGFloat = 34, round: CGFloat = 20
    static func size(_ s: CGSize, _ side: CGFloat) -> CGSize { CGSize(width: max(400, s.width - side - 2 * Lobby.inset).rounded(), height: min(440, max(330, s.height * 0.5)).rounded()) }
    /// The part of the card its picture has.
    static func picture(_ s: CGSize) -> CGRect { CGRect(x: (s.width * 0.32).rounded(), y: 0, width: s.width - (s.width * 0.32).rounded(), height: s.height) }
    var body: some View {
        let t = row.titles[0], tile = b.tiles[t.id], size = Self.size(room, side), p = Self.picture(size), shape = RoundedRectangle(cornerRadius: Self.round, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.1)
            Pane(id: t.id, size: p.size, pic: tile?.art) { if let a = tile?.art { Image(decorative: a, scale: 1).resizable().scaledToFill().frame(width: p.width, height: p.height).clipped() } }.offset(x: p.minX)
            if let v = o.veil { Image(decorative: v, scale: 1).resizable().frame(width: size.width, height: size.height) }
            Lines(title: tile?.title ?? t, tile: tile, label: row.title).padding(.leading, Self.inset).padding(.bottom, Self.inset + Go.high + Go.gap)
            HStack(spacing: 12) { Button { start(t, Hall.shared.seat(row.id, 0)) } label: { Go(left: Diary.shared.rest(t.id), id: t.id) }.modifier(PlayStop(id: t.id, visit: Diary.shared.rest(t.id))); Button { open(t) } label: { Marquee.Open(title: t) }.modifier(Smoke(shape: Capsule())) }.buttonStyle(Press()).padding(.leading, Self.inset).padding(.bottom, Self.inset)
        }.frame(width: size.width, height: size.height).clipShape(shape).overlay { shape.strokeBorder(Paper.edge, lineWidth: 0.5) }.contentShape(shape).onTapGesture { open(t) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in Hall.shared.lines[row.id] = .init(row: row, frame: f, spots: [CGRect(origin: .zero, size: f.size)]) }.onDisappear { Hall.shared.lines[row.id] = nil }
            .task { await b.load(t, sharp: true) }.task(id: "\(b.tiles[t.id]?.art != nil) \(size)") { guard let a = b.tiles[t.id]?.art else { return }; o.veil = await Task.detached(priority: .userInitiated) { Cast.beside(a, size) }.value }
            .padding(.leading, side + Lobby.inset).accessibilityElement(children: .contain).accessibilityLabel(t.name)
    }
    private func open(_ t: Title) { b.raise(t, from: Hall.shared.seat(row.id, 0), veil: o.veil) }
}
