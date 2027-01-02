import SwiftUI

/// Home. A few films open it, one at a time, and below them come rows of posters for as long as you like. The page itself is nearly black: the only light on it comes from the film you are at.
struct Lobby: View, Equatable {
    nonisolated static func == (a: Lobby, b: Lobby) -> Bool { a.size == b.size && a.side == b.side && a.lift == b.lift }   // the rest are objects that speak for themselves, and what is pressed. Without this, all of Home was built anew with every change of anything around it
    @ObservedObject var b: Browser; @ObservedObject var d: Diary; let size: CGSize, side: CGFloat, lift: CGFloat, play: (Visit, Double) -> Void, start: (Title, Hall.Seat?) -> Void
    @ObservedObject private var hall = Hall.shared; @ObservedObject private var day = Day.shared
    static let inset: CGFloat = 40, dark = Color(red: 0.118, green: 0.114, blue: 0.112)
    static func high(_ s: CGSize) -> CGFloat { (s.height * 0.78).rounded() }   // as on Apple's Home
    private var open: [Visit] { var seen = Set<String>(); return Array(d.visits.filter { v in v.episode == nil ? seen.insert(v.title.id).inserted && !v.done : !v.done && seen.insert(v.title.id).inserted }.prefix(12)) }
    /// The next episodes: new ones for as long as they are new, the others for a month after you last watched.
    private var next: [Premiere] { b.coming.filter { $0.ready && ($0.fresh || -$0.seen.timeIntervalSinceNow < 31 * 86400) } }
    var body: some View {
        let left = side + Self.inset
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 34) {
                Marquee(b: b, size: CGSize(width: size.width, height: Self.high(size)), side: side, start: start).padding(.bottom, day.light ? 0 : -14).id("top")
                if !open.isEmpty || !next.isEmpty { Midway(list: open, next: next, left: left, play: play) { d.remove($0) } go: { n, r in if b.tiles[n.id]?.title.background != n.title.background { b.tiles[n.id] = nil }; start(n.title, Hall.Seat(title: n.title, row: "", i: 0, look: .grand, wide: true, rect: r)) } show: { t, r in b.raise(t, from: Hall.Seat(title: t, row: "", i: 0, look: .grand, wide: true, rect: r)) } }
                ForEach(b.rows) { r in Group { if r.look == .single { Solo(b: b, row: r, side: side, room: size, start: start) } else { Shelf(row: r, left: left, room: size) { b.raise($0.title, from: $0) } } }.id(r.id).transition(.offset(y: -80).combined(with: .opacity)) }
            }.padding(.bottom, 80).scrollTargetLayout().overlay(alignment: .topLeading) { Lift(b: b, size: size, side: side, lift: lift, start: start) }   // a card is part of the page it lies on: when that scrolls, it moves with its film, and goes back to wherever that is now
        }.scrollPosition($hall.at).scrollIndicators(.never).scrollDisabled(b.open != nil || b.searching)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in hall.moved(y, b, size) }
            .frame(width: size.width, height: size.height).background(Paper.ground)
    }
}

/// Where everything on Home stands at this moment, so that the pointer always finds the right film, whatever lies on top of it.
final class Hall: ObservableObject {
    static let shared = Hall(); @Published var at = ScrollPosition(edge: .top)
    struct Line { var row: Row, frame = CGRect.zero, left: CGFloat = 0, x: CGFloat = 0, spots: [CGRect] = [], show: ((Int) -> Void)? = nil }
    struct Seat: Equatable { let title: Title, row: String, i: Int, look: Row.Look, wide: Bool; var rect: CGRect }
    let mark = Mark(); final class Mark: ObservableObject { @Published var row = 0; @Published var high = true }   // for the bar at the top
    var lines: [String: Line] = [:], y: CGFloat = 0; private(set) var last = CGPoint(x: -1, y: -1)
    @MainActor func up() { withAnimation(Motion.travel) { at.scrollTo(edge: .top) } }
    /// Two fingers sideways over the films at the top: the picture lies under them and moves with them. Let go, it rests on the next film or falls back. Up and down belongs to the page as before.
    let pull = Pull(); final class Pull: ObservableObject { @Published var x: CGFloat = 0; var mine: Bool?, far = CGSize.zero, fast: CGFloat = 0, then = 0.0 }
    @MainActor func swipe(_ e: NSEvent, _ b: Browser) -> Bool {
        let p = pull, w = b.room.width; if e.phase == .began || e.phase == .mayBegin { p.mine = nil; p.far = .zero; p.fast = 0; p.then = e.timestamp; if b.open != nil || b.searching || b.place != .home || !b.arrived || b.marquee.count < 2 || last.x < b.side || last.y < 0 || last.y > Lobby.high(b.room) - y { p.mine = false } }
        if e.momentumPhase != [] { return p.mine == true }; guard p.mine != false, e.hasPreciseScrollingDeltas else { return false }
        if e.phase == .changed || e.phase == .began { p.far.width += e.scrollingDeltaX; p.far.height += e.scrollingDeltaY
            if p.mine == nil { guard abs(p.far.width) + abs(p.far.height) > 4 else { return false }; p.mine = abs(p.far.width) > abs(p.far.height) * 1.2; if p.mine == false { return false } }
            let dt = max(0.004, e.timestamp - p.then); p.then = e.timestamp; p.fast = p.fast * 0.6 + e.scrollingDeltaX / dt * 0.4; p.x = max(-w, min(w, p.far.width)); return true }
        guard p.mine == true, e.phase == .ended || e.phase == .cancelled else { return false }
        let go = e.phase == .ended && (abs(p.x) > w * 0.3 || abs(p.fast) > 420 && p.fast * p.x > 0), d = p.x > 0 ? -1 : 1; withAnimation(Motion.travel) { p.x = 0 }; if go { b.turn(by: d) }; return true
    }
    @MainActor func go(_ id: String) { withAnimation(Motion.travel) { at.scrollTo(id: id, anchor: UnitPoint(x: 0, y: 0.13)) } }
    @MainActor func moved(_ y: CGFloat, _ b: Browser, _ s: CGSize) {
        guard b.open == nil else { if y != self.y { self.y = y; Perch.shared.held(y) }; return }; let far = abs(y - self.y) > 0.5; self.y = y; if far { Perch.shared.slid() }; let high = y < s.height * 0.4; if b.high != high { b.high = high }; if mark.high != high { mark.high = high }
        let k = high ? 0 : b.rows.firstIndex { (lines[$0.id]?.frame.maxY ?? -1) > s.height * 0.32 } ?? mark.row; if mark.row != k { mark.row = k }
        let lone = lines.values.first { $0.row.look == .single && abs($0.frame.midY - s.height / 2) < s.height * 0.24 }?.row.titles.first; if b.lone != lone { b.lone = lone }
    }
    func seat(_ row: String, _ i: Int) -> Seat? { guard let l = lines[row], l.row.titles.indices.contains(i), l.spots.indices.contains(i) else { return nil }; return Seat(title: l.row.titles[i], row: row, i: i, look: l.row.look, wide: l.row.wide(i), rect: l.spots[i].offsetBy(dx: l.frame.minX + l.left - l.x, dy: l.frame.minY)) }
    /// The film under the pointer, and exactly where its picture is.
    func seat(at p: CGPoint) -> Seat? {
        for (id, l) in lines where l.row.look != .single && l.frame.minY <= p.y && p.y <= l.frame.maxY { if let i = l.spots.firstIndex(where: { $0.offsetBy(dx: l.frame.minX + l.left - l.x, dy: l.frame.minY).contains(p) }) { return seat(id, i) } }
        return nil
    }
    @MainActor func point(_ p: CGPoint?, _ b: Browser) {
        let perch = Perch.shared, old = last; last = p ?? CGPoint(x: -1, y: -1); guard let p, b.open == nil, b.place == .home, !b.searching, b.arrived else { return perch.lower() }; guard p != old, perch.door.at == nil else { return }
        if let c = perch.top, c.up, c.to.insetBy(dx: -6, dy: -6).contains(p) { return }
        guard p.x > b.side, let s = seat(at: p) else { return perch.lower() }; perch.over(s, b)
    }
    /// With the arrow keys from film to film. The row comes along when the next one is outside the window.
    @MainActor func walk(_ d: Int, _ b: Browser) {
        guard b.rows.indices.contains(mark.row), let l = lines[b.rows[mark.row].id] else { return }; let id = b.rows[mark.row].id, c = Perch.shared.top.flatMap { $0.up && $0.seat?.row == id ? $0.seat?.i : nil }, first = l.row.titles.indices.first { (seat(id, $0)?.rect.minX ?? 0) >= b.side + 20 } ?? 0, i = c.map { $0 + d } ?? first
        guard let s = seat(id, i) else { return }; let out = s.rect.minX < b.side + 20 || s.rect.maxX > b.room.width - 20; if out { l.show?(max(0, d > 0 ? i - 1 : i)) }; Perch.shared.over(s, b, after: out ? 420 : 0)
    }
}

/// The film the pointer rests on. It grows into a card: one picture, the film's own, with its name, its words and Play. A picture keeps its name on the way; a poster gives way to the picture while it grows. A click lets the card become the film's page, and back leads to the card again. All the way it is one picture, so its trailer never stops.
final class Perch: ObservableObject {
    static let shared = Perch(); let door = Baton()
    /// What a card is made of. `at` is how far Home and its row were scrolled when it was measured, `film` whether it already holds the picture of its page.
    struct Card: Identifiable { let id = UUID(), title: Title, seat: Hall.Seat?; var from: CGRect, to: CGRect, up = false, tile: Tile? = nil, cast: Cast? = nil, prize: Int? = nil, veil: CGImage? = nil, at = CGPoint.zero, shift: CGFloat = 0, film = false
        var broad: Bool { seat == nil || seat?.look == .single }
        /// Where Play stands on it: its lower left corner.
        func play(_ side: CGFloat) -> CGPoint { seat == nil ? CGPoint(x: from.minX + side + Lobby.inset, y: from.maxY - Marquee.foot) : broad ? CGPoint(x: from.minX + Solo.inset, y: from.maxY - Solo.inset) : CGPoint(x: to.minX + Perch.inset, y: to.maxY - Perch.inset) } }
    @Published var cards: [Card] = []; @Published var hops: [Card] = []   // hops: the pages a film led to, one over the other
    private var wait: Task<Void, Never>?, want: Hall.Seat?
    static let inset: CGFloat = 22
    var top: Card? { cards.last }; var up: Bool { cards.contains(where: \.up) }
    private func same(_ a: Hall.Seat?, _ b: Hall.Seat?) -> Bool { a?.row == b?.row && a?.i == b?.i }
    private func make(_ t: Title, _ s: Hall.Seat?, _ b: Browser) -> Card {
        let r = s?.rect ?? Self.head(b); var c = Card(title: t, seat: s, from: r, to: r); measure(&c, b); c.tile = b.tiles[t.id]; c.prize = s.flatMap { Hall.shared.lines[$0.row]?.row.years[t.id] }; return c
    }
    private func measure(_ c: inout Card, _ b: Browser) { if let s = c.seat { if let n = Hall.shared.seat(s.row, s.i) { c.from = n.rect } } else { c.from = Self.head(b) }; c.at = CGPoint(x: c.seat.flatMap { Hall.shared.lines[$0.row]?.x } ?? 0, y: Hall.shared.y); c.shift = 0; c.to = c.broad ? c.from : Self.place(c.seat!, c.from, b) }
    /// Rests a moment before it opens, and never without its picture.
    @MainActor func over(_ s: Hall.Seat, _ b: Browser, after: Int? = nil) {
        guard want == nil || !same(want, s) else { return }; let was = up; lower(); want = s; let t = s.title, size = Self.place(s, s.rect, b)
        wait = Task { @MainActor in let began = Date(); async let made = Self.dress(t, b, size.size); try? await Task.sleep(for: .milliseconds(after ?? (was ? 140 : 300))); let (x, cast) = await made; guard !Task.isCancelled, x.art != nil, b.open == nil else { return }
            var c = make(t, s, b); c.tile = x; c.cast = cast; cards.append(c); let id = c.id
            try? await Task.sleep(for: .milliseconds(20)); guard !Task.isCancelled, let k = cards.firstIndex(where: { $0.id == id }) else { return sweep() }; withAnimation(Motion.bloom) { cards[k].up = true }
            if (x.title.description ?? "").isEmpty { let f = await Catalog.details(t); if let k = cards.firstIndex(where: { $0.id == id }) { cards[k].tile?.title = f } }
            let rest = 700 - Int(-began.timeIntervalSinceNow * 1000); if rest > 0 { try? await Task.sleep(for: .milliseconds(rest)) }; guard !Task.isCancelled, cards.contains(where: { $0.id == id && $0.up }) else { return }; b.eyed = t }
    }
    @MainActor func lower() { guard Browser.shared?.open == nil else { return }; wait?.cancel(); wait = nil; want = nil; guard up else { return }; Browser.shared?.eyed = nil; withAnimation(Motion.fold) { for k in cards.indices where cards[k].up { cards[k].up = false } }; sweep() }
    /// Home or a row has been scrolled: the card goes back into its film. Home takes it along by itself, a row says how far it went.
    @MainActor func slid(_ row: String? = nil) { wait?.cancel(); wait = nil; want = nil; guard !cards.isEmpty, Browser.shared?.open == nil else { return }; lower()
        if let row, let x = Hall.shared.lines[row]?.x { for k in cards.indices where cards[k].seat?.row == row && cards[k].shift != cards[k].at.x - x { cards[k].shift = cards[k].at.x - x } } }
    /// The window changed under an open page. The page stays in front of it.
    @MainActor func held(_ y: CGFloat) { for k in cards.indices { cards[k].at.y = y } }
    /// What has gone back into its place is let go.
    @MainActor private func sweep(_ ms: Int = 520) { let old = Set(cards.map(\.id)); Task { @MainActor in try? await Task.sleep(for: .milliseconds(ms)); cards.removeAll { c in old.contains(c.id) && !c.up && Browser.shared?.base?.id != c.title.id } } }
    /// The card a page grows out of. Without a place in a row it is the film at the top of Home.
    @MainActor func ready(_ t: Title, _ s: Hall.Seat?, _ b: Browser, veil: CGImage? = nil) -> Card {
        wait?.cancel(); wait = nil; want = nil; var c: Card; if let k = cards.lastIndex(where: { $0.title.id == t.id && same($0.seat, s) && $0.shift == 0 && $0.at.y == Hall.shared.y }) { c = cards.remove(at: k) } else { c = make(t, s, b); c.veil = veil }
        c.film = true; cards.append(c); Preview.shared.quiet = Date().addingTimeInterval(0.8); if c.up || c.broad { door.at = c.play(b.side) }; if c.broad || c.cast != nil { return c }
        let id = c.id; Task { @MainActor in let (x, cast) = await Self.dress(t, b, c.to.size); if let k = cards.firstIndex(where: { $0.id == id }) { cards[k].cast = cast; if cards[k].tile?.sharp != true { cards[k].tile = x } } }; return c
    }
    /// The page is open: from now on the card lies under it as it will be found again.
    @MainActor func opened() { for k in cards.indices where !cards[k].broad && k == cards.count - 1 { cards[k].up = true } }
    /// The page is about to go back. The window may have changed meanwhile, so it asks again where its film stands. The card stays while the pointer is on it.
    @MainActor func home(_ b: Browser) {
        Preview.shared.quiet = Date().addingTimeInterval(0.8); for k in cards.indices { measure(&cards[k], b) }; guard let c = top, b.base?.id == c.title.id else { door.at = nil; return sweep(950) }; door.at = c.play(b.side); if !c.broad { b.eyed = c.title }; sweep(950)
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(680)); guard b.open == nil else { return }; door.at = nil; if up, let c = top, b.place != .home || b.searching || !c.to.insetBy(dx: -6, dy: -6).contains(Hall.shared.last) { lower() } else if let s = top?.seat, up { want = s } }
    }
    @MainActor func clear() { cards = []; door.at = nil }
    /// A film out of the strip at the foot of a page.
    @MainActor func hop(_ t: Title, _ i: Int, _ r: CGRect, _ b: Browser) { trim(b.trail.count); door.at = nil; Preview.shared.quiet = Date().addingTimeInterval(0.8)
        var c = Card(title: t, seat: Hall.Seat(title: t, row: "", i: i, look: .grand, wide: true, rect: r), from: r, to: r); c.film = true; c.tile = b.tiles[t.id]; hops.append(c); let id = c.id; if c.tile?.sharp == true { return }
        Task { @MainActor in let x = await Self.tile(t, b); if let k = hops.firstIndex(where: { $0.id == id }) { hops[k].tile = x } } }
    @MainActor func trim(_ n: Int, after ms: Int = 0) { if ms == 0 { if hops.count > n { hops.removeLast(hops.count - n) }; return }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(ms)); trim(max(n, Browser.shared?.trail.count ?? 0)) } }
    private static func head(_ b: Browser) -> CGRect { CGRect(x: 0, y: -Hall.shared.y, width: b.room.width, height: Lobby.high(b.room)) }
    /// It grows around itself, and never past the window.
    static func place(_ s: Hall.Seat, _ r: CGRect, _ b: Browser) -> CGRect {
        let z = b.room, least = b.strip ? 20.0 : 56.0
        let w = max(min(480, max(436, z.width * 0.35)), min(540, r.width * 1.12)).rounded(), h = (w * 9 / 16 + 112).rounded(); return CGRect(x: min(z.width - w - 24, max(b.side + 24, r.midX - w / 2)), y: min(z.height - h - 20, max(least, r.midY - h / 2)), width: w, height: h)
    }
    /// Everything the card shows, drawn once and away from the screen, so that opening is nothing but movement.
    static func dress(_ t: Title, _ b: Browser, _ size: CGSize) async -> (Tile, Cast?) { let x = await tile(t, b); guard let a = x.art else { return (x, nil) }; return (x, await Task.detached(priority: .userInitiated) { Cast(a, x.glow, size) }.value) }
    /// Its picture and its name. The words come after.
    static func tile(_ t: Title, _ b: Browser) async -> Tile {
        if let x = await MainActor.run(body: { b.tiles[t.id] }), x.sharp { return x }
        async let a = Images.shared.load(t.art, 1920, now: true); async let l = Images.shared.load(t.sign, 800, now: true); let (art, logo) = await (a, l)
        let (dark, glow) = await Task.detached(priority: .userInitiated) { (logo?.isDark ?? false, art?.glow) }.value; return Tile(title: t, art: art, logo: logo, dark: dark, sharp: true, glow: glow)
    }
}

/// What never changes on a card, as finished pictures: the film's own colours its picture melts into, and the soft shadow around it.
struct Cast: @unchecked Sendable {
    let veil: CGImage, halo: CGImage; static let room: CGFloat = 96; private static let kit = CIContext(options: [.cacheIntermediates: false])
    init?(_ art: CGImage, _ glow: CGImage?, _ size: CGSize) {
        guard let v = Self.colours(art, size, foot: size.width * 9 / 16 / size.height), let o = Self.shadow(size) else { return nil }; veil = v; halo = o
    }
    private static func sheet(_ w: CGFloat, _ h: CGFloat) -> CGContext? { CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) }
    private static func fill(_ i: CGImage, _ r: CGRect) -> CGRect { let k = max(r.width / CGFloat(i.width), r.height / CGFloat(i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k; return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h) }
    /// The film's own picture far out of focus, and only as dark as white words need it. `foot`: the picture ends that far down, and well above it the colours begin. For the single film's card they begin from the left instead.
    private static func colours(_ art: CGImage, _ size: CGSize, foot: CGFloat?) -> CGImage? {
        let W = size.width * 2, H = size.height * 2; guard let c = sheet(W, H), let q = sheet(size.width / 4, size.height / 4) else { return nil }; let all = CGRect(x: 0, y: 0, width: W, height: H), z = CGRect(x: 0, y: 0, width: q.width, height: q.height); c.interpolationQuality = .high; c.setFillColor(gray: 0.08, alpha: 1); c.fill(all)
        q.interpolationQuality = .medium; q.draw(art, in: fill(art, z)); if let i = q.makeImage() { let soft = CIImage(cgImage: i).clampedToExtent().applyingGaussianBlur(sigma: 13).cropped(to: z); var p = [UInt8](repeating: 0, count: 4), part = foot == nil ? CGRect(x: 0, y: 0, width: z.width * 0.5, height: z.height) : CGRect(x: 0, y: 0, width: z.width, height: z.height * 0.6); part = part.integral
            kit.render(soft.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: part)]), toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); let top = 0.3 * Double(p[0]) + 0.59 * Double(p[1]) + 0.11 * Double(p[2]), gain = CGFloat(pow(min(0.8, 84 / max(30, top)), 2.2))
            if let b = kit.createCGImage(soft.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0)]), from: z, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) { c.draw(b, in: all) } }
        let stops = (0...16).map { CGFloat($0) / 16 }, ramp = stops.map { t in CGColor(gray: 0, alpha: t * t * (3 - 2 * t)) }; c.setBlendMode(.destinationIn)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: ramp as CFArray, locations: stops) { if let foot { c.drawLinearGradient(g, start: CGPoint(x: 0, y: H * (1 - foot * 0.46)), end: CGPoint(x: 0, y: H * (1 - foot * 0.96)), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) } else { c.drawLinearGradient(g, start: CGPoint(x: W * 0.7, y: 0), end: CGPoint(x: W * 0.34, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) } }
        return c.makeImage()
    }
    static func beside(_ art: CGImage, _ size: CGSize) -> CGImage? { colours(art, size, foot: nil) }
    private static func shadow(_ size: CGSize) -> CGImage? {
        let k: CGFloat = 0.5, m = room * k, w = size.width * k, h = size.height * k, area = CGRect(x: 0, y: 0, width: w + 2 * m, height: h + 2 * m); guard let s = sheet(area.width, area.height) else { return nil }
        s.addPath(CGPath(roundedRect: CGRect(x: m, y: m, width: w, height: h), cornerWidth: 9, cornerHeight: 9, transform: nil)); s.setFillColor(gray: 0, alpha: 0.55); s.fillPath(); guard let i = s.makeImage() else { return nil }
        return kit.createCGImage(CIImage(cgImage: i).transformed(by: .init(translationX: 0, y: -8)).applyingGaussianBlur(sigma: 11).cropped(to: area), from: area, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}

/// What rises above Home: the card, and out of it the page. The page around it stays as it is; only the card's soft shadow falls on it.
struct Lift: View {
    @ObservedObject var b: Browser; @ObservedObject private var perch = Perch.shared; let size: CGSize, side: CGFloat, lift: CGFloat, start: (Title, Hall.Seat?) -> Void
    var body: some View {
        ZStack(alignment: .topLeading) { Color.clear
            ForEach(perch.cards) { c in Riser(c: c, page: b.base?.id == c.title.id, size: size, side: side, lift: lift, own: b.tiles[c.title.id]) { b.raise(c.title, from: c.seat) } start: { start(c.title, c.seat) } more: { b.grow(c.title, below: c.seat?.row) }.transition(.identity) }
        }.frame(width: size.width, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(perch.up && b.open == nil)   // as high as all of Home, or it would not be drawn any more once its own part is scrolled away
    }
}
/// The pages a film led to. Each grew out of the one below it. When all of them are left at once, they go down and the first page goes back to its place.
struct Hops: View {
    @ObservedObject var b: Browser; @ObservedObject private var perch = Perch.shared; let size: CGSize, lift: CGFloat
    var body: some View { ZStack(alignment: .topLeading) { Color.clear; ForEach(Array(perch.hops.enumerated()), id: \.element.id) { k, c in Riser(c: c, page: k < b.trail.count || b.open == nil, size: size, side: 0, lift: lift, own: b.tiles[c.title.id], open: {}, start: {}, more: {}).transition(.identity) } }.frame(width: size.width, height: size.height, alignment: .topLeading).offset(y: b.open == nil ? size.height + 40 : 0).allowsHitTesting(false) }
}
/// Film, card and page lie in one frame that opens. Each thing in it is laid out once in its final size and from then on only moved and scaled, and nothing is there twice.
struct Riser: View {
    let c: Perch.Card, page: Bool, size: CGSize, side: CGFloat, lift: CGFloat, own: Tile?, open: () -> Void, start: () -> Void, more: () -> Void; @ObservedObject private var door = Perch.shared.door; @ObservedObject private var day = Day.shared; @StateObject private var been = Been(); final class Been: ObservableObject { var page = false }
    /// How much smaller than on its page the film is when its picture fills this much room.
    private func scale(_ s: CGSize) -> CGFloat { max(s.width / size.width, s.height / size.height) }
    var body: some View {
        let on = c.up && !page, r = page ? CGRect(origin: .zero, size: size) : on ? c.to : c.from, tile = own?.sharp == true ? own : c.tile, t = [own?.title, c.tile?.title].compactMap { $0 }.first { !($0.description ?? "").isEmpty } ?? c.title, film = page || been.page || c.film || c.cast == nil && !c.broad, solo = c.broad && c.seat != nil
        let shape = RoundedRectangle(cornerRadius: page ? 0 : on ? 18 : solo ? Solo.round : c.broad ? 0 : 12, style: .continuous)
        // the picture on the card, from its upper left corner, and where that is at this moment
        let wide = c.to.width, art = solo ? Solo.picture(c.from.size).size : c.broad ? c.from.size : CGSize(width: wide, height: (wide * 9 / 16).rounded()), small = c.broad || on || page ? 1 : max(c.from.width / art.width, c.from.height / art.height)
        let spot = CGRect(x: solo ? Solo.picture(c.from.size).minX : on ? 0 : (r.width - art.width * small) / 2, y: c.broad || on ? 0 : (r.height - art.height * small) / 2, width: art.width * small, height: art.height * small), s = scale(art), grow = page ? 1 / s : small
        let mid = page ? CGPoint(x: size.width / 2, y: size.height / 2) : CGPoint(x: spot.midX, y: spot.midY), veil = solo ? c.from.size : CGSize(width: wide, height: c.to.height), off = CGPoint(x: solo ? c.from.width / 2 - Solo.picture(c.from.size).midX : 0, y: solo ? 0 : (veil.height - art.height) / 2)   // the colours lie a little off the middle of the picture
        ZStack(alignment: .topLeading) {
            if let h = c.cast?.halo, !c.broad { Image(decorative: h, scale: 1).resizable().frame(width: r.width + 2 * Cast.room, height: r.height + 2 * Cast.room).offset(x: -Cast.room, y: -Cast.room).opacity(on ? day.light ? 0.6 : 1 : 0).allowsHitTesting(false) }
            ZStack(alignment: .topLeading) { Color.clear
                if c.seat != nil { Color(white: 0.1) }
                if film || c.broad { let _ = been.page = been.page || page; Film(tile: tile, title: t, size: size, open: true, small: false, gone: !page, bare: !page, mute: true, seen: page ? size : CGSize(width: art.width / s, height: art.height / s), lift: lift).scaleEffect(page ? 1 : s * small).position(mid).frame(width: r.width, height: r.height).clipped().transition(.identity).zIndex(page ? 1 : 0) }
                if c.seat == nil { Marquee.Shades(side: side, size: c.from.size).offset(y: page ? size.height : 0).zIndex(1)
                    Spill(id: t.id, art: tile?.art, pane: c.from.size, foot: c.from.height, light: day.light, kind: .lift).frame(width: r.width, height: Spill.all).offset(y: r.height - Spill.rise + (page ? Spill.rise : 0)).frame(width: r.width, height: r.height, alignment: .topLeading).animation(page ? Motion.travel : Motion.small, value: page).zIndex(1).allowsHitTesting(false) }   // the light stays at the foot of the picture, wherever that is
                else if solo, let v = c.veil { Image(decorative: v, scale: 1).resizable().frame(width: veil.width, height: veil.height).scaleEffect(grow).position(x: mid.x + off.x * grow - (page ? veil.width * grow * 0.42 : 0), y: mid.y + off.y * grow).zIndex(1).allowsHitTesting(false) }
                else if let cast = c.cast {
                    if !film { Pane(id: t.id, size: art, pic: tile?.art, box: CGSize(width: size.width * 1.08 * s, height: size.height * 1.02 * s)) { if let a = tile?.art { Image(decorative: a, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: size.width * 1.08 * s, height: size.height * 1.02 * s).frame(width: art.width, height: art.height).clipped() } }.scaleEffect(small).position(mid).transition(.identity) }
                    Image(decorative: cast.veil, scale: 2).resizable().frame(width: wide, height: veil.height).scaleEffect(grow).position(x: mid.x + off.x * grow, y: mid.y + off.y * grow + (page ? veil.height * grow * 0.62 : 0)).zIndex(1).allowsHitTesting(false)
                }
                if !c.broad { tag(on, r).zIndex(page ? 0 : 3) }
            }.overlay(alignment: .bottomLeading) { lines(t, tile, on, r) }
                .frame(width: r.width, height: r.height).clipShape(c.seat == nil ? AnyShape(Rectangle().size(width: r.width, height: r.height + 260)) : AnyShape(shape)).contentShape(shape).overlay { shape.strokeBorder(.white.opacity(page || c.seat == nil ? 0 : on ? 0.16 : 0.1), lineWidth: 0.5).allowsHitTesting(false) }.onTapGesture(perform: open)
        }.frame(width: r.width, height: r.height, alignment: .topLeading).offset(x: r.minX + c.shift, y: r.minY + c.at.y).accessibilityElement(children: .contain).accessibilityLabel(t.name)
    }
    /// The film as it stands in its row. It grows along and goes out of focus into the picture of the card; on the way back it comes into focus again.
    private func tag(_ on: Bool, _ r: CGRect) -> some View {
        Plaque(t: c.title, size: c.from.size, wide: c.seat?.wide == true, corners: .init(), prize: c.prize, mute: true).blur(radius: on || page ? 16 : 0).opacity(on || page ? 0 : 1).scaleEffect(on || page ? max(c.to.width / c.from.width, c.to.height / c.from.height) : 1).position(x: r.width / 2, y: r.height / 2).allowsHitTesting(false)
    }
    /// The words and Play. On a page they stand where the page has them, on a card where the card does.
    private func lines(_ t: Title, _ tile: Tile?, _ on: Bool, _ r: CGRect) -> some View {
        let n = Plaque.name(c.from.width), spot = c.play(side), wide = c.seat?.wide == true, box = page || c.broad ? Lines.name : on || !wide ? CGSize(width: 300, height: 84) : n.box, rest = !page && !on && !c.broad, news = c.seat == nil ? Browser.shared?.news[c.title.id] : nil
        let x: CGFloat = page ? Page.side : rest ? n.pad : spot.x - r.minX
        let foot: CGFloat = page ? lift : !rest ? r.maxY - spot.y + Go.high + Go.gap : wide ? n.pad - Lines.below(t) + (Plaque.big(c.from.width) ? 26 : 0) : -Lines.below(t) - 120   // the words of a poster wait below its edge
        return ZStack(alignment: .bottomLeading) {
            Lines(title: t, tile: tile, label: solo, name: box, lines: page || c.broad ? 3 : 2, page: page, shut: !page && !on && !c.broad, news: news).modifier(Behind(on: page)).geometryGroup().modifier(Rides(on: page, high: size.height)).offset(x: x, y: -foot)
            HStack(spacing: 12) {
                Button(action: start) { Go(label: news.map { "Play \($0.short)" } ?? "Play", left: Diary.shared.rest(c.title.id), id: c.title.id) }.modifier(PlayStop(id: c.title.id, visit: Diary.shared.rest(c.title.id))).opacity(door.at == nil && !page ? 1 : 0)   // the page's own Play has taken over
                Button(action: c.broad ? open : more) { Group { if c.broad { Marquee.Open(title: t) } else { Text("More Like This").font(.system(size: 15, weight: .medium)).padding(.horizontal, 18).frame(height: Go.high).contentShape(Capsule()) } } }.modifier(Smoke(shape: Capsule())).scaleEffect(page ? 0.2 : 1, anchor: .leading).opacity(page ? 0 : 1)   // it goes along with Play and into the button beside it
            }.buttonStyle(Press()).fixedSize().offset(x: x, y: page ? Go.high + Go.gap - lift : rest ? Go.high + 20 : spot.y - r.maxY).allowsHitTesting(on)
        }
    }
    private var solo: String { c.broad ? c.seat.flatMap { Hall.shared.lines[$0.row]?.row.title } ?? "" : "" }
}

/// The films Home opens with.
struct Marquee: View {
    @ObservedObject var b: Browser; let size: CGSize, side: CGFloat, start: (Title, Hall.Seat?) -> Void; @ObservedObject private var pull = Hall.shared.pull
    var body: some View {
        let n = b.marquee.count
        ZStack(alignment: .bottomLeading) {
            if n > 0 { ForEach((b.act - 1)...(b.act + 1), id: \.self) { i in let t = b.marquee[b.wrap(i, n)], tile = b.tiles[t.id], x = CGFloat(i - b.act)
                ZStack {
                    Pane(id: t.id, size: size, pic: tile?.art, box: CGSize(width: size.width * 1.08, height: size.height * 1.02)) { ZStack { Lobby.dark; if let a = tile?.art { Image(decorative: a, scale: 1).resizable().scaledToFill().frame(width: size.width * 1.08, height: size.height * 1.02).frame(width: size.width, height: size.height).clipped() } } }
                    if let n = b.news[t.id] { Bow(n: n, size: size).frame(width: size.width, height: size.height).clipped() }
                    Face(title: tile?.title ?? t, tile: tile, side: side, size: size, news: b.news[t.id]) { start(t, nil) } open: { b.raise(t, from: nil) }
                }.frame(width: size.width, height: size.height).offset(x: x * size.width + pull.x).transition(.identity).accessibilityHidden(i != b.act) } }
            if n > 1 { HStack { arrow("chevron.compact.left", -1).padding(.leading, side + 4); Spacer(); arrow("chevron.compact.right", 1).padding(.trailing, 4) }.frame(maxHeight: .infinity)
                HStack(spacing: 8) { ForEach(0..<n, id: \.self) { k in Circle().fill(.white.opacity(k == b.wrap(b.act, n) ? 1 : 0.35)).frame(width: 7, height: 7).contentShape(Rectangle().inset(by: -5)).onTapGesture { b.turn(by: k - b.wrap(b.act, n)) } } }.shadow(color: .black.opacity(0.35), radius: 4).frame(width: size.width - side).padding(.leading, side).padding(.bottom, Self.foot + (Go.high - 7) / 2) }
        }.frame(width: size.width, height: size.height)
    }
    static let foot: CGFloat = 44   // Play's distance from the bottom, as on Apple's Home
    struct Open: View { let title: Title; var body: some View { Text("Go to \(title.type == "series" ? "Show" : "Film")").font(.system(size: 15, weight: .medium)).padding(.horizontal, 20).frame(height: Go.high).contentShape(Capsule()) } }
    /// What keeps the words over the picture readable, and its light, which leads down into the rows.
    struct Shades: View {
        let side: CGFloat, size: CGSize; @ObservedObject private var day = Day.shared
        var body: some View { ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing).frame(width: side + 560).mask { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center) }
            if day.light { LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom) }
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).allowsHitTesting(false) }
    }
    struct Face: View {
        let title: Title, tile: Tile?, side: CGFloat, size: CGSize, news: Premiere?, start: () -> Void, open: () -> Void; @ObservedObject private var act = Premiere.Act.shared; @ObservedObject private var day = Day.shared
        var body: some View {
            ZStack(alignment: .bottomLeading) { Shades(side: side, size: size); Spill(id: title.id, art: tile?.art, pane: size, foot: size.height, light: day.light).frame(width: size.width, height: Spill.all).offset(y: Spill.tail).frame(width: size.width, height: size.height, alignment: .bottom).allowsHitTesting(false)
                Lines(title: title, tile: tile, small: act.step(news) < 2, news: news).padding(.leading, side + Lobby.inset).padding(.bottom, Marquee.foot + Go.high + Go.gap)
                HStack(spacing: 12) { Button(action: start) { Go(label: news.map { act.step($0) < 2 ? "Play" : "Play \($0.short)" } ?? "Play", left: Diary.shared.rest(title.id), id: title.id) }.modifier(PlayStop(id: title.id, visit: Diary.shared.rest(title.id))); Button(action: open) { Open(title: title) }.modifier(Smoke(shape: Capsule())); Plus(title: title) }.buttonStyle(Press()).padding(.leading, side + Lobby.inset).padding(.bottom, Marquee.foot)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
    private func arrow(_ s: String, _ d: Int) -> some View { Button { b.turn(by: d) } label: { Image(systemName: s).font(.system(size: 28, weight: .medium)).foregroundStyle(.white.opacity(0.8)).frame(width: 34, height: 70).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel(d < 0 ? "Previous film" : "Next film") }
}

/// What you are in the middle of, in the size of Apple's cards. A click goes straight on.
private struct Midway: View {
    let list: [Visit], next: [Premiere], left: CGFloat, play: (Visit, Double) -> Void, remove: (Visit) -> Void, go: (Premiere, CGRect) -> Void, show: (Title, CGRect) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Continue Watching").font(.system(size: 18, weight: .bold)).foregroundStyle(Paper.ink).padding(.leading, left).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { LazyHStack(spacing: 20) { ForEach(next.filter(\.fresh)) { n in Next(n: n) { go(n, $0) } show: { show(n.title, $0) } }; ForEach(list) { v in One(v: v) { play(v, $0) } remove: { remove(v) } show: { show(v.title, $0) } }; ForEach(next.filter { !$0.fresh }) { n in Next(n: n) { go(n, $0) } show: { show(n.title, $0) } } }.scrollTargetLayout() }.scrollTargetBehavior(.viewAligned).contentMargins(.leading, left, for: .scrollContent).contentMargins(.trailing, Lobby.inset, for: .scrollContent).scrollIndicators(.never).scrollClipDisabled().frame(height: 150)
        }
    }
    /// Three dots at the end of the line, as in Apple's TV app: the way to the show or the film itself, because a click on the card goes on playing
    struct Dots<M: View>: View {
        let bright: Bool, plain: Bool; @ViewBuilder let menu: M; @StateObject private var hand = Hand()
        var body: some View { Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle((plain ? Paper.ink : .white).opacity(hand.on ? 1 : bright ? 0.9 : 0.7)).frame(width: 40, height: 40).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 6).padding(.bottom, 2).onHover { h in withAnimation(Motion.small) { hand.on = h } }.accessibilityLabel("More") }
    }
    /// The episode after the last one you saw.
    struct Next: View {
        let n: Premiere, open: (CGRect) -> Void, show: (CGRect) -> Void; @StateObject private var box = ImageBox(); @StateObject private var logo = ImageBox(); @StateObject private var hand = Hand(); @StateObject private var own = Own(); final class Own: ObservableObject { var at = CGRect.zero }
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            Button { open(own.at) } label: { ZStack(alignment: .bottomLeading) {
                Paper.empty; if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: 215, height: 150).clipped().transition(.settle) }
                VStack(alignment: .leading, spacing: 14) {
                    if let l = logo.image { Image(decorative: l, scale: 2).renderingMode(l.isDark ? .template : .original).resizable().scaledToFit().frame(width: 104, height: 34, alignment: .bottomLeading) } else { Text(n.title.name).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                    HStack(spacing: 7) { Image(systemName: "play.fill").font(.system(size: 10)); Text((n.fresh ? n.head : "Next") + " · " + n.short).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1) }.opacity(0.8).frame(height: 16)
                }.foregroundStyle(box.image == nil ? Paper.ink : .white).padding(.horizontal, 13).padding(.bottom, 14)
            }.frame(width: 215, height: 150).clipShape(shape).overlay { shape.strokeBorder(.white.opacity(hand.on ? 0.4 : 0.1), lineWidth: hand.on ? 0.8 : 0.5) } }.buttonStyle(Press(deep: 0.97)).overlay(alignment: .bottomTrailing) { Dots(bright: hand.on, plain: box.image == nil) { Button("Go to Show") { show(own.at) } } }.shadow(color: Paper.fall.opacity(hand.on ? 1 : 0), radius: 16, y: 10).scaleEffect(hand.on ? 1.045 : 1).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { own.at = $0 }.onHover { h in withAnimation(h ? Motion.reach : Motion.sink) { hand.on = h } }.accessibilityLabel("\(n.head), \(n.title.name)")
                .task(id: n.episode.id) { async let a: Void = box.melt(n.title.background ?? n.title.art, CGSize(width: 215, height: 150)); async let l: Void = logo.load(n.show.logo ?? "https://images.metahub.space/logo/medium/\(n.id)/img", 420, clear: false); _ = await (a, l) }
        }
    }
    struct One: View {
        let v: Visit, play: (Double) -> Void, remove: () -> Void, show: (CGRect) -> Void; @StateObject private var box = ImageBox(); @StateObject private var logo = ImageBox(); @StateObject private var hand = Hand(); @StateObject private var own = Own(); final class Own: ObservableObject { @Published var written = false; var at = CGRect.zero }
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            Button { play(v.at) } label: { ZStack(alignment: .bottomLeading) {
                Paper.empty; if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: 215, height: 150).clipped().transition(.settle) }
                VStack(alignment: .leading, spacing: 14) {
                    if own.written { EmptyView() } else if let l = logo.image { Image(decorative: l, scale: 2).renderingMode(l.isDark ? .template : .original).resizable().scaledToFit().frame(width: 104, height: 34, alignment: .bottomLeading) } else { Text(v.title.name).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                    HStack(spacing: 7) { Image(systemName: "play.fill").font(.system(size: 10)); ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.35)); Capsule().fill(.white).frame(width: max(4, 26 * v.share)) }.frame(width: 26, height: 4); Text((v.episode.map { "S\($0.season ?? 0), E\($0.index) · " } ?? "") + Resume.short(v.long - v.at)).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1) }.opacity(0.8).frame(height: 16)
                }.foregroundStyle(box.image == nil ? Paper.ink : .white).padding(.horizontal, 13).padding(.bottom, 14)
            }.frame(width: 215, height: 150).overlay(alignment: .topTrailing) { LaterSign(id: v.last.key, visit: v).foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 4).padding(11) }.clipShape(shape).overlay { shape.strokeBorder(.white.opacity(hand.on ? 0.4 : 0.1), lineWidth: hand.on ? 0.8 : 0.5) } }.buttonStyle(Press(deep: 0.97)).overlay(alignment: .bottomTrailing) { Dots(bright: hand.on, plain: box.image == nil) { LaterMenu(v: v); Button(v.title.type == "series" ? "Go to Show" : "Go to Film") { show(own.at) }; Button("Play from the Beginning") { play(0) }; Divider(); Button("Remove from History") { remove() } } }.shadow(color: Paper.fall.opacity(hand.on ? 1 : 0), radius: 16, y: 10).scaleEffect(hand.on ? 1.045 : 1).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { own.at = $0 }.onHover { h in withAnimation(h ? Motion.reach : Motion.sink) { hand.on = h } }
                .contextMenu { Button("Continue") { play(v.at) }; LaterMenu(v: v); Button(v.title.type == "series" ? "Go to Show" : "Go to Film") { show(own.at) }; Button("Play from the Beginning") { play(0) }; Divider(); Button("Mark as Watched") { Diary.shared.watched(v.title, v.episode) }; Button("Remove from History") { remove() } }.accessibilityLabel("Continue \(v.title.name)")
                .task(id: v.title.id) { async let a: Void = box.melt(v.title.background ?? v.title.art, CGSize(width: 215, height: 150)); async let l: Void = logo.load(v.title.logo ?? "https://images.metahub.space/logo/medium/\(v.title.id)/img", 420, clear: false); own.written = Written.has(v.title) ?? false; _ = await (a, l); if Written.has(v.title) == nil { let i = await Images.shared.load(v.title.background ?? v.title.art, 960), w = await Written.read(v.title, i); withAnimation(Motion.small) { own.written = w } } }
        }
    }
}
