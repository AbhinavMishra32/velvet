import SwiftUI

/// One continuous scene. Nothing fades: the camera travels over the wall and into films, and panels grow out of their buttons.
struct Canvas: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; @ObservedObject var show: Show; @ObservedObject var d: Diary; let player: PlayerModel; let playFile: (Title) -> Void, play: (Version, Title) -> Void, again: (Visit, Double) -> Void, goOn: (Visit, Title) -> Void; @StateObject private var hand = Hand(); @StateObject private var more = Dossier()
    var body: some View {
        GeometryReader { g in
            let s = g.size, still = player.visible, z = still ? b.room : s, side = b.side, page = CGSize(width: max(200, z.width - side), height: z.height), aside = b.place == .settings, open = b.inside, left = d.rest(f.episode?.id ?? b.open?.id), brief = f.quality && f.best != nil, series = b.open?.type == "series", foot = series ? Guide.base(s.height) : 84, most = s.height - foot - 236, low = most < 158, spare = low ? most + 130 : most, high = Versions.tall(f, spare), lift = brief ? low ? s.height + 60 : foot + 48 + high + 18 : foot + 58
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                Color.black
                Wall(b: b, lift: lift, size: z, brief: brief).frame(width: z.width, height: z.height, alignment: .topLeading).offset(x: b.open != nil && !b.searching && b.called != b.open ? 0 : b.nudge, y: !b.arrived ? z.height : b.place == .home ? 0 : -z.height - 40).allowsHitTesting(!b.searching && b.place == .home)
                Flow(b: b, lift: lift, size: page, room: z, side: side, brief: brief).offset(x: side, y: b.place == .home ? 0 : -z.height - 40).allowsHitTesting(b.searching && !open && b.place == .home)
                if b.place == .history || aside && b.under == .history { Past(d: d, size: z, side: side, play: again) { b.call($0) }.transition(.offset(y: z.height + 40)).allowsHitTesting(b.open == nil) }
                if let t = b.called { Film(tile: b.tiles[t.id], title: t, size: z, open: true, small: false, brief: brief, lift: lift, depth: 0).offset(y: b.open == t && b.place == .history ? 0 : z.height + 40).allowsHitTesting(false) }
                }.frame(width: z.width, height: z.height).frame(width: s.width, height: s.height)   // while the window takes the shape of a film, the pages behind it hold still
                .opacity(show.on ? 0 : 1)   // the opening shows the same picture in the same place
                if show.on, let t = b.open { Overture(show: show, player: player, tile: b.tiles[t.id], title: t, lift: lift, size: s, full: z).transition(.identity) }
                Page(d: more, f: f, guide: f.guide, on: open && !show.on, size: z) { b.find(person: $0) }.offset(y: open && !show.dark ? 0 : z.height + 60).animation(Motion.travel, value: open).allowsHitTesting(open && !show.on && !f.quality).accessibilityHidden(!open)
                if f.quality { Color.clear.contentShape(Rectangle()).onTapGesture { f.toggleQuality(false) } }   // click anywhere else to close
                HStack(alignment: .bottom, spacing: 0) {
                    Button(action: start) { Group { if !f.sources.isEmpty, let left { Resume(v: left) } else { Label(f.sources.isEmpty ? "Add an Add-on" : first, systemImage: f.sources.isEmpty ? "plus" : "play.fill") } }.font(.system(size: 15, weight: .semibold)).padding(.horizontal, 28).frame(minWidth: 130).frame(height: 36).foregroundStyle(.black).background(.white, in: Capsule()) }.buttonStyle(Press()).disabled(!f.sources.isEmpty && f.best == nil && !f.searching && known == nil).contextMenu { if left != nil { Button("Play from the Beginning") { f.fresh = true; start() } } }.fixedSize().padding(.trailing, 12)
                    ZStack(alignment: .bottomLeading) {
                        if !f.sources.isEmpty, f.best == nil, !f.searching { Text("No version found").font(.system(size: 13, weight: .medium)).opacity(0.8).frame(height: 36) }
                        Tune(f: f)
                    }
                }
                    .padding(.leading, Page.side).padding(.bottom, foot).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).modifier(Rides(on: open, high: s.height)).offset(y: open && !show.dark ? 0 : foot + 106).animation(open && b.searching ? Motion.travel?.delay(0.17) : Motion.travel, value: open).allowsHitTesting(open && !show.on)
                Versions(f: f, room: spare, openFile: { f.toggleQuality(false); if let t = b.open { playFile(t) } }, play: start).padding(.leading, Page.side).padding(.bottom, foot + 48).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).allowsHitTesting(open && f.quality)
                Starring(d: more, foot: foot).modifier(Rides(on: open, high: s.height)).offset(x: open && brief ? 214 + Page.side : 0, y: open && !show.dark ? 0 : foot + 160).animation(open ? Motion.travel?.delay(0.05) : Motion.travel, value: open).animation(Motion.travel, value: brief).allowsHitTesting(false)
                Season(g: f.guide, on: series && !show.dark, size: s, play: start).modifier(Rides(on: open, high: s.height)).animation(open && b.searching ? Motion.travel?.delay(0.17) : Motion.travel, value: open).allowsHitTesting(open && !show.on)
                if aside { SettingsPage(b: b, f: f, d: d, size: z, side: side).transition(.offset(y: z.height + 40)) }
                Brow(on: open && !show.on)
                if !show.on, !show.dark { Names(b: b, size: z) }
                Head(b: b, gone: show.dark || show.on); Dials(on: open && !show.on)
                Sidebar(b: b, d: d, size: z, play: again, page: visit)
                if let p = b.problem { VStack(spacing: 12) { Text(p); Button("Try Again") { Task { await b.start() } } }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.clipShape(Rectangle().inset(by: player.show.on ? -240 : 0)).environment(\.guide, f.guide).environment(\.specs, open ? f.best?.labels ?? [] : []).environment(\.scene, b.open.flatMap { b.tiles[$0.id]?.art }).onAppear { b.room = s; Preview.shared.room = s; f.go = start }.onChange(of: z) { _, n in b.room = n; Preview.shared.room = n }
            .onChange(of: still || show.on ? nil : b.stage, initial: true) { _, t in if !still, !show.on { Preview.shared.want(t, page: b.inside) }; Warm.shared.want(t, page: b.inside, f) }.onChange(of: open) { _, on in Warm.shared.want(player.show.on || player.visible ? nil : b.stage, page: on, f); if on { Ride.shared.at.scrollTo(edge: .top); more.open(b.open); Preview.shared.want(b.stage, page: true) } else { Ride.shared.top() } }
            .onContinuousHover { if case .active(let p) = $0 { hand.edge(p, b) } else { hand.edge(nil, b) } }
        }.foregroundStyle(.white).task { if b.rows.isEmpty { await b.start() } }.onChange(of: b.open) { _, t in f.opened(t) }.onChange(of: f.best == nil) { _, none in if !none, f.eager, b.inside, !player.visible { start() } }
    }
    /// What Play will start, in words.
    private var first: String { guard b.open?.type == "series", let e = f.episode else { return "Play" }; let n = e.season ?? 0; return n == 0 ? "Play Special \(e.index)" : n == 1 && e.index == 1 ? "Play First Episode" : "Play S\(n), E\(e.index)" }
    /// The page of something unfinished, at the episode you were in.
    private func visit(_ v: Visit) {
        if b.open == v.title { if b.place == .settings { b.back() }; if let e = v.episode { f.guide.choose(e) }; return }
        let wait = b.open != nil; f.want = v.episode?.id; b.turn(to: .history); Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(420)) }; guard b.open == nil, b.place == .history else { return }; b.call(v.title) }   // the page before leaves first
    }
    /// Going on needs nobody's answer: which file it was is known, and most of what comes next is on this Mac.
    private var known: Visit? { guard !f.fresh, f.chosen == nil, let v = d.rest(f.episode?.id ?? b.open?.id), let h = v.last.hash, !f.dead.contains(h) else { return nil }; return v }
    private func start() { if !f.sources.isEmpty, let v = known, let t = b.open { f.eager = false; f.toggleQuality(false); Ride.shared.top(); goOn(v, t); return }; if f.sources.isEmpty { b.turn(to: .settings) } else if f.best == nil { if f.searching { f.eager = true } } else if let v = f.best, let t = b.open { f.eager = false; f.toggleQuality(false); Ride.shared.top(); play(v, t) } }
}

/// The strip waits below the window until a series is open.
struct Season: View {
    @ObservedObject var g: Guide; let on: Bool, size: CGSize, play: () -> Void
    var body: some View { let up = on && !g.parts.isEmpty, high = Guide.high(size.height)
        Ribbon(g: g, wide: size.width - 2 * Page.side, high: high, play: play).frame(width: size.width, height: size.height, alignment: .bottomLeading).offset(y: up ? -64 : high + 80).animation(Motion.travel, value: up) }
}

/// Who is in it and who made it, at the lower right, on the line of the Play button.
struct Starring: View {
    @ObservedObject var d: Dossier; let foot: CGFloat
    var body: some View { let x = d.facts
        VStack(alignment: .leading, spacing: 2) { if !x.stars.isEmpty { line("Starring", x.stars) }; if let m = x.makers.first, !m.isEmpty { line(x.makers.count > 1 ? "Directors" : "Director", x.makers.count > 1 ? Array(x.makers.prefix(2)) : [m]) } }.font(.system(size: 13)).lineSpacing(2).frame(width: 214, alignment: .leading).shadow(color: .black.opacity(0.5), radius: 6).padding(.trailing, Page.side).padding(.bottom, foot).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).accessibilityElement(children: .combine) }
    private func line(_ a: String, _ b: [String]) -> some View { (Text(a + " ").foregroundStyle(.white.opacity(0.6)) + Text(b.joined(separator: ", "))).fixedSize(horizontal: false, vertical: true) }
}

/// The names of the rows, each at the corner of its film.
struct Names: View {
    @ObservedObject var b: Browser; let size: CGSize
    var body: some View {
        let open = b.open != nil && !b.searching && b.called != b.open, z = open ? 1 : b.zoom, w = size.width * z, h = size.height * z, gy: CGFloat = z < 0.4 ? 46 : 66, n = z < 0.4 ? 3 : 1
        ZStack(alignment: .topLeading) { Color.clear
            ForEach(b.rows.isEmpty ? [] : Array((b.row - n)...(b.row + n)), id: \.self) { r in
                Text(b.rows[b.kind(r)].id).font(.system(size: z < 0.4 ? 15 : 17, weight: .bold)).frame(width: 300, alignment: .leading).position(x: (size.width - w) / 2 + 154, y: size.height / 2 + CGFloat(r - b.row) * (h + gy) + b.pan.height - h / 2 - (z < 0.4 ? 18 : 24)).offset(x: b.spread ? -size.width : 0).transition(.identity) }
        }.frame(width: size.width, height: size.height).offset(x: open ? 0 : b.nudge)
            .offset(y: !b.arrived ? size.height : b.place == .home ? 0 : -size.height - 40).allowsHitTesting(false)
    }
}

/// Every film is a window-shaped picture. One number, the zoom, takes the camera from the whole wall to inside a single film.
struct Wall: View {
    @ObservedObject var b: Browser; let lift: CGFloat, size: CGSize; var brief = false; @GestureState private var held: CGFloat? = nil
    struct Spot: Identifiable { let id: String, r: Int, c: Int, title: Title }
    var body: some View {
        let open = b.open != nil && !b.searching && b.called != b.open, z = open ? 1 : b.zoom, w = size.width * z, h = size.height * z, gx = 22 * min(1, z * 1.6), gy: CGFloat = z < 0.4 ? 46 : 66
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(spots(z)) { p in let at = b.cols[b.kind(p.r)], on = p.r == b.row && p.c == at, x = size.width / 2 + CGFloat(p.c - at) * (w + gx) + (p.r == b.row ? b.pan.width : 0), y = size.height / 2 + CGFloat(p.r - b.row) * (h + gy) + b.pan.height
                Film(tile: b.tiles[p.title.id], title: p.title, size: CGSize(width: w, height: h), open: open && on, small: z < 0.4, quiet: p.r != b.row && z >= 0.4, brief: brief, lift: lift, depth: (x - size.width / 2) / size.width)
                    .clipShape(RoundedRectangle(cornerRadius: open ? 0 : z < 0.4 ? 14 : 24, style: .continuous)).onTapGesture { b.tap(p.r, p.c) }.position(x: x, y: y).opacity(b.flow.isEmpty ? 1 : 0).animation(nil, value: b.flow.isEmpty).zIndex(on ? 1 : 0).transition(.identity)
                    .accessibilityElement().accessibilityLabel(p.title.name).accessibilityAddTraits(.isButton)
            }
        }.contentShape(Rectangle()).gesture(MagnifyGesture().updating($held) { v, st, _ in let from = st ?? b.zoom; st = from; Task { @MainActor in b.pinch(v.magnification, from: from) } }.onEnded { _ in b.pinched() }).allowsHitTesting(!open)
    }
    /// Films in view, plus a margin so arrivals always start out of sight.
    func spots(_ z: CGFloat) -> [Spot] {
        let wide = Int((0.5 / z).rounded(.up)) + 2, tall = z < 0.4 ? 3 : 1
        guard !b.rows.isEmpty else { return [] }
        return ((b.row - tall)...(b.row + tall)).flatMap { r in let at = b.cols[b.kind(r)]; return ((at - wide)...(at + wide)).map { Spot(id: "\(r)/\($0)", r: r, c: $0, title: b.film(r, $0)) } }
    }
}

/// What keeps the words on a film's picture readable.
struct Shade: View { var body: some View { LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.38), location: 0.62), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom) } }

struct Film: View {
    let tile: Tile?, title: Title, size: CGSize, open: Bool, small: Bool; var quiet = false, told = false, brief = false, gone = false; let lift: CGFloat, depth: CGFloat; @Environment(\.guide) private var guide; @Environment(\.specs) private var specs
    var body: some View {
        let t = tile?.title ?? title
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.1)
            Pane(id: t.id, size: size) { if let i = tile?.art { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: size.width * 1.08, height: size.height * 1.02).offset(x: -depth * size.width * 0.07).frame(width: size.width, height: size.height).clipped() } }   // the picture lags a little behind its frame, for depth
            Shade()
            if !small, !quiet { LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.42), location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).frame(width: size.width * 0.62, height: size.height * 0.8).mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center)).offset(x: open && !gone ? 0 : -size.width * 0.62) }   // words stay readable on a bright picture
            if !small, !quiet { Melt(glow: tile?.glow, open: open, size: size).offset(y: gone ? size.height * 1.3 : 0) }   // before a film starts, its picture stands there whole
            VStack(alignment: .leading, spacing: open ? 12 : 10) {
                Group { if let l = tile?.logo { Image(decorative: l, scale: 2).renderingMode(tile?.dark == true ? .template : .original).resizable().scaledToFit() } else { Text(t.name).font(.system(size: small ? 20 : 40, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5) } }
                    .frame(width: small ? size.width * 0.5 : min(size.width * 0.32, open ? 300 : 380), height: small ? min(44, size.height * 0.36) : open ? 92 : 96, alignment: .bottomLeading)
                VStack(alignment: .leading, spacing: 8) {
                    Text(t.kind).font(.system(size: 13)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                    Group { if open, let guide { Plot(title: t, g: guide, fixed: t.type == "series") } else { Text(t.description ?? "").font(.system(size: 13)).lineSpacing(3).lineLimit(3).frame(width: 460, alignment: .leading) } }   // fixed, so lines never re-wrap while the film grows
                       .fixedSize(horizontal: false, vertical: true).frame(height: open ? nil : 0, alignment: .top).clipped()
                    HStack(spacing: 9) { Text(t.when).font(.system(size: 13)).monospacedDigit().lineLimit(1); Badges(labels: specs) }.foregroundStyle(.white.opacity(0.85)).frame(height: open ? 18 : 0, alignment: .center).clipped()
                }.frame(height: small ? (told ? 18 : 0) : open && brief ? 0 : nil, alignment: .top).clipShape(Rectangle().inset(by: open ? -3000 : 0))   // inside a film nothing cuts the words: they leave to the side as they are, and come back the same way
                    .offset(x: open && brief ? -size.width * 0.6 : 0).animation(brief ? Motion.sink : Motion.rise, value: brief)
            }.frame(maxWidth: .infinity, alignment: .leading).shadow(color: .black.opacity(0.5), radius: 12).modifier(Rides(on: open, high: size.height)).padding(.leading, open ? Page.side : small ? 18 : 32).padding(.bottom, open ? lift : small ? 8 : 18).offset(y: quiet ? 220 : gone ? 560 : 0)   // rows above and below show only their pictures
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).clipped().contentShape(Rectangle())
    }
}

/// A film on its way between home and search. It is one and the same picture all the time, so nothing is ever exchanged for something else.
struct Drift: Identifiable {
    let id: String, title: Title
    var home: CGRect?, depth: CGFloat = 0, big = false, quiet = false   // where it lives on the wall, and how it looks there
    var start: CGRect?                                                  // where it is when search is opened from inside a film
    var seat: Int?                                                      // its seat while nothing is typed
    var place: Int?, park = 0, gone = false                             // its place among what was found, where it waits before that, and whether it is leaving
}

/// Search is the same wall, seen from farther away. The films in front of you move together into an even grid, what you type calls others up from below while the rest moves on ahead of them, and closing it brings every film back to exactly where it was.
struct Flow: View {
    @ObservedObject var b: Browser; let lift: CGFloat, size: CGSize, room: CGSize, side: CGFloat; var brief = false; @StateObject private var o = Own()
    final class Own: ObservableObject { @Published var hand: String?; @Published var at = ScrollPosition(edge: .top) }
    static let side: CGFloat = 40, gap: CGFloat = 20, top: CGFloat = 92
    static func count(_ w: CGFloat) -> Int { max(2, Int((w - 2 * side + gap) / 300)) }
    static func high(_ w: CGFloat) -> CGFloat { let n = CGFloat(count(w)); return (w - 2 * side - (n - 1) * gap) / n * 9 / 16 }   // from the whole window, so nothing moves up or down when the sidebar comes or goes
    static func cell(_ s: CGSize, _ room: CGFloat) -> CGSize { let n = CGFloat(count(room)), w = (s.width - 2 * side - (n - 1) * gap) / n; return CGSize(width: w, height: high(room)) }
    func seat(_ i: Int, _ dy: CGFloat = 0) -> CGRect { let n = Self.count(room.width), c = Self.cell(size, room.width); return CGRect(x: Self.side + CGFloat(i % n) * (c.width + Self.gap), y: Self.top + CGFloat(i / n) * (c.height + Self.gap) + dy, width: c.width, height: c.height) }
    func opened(_ p: Drift) -> Bool { b.open != nil && b.searching && b.flying == p.id }
    func atHome(_ p: Drift) -> Bool { !b.spread && p.home != nil }
    /// Everything moves the same way, like one long page: what you type lifts the films you had up and out, and the found ones follow from below.
    func spot(_ p: Drift) -> CGRect {
        let far = size.height + 60, y = b.sink; if opened(p) { return CGRect(x: -side, y: y, width: room.width, height: room.height) }
        if !b.spread { if b.launching, let s = p.start { return s.offsetBy(dx: 0, dy: y) }; if let h = p.home { return h.offsetBy(dx: 0, dy: y) }; return seat(p.place ?? p.seat ?? p.park, far) }
        if b.found { if p.gone { return seat(p.park, -far) }; if let k = p.place { return seat(k) }; if let k = p.seat { return seat(k, -far) } } else if let k = p.seat { return seat(k) }
        if p.seat == nil, p.place == nil, let h = p.home { return h.offsetBy(dx: (h.midX - size.width / 2) * 1.7, dy: (h.midY - size.height / 2) * 1.7 + y) }   // at the edge of the picture: it leaves outwards
        return seat(p.place ?? p.park, far)
    }
    /// Neighbours follow one another, the film in the middle first.
    func order(_ p: Drift) -> Int { if opened(p) { return 0 }; let n = Self.count(room.width); if b.found, let k = p.place { return k / n + k % n }; guard let k = p.seat else { return 3 }; return abs(k / n - 1) + abs(k % n - (n - 1) / 2) }
    var body: some View {
        let last = b.found ? b.results.count : b.flow.compactMap(\.seat).max().map { $0 + 1 } ?? 0, tall = b.flow.isEmpty ? size.height : max(size.height, seat(max(0, last - 1)).maxY + 34)
        ScrollView { ZStack(alignment: .topLeading) { Color.clear
            ForEach(b.flow) { p in let r = spot(p), full = opened(p) || b.launching && p.start != nil, home = atHome(p), on = o.hand == p.id && b.spread && !full
                Film(tile: b.tiles[p.title.id], title: p.title, size: r.size, open: full, small: !full && !(home && p.big), quiet: home && !full && p.quiet, told: on, brief: brief, lift: lift, depth: home && !full ? p.depth : 0)
                    .clipShape(RoundedRectangle(cornerRadius: full ? 0 : home && p.big ? 24 : 14, style: .continuous)).scaleEffect(on ? 1.03 : 1)
                    .onHover { h in withAnimation(Motion.reach) { if h { o.hand = p.id } else if o.hand == p.id { o.hand = nil } } }.onTapGesture { b.enter(p) }
                    .offset(x: r.minX, y: r.minY).animation(Motion.flow(order(p)), value: r).zIndex(b.flying == p.id || full ? 4 : on ? 3 : p.home != nil && (p.place != nil || !b.spread) ? 2 : p.gone ? 0 : 1).transition(.identity)
                    .accessibilityElement().accessibilityLabel(p.title.name).accessibilityAddTraits(.isButton).accessibilityHidden(!b.searching).accessibilityAction { b.enter(p) }
            } }.frame(width: size.width, height: tall, alignment: .topLeading)
        }.scrollPosition($o.at).scrollClipDisabled().scrollIndicators(.never).scrollDisabled(!b.spread || b.open != nil).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in b.sink = y }
        .onChange(of: b.turn) { withAnimation(Motion.travel) { o.at.scrollTo(edge: .top) } }
        .overlay(alignment: .top) { Text("Nothing found for “\(b.query)”").font(.system(size: 15, weight: .medium)).lineLimit(1).offset(y: b.searching && !b.nothing.isEmpty && b.open == nil ? 62 : -60).allowsHitTesting(false) }
        .frame(width: size.width, height: size.height)
    }
}

/// The settings, as macOS draws them: the system's own grouped form with its switches and menus, dark like the rest of the app.
struct SettingsPage: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; @ObservedObject var d: Diary; let size: CGSize, side: CGFloat
    @AppStorage("glass") private var glass = "clear"; @AppStorage("picture") private var picture = "best"; @AppStorage("memory") private var memory = 256; @AppStorage(Vault.key) private var kept = -1; @AppStorage("history") private var history = true; @AppStorage("previews") private var previews = true
    @AppStorage("range", store: Taste.store) private var range = "hdr"; @AppStorage("space", store: Taste.store) private var space = "full"; @AppStorage("audioLanguage") private var speech = ""; @AppStorage("textLanguage") private var text = ""
    /// Yours first, then the most common ones. A language already in use is always in the list.
    private func languages(_ now: String) -> [String] { var out: [String] = []; for l in Locale.preferredLanguages + [now, "en", "es", "fr", "de", "it", "pt", "hi", "ja", "ko", "zh", "ar", "ru"] where !l.isEmpty && !out.contains(where: { Track.same($0, l) }) { out.append(l) }; return out }
    private func language(_ name: String, _ none: String, _ v: Binding<String>) -> some View { let all = languages(v.wrappedValue)
        return Picker(name, selection: Binding(get: { all.first { Track.same($0, v.wrappedValue) } ?? "" }, set: { v.wrappedValue = $0 })) { Text(none).tag(""); Divider(); ForEach(all, id: \.self) { Text(Track.language($0)).tag($0) } } }
    private var hdr: Binding<Bool> { Binding(get: { range != "standard" }, set: { range = $0 ? "hdr" : "standard" }) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            Form {
                Section("Picture") {
                    Picker("Quality", selection: $picture) { Text("Best Available").tag("best"); Text("Up to 1080p").tag("1080") }
                    Toggle("HDR and Dolby Vision", isOn: hdr)
                    Toggle(isOn: $previews) { Text("Trailers behind films"); Text("Play without sound until you turn it on.") }
                }
                Section("Sound and Subtitles") {
                    VStack(spacing: 14) { StagePanel(); if space == "ours" { StageSliders().frame(maxWidth: 480).transition(.blurReplace) } }.padding(.vertical, 10).frame(maxWidth: .infinity).animation(Motion.panel, value: space)
                    Toggle("Stereo only", isOn: Binding(get: { space == "stereo" }, set: { Room.shared.choose($0 ? "stereo" : "full") }))
                    language("Spoken language", "Original", $speech); language("Subtitles", "Off", $text)
                }
                Section { AddOns(f: f) } header: { Text("Add-ons") } footer: { if !f.note.isEmpty { Text(f.note).foregroundStyle(.secondary) } }
                Section {
                    Picker("Keep on this Mac", selection: $kept) { Text("Automatic").tag(-1); Divider(); ForEach([5, 10, 20, 50, 100, 200], id: \.self) { Text("Up to \($0) GB").tag($0) }; Divider(); Text("Nothing").tag(0) }.onChange(of: kept) { _, _ in Vault.setup() }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in let h = Vault.held, m = Vault.limit; HStack { Text(kept == 0 && h == 0 ? "Off" : "\(h.formatted(.byteCount(style: .file))) used of \(m.formatted(.byteCount(style: .file)))").monospacedDigit().foregroundStyle(.secondary); Spacer(); Button("Clear") { DispatchQueue.global(qos: .userInitiated).async { Vault.clear() } }.disabled(h == 0) } }
                } header: { Text("Films") } footer: { Text("What you have loaded doesn't load again. Films you have seen go first, and 4 GB of the disk always stay free.").foregroundStyle(.secondary) }
                Section("History") { Toggle(isOn: $history) { Text("Remember what I watch"); Text("Kept only on this Mac.") } }
                Section { Picker("Glass", selection: $glass) { Text("Clear").tag("clear"); Text("Same as macOS").tag("system") }
                    Picker("Memory for streaming", selection: $memory) { Text("128 MB").tag(128); Text("256 MB").tag(256); Text("512 MB").tag(512) }
                } header: { Text("App") } footer: { Text("Films, series and people come from Stremio's catalogue and TMDB, the names of seasons from TVmaze. Trailers are found by Trailerio.").foregroundStyle(.secondary) }
            }.formStyle(.grouped).toggleStyle(.switch).controlSize(.regular).scrollContentBackground(.hidden).scrollIndicators(.never).frame(maxWidth: 640).padding(.leading, side).padding(.top, 52).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Text("Settings").font(.system(size: 15, weight: .semibold)).frame(height: 52).padding(.leading, side).frame(maxWidth: .infinity).opacity(side > 0 ? 1 : 0)
        }.environment(\.colorScheme, .dark).foregroundStyle(.primary).frame(width: size.width, height: size.height)
    }
}

struct Press: ButtonStyle { var deep = 0.95; func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? deep : 1).animation(c.isPressed ? Motion.push : Motion.lift, value: c.isPressed) } }

/// Going on with something, as Apple's TV app has it: play, how far you are, and what is left. No words.
struct Resume: View {
    let v: Visit
    static func short(_ s: Double) -> String { let m = max(1, Int((s / 60).rounded())); return m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
    var body: some View {
        HStack(spacing: 8) { Image(systemName: "play.fill")
            ZStack(alignment: .leading) { Capsule().fill(.black.opacity(0.2)); Capsule().fill(.black).frame(width: max(5, 50 * v.share)) }.frame(width: 50, height: 5)
            Text(Self.short(v.long - v.at)).monospacedDigit().padding(.leading, 2) }
            .accessibilityElement().accessibilityLabel("Continue, \(Self.short(v.long - v.at)) left")
    }
}
