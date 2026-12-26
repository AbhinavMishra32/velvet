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
    func body(content: Content) -> some View { content.offset(y: on ? (p.wide ? high : 0) - r.y : 0) }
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
    @Published private(set) var facts = Facts(); @Published private(set) var title: Title?; private var kept: [String: Facts] = [:], work: Task<Void, Never>?
    @MainActor func open(_ t: Title?) { guard let t, t.id != title?.id else { return }; work?.cancel(); title = t; facts = kept[t.id] ?? Facts(); guard kept[t.id] == nil else { return }
        work = Task { @MainActor in let f = await Facts.of(t); guard !Task.isCancelled else { return }; if f != Facts() { kept[t.id] = f }; withAnimation(Motion.travel) { facts = f } } }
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
    @ObservedObject var r = Ride.shared; @ObservedObject var p = Preview.shared; let glow: CGImage?, open: Bool, size: CGSize
    static let edge = LinearGradient(stops: (0...20).map { i in let t = Double(i) / 20; return .init(color: .black.opacity(t * t * t * (t * (t * 6 - 15) + 10)), location: t) }, startPoint: .top, endPoint: .bottom)
    var body: some View {
        let h = size.height, y = open ? (p.wide ? h : h * 0.2 - r.y * 1.05) : h
        Group { if let glow = (open ? p.tint : nil) ?? glow { Image(decorative: glow, scale: 1).resizable().interpolation(.high).scaledToFill() } else { Color(white: 0.07) } }.frame(width: size.width, height: h)
            .mask(alignment: .top) { VStack(spacing: 0) { Self.edge.frame(height: h * 0.62); Rectangle().frame(height: h * 1.1) }.offset(y: max(-h * 0.5, y)) }.allowsHitTesting(false)
    }
}

/// What scrolls up goes out of focus under the window's buttons. The edge is soft, and it comes down only as far as the page goes up.
struct Brow: View {
    @ObservedObject var r = Ride.shared; let on: Bool
    static let edge = LinearGradient(stops: [.init(color: .black, location: 0.42), .init(color: .black.opacity(0.75), location: 0.6), .init(color: .black.opacity(0.2), location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
    var body: some View { let y = -104 + min(104, max(0, r.y - 120) * 0.5)
        if on, y > -100 { Rectangle().fill(.ultraThinMaterial).overlay(.black.opacity(0.25)).environment(\.colorScheme, .dark).frame(height: 104).mask { Self.edge }.offset(y: y).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false).transition(.identity) } }
}

/// The rest of a film's page, in the sizes of Apple's TV app and without its boxes: the people, the story, the facts, straight on the film's own colours.
struct Page: View {
    @ObservedObject var d: Dossier; @ObservedObject var f: Finder; @ObservedObject var guide: Guide; let on: Bool, size: CGSize, find: (String) -> Void; @ObservedObject private var r = Ride.shared; @ObservedObject private var p = Preview.shared
    static let side: CGFloat = 40, peek: CGFloat = 46
    var body: some View {
        let t = d.title, x = d.facts, col = (size.width - 2 * Self.side - 40) / 3
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: size.height - Self.peek).background(Grip())
                if !x.people.isEmpty { head("Cast & Crew"); Crowd(people: x.people, side: Self.side, find: find).padding(.top, 14).padding(.bottom, 46) }
                if let t {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 0) { head("About", 0); Text((t.genres ?? []).joined(separator: ", ").uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).padding(.top, 10); Text(x.story.count > (t.description ?? "").count ? x.story : t.description ?? "").font(.system(size: 15)).lineSpacing(4).foregroundStyle(.white.opacity(0.92)).frame(maxWidth: 620, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.top, 8).textSelection(.enabled) }.frame(width: col * 2 + 20, alignment: .leading)
                        if let s = t.imdbRating, !s.isEmpty { VStack(alignment: .leading, spacing: 0) { head("Rating", 0); HStack(alignment: .firstTextBaseline, spacing: 7) { Text(s).font(.system(size: 40, weight: .bold)).monospacedDigit(); Text("of 10 on IMDb").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)) }.padding(.top, 2); if !x.awards.isEmpty { Text(x.awards).font(.system(size: 13)).lineSpacing(2).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true).padding(.top, 2) } }.frame(width: col, alignment: .leading) }
                    }.padding(.horizontal, Self.side).padding(.bottom, 50)
                    HStack(alignment: .top, spacing: 20) {
                        list("Information", [("Released", x.released.map { $0.formatted(.dateTime.day().month(.wide).year()) } ?? t.releaseInfo ?? ""), ("Run Time", t.runtime.map(Self.long) ?? ""), ("Seasons", t.type == "series" ? Self.seasons(guide) : ""), (x.makers.count > 1 ? "Directors" : "Director", x.makers.joined(separator: ", ")), ("Written by", x.writers.joined(separator: ", "))]).frame(width: col, alignment: .leading)
                        list("Origin", [("Country", x.country), ("Original Language", x.language), ("Status", t.type == "series" ? x.state : "")]).frame(width: col, alignment: .leading)
                        if let v = f.best { list("What You'll Get", [("Picture", [v.resolution, v.look == "HDR10" ? "HDR" : v.look].filter { !$0.isEmpty }.joined(separator: ", ")), ("Sound", v.sound.isEmpty ? "Stereo" : v.sound == "Atmos" ? "Dolby Atmos" : v.sound), ("Size", v.size), ("Starts", v.reach == "Instant" ? "At once" : v.reach)]).frame(width: col, alignment: .leading) }
                    }.padding(.horizontal, Self.side).padding(.bottom, 64)
                }
            }.frame(width: size.width, alignment: .leading)
        }.scrollPosition(Binding(get: { r.at }, set: { r.at = $0 })).scrollIndicators(.never).scrollDisabled(!on).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in r.y = y }
            .frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.25), radius: 5).offset(y: p.wide ? 160 : 0)
    }
    private func head(_ s: String, _ pad: CGFloat = Page.side) -> some View { Text(s).font(.system(size: 17, weight: .bold)).padding(.leading, pad).accessibilityAddTraits(.isHeader) }
    private func list(_ name: String, _ rows: [(String, String)]) -> some View { VStack(alignment: .leading, spacing: 12) { head(name, 0); ForEach(rows.filter { !$0.1.isEmpty }, id: \.0) { r in VStack(alignment: .leading, spacing: 3) { Text(r.0).font(.system(size: 12, weight: .medium)); Text(r.1).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true) } } } }
    static func seasons(_ g: Guide) -> String { let n = Set(g.parts.flatMap(\.list).compactMap(\.season).filter { $0 > 0 }).count, e = g.parts.flatMap(\.list).filter { ($0.season ?? 0) > 0 }.count; return n == 0 ? "" : "\(n), \(e) episodes" }
    /// "155 min" the way people say it.
    static func long(_ s: String) -> String { guard let m = Int(s.prefix { $0.isNumber }), m > 0, !s.contains("h") else { return s }; return m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
}
/// Finds the scroll view this lies in, so that it can be scrolled from anywhere.
struct Grip: NSViewRepresentable {
    final class V: NSView { override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); Ride.shared.view = enclosingScrollView }; override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> V { V() }; func updateNSView(_ v: V, context: Context) { if Ride.shared.view == nil { Ride.shared.view = v.enclosingScrollView } }
}

/// The people. A click asks for everything they have made.
struct Crowd: View {
    let people: [Facts.Person], side: CGFloat, find: (String) -> Void
    var body: some View { ScrollView(.horizontal) { HStack(alignment: .top, spacing: 20) { ForEach(people) { Face(p: $0, find: find) } }.padding(.horizontal, side).padding(.vertical, 4) }.scrollIndicators(.never) }
    struct Face: View {
        let p: Facts.Person, find: (String) -> Void; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
        var body: some View {
            Button { find(p.name) } label: { VStack(spacing: 0) {
                ZStack { Circle().fill(.white.opacity(0.12)); if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: 98, height: 98, alignment: .top) } else { Text(p.name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined()).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.5)) } }.frame(width: 98, height: 98).clipShape(Circle()).scaleEffect(hand.on ? 1.05 : 1)
                Text(p.name).font(.system(size: 12, weight: .medium)).lineLimit(2).padding(.top, 9); Text(p.part).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2).padding(.top, 3)
            }.multilineTextAlignment(.center).frame(width: 98).contentShape(Rectangle()) }.buttonStyle(Press()).onHover { h in withAnimation(Motion.reach) { hand.on = h } }.help("Films and series with \(p.name)").accessibilityLabel("\(p.name), \(p.part)").task(id: p.face) { await box.load(p.face, 320, clear: false) }
        }
    }
}
