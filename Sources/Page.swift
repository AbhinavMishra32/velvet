import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// How far a film's page has been scrolled. Kept apart, so that only what moves with it redraws.
final class Ride: ObservableObject {
    static let shared = Ride()
    @Published var y: CGFloat = 0
    @Published var at = ScrollPosition(edge: .top)
    weak var view: NSScrollView?; private var sideways = false, asked = false
    /// The page scrolls wherever the pointer is, also over the buttons and the episodes. Sideways stays with whatever is under the pointer.
    @MainActor func scroll(_ e: NSEvent, _ side: (NSEvent) -> Bool) -> Bool {
        if Tug.shared.take(e, top: y <= 8) { return true }; for x in Tug.shared.waiting() { _ = pass(x, side) }; return pass(e, side)
    }
    @MainActor private func pass(_ e: NSEvent, _ side: (NSEvent) -> Bool) -> Bool {
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) || e.phase.isEmpty && e.momentumPhase.isEmpty { asked = false; sideways = false }
        if !asked, abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 0 { asked = true; sideways = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) }
        if sideways { return y < 60 ? side(e) : false }; _ = side(e); guard let view else { return false }; view.scrollWheel(with: e); return true
    }
    @MainActor func top() { if y != 0 { withAnimation(Motion.travel) { at.scrollTo(edge: .top) } } }
    @MainActor func step(_ d: CGFloat) { withAnimation(Motion.travel) { at.scrollTo(y: max(0, y + d)) } }
}
/// What lies on the first screen of a film goes up with the page, and out of the way while the trailer has the window to itself.
struct Rides: ViewModifier {
    @ObservedObject var r = Ride.shared; @ObservedObject var p = Preview.shared; let on: Bool; var high: CGFloat = 0
    func body(content: Content) -> some View { content.offset(y: on ? (p.wide ? high : p.tug * 64) - r.y : 0).opacity(on && !p.wide ? 1 - 0.5 * p.tug : 1) }
}

/// Everything there is to know about a film: Stremio's catalogue, asked twice, because its newer half knows the people and its older half the dates and prizes.
struct Facts: Equatable {
    struct Person: Identifiable, Equatable { let id: Int, name: String, part: String, face: String? }
    var people: [Person] = [], stars: [String] = [], makers: [String] = [], writers: [String] = [], country = "", language = "", awards = "", released: Date?, state = "", story = ""
    static func of(_ t: Title) async -> Facts {
        struct Page: Decodable { let meta: Meta? }
        struct Meta: Decodable { let credits_cast: [Cast]?, credits_crew: [Crew]?, cast: [String]?, director: [String]?, writer: [String]?, description: String?, country: String?, language: String?, awards: String?, released: String?, status: String?
            enum K: String, CodingKey { case credits_cast, credits_crew, cast, director, writer, description, country, language, awards, released, status }
            init(from d: Decoder) throws { let c = try d.container(keyedBy: K.self); func s(_ k: K) -> String? { (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil }; func l(_ k: K) -> [String]? { ((try? c.decodeIfPresent([String].self, forKey: k)) ?? nil) ?? s(k).map { $0.components(separatedBy: ", ") } }   // the catalogue isn't strict about its types
                credits_cast = (try? c.decodeIfPresent([Cast].self, forKey: .credits_cast)) ?? nil; credits_crew = (try? c.decodeIfPresent([Crew].self, forKey: .credits_crew)) ?? nil; cast = l(.cast); director = l(.director); writer = l(.writer); description = s(.description); country = s(.country); language = s(.language); awards = s(.awards); released = s(.released); status = s(.status) } }
        struct Cast: Decodable { let id: Int?, name: String?, character: String?, profile_path: String? }; struct Crew: Decodable { let id: Int?, name: String?, job: String?, profile_path: String? }
        func get(_ host: String) async -> Meta? { guard let u = URL(string: "https://\(host).strem.io/meta/\(t.type)/\(t.id).json"), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }; return (try? JSONDecoder().decode(Page.self, from: d))?.meta }
        async let n = get("cinemeta-live"); async let o = get("v3-cinemeta"); let (new, old) = await (n, o); var f = Facts(), seen = Set<String>()
        func face(_ p: String?) -> String? { p.map { "https://image.tmdb.org/t/p/w185" + $0 } }
        for c in new?.credits_cast ?? [] { if let i = c.id, let n = c.name, seen.insert(n).inserted { f.people.append(.init(id: i, name: n, part: c.character ?? "", face: face(c.profile_path))) } }
        for c in new?.credits_crew ?? [] { if let i = c.id, let n = c.name, let j = c.job, ["Director", "Creator", "Screenplay", "Writer", "Original Music Composer", "Director of Photography", "Producer"].contains(j), seen.insert(n).inserted { f.people.append(.init(id: i, name: n, part: j == "Original Music Composer" ? "Music" : j == "Director of Photography" ? "Camera" : j, face: face(c.profile_path))) } }
        if f.people.isEmpty { f.people = (old?.cast ?? new?.cast ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }.enumerated().map { .init(id: -$0.offset - 1, name: $0.element, part: "", face: nil) } }
        f.stars = Array((new?.credits_cast?.compactMap(\.name) ?? old?.cast ?? []).prefix(3)); f.makers = (old?.director ?? new?.director ?? []).filter { !$0.isEmpty }; f.writers = Array((old?.writer ?? []).filter { !$0.isEmpty }.prefix(4))
        f.country = old?.country ?? new?.country ?? ""; f.language = new?.language ?? ""; f.awards = (old?.awards ?? new?.awards ?? "").replacingOccurrences(of: "N/A", with: ""); f.state = new?.status ?? old?.status ?? ""
        f.story = [old?.description, new?.description].compactMap { $0 }.max { $0.count < $1.count } ?? ""   // one half sometimes cuts it short
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; f.released = (old?.released ?? new?.released).flatMap { iso.date(from: $0) }; return f
    }
}
final class Dossier: ObservableObject {
    @Published private(set) var facts = Facts(); @Published private(set) var title: Title?; @Published private(set) var prizes: [Honour] = []; @Published private(set) var told = false; private var kept: [String: Facts] = [:], won: [String: [Honour]] = [:], work: Task<Void, Never>?   // told: also what for, and who
    @Published private(set) var film: Wiki.Film?; private var known: [String: Wiki.Film] = [:]
    @Published private(set) var ratings: [Rating] = []; private var rated: [String: [Rating]] = [:], rating: Task<Void, Never>?
    /// Every number a film has. Each shows itself as soon as it is there, and none waits for a slow one.
    @MainActor private func rate(_ t: Title) { rating?.cancel(); ratings = rated[t.id] ?? []; guard rated[t.id] == nil else { return }
        rating = Task { @MainActor in var f: Wiki.Film?, p: Tomatoes.Page?, s: Double?
            func show() { guard !Task.isCancelled, title?.id == t.id else { return }; let l = Rating.of(f, p) + (s.map { [Rating.tmdb($0)] } ?? []); if l != ratings { withAnimation(Motion.travel) { ratings = l } } }
            enum Part { case wiki(Wiki.Film?), page(Tomatoes.Page?), other(Double?) }
            await withTaskGroup(of: Part.self) { g in g.addTask { .wiki(await Wiki.film(t)) }; g.addTask { .page(await Tomatoes.page(t)) }; g.addTask { .other(await Tmdb.score(t.id)) }
                for await x in g { switch x { case .wiki(let x): f = x; case .page(let x): p = x; case .other(let x): s = x }; show() } }
            if !Task.isCancelled, f != nil, p != nil { rated[t.id] = ratings } } }
    @Published private(set) var near: [Title] = []; @Published private(set) var seeking = false; private var close: [String: [Title]] = [:], seek: Task<Void, Never>?   // what stands closest to it
    @Published private(set) var reels: [Short]?; private var cut: [String: [Short]] = [:], cutting: Task<Void, Never>?   // its trailers and clips. Nil while nobody knows yet
    @MainActor private func gather(_ t: Title) { cutting?.cancel(); reels = t.type == "series" ? [] : cut[t.id]; guard reels == nil else { return }; cutting = Task { @MainActor in let l = await Shorts.of(t); guard !Task.isCancelled, title?.id == t.id else { return }; cut[t.id] = l; withAnimation(Motion.travel) { reels = l } } }
    @MainActor private func look(_ t: Title) {
        seek?.cancel(); near = close[t.id] ?? []; seeking = t.type != "series" && near.isEmpty; guard seeking else { return }
        seek = Task { @MainActor in var x = Shelves.pool[t.id] ?? t; if (x.genres ?? []).isEmpty { x.description = nil; x = await Catalog.details(x) }; let l = await Alike.of(x, among: Array(Shelves.pool.values), leaving: Set(Diary.shared.visits.map(\.title.id))); guard !Task.isCancelled, title?.id == t.id else { return }; let liked = await Tmdb.near(x, Shelves.pool).filter { !($0.background ?? "").isEmpty }, both = Set(l.map(\.id)); guard !Task.isCancelled, title?.id == t.id else { return }; var once: Set<String> = [t.id]
            let first = liked.filter { both.contains($0.id) }, rest = (0..<max(liked.count, l.count)).flatMap { i in [i < liked.count ? liked[i] : nil, i < l.count ? l[i] : nil].compactMap { $0 } }   // what both the stories and other people put next to it comes first
            close[t.id] = Array((first + rest).filter { once.insert($0.id).inserted }.prefix(14)); withAnimation(Motion.travel) { near = close[t.id]!; seeking = false } }
    }
    #if TESTS
    @MainActor static weak var shown: Dossier?
    #endif
    @MainActor func open(_ t: Title?) { 
        #if TESTS
        Self.shown = self
        #endif
        guard let t, t.id != title?.id else { return }; work?.cancel(); title = t; look(t); gather(t); rate(t); film = known[t.id]; facts = kept[t.id] ?? Facts(); prizes = won[t.id] ?? []; told = won[t.id] != nil; guard kept[t.id] == nil || !told else { return }
        work = Task { @MainActor in async let wiki = Wiki.film(t); let f: Facts; if let k = kept[t.id] { f = k } else { f = await Facts.of(t) }; guard !Task.isCancelled else { return }; if f != Facts() { kept[t.id] = f }; withAnimation(Motion.travel) { facts = f; prizes = [Honour.told(f.awards)].compactMap { $0 } }
            let x = await wiki; guard !Task.isCancelled else { return }; let w = Honour.all(t, f.awards, x); if f != Facts(), x != nil { won[t.id] = w; known[t.id] = x }; withAnimation(Motion.travel) { film = x; prizes = w; told = true } } }
}

/// The film's picture as nothing but its light: the same colours in the same places, dark enough to read on. The page rests on it.
extension CGImage {
    private static let kit = CIContext(options: [.cacheIntermediates: false, .workingFormat: CIFormat.RGBAh])
    var glow: CGImage? {
        let w: CGFloat = 480, h: CGFloat = 270, k = max(w / CGFloat(width), h / CGFloat(height)); let all = CGRect(x: 0, y: 0, width: w, height: h)
        var i = CIImage(cgImage: self).transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true); i = i.transformed(by: .init(translationX: (w - i.extent.width) / 2 - i.extent.minX, y: (h - i.extent.height) / 2 - i.extent.minY)).cropped(to: all).clampedToExtent().applyingGaussianBlur(sigma: 42).cropped(to: all)
        let c = CIFilter.colorControls(); c.inputImage = i; c.saturation = 0.92; c.contrast = 1; i = c.outputImage ?? i
        func one(_ n: String) -> Double { guard let o = CIFilter(name: n, parameters: [kCIInputImageKey: i, kCIInputExtentKey: CIVector(cgRect: all)])?.outputImage else { return 0.5 }; var p = [UInt8](repeating: 0, count: 4); Self.kit.render(o, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return (0.3 * Double(p[0]) + 0.59 * Double(p[1]) + 0.11 * Double(p[2])) / 255 }
        let mean = max(0.02, one("CIAreaAverage")), peak = max(0.02, one("CIAreaMaximum")), g = min(1.3, 0.12 / mean, 0.2 / peak)   // white and grey text both stay readable
        let e = CIFilter.colorMatrix(); let lin = CGFloat(pow(g, 2.2)); e.inputImage = i; e.rVector = .init(x: lin, y: 0, z: 0, w: 0); e.gVector = .init(x: 0, y: lin, z: 0, w: 0); e.bVector = .init(x: 0, y: 0, z: lin, w: 0); i = e.outputImage ?? i
        if let n = CIFilter.randomGenerator().outputImage { let q = CIFilter.colorMatrix(); q.inputImage = n; let a: CGFloat = 0.0016; q.rVector = .init(x: a, y: 0, z: 0, w: 0); q.gVector = .init(x: a, y: 0, z: 0, w: 0); q.bVector = .init(x: a, y: 0, z: 0, w: 0); q.aVector = .init(x: 0, y: 0, z: 0, w: 0); q.biasVector = .init(x: -a / 2, y: -a / 2, z: -a / 2, w: 0); if let s = q.outputImage?.cropped(to: all) { let p = CIFilter.additionCompositing(); p.inputImage = s; p.backgroundImage = i; i = p.outputImage ?? i } }   // a trace of grain, so that long dark gradients show no steps
        return Self.kit.createCGImage(i.cropped(to: all), from: all, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}

/// The picture melts into its own colours from below. The edge is as long as half the window and travels with the page, so there is never a line, and never another background: at the end of the page a trace of the picture is still there.
struct Melt: View {
    @ObservedObject var r = Ride.shared; @ObservedObject var p = Preview.shared; @ObservedObject private var day = Day.shared; let id: String, art: CGImage?, glow: CGImage?, open: Bool, size: CGSize
    static let edge = LinearGradient(stops: (0...20).map { i in let t = Double(i) / 20; return .init(color: .black.opacity(t * t * t * (t * (t * 6 - 15) + 10)), location: t) }, startPoint: .top, endPoint: .bottom)
    var body: some View {
        let h = size.height, y = open ? (p.wide ? h * (1 + 0.3 * p.tug) : h * (0.2 + 0.35 * p.tug) - r.y * 1.05) : h
        ZStack(alignment: .top) {
            Group { if let glow = (open ? p.tint : nil) ?? glow { Image(decorative: glow, scale: 1).resizable().interpolation(.high).scaledToFill() } else { Color(white: 0.07) } }.frame(width: size.width, height: h)
                .mask(alignment: .top) { VStack(spacing: 0) { Self.edge.frame(height: h * 0.62); Rectangle().frame(height: h * 1.1) }.offset(y: max(-h * 0.5, y)) }
            if day.light { Foot(id: id, art: art, pane: size, foot: h, light: true, kind: .page).frame(width: size.width, height: Spill.rise + Spill.sheet).offset(y: h - Spill.rise + (open && !p.wide ? -r.y : h)) }   // in light mode the page turns into paper in the film's colours, below the first window. Up to there it is the same page
        }.frame(width: size.width, height: h, alignment: .top).allowsHitTesting(false)
    }
}

/// What scrolls up goes out of focus under the window's buttons. The edge is soft, and it comes down only as far as the page goes up.
struct Brow: View {
    @ObservedObject var r = Ride.shared; @ObservedObject private var day = Day.shared; let on: Bool, high: CGFloat
    static let edge = LinearGradient(stops: [.init(color: .black, location: 0.42), .init(color: .black.opacity(0.75), location: 0.6), .init(color: .black.opacity(0.2), location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
    var body: some View { let y = -104 + min(104, max(0, r.y - 120) * 0.5), pale = day.light && r.y > high + 20   // over paper it is paper
        if on, y > -100 { Rectangle().fill(.ultraThinMaterial).overlay(pale ? Color.white.opacity(0.3) : .black.opacity(0.25)).environment(\.colorScheme, pale ? .light : .dark).animation(Motion.small, value: pale).frame(height: 104).mask { Self.edge }.offset(y: y).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false).transition(.identity) } }
}

/// The rest of a film's page, in the sizes of Apple's TV app and without its boxes: the people, the story, the facts, straight on the film's own colours.
struct Page: View, Equatable {
    nonisolated static func == (a: Page, b: Page) -> Bool { a.on == b.on && a.near == b.near && a.cast == b.cast && a.out == b.out && a.size == b.size }
    @ObservedObject var d: Dossier; @ObservedObject var f: Finder; @ObservedObject var guide: Guide; let on: Bool, near: Bool, cast: Bool, out: Set<String>, size: CGSize, find: (String) -> Void, go: (Title, Int, CGRect) -> Void; @ObservedObject private var r = Ride.shared; @ObservedObject private var p = Preview.shared; @ObservedObject private var day = Day.shared   // near: what stands close to it has its place down here
    static let side: CGFloat = 40, peek: CGFloat = 44
    /// The film first: who is in it, what it is worth. Then others like it, and at the very end the facts.
    var body: some View {
        let t = d.title, x = d.facts, col = (size.width - 2 * Self.side - 40) / 3, wait = x == Facts() && !d.told, like = d.near.filter { !out.contains($0.id) }
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: size.height + (day.light ? 36 : -Self.peek)).background(Grip())
                if cast, wait || !x.people.isEmpty { head("Cast & Crew"); ZStack(alignment: .topLeading) { if wait { HStack(spacing: 20) { ForEach(0..<12, id: \.self) { _ in Circle().fill(Paper.pill.opacity(0.6)).frame(width: 98, height: 98) } }.padding(.horizontal, Self.side).padding(.vertical, 4).frame(width: size.width, height: 150, alignment: .topLeading).clipped() } else { Crowd(people: x.people, side: Self.side, find: find).equatable() } }.padding(.top, 14).padding(.bottom, 46) }   // the circles stand there first, so nothing below them jumps
                if let t, case let rated = Rating.all(t, d.ratings), !rated.isEmpty || !d.prizes.isEmpty { let n = Honour.total(x.awards)
                    HStack(alignment: .firstTextBaseline, spacing: 10) { head(d.prizes.isEmpty ? "Ratings" : "Ratings & Awards"); if !n.isEmpty, !d.prizes.isEmpty { Text(n).font(.system(size: 13)).foregroundStyle(Paper.soft) } }
                    Worth(all: rated, prizes: d.told ? d.prizes : []).padding(.top, 20).padding(.bottom, 44) }
                if near, !like.isEmpty { head("More Like This"); ScrollView(.horizontal) { LazyHStack(spacing: 16) { ForEach(Array(like.enumerated()), id: \.element.id) { i, t in Related.One(t: t, size: CGSize(width: 228, height: 128)) { go(t, i, $0) } } }.padding(.horizontal, Self.side) }.scrollIndicators(.never).scrollClipDisabled().frame(height: 128).padding(.top, 14).padding(.bottom, 50) }
                if let t, !wait { let long = x.story.count > (t.description ?? "").count + 20 ? x.story : ""
                    if !long.isEmpty { head("About"); Text(long).font(.system(size: 15)).lineSpacing(4).foregroundStyle(Paper.ink).frame(maxWidth: 680, alignment: .leading).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.leading, Self.side).padding(.top, 10).padding(.bottom, 44) }
                    HStack(alignment: .top, spacing: 20) {
                        list("Information", [("Released", x.released.map { $0.formatted(.dateTime.day().month(.wide).year()) } ?? t.releaseInfo ?? ""), ("Seasons", t.type == "series" ? Self.seasons(guide) : ""), (x.makers.count > 1 ? "Directors" : "Director", x.makers.joined(separator: ", ")), ("Written by", x.writers.joined(separator: ", "))]).frame(width: col, alignment: .leading)
                        list("Origin", [("Country", x.country), ("Original Language", x.language), ("Status", t.type == "series" ? x.state : "")]).frame(width: col, alignment: .leading)
                        if let v = f.best { list("What You'll Get", [("Picture", [v.resolution, v.look == "HDR10" ? "HDR" : v.look].filter { !$0.isEmpty }.joined(separator: ", ")), ("Sound", [v.heard, v.pack].filter { !$0.isEmpty }.joined(separator: ", ")), ("Size", v.size), ("Starts", Later.said(v, f.spot) == "Ready" || v.reach == "Instant" ? "At once" : v.reach)]).frame(width: col, alignment: .leading) }
                    }.padding(.horizontal, Self.side).padding(.bottom, 64)
                }
            }.foregroundStyle(Paper.ink).frame(width: size.width, alignment: .leading)
        }.scrollPosition(Binding(get: { r.at }, set: { r.at = $0 })).scrollIndicators(.never).scrollDisabled(!on).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in r.y = y }
            .frame(width: size.width, height: size.height).shadow(color: .black.opacity(day.light ? 0 : 0.25), radius: 5).offset(y: p.wide ? 160 : p.tug * 64)
    }
    private func head(_ s: String, _ pad: CGFloat = Page.side) -> some View { Text(s).font(.system(size: 17, weight: .bold)).padding(.leading, pad).accessibilityAddTraits(.isHeader) }
    private func list(_ name: String, _ rows: [(String, String)]) -> some View { VStack(alignment: .leading, spacing: 12) { head(name, 0); ForEach(rows.filter { !$0.1.isEmpty }, id: \.0) { r in VStack(alignment: .leading, spacing: 3) { Text(r.0).font(.system(size: 12, weight: .medium)); Text(r.1).font(.system(size: 12)).foregroundStyle(Paper.soft).fixedSize(horizontal: false, vertical: true) } } } }
    static func seasons(_ g: Guide) -> String { let n = Set(g.parts.flatMap(\.list).compactMap(\.season).filter { $0 > 0 }).count, e = g.parts.flatMap(\.list).filter { ($0.season ?? 0) > 0 }.count; return n == 0 ? "" : "\(n), \(e) episodes" }
    /// "155 min" the way people say it.
    static func long(_ s: String) -> String { guard let m = Int(s.prefix { $0.isNumber }), m > 0, !s.contains("h") else { return s }; return m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
}
/// What stands closest to the film, at the foot of its page, where a series has its episodes. A click, and its picture grows into the next page.
struct Related: View, Equatable {
    nonisolated static func == (a: Related, b: Related) -> Bool { a.on == b.on && a.out == b.out && a.size == b.size }
    @ObservedObject var d: Dossier; let out: Set<String>, on: Bool, size: CGSize, open: (Title, Int, CGRect) -> Void
    var body: some View { let up = on && (d.seeking || !d.near.isEmpty), high = Guide.high(size.height), wide = (high * 16 / 9).rounded()
        VStack(alignment: .leading, spacing: 12) {
            Text("More Like This").font(.system(size: 15, weight: .semibold)).foregroundStyle(Paper.ink).frame(height: 26).padding(.leading, Page.side).shadow(color: Paper.hush, radius: 6).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { if d.near.isEmpty { ForEach(0..<9, id: \.self) { _ in RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Paper.pill.opacity(0.6)).frame(width: wide, height: high) } }; ForEach(Array(d.near.filter { !out.contains($0.id) }.enumerated()), id: \.element.id) { i, t in One(t: t, size: CGSize(width: wide, height: high)) { open(t, i, $0) } } }.padding(.horizontal, Page.side) }.scrollIndicators(.never).scrollClipDisabled().frame(height: high + 10, alignment: .top)
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).offset(y: up ? -64 : high + 120).animation(Motion.travel, value: up)
    }
    struct One: View {
        let t: Title, size: CGSize, open: (CGRect) -> Void; @StateObject private var hand = Hand(); @StateObject private var o = Own(); final class Own: ObservableObject { var at = CGRect.zero }
        var body: some View { Button { open(o.at) } label: { Plaque(t: t, size: size, wide: true, corners: .init(topLeading: 12, bottomLeading: 12, bottomTrailing: 12, topTrailing: 12), prize: nil).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.97)).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { o.at = $0 }.scaleEffect(hand.on ? 1.03 : 1).onHover { h in withAnimation(Motion.reach) { hand.on = h } }.accessibilityLabel(t.name) }
    }
}
/// Rotten Tomatoes' own sign, read from this Mac like the other badges: red for a film most critics like, green for one they don't.
struct Tomato: View {
    let fresh: Int, high: CGFloat; private static let shelf = Bundle(path: "/System/Library/PrivateFrameworks/VideosUI.framework"), signs = ["RTLargeFresh", "RTLargeRotten"].map { shelf?.image(forResource: $0) }
    var body: some View { if let i = Self.signs[fresh >= 60 ? 0 : 1] { Image(nsImage: i).resizable().interpolation(.high).scaledToFit().frame(height: high).accessibilityLabel("Tomatometer") } }
}
/// Finds the scroll view this lies in, so that it can be scrolled from anywhere.
struct Grip: NSViewRepresentable {
    final class V: NSView { override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); Ride.shared.view = enclosingScrollView }; override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> V { V() }; func updateNSView(_ v: V, context: Context) { if Ride.shared.view == nil { Ride.shared.view = v.enclosingScrollView } }
}

/// Who is in it, right under Play: the quickest answer to whether a film is for you.
struct Company: View, Equatable {
    nonisolated static func == (a: Company, b: Company) -> Bool { a.on == b.on && a.size == b.size }
    @ObservedObject var d: Dossier; let on: Bool, size: CGSize, find: (String) -> Void
    var body: some View { let high = Guide.high(size.height), wide = min(98, high - 38), l = d.facts.people
        VStack(alignment: .leading, spacing: 12) {
            Text("Cast & Crew").font(.system(size: 15, weight: .semibold)).foregroundStyle(Paper.ink).frame(height: 26).padding(.leading, Page.side).shadow(color: Paper.hush, radius: 6).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 10) { if l.isEmpty { ForEach(0..<14, id: \.self) { _ in Circle().fill(Paper.pill.opacity(0.6)).frame(width: wide, height: wide).padding(.horizontal, 12) } } else { ForEach(l) { Crowd.Face(p: $0, find: find, wide: wide, slim: true) } } }.padding(.horizontal, Page.side - 12) }.scrollIndicators(.never).scrollClipDisabled().frame(height: high + 10, alignment: .top)
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).offset(y: on ? -64 : high + 120).animation(Motion.travel, value: on) }
}
/// The people. A click asks for everything they have made.
struct Crowd: View, Equatable {
    nonisolated static func == (a: Crowd, b: Crowd) -> Bool { a.people == b.people && a.side == b.side }
    let people: [Facts.Person], side: CGFloat, find: (String) -> Void
    var body: some View { ScrollView(.horizontal) { HStack(alignment: .top, spacing: 20) { ForEach(people) { Face(p: $0, find: find) } }.padding(.horizontal, side).padding(.vertical, 4) }.scrollIndicators(.never) }
    struct Face: View {
        let p: Facts.Person, find: (String) -> Void; var wide: CGFloat = 98, slim = false; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
        var body: some View {
            Button { find(p.name) } label: { VStack(spacing: 0) {
                ZStack { Circle().fill(Paper.pill); if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: wide, height: wide, alignment: .top) } else { Text(p.name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined()).font(.system(size: 28, weight: .semibold)).foregroundStyle(Paper.soft) } }.frame(width: wide, height: wide).clipShape(Circle()).scaleEffect(hand.on ? 1.05 : 1)
                Text(p.name).font(.system(size: 12, weight: .medium)).lineLimit(slim ? 1 : 2).minimumScaleFactor(slim ? 0.85 : 1).padding(.top, slim ? 7 : 9); Text(p.part).font(.system(size: 12)).foregroundStyle(Paper.soft).lineLimit(slim ? 1 : 2).padding(.top, slim ? 1 : 3)
            }.multilineTextAlignment(.center).frame(width: slim ? wide + 24 : wide).contentShape(Rectangle()) }.buttonStyle(Press()).onHover { h in withAnimation(Motion.reach) { hand.on = h } }.help("Films and series with \(p.name)").accessibilityLabel("\(p.name), \(p.part)").task(id: p.face) { await box.load(p.face, 320, clear: false) }
        }
    }
}
