import SwiftUI

/// One continuous scene. Films rise out of Home and grow into their pages, and panels grow out of their buttons.
struct Canvas: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; @ObservedObject var show: Show; @ObservedObject var d: Diary; let player: PlayerModel; let playFile: (Title) -> Void, play: (Version, Title) -> Void, again: (Visit, Double) -> Void, goOn: (Visit, Title) -> Void; @StateObject private var hand = Hand(); @StateObject private var more = Dossier()
    var body: some View {
        GeometryReader { g in
            let s = g.size, still = player.visible, z = still ? b.room : s, side = b.side, page = CGSize(width: max(200, z.width - side), height: z.height), aside = b.place == .settings, open = b.inside && !b.hop, left = d.rest(f.episode?.id ?? b.open?.id), asks = f.quality && f.best != nil, over = b.open.map { t in d.visits.contains { $0.title.id == t.id && $0.done } } ?? false, series = b.open?.type == "series", cuts = !over && !series && (more.reels == nil || (more.reels?.count ?? 0) > 1), own = !over && !series && !cuts && (!more.facts.people.isEmpty || more.facts == Facts() && !more.told), foot = Guide.base(s.height), spare = s.height - foot - 70, lift = foot + Go.high + Go.gap
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                (still || show.on ? Color.black : Paper.ground).modifier(Daylight())
                Lobby(b: b, d: d, size: z, side: side, lift: lift, play: again, start: launch).modifier(Daylight()).offset(y: !b.arrived ? z.height : b.place == .home && !b.spread || b.open != nil && b.called != b.base && !b.searching ? 0 : -z.height - 40).allowsHitTesting(b.arrived && !b.searching && b.place == .home && b.open == nil)
                Flow(b: b, lift: lift, size: page, room: z, side: side).modifier(Daylight()).offset(x: side, y: b.place == .home ? 0 : -z.height - 40).allowsHitTesting(b.searching && !open && b.place == .home)
                if b.place == .history || aside && b.under == .history { Past(d: d, size: z, side: side, play: again) { b.call($0) }.transition(.offset(y: z.height + 40)).allowsHitTesting(b.open == nil) }
                if let t = b.called { Film(tile: b.tiles[t.id], title: t, size: z, open: true, small: false, lift: lift).offset(y: b.base == t && b.place == .history ? 0 : z.height + 40).allowsHitTesting(false) }
                Hops(b: b, size: z, lift: lift)
                }.frame(width: z.width, height: z.height).frame(width: s.width, height: s.height)   // while the window takes the shape of a film, the pages behind it hold still
                .opacity(show.on ? 0 : 1)   // the opening shows the same picture in the same place
                if show.on, let t = b.open { Overture(show: show, player: player, tile: b.tiles[t.id], title: t, lift: lift, size: s, full: z).transition(.identity) }
                Page(d: more, f: f, guide: f.guide, on: open && !show.on, near: series || own || cuts, cast: !own, out: Set(b.trail.map(\.id)), size: z) { b.find(person: $0) } go: { b.go(on: $0, $1, $2) }.modifier(Daylight()).offset(y: open && !show.dark ? 0 : z.height + 60).animation(Motion.travel, value: open).allowsHitTesting(open && !show.on && !f.quality).accessibilityHidden(!open)
                More(on: open && !show.on && !show.dark, lift: lift).modifier(Behind(on: open)).modifier(Rides(on: open, high: s.height)).offset(y: open ? 0 : s.height).animation(Motion.travel, value: open).allowsHitTesting(open && !f.quality)
                if f.quality { Color.clear.contentShape(Rectangle()).onTapGesture { f.toggleQuality(false) } }   // click anywhere else to close
                HStack(alignment: .bottom, spacing: 0) {
                    Button(action: start) { Go(label: f.sources.isEmpty ? "Add an Add-on" : first, left: f.sources.isEmpty ? nil : left, icon: f.sources.isEmpty ? "plus" : "play.fill") }.buttonStyle(Press()).disabled(!f.sources.isEmpty && f.best == nil && !f.searching && known == nil).contextMenu { if left != nil { Button("Play from the Beginning") { f.fresh = true; start() } } }.fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { let x = $0 + 30; if abs(Tale.shared.spot - x) > 0.5 { Tale.shared.spot = x } }.padding(.trailing, 12)
                    ZStack(alignment: .bottomLeading) {
                        if !f.sources.isEmpty, f.best == nil, !f.searching { Text("No version found").font(.system(size: 13, weight: .medium)).opacity(0.8).frame(height: 36) }
                        Tune(f: f).blur(radius: open ? 0 : 7).opacity(open ? 1 : 0).animation(open ? Motion.focus : Motion.sink, value: open)   // on the way back it goes at once, so it never stands on the button that takes its place
                    }
                }
                    .padding(.leading, Page.side).padding(.bottom, foot).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).modifier(Rides(on: open, high: s.height)).modifier(Carried(open: open, home: CGPoint(x: Page.side, y: s.height - foot), down: foot + 106)).offset(y: open && show.dark ? Lines.leave(lift) : 0).animation(open && b.searching ? Motion.travel?.delay(0.17) : Motion.travel, value: open).allowsHitTesting(open && !show.on)
                Versions(f: f, room: spare, openFile: { f.toggleQuality(false); if let t = b.open { playFile(t) } }, play: start).padding(.leading, Page.side).padding(.bottom, foot + Go.high + 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).modifier(Rides(on: open, high: s.height)).allowsHitTesting(open && f.quality)
                Starring(d: more, foot: foot).blur(radius: open && series ? 0 : 10).opacity(open && series ? 1 : 0).animation(open ? Motion.focus : Motion.sink, value: open).modifier(Rides(on: open, high: s.height)).offset(x: open && asks && s.width < 1060 ? 214 + Page.side : 0, y: open && !show.dark ? 0 : foot + 160).animation(open ? Motion.travel?.delay(0.05) : Motion.travel, value: open).animation(Motion.travel, value: asks).allowsHitTesting(false)
                Laurels(d: more, on: open && !show.on && !show.dark && !f.quality, size: z).modifier(Rides(on: open))
                Season(g: f.guide, on: series && !show.dark, size: s, play: start).modifier(Rides(on: open && series, high: s.height)).animation(open && b.searching ? Motion.travel?.delay(0.17) : Motion.travel, value: open).allowsHitTesting(open && !show.on)
                Company(d: more, on: open && own && !show.on && !show.dark, size: s) { b.find(person: $0) }.modifier(Rides(on: open && own, high: s.height)).allowsHitTesting(open && !show.on)
                Snips(d: more, on: open && cuts && !show.on && !show.dark, size: s).modifier(Rides(on: open && cuts, high: s.height)).allowsHitTesting(open && cuts && !show.on)
                Related(d: more, out: Set(b.trail.map(\.id)), on: open && !series && !own && !cuts && !show.on && !show.dark, size: s) { b.go(on: $0, $1, $2) }.modifier(Rides(on: open && !series && !own && !cuts, high: s.height)).allowsHitTesting(open && !show.on)
                if aside { SettingsPage(b: b, f: f, d: d, size: z, side: side).transition(.offset(y: z.height + 40)) }
                Brow(on: open && !show.on, high: s.height)
                Head(b: b, gone: show.dark || show.on); Dials(on: open && !show.on, lobby: b.place == .home && b.arrived && !b.searching && b.open == nil)
                Sidebar(b: b, d: d, size: z, play: again, page: visit).modifier(Daylight())
                if let p = b.problem { VStack(spacing: 12) { Text(p); Button("Try Again") { Task { await b.start() } } }.foregroundStyle(Paper.ink).modifier(Daylight()).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.clipShape(Rectangle().inset(by: player.show.on ? -240 : 0)).environment(\.guide, f.guide).environment(\.specs, open ? f.best?.labels ?? [] : []).environment(\.age, open && more.title == b.open ? more.film?.age : nil).environment(\.fresh, open && more.title == b.open ? more.film?.fresh : nil).environment(\.honour, open && more.title == b.open && s.height > 640 ? more.prizes.first : nil).environment(\.scene, b.open.flatMap { b.tiles[$0.id]?.art }).onAppear { b.room = s; Preview.shared.room = s; f.go = start }.onChange(of: z) { _, n in b.room = n; Preview.shared.room = n }
            .onChange(of: still || show.on ? nil : b.stage, initial: true) { _, _ in cue() }.onAppear { b.cue = cue }.onChange(of: open) { _, on in Warm.shared.want(player.show.on || player.visible ? nil : b.stage, page: on, f); if on { Ride.shared.at.scrollTo(edge: .top); more.open(b.open); Preview.shared.want(b.stage, page: true) } else { Ride.shared.top(); } }
            .onContinuousHover { if case .active(let p) = $0 { hand.edge(p, b); Hall.shared.point(p, b) } else { hand.edge(nil, b); Hall.shared.point(nil, b) } }
        }.foregroundStyle(.white).task { if b.rows.isEmpty { await b.start() } }.onChange(of: b.open) { _, t in f.opened(t); Tale.shared.flip(false) }.onChange(of: f.quality) { _, on in if on { Tale.shared.flip(false) }; withAnimation(Finder.grow) { Tale.shared.aside = on } }.onChange(of: f.best == nil) { _, none in if !none, f.eager, b.inside, !player.visible { start() } }
    }
    /// The trailer follows what is in front of you.
    private func cue() { let off = player.visible || show.on, t = off ? nil : b.stage; if !off { Preview.shared.want(t, page: b.inside, soon: b.eyed != nil && !b.inside) }; Warm.shared.want(t, page: b.inside, f) }
    /// Play on Home: the film opens, and starts as soon as its version is there.
    private func launch(_ t: Title, _ s: Hall.Seat?) { b.raise(t, from: s); Task { @MainActor in try? await Task.sleep(for: .milliseconds(750)); guard b.open?.id == t.id, !player.visible else { return }; if f.sources.isEmpty || known != nil || f.best != nil { start() } else { f.eager = true } } }
    /// What Play will start, in words.
    private var first: String { guard b.open?.type == "series", let e = f.episode else { return "Play" }; let n = e.season ?? 0; return n == 0 ? "Play Special \(e.index)" : n == 1 && e.index == 1 ? "Play First Episode" : "Play S\(n), E\(e.index)" }
    /// The page of something unfinished, at the episode you were in.
    private func visit(_ v: Visit) {
        if b.open == v.title { if b.place == .settings { b.back() }; if let e = v.episode { f.guide.choose(e) }; return }
        let wait = b.open != nil; f.want = v.episode?.id; b.turn(to: .history); Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(420)) }; guard b.open == nil, b.place == .history else { return }; b.call(v.title) }   // the page before leaves first
    }
    /// Going on needs nobody's answer: which file it was is known, and most of what comes next is on this Mac.
    private var known: Visit? { guard !f.fresh, f.chosen == nil, let v = d.rest(f.episode?.id ?? b.open?.id), let h = v.last.hash, !f.dead.contains(h) else { return nil }; return v }
    private func start() { if !f.sources.isEmpty, let v = known, let t = b.open { f.eager = false; f.toggleQuality(false); Ride.shared.top(); goOn(v, t); return }; if f.sources.isEmpty { b.turn(to: .settings); Prefs.shared.go(.addOns) } else if f.best == nil { if f.searching { f.eager = true } } else if let v = f.best, let t = b.open { f.eager = false; f.toggleQuality(false); Ride.shared.top(); play(v, t) } }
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

/// What keeps the words on a film's picture readable.
struct Shade: View { var body: some View { LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.38), location: 0.62), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom) } }

struct Film: View {
    let tile: Tile?, title: Title, size: CGSize, open: Bool, small: Bool; var told = false, gone = false, bare = false, mute = false, seen: CGSize? = nil; let lift: CGFloat   // mute: somebody else holds its words
    var body: some View {
        let t = tile?.title ?? title
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.1)
            Pane(id: t.id, size: size, front: open, seen: seen, pic: tile?.art, box: CGSize(width: size.width * 1.08, height: size.height * 1.02)) { if let i = tile?.art { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: size.width * 1.08, height: size.height * 1.02).frame(width: size.width, height: size.height).clipped() } }
            Shade().opacity(bare ? 0 : 1)
            if !small { LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.42), location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).frame(width: size.width * 0.62, height: size.height * 0.8).mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center)).offset(x: open && !gone ? 0 : -size.width * 0.62) }   // words stay readable on a bright picture
            if !small { Melt(id: t.id, art: tile?.art, glow: tile?.glow, open: open, size: size).offset(y: gone ? size.height * 1.3 : 0) }   // before a film starts, its picture stands there whole
            if !mute { Lines(title: t, tile: tile, name: small ? CGSize(width: size.width * 0.5, height: min(44, size.height * 0.36)) : Lines.name, page: open, small: small, told: told).modifier(Behind(on: open)).frame(maxWidth: .infinity, alignment: .leading).modifier(Rides(on: open, high: size.height)).padding(.leading, open ? Page.side : small ? 18 : 32).padding(.bottom, open ? lift : small ? 8 : 18).offset(y: gone ? Lines.leave(lift) : 0) }
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).clipped().contentShape(Rectangle())
    }
}

/// A film in search. It is one and the same picture all the time, so nothing is ever exchanged for something else.
struct Drift: Identifiable {
    let id: String, title: Title
    var start: CGRect?                                                  // where it is when search is opened from inside a film
    var seat: Int?                                                      // its seat while nothing is typed
    var place: Int?, park = 0, gone = false                             // its place among what was found, where it waits before that, and whether it is leaving
}

/// Search is a page of films in an even grid. It follows Home from below, and what you type calls other films up while the rest moves on ahead of them.
struct Flow: View {
    @ObservedObject var b: Browser; let lift: CGFloat, size: CGSize, room: CGSize, side: CGFloat; @StateObject private var o = Own()
    final class Own: ObservableObject { @Published var hand: String?; @Published var at = ScrollPosition(edge: .top) }
    static let side: CGFloat = 40, gap: CGFloat = 20, top: CGFloat = 92
    static func count(_ w: CGFloat) -> Int { max(2, Int((w - 2 * side + gap) / 300)) }
    static func high(_ w: CGFloat) -> CGFloat { let n = CGFloat(count(w)); return (w - 2 * side - (n - 1) * gap) / n * 9 / 16 }   // from the whole window, so nothing moves up or down when the sidebar comes or goes
    static func cell(_ s: CGSize, _ room: CGFloat) -> CGSize { let n = CGFloat(count(room)), w = (s.width - 2 * side - (n - 1) * gap) / n; return CGSize(width: w, height: high(room)) }
    func seat(_ i: Int, _ dy: CGFloat = 0) -> CGRect { let n = Self.count(room.width), c = Self.cell(size, room.width); return CGRect(x: Self.side + CGFloat(i % n) * (c.width + Self.gap), y: Self.top + CGFloat(i / n) * (c.height + Self.gap) + dy, width: c.width, height: c.height) }
    func opened(_ p: Drift) -> Bool { b.open != nil && b.searching && b.flying == p.id }
    /// Everything moves the same way, like one long page: what you type lifts the films you had up and out, and the found ones follow from below.
    func spot(_ p: Drift) -> CGRect {
        let far = size.height + 60, y = b.sink; if opened(p) { return CGRect(x: -side, y: y, width: room.width, height: room.height) }
        if !b.spread { if b.launching, let s = p.start { return s.offsetBy(dx: 0, dy: y) }; return seat(p.place ?? p.seat ?? p.park, far) }
        if b.found { if p.gone { return seat(p.park, -far) }; if let k = p.place { return seat(k) }; if let k = p.seat { return seat(k, -far) } } else if let k = p.seat { return seat(k) }
        return seat(p.place ?? p.park, far)
    }
    /// Neighbours follow one another, the film in the middle first.
    func order(_ p: Drift) -> Int { if opened(p) { return 0 }; let n = Self.count(room.width); if b.found, let k = p.place { return k / n + k % n }; guard let k = p.seat else { return 3 }; return abs(k / n - 1) + abs(k % n - (n - 1) / 2) }
    var body: some View {
        let last = b.found ? b.results.count : b.flow.compactMap(\.seat).max().map { $0 + 1 } ?? 0, tall = b.flow.isEmpty ? size.height : max(size.height, seat(max(0, last - 1)).maxY + 34)
        ScrollView { ZStack(alignment: .topLeading) { Color.clear
            ForEach(b.flow) { p in let r = spot(p), full = opened(p) || b.launching && p.start != nil, on = o.hand == p.id && b.spread && !full
                Film(tile: b.tiles[p.title.id], title: p.title, size: r.size, open: full, small: !full, told: on, lift: lift)
                    .clipShape(RoundedRectangle(cornerRadius: full ? 0 : 14, style: .continuous)).scaleEffect(on ? 1.03 : 1)
                    .onHover { h in withAnimation(Motion.reach) { if h { o.hand = p.id } else if o.hand == p.id { o.hand = nil } } }.onTapGesture { b.enter(p) }
                    .offset(x: r.minX, y: r.minY).animation(Motion.flow(order(p)), value: r).zIndex(b.flying == p.id || full ? 4 : on ? 3 : p.gone ? 0 : 1).transition(.identity)
                    .accessibilityElement().accessibilityLabel(p.title.name).accessibilityAddTraits(.isButton).accessibilityHidden(!b.searching).accessibilityAction { b.enter(p) }
            } }.frame(width: size.width, height: tall, alignment: .topLeading)
        }.scrollPosition($o.at).scrollClipDisabled().scrollIndicators(.never).scrollDisabled(!b.spread || b.open != nil).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in b.sink = y }
        .onChange(of: b.turn) { withAnimation(Motion.travel) { o.at.scrollTo(edge: .top) } }
        .overlay(alignment: .top) { Text("Nothing found for “\(b.query)”").font(.system(size: 15, weight: .medium)).foregroundStyle(Paper.ink).lineLimit(1).offset(y: b.searching && !b.nothing.isEmpty && b.open == nil ? 62 : -60).allowsHitTesting(false) }
        .frame(width: size.width, height: size.height)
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
