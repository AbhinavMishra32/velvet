import SwiftUI

/// Where you are in a series. Kept apart from everything else, so that only the strip and the text redraw as the pointer moves.
final class Guide: ObservableObject {
    struct Part: Identifiable { let id: Int; let name: String, list: [Episode] }
    @Published private(set) var parts: [Part] = []
    @Published private(set) var at = 0              // the season in view
    @Published private(set) var way: CGFloat = 1    // which side the next season comes from
    @Published var peek: Episode?                   // under the pointer
    @Published private(set) var picked: Episode?
    @Published private(set) var notice: (head: String, text: String)?   // why the last film didn't start
    @MainActor func say(_ n: (head: String, text: String)?) { if n != nil || notice != nil { withAnimation(Motion.travel) { notice = n } } }
    @Published private(set) var touched = false     // until you point at an episode, the page tells about the series
    var title: Title?, chose: ((Episode) -> Void)?; private var wait: Task<Void, Never>?, sum = 0.0, turned = false
    var part: Part? { parts.indices.contains(at) ? parts[at] : nil }
    var told: Episode? { peek ?? (touched ? picked : nil) }
    /// Seasons in order, specials last. Very long seasons are split, so that every slice stays wide enough to point at.
    @MainActor func fill(_ all: [Episode], _ first: Episode?) {
        var p: [Part] = []; for n in Set(all.map { $0.season ?? 0 }).sorted(by: { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }) {
            let e = all.filter { ($0.season ?? 0) == n }.sorted { $0.index < $1.index }, name = n == 0 ? "Specials" : "Season \(n)", k = e.count > 50 ? (e.count + 39) / 40 : 1, size = (e.count + k - 1) / k
            for i in 0..<k { let l = Array(e[(i * size)..<min(e.count, (i + 1) * size)]); if let a = l.first, let b = l.last { p.append(Part(id: p.count, name: k == 1 ? name : "\(name)  \(a.index)–\(b.index)", list: l)) } } }
        parts = p; picked = first; at = p.firstIndex { $0.list.contains { $0.id == first?.id } } ?? 0
    }
    /// The names of the seasons arrive a moment after the episodes.
    @MainActor func name(_ n: [Int: String]) {
        parts = parts.map { p in let k = p.list.first?.season ?? 0; return Part(id: p.id, name: n[k].map { p.name.replacingOccurrences(of: "Season \(k)", with: $0) } ?? p.name, list: p.list.map { $0.named(n) }) }; picked = picked?.named(n); peek = peek?.named(n)
    }
    @MainActor func fill(_ x: [String: Seasons.Extra]) { parts = parts.map { Part(id: $0.id, name: $0.name, list: $0.list.map { $0.filled(x) }) }; picked = picked?.filled(x); peek = peek?.filled(x) }
    @MainActor func clear() { wait?.cancel(); peek = nil; notice = nil; touched = false; parts = []; picked = nil; at = 0 }
    @MainActor func point(_ e: Episode?) { guard e?.id != peek?.id else { return }; withAnimation(Motion.reach) { peek = e; if e != nil { notice = nil } } }
    @MainActor func choose(_ e: Episode) {
        wait?.cancel(); guard !e.upcoming else { return }; let new = e.id != picked?.id; withAnimation(Motion.reach) { picked = e; touched = true; if let i = parts.firstIndex(where: { $0.list.contains { $0.id == e.id } }), i != at { way = i > at ? 1 : -1; at = i } }; if new { chose?(e) }
    }
    @MainActor func turn(to i: Int) { guard parts.indices.contains(i), i != at else { return }; way = i > at ? 1 : -1; withAnimation(Motion.travel) { peek = nil; at = i } }
    /// Arrow keys: straight on from one season into the next. Copies are looked up once you rest.
    @MainActor func step(_ d: Int) {
        let line = parts.flatMap(\.list).filter { !$0.upcoming }; guard let i = line.firstIndex(where: { $0.id == (peek ?? picked)?.id }), line.indices.contains(i + d) else { return }; let e = line[i + d], p = parts.firstIndex { $0.list.contains { $0.id == e.id } } ?? at
        if p != at { way = p > at ? 1 : -1 }; withAnimation(p == at ? Motion.reach : Motion.travel) { peek = e; at = p }
        wait?.cancel(); wait = Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled else { return }; choose(e); peek = nil }
    }
    /// A sideways swipe turns to the next season, one per swipe.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        guard parts.count > 1 else { return false }; if e.phase.contains(.began) || e.phase.contains(.mayBegin) { sum = 0; turned = false }
        guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || abs(sum) > 10 else { return false }; guard e.momentumPhase.isEmpty else { return true }
        sum += e.scrollingDeltaX; if !turned, abs(sum) > 50 { turned = true; turn(to: at + (sum < 0 ? 1 : -1)) }; return true
    }
    // MARK: room on the page
    static func high(_ h: CGFloat) -> CGFloat { h < 700 ? 104 : 144 }
    /// How far above the bottom the Play button stands.
    static func base(_ h: CGFloat) -> CGFloat { high(h) + 130 + min(48, max(0, (h - 640) / 2)).rounded() }
}
private struct GuideKey: EnvironmentKey { static let defaultValue: Guide? = nil }
extension EnvironmentValues { var guide: Guide? { get { self[GuideKey.self] } set { self[GuideKey.self] = newValue } } }

extension Episode {
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    var date: Date? { released.flatMap { Self.iso.date(from: $0) } }
    var upcoming: Bool { date.map { $0 > Date() } ?? false }
    var story: String { let s = overview ?? description ?? ""; return !s.isEmpty ? s : upcoming ? "Comes out on \(date!.formatted(.dateTime.weekday(.wide).day().month(.wide)))." : "" }
    func filled(_ x: [String: Seasons.Extra]) -> Episode { guard let k = x["\(season ?? 0):\(index)"] else { return self }; var e = self; e.still = k.still; e.minutes = k.minutes ?? minutes; if let o = k.out, let d = date, o < d { e.released = Self.iso.string(from: o) }; if (overview ?? description ?? "").isEmpty { e.overview = k.story }; return e }
    /// Where it stands in the series, in words: the season by its own name if it has one, then the episode, unless that is all its title says.
    var place: String { let n = season ?? 0, own = "Episode \(index)"; return n == 0 ? "Special \(index)" : (part ?? "Season \(n)") + (label == own ? "" : " · " + own) }
    func named(_ n: [Int: String]) -> Episode { var e = self; e.part = n[season ?? 0] ?? part; return e }
}

/// The names seasons were given ("Asylum", "Book One: Water"). The catalogue only counts them, so the names come from TVmaze, found by the same number. They are kept, so the next time they are there at once.
enum Seasons {
    struct Extra { let still: String?, story: String?; var minutes: Int? = nil, out: Date? = nil }
    /// A picture and a line of text for episodes the catalogue has nothing for yet.
    static func extras(_ t: Title) async -> [String: Extra] {
        struct Show: Decodable { let id: Int }; struct Pic: Decodable { let original: String? }; struct Ep: Decodable { let season: Int, number: Int?, image: Pic?, summary: String?, runtime: Int?, airstamp: String? }
        func get<T: Decodable>(_ s: String, _ type: T.Type) async -> T? { guard let u = URL(string: "https://api.tvmaze.com/" + s) else { return nil }; guard let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 8)), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }; return try? JSONDecoder().decode(T.self, from: d) }
        guard t.id.hasPrefix("tt"), let s = await get("lookup/shows?imdb=\(t.id)", Show.self), let l = await get("shows/\(s.id)/episodes", [Ep].self) else { return [:] }
        return Dictionary(l.compactMap { e in e.number.map { ("\(e.season):\($0)", Extra(still: e.image?.original, story: e.summary?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression), minutes: e.runtime, out: e.airstamp.flatMap { ISO8601DateFormatter().date(from: $0) })) } }, uniquingKeysWith: { a, _ in a })
    }
    static func names(_ t: Title, _ all: [Episode]) async -> [Int: String] {
        struct Show: Decodable { let id: Int, name: String }; struct Part: Decodable { let number: Int, name: String?, premiereDate: String? }
        func get<T: Decodable>(_ s: String, _ type: T.Type) async -> T? { guard let u = URL(string: "https://api.tvmaze.com/" + s) else { return nil }; let q = URLRequest(url: u, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 8); guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }; return try? JSONDecoder().decode(T.self, from: d) }
        guard t.id.hasPrefix("tt"), let s = await get("lookup/shows?imdb=\(t.id)", Show.self), let p = await get("shows/\(s.id)/seasons", [Part].self) else { return [:] }; var out: [Int: String] = [:]
        for x in p { guard let n = x.name?.trimmingCharacters(in: .whitespaces), !n.isEmpty, !n.lowercased().hasPrefix(s.name.lowercased()), !n.lowercased().hasPrefix("season ") else { continue }   // "Stranger Things 2" says no more than "Season 2"
            let year = all.filter { $0.season == x.number }.compactMap(\.date).min().map { Calendar.current.component(.year, from: $0) }; if let year, let y = x.premiereDate.flatMap({ Int($0.prefix(4)) }), abs(y - year) > 1 { continue }   // counted differently there
            out[x.number] = n }
        return out
    }
}

/// A whole season at a glance: every episode is a slice of its own picture. The one under the pointer unfolds and the others make room.
struct Ribbon: View {
    @ObservedObject private var d = Diary.shared; @ObservedObject var g: Guide; let wide: CGFloat, high: CGFloat, play: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollViewReader { r in ScrollView(.horizontal) { HStack(spacing: 22) { ForEach(g.parts) { p in
                Button { g.turn(to: p.id) } label: { Text(p.name).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(p.id == g.at ? Paper.ink : Paper.soft).frame(height: 26).contentShape(Rectangle()) }.buttonStyle(Press()).id(p.id).accessibilityAddTraits(p.id == g.at ? .isSelected : []) } }.padding(.horizontal, Page.side) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                .onChange(of: g.at) { _, i in withAnimation(Motion.travel) { r.scrollTo(i, anchor: .center) } } }.frame(height: 26).shadow(color: Paper.hush, radius: 6)
            ZStack(alignment: .topLeading) { if let p = g.part { season(p).id(p.id).transition(.asymmetric(insertion: .offset(x: g.way * (wide + 100)), removal: .offset(x: -g.way * (wide + 100)))) } }.frame(width: wide, height: high + 10, alignment: .topLeading).padding(.leading, Page.side)
        }
    }
    private func season(_ p: Guide.Part) -> some View {
        let n = p.list.count, full = (high * 16 / 9).rounded(), gap: CGFloat = n > 24 ? 3 : 6, whole = CGFloat(n) * full + CGFloat(n - 1) * gap <= wide
        let thin = whole || n < 2 ? full : (wide - full - gap * CGFloat(n - 1)) / CGFloat(n - 1), now = p.list.firstIndex { $0.id == g.peek?.id } ?? p.list.firstIndex { $0.id == g.picked?.id } ?? 0
        /// Every episode owns an equal share of the width, so the strip never moves away from under the pointer.
        func place(_ x: CGFloat) -> Episode? { let i = Int(x / (whole ? full + gap : wide / CGFloat(n))); return p.list.indices.contains(i) && x >= 0 ? p.list[i] : nil }
        return HStack(spacing: gap) { ForEach(Array(p.list.enumerated()), id: \.element.id) { i, e in
            Slice(e: e, on: i == now, lit: whole && (g.peek == nil || g.peek?.id == e.id), picked: e.id == g.picked?.id, wide: i == now ? full : thin, full: full, high: high, at: CGFloat(i) * (thin + gap) + (i > now ? full - thin : 0), all: wide)
                .accessibilityElement().accessibilityLabel("Episode \(e.index), \(e.label)").accessibilityAddTraits(.isButton).accessibilityAction { g.choose(e) }
        } }.frame(width: wide, alignment: .leading).contentShape(Rectangle())
            .onContinuousHover { if case .active(let q) = $0 { g.point(q.y <= high ? place(q.x) : nil) } else { g.point(nil) } }
            .onTapGesture { q in guard let e = place(q.x) else { return }; e.id == g.picked?.id && g.touched ? play() : g.choose(e) }
            .contextMenu { if let t = g.title, let e = g.peek ?? g.picked, !e.upcoming { let all = g.parts.flatMap(\.list), first = all.first?.id == e.id || (e.season ?? 0) == 0
                if d.finished.contains(e.id) { Button("Mark as Not Watched") { d.unwatched(e.id) } } else { Button("Mark as Watched") { d.watched(t, e); go(on: t, all) } }
                if !first { Button("Watched Up to Here") { d.watched(t, e, all: all); go(on: t, all) } } } }
    }
    /// The page moves on with you, to the episode that comes next.
    private func go(on t: Title, _ all: [Episode]) { if let n = d.next(t, in: all) { g.choose(n) } }
}

/// One episode. Its picture never changes size: unfolding only shows more of it.
struct Slice: View {
    let e: Episode, on: Bool, lit: Bool, picked: Bool, wide: CGFloat, full: CGFloat, high: CGFloat, at: CGFloat, all: CGFloat; @StateObject private var box = ImageBox(); @StateObject private var spare = ImageBox(); @Environment(\.scene) private var scene
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(14, max(4, wide * 0.24)), style: .continuous)
        ZStack(alignment: .bottom) {
            Color(white: 0.16)
            if let i = box.image ?? Images.shared.ready(e.thumbnail ?? "", 560) { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: full, height: high).clipped() }
            else if let i = spare.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: full, height: high).clipped() }
            else if let scene { Image(decorative: scene, scale: 1).resizable().scaledToFill().frame(width: all, height: high, alignment: .top).blur(radius: 16).offset(x: all / 2 - at - wide / 2).frame(width: max(1, wide), height: high).clipped().overlay(.black.opacity(0.25)) }   // no picture yet: these episodes are windows onto one picture of the series, still out of focus
            Color.black.opacity(on || lit ? 0 : 0.38)
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).frame(height: 84)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.upcoming ? e.date!.formatted(.dateTime.day().month(.wide)) : "Episode \(e.index)").font(.system(size: 12, weight: .medium)).opacity(0.75)
                Text(e.label).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }.padding(.horizontal, 14).padding(.bottom, 11).frame(width: full, alignment: .leading).offset(y: on || wide >= full ? 0 : 64)
            if e.upcoming, wide > 56 { Text(e.date!.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 11, weight: .medium)).opacity(0.75).fixedSize().padding(.bottom, 30).offset(y: on || wide >= full ? 60 : 0) }
            Text("\(e.index)").font(.system(size: wide < 26 ? 10 : 13, weight: .semibold)).monospacedDigit().fixedSize().opacity(wide < 15 ? 0 : 1).padding(.bottom, 11).offset(y: on || wide >= full ? 40 : 0)
            Image(systemName: "play.fill").font(.system(size: 24)).shadow(color: .black.opacity(0.5), radius: 8).frame(maxHeight: .infinity).offset(y: on && picked ? 0 : -high)
            if Diary.shared.finished.contains(e.id) { Image(systemName: "checkmark").font(.system(size: wide < 40 ? 9 : 12, weight: .bold)).shadow(color: .black.opacity(0.6), radius: 4).padding(on || wide >= full ? 12 : 0).frame(width: max(1, wide), height: high, alignment: on || wide >= full ? .topTrailing : .top).offset(y: on || wide >= full ? 0 : 10).opacity(wide < 13 ? 0 : 1).accessibilityLabel("Watched") }
            LaterSign(id: e.id, visit: Diary.shared.rest(e.id), size: wide < 40 ? 11 : 16).shadow(color: .black.opacity(0.6), radius: 4).padding(on || wide >= full ? 11 : 0).frame(width: max(1, wide), height: high, alignment: on || wide >= full ? .topTrailing : .top).offset(y: on || wide >= full ? 0 : 9).opacity(wide < 13 ? 0 : 1)
        }.frame(width: max(1, wide), height: high).clipShape(shape)
            .overlay(alignment: .bottom) { Capsule().fill(Paper.ink).frame(width: min(26, max(3, wide * 0.5)), height: 3).scaleEffect(picked ? 1 : 0.001).offset(y: 9) }   // the one Play will start
            .task(id: "\(e.thumbnail ?? "")\(e.still ?? "")") { await box.load(e.thumbnail, 560, clear: true); if box.image == nil, let s = e.still { await spare.load(s, 560, clear: true) } }
    }
}

/// How far the story of the open film is told.
final class Tale: ObservableObject { static let shared = Tale(); @Published var tall: CGFloat = 0; @Published var rest: CGFloat = 0; @Published var whole = false; @Published var aside = false; @Published var spot: CGFloat = 160; var more: Bool { tall > rest + 6 }   // rest: how high it is while folded
    @MainActor func flip(_ on: Bool? = nil) { let n = on ?? !whole; if n != whole { withAnimation(Motion.travel) { whole = n } } } }
/// The versions stand in front of the words, so the words go out of focus behind the glass.
struct Behind: ViewModifier { let on: Bool; @ObservedObject private var tale = Tale.shared; func body(content: Content) -> some View { let off = on && tale.aside; content.blur(radius: off ? 14 : 0).opacity(off ? 0 : 1).allowsHitTesting(!off) } }   // aside: the panel is open. spot: where the middle of its button is, from the left edge of Play
/// What a film or an episode is about, in the sizes of Apple's TV app: three lines, two on a card. Where there is more, the last line fades out into MORE, and the story opens right where it stands; a click on it folds it again. It is laid out whole from the start, so not one word moves to another line.
struct Plot: View {
    let title: Title; @ObservedObject var g: Guide; var page = false, lines = 3; @ObservedObject private var tale = Tale.shared; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var tall: CGFloat = 0; @Published var whole = false }
    private static var known: [String: Int] = [:]
    /// How high it is before it is opened: a short one takes no more room than it needs.
    static func high(_ s: String, _ most: Int) -> CGFloat { let n: Int; if let k = known[s] { n = k } else { let p = NSMutableParagraphStyle(); p.lineSpacing = 2.5; n = max(1, Int(((s as NSString).boundingRect(with: CGSize(width: Lines.wide, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: p]).height / 18).rounded())); known[s] = n }; return CGFloat(min(n, most)) * 18 }
    var body: some View {
        let e = g.notice == nil ? g.told : nil, head = g.notice.map { $0.head + "  " } ?? e.map { e in (e.season ?? 0) == 0 ? "Special \(e.index) · \(e.label):  " : "S\(e.season!), E\(e.index)" + (e.label == "Episode \(e.index)" ? ":  " : " · \(e.label):  ") } ?? ""
        let text = g.notice?.text ?? e.map { $0.story.isEmpty ? "No description yet." : $0.story } ?? title.description ?? title.story ?? "", whole = page ? tale.whole : o.whole, high = Self.high(head + text, lines), over = o.tall > high + 6, up = over && !whole
        ZStack(alignment: .topLeading) {
            Text("\(Text(head).fontWeight(.semibold))\(text)").font(.system(size: 13)).lineSpacing(2.5).frame(width: Lines.wide, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { o.tall = $0 }.id(head.isEmpty ? "" : head + text).transition(.asymmetric(insertion: .offset(y: 40), removal: .offset(y: -40)))
        }.frame(width: Lines.wide, height: whole ? max(high, o.tall) : high, alignment: .topLeading)
            .mask(alignment: .bottomLeading) { VStack(spacing: 0) { Color.black; ZStack { Color.black.opacity(whole || !over ? 1 : 0); HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24); Color.clear.frame(width: 65) } }.frame(height: 18) } }
            .contentShape(Rectangle()).onTapGesture { if o.whole { flip() } }
            .overlay(alignment: .bottomTrailing) { Button { flip() } label: { Text("MORE").font(.system(size: 13)).foregroundStyle(.white.opacity(0.83)).frame(width: 60, height: 20).background(.white.opacity(0.2), in: Capsule()).contentShape(Capsule()) }.buttonStyle(Press()).scaleEffect(up ? 1 : 0.5).opacity(up ? 1 : 0).offset(y: 1).allowsHitTesting(up).animation(up ? Motion.small : Motion.sink, value: up).help("The Whole Story") }
            .onChange(of: title.id) { _, _ in o.whole = false }.onChange(of: page) { _, _ in withAnimation(Motion.travel) { o.whole = false } }
            .onChange(of: page ? CGSize(width: high, height: o.tall) : .zero, initial: true) { _, h in if h != .zero { tale.tall = h.height; tale.rest = h.width } }.onChange(of: head) { _, _ in if page { tale.flip(false) } }
    }
    private func flip() { withAnimation(Motion.travel) { o.whole.toggle() } }
}
/// The story of an open film lies under its page, which takes every click. This is where it can be clicked all the same.
struct More: View {
    @ObservedObject private var t = Tale.shared; let on: Bool, lift: CGFloat
    var body: some View {
        Button { t.flip() } label: { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).frame(width: t.whole ? Lines.wide : 70, height: t.whole ? t.tall : 26).allowsHitTesting(on && t.more).accessibilityLabel(t.whole ? "Less" : "More").accessibilityHidden(!on || !t.more).help(t.whole ? "" : "The Whole Story")
            .frame(width: Lines.wide, alignment: .trailing).padding(.leading, Page.side).padding(.bottom, lift + 26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}
