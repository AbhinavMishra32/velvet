import SwiftUI
import Vision
import Combine
import ImageIO
import CoreImage.CIFilterBuiltins

struct Title: Codable, Identifiable, Hashable {
    let id: String, type: String, name: String
    var poster: String?, background: String?, logo: String?, description: String?, releaseInfo: String?, imdbRating: String?, runtime: String?, genres: [String]?, released: String?, director: Loose?, story: String?, tmdb: Double?   // the story as the lists have it, kept so that films can be compared; and what TMDB gives a film IMDb has no number for
    var facts: String { [releaseInfo, runtime, genres?.prefix(2).joined(separator: ", "), (imdbRating ?? "").isEmpty ? nil : "IMDb \(imdbRating!)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "   ") }
}
extension Title {
    /// "Film · Action · Adventure", and below the story "2021 · 2h 35m · IMDb 8.0".
    var kind: String { ([type == "series" ? "TV Show" : "Film"] + (genres ?? []).prefix(2)).joined(separator: " · ") }
    /// When it is from and how long it takes, and what IMDb gives it as long as nobody better has spoken.
    var bare: String { [releaseInfo.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "–-")) }, runtime.map(Page.long)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
    var when: String { [releaseInfo.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "–-")) }, runtime.map(Page.long), (imdbRating ?? "").isEmpty ? tmdb.map { "TMDB \(String(format: "%.1f", $0))" } : "IMDb \(imdbRating!)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}
/// Names as the catalogue gives them: a list, one name, or nothing.
struct Loose: Codable, Hashable { let list: [String]; init(from d: Decoder) throws { let c = try d.singleValueContainer(); list = (try? c.decode([String].self)) ?? (try? c.decode(String.self)).map { [$0] } ?? [] }; func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(list) } }

/// Stremio's public catalogue. Needs no account.
enum Catalog {
    private struct Page: Decodable { let metas: [Title]? }
    static func load(_ path: String) async throws -> [Title] {
        let (d, _) = try await URLSession.shared.data(from: URL(string: path.hasPrefix("http") ? path : "https://v3-cinemeta.strem.io/catalog/\(path).json")!)
        var seen = Set<String>(); return (try JSONDecoder().decode(Page.self, from: d).metas ?? []).filter { seen.insert($0.id).inserted }
    }
    /// What is known about a film hardly changes: the answer kept from last time is there at once, and one older than three hours is asked for again quietly, for the next time.
    static func quick(_ u: URL) async -> Data? {
        let r = URLRequest(url: u, timeoutInterval: 12), c = URLCache.shared
        if let k = c.cachedResponse(for: r), let h = k.response as? HTTPURLResponse, h.statusCode == 200, !k.data.isEmpty { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if (h.value(forHTTPHeaderField: "Date").flatMap(f.date(from:)) ?? .distantPast).timeIntervalSinceNow < -10800 { Task.detached(priority: .background) { _ = await fresh(r) } }; return k.data }
        return await fresh(r)
    }
    private static func fresh(_ r: URLRequest) async -> Data? { var n = r; n.cachePolicy = .reloadIgnoringLocalCacheData; guard let (d, a) = try? await URLSession.shared.data(for: n), (a as? HTTPURLResponse)?.statusCode == 200 else { return nil }; URLCache.shared.storeCachedResponse(CachedURLResponse(response: a, data: d), for: r); return d }
    private struct One: Decodable { let meta: Title? }
    /// The older half of the catalogue knows more, but the newest films only the newer one.
    static func details(_ t: Title) async -> Title { var x = await told(t); if (x.imdbRating ?? "").isEmpty, x.tmdb == nil, let s = await Tmdb.score(x.id) { x.tmdb = s }; return x }
    private static func told(_ t: Title) async -> Title {
        guard (t.description ?? "").isEmpty else { return t }
        func ask(_ h: String) async -> Title? { guard let u = URL(string: "https://\(h).strem.io/meta/\(t.type)/\(t.id).json"), let d = await quick(u) else { return nil }; return (try? JSONDecoder().decode(One.self, from: d))?.meta }
        var x = await ask("v3-cinemeta") ?? t; guard (x.description ?? "").isEmpty || (x.imdbRating ?? "").isEmpty, let n = await ask("cinemeta-live") else { return x }
        if (x.description ?? "").isEmpty { x.description = n.description }; if (x.imdbRating ?? "").isEmpty { x.imdbRating = n.imdbRating }; if (x.runtime ?? "").isEmpty { x.runtime = n.runtime }; if (x.genres ?? []).isEmpty { x.genres = n.genres }; return x
    }
    static func search(_ q: String) async throws -> [Title] {
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~"); let s = q.addingPercentEncoding(withAllowedCharacters: ok)!
        async let m = load("movie/top/search=\(s)"); async let t = load("series/top/search=\(s)")
        let (a, b) = try await (m, t); return (0..<max(a.count, b.count)).flatMap { i in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap { $0 } }
    }
}

extension CGImage {
    /// Without the empty space some names have around them, so that the lines above and below stand equally far from every one of them.
    var trimmed: CGImage {
        let w = min(320, width), h = max(1, height * w / max(1, width)); var a = [UInt8](repeating: 0, count: w * h)
        guard alphaInfo != .none, alphaInfo != .noneSkipLast, alphaInfo != .noneSkipFirst, let c = CGContext(data: &a, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return self }
        c.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h)); var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where a[y * w + x] > 24 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }; guard x1 > x0, y1 > y0 else { return self }
        let k = CGFloat(width) / CGFloat(w), r = CGRect(x: CGFloat(x0) * k, y: CGFloat(y0) * k, width: CGFloat(x1 - x0 + 1) * k, height: CGFloat(y1 - y0 + 1) * k).insetBy(dx: -2, dy: -2).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height)); return cropping(to: r) ?? self
    }
}
/// Decodes images at the size they are shown and keeps at most 96 MB of them.
final class Images {
    static let shared = Images(); private let cache = NSCache<NSString, CGImage>(), seen = NSMapTable<NSString, CGImage>.strongToWeakObjects(), lock = NSLock()   // seen: whatever is still on the screen somewhere, without holding on to it
    private func put(_ i: CGImage, _ key: String) { cache.setObject(i, forKey: key as NSString, cost: i.bytesPerRow * i.height); lock.withLock { seen.setObject(i, forKey: key as NSString) } }
    init() { cache.totalCostLimit = 96 << 20 }
    /// Pictures never change, so what was fetched once stays on this Mac, up to 400 MB. The system's own store is so small that it never keeps a large one.
    private let line: URLSession = { let c = URLSessionConfiguration.default; c.urlCache = URLCache(memoryCapacity: 2 << 20, diskCapacity: 400 << 20, directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AtmosCinema/pictures")); c.requestCachePolicy = .returnCacheDataElseLoad; c.httpMaximumConnectionsPerHost = 8; c.timeoutIntervalForRequest = 12; return URLSession(configuration: c) }()
    private func fetch(_ u: URL, _ now: Bool) async -> Data? {
        if u.isFileURL { return try? Data(contentsOf: u) }
        for rest in [0, 700, 2500] { if rest > 0 { try? await Task.sleep(for: .milliseconds(rest)) }; guard !Task.isCancelled else { return nil }
            if let (d, r) = try? await line.data(from: u, delegate: now ? First() : nil), let s = (r as? HTTPURLResponse)?.statusCode { if s == 200 { return d }; if s < 500, s != 429 { guard let v = await Tmdb.instead(of: u), let (d, r) = try? await line.data(from: v), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }; return d } } }   // one that isn't there is not asked for again, but TMDB may have one
        return nil
    }
    func forget(_ urls: [String?], _ px: Int) { for u in urls { if let u { cache.removeObject(forKey: "\(px)|\(u)" as NSString) } } }
    fileprivate func keep(_ i: CGImage, _ name: String) { put(i, "0|\(name)") }
    func ready(_ url: String, _ px: Int) -> CGImage? { let k = "\(px)|\(url)" as NSString; return cache.object(forKey: k) ?? lock.withLock { seen.object(forKey: k) } }
    private final class First: NSObject, URLSessionTaskDelegate { func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) { t.priority = URLSessionTask.highPriority } }
    /// `now`: for the film you are pointing at, ahead of everything else on the line.
    func load(_ url: String, _ px: Int, now: Bool = false) async -> CGImage? {
        if let i = ready(url, px) { return i }
        guard let u = URL(string: url), let d = await fetch(u, now), !Task.isCancelled else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary).map { url.contains("logo") ? $0.trimmed : $0 } }.value
        if let image { put(image, "\(px)|\(url)") }
        return image
    }
}
extension Images {
    private static let kit = CIContext(options: [.cacheIntermediates: false])
    private static func name(_ url: String, _ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height)) 4 \(url)" }
    func melted(ready url: String, _ s: CGSize) -> CGImage? { ready(Self.name(url, s), 0) }
    /// A picture for a card with words on it, as Apple has them: towards the bottom it melts into its own soft light. Made once, in exactly the size it is shown.
    func melted(_ url: String, _ s: CGSize) async -> CGImage? {
        if let i = melted(ready: url, s) { return i }; guard let art = await load(url, Int(s.width * 2.2)), !Task.isCancelled else { return nil }
        let out = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            if s.width / s.height < 1.6 {   // a card with a line of its own under the picture, measured from Apple's TV app: the whole picture stands on top, untouched. Below its foot its last colours go on, and from a little above that it goes out of focus, while a grey veil settles over it
                let w = s.width * 2, h = s.height * 2, all = CGRect(x: 0, y: 0, width: w, height: h), high = (w * 9 / 16).rounded(), k = max(w / CGFloat(art.width), high / CGFloat(art.height)); var i = CIImage(cgImage: art).transformed(by: .init(scaleX: k, y: k)); i = i.transformed(by: .init(translationX: (w - i.extent.width) / 2, y: h - high + (high - i.extent.height) / 2)).cropped(to: CGRect(x: 0, y: h - high, width: w, height: high))
                let whole = i.clampedToExtent().cropped(to: all)
                func ramp(_ from: CGFloat, _ to: CGFloat, _ a: CIColor, _ b: CIColor) -> CIImage { let g = CIFilter.smoothLinearGradient(); g.point0 = CGPoint(x: 0, y: h * from); g.point1 = CGPoint(x: 0, y: h * to); g.color0 = a; g.color1 = b; return g.outputImage!.cropped(to: all) }
                // The blur begins so slowly that nobody sees where, and ends in one calm colour: a second, far wider blur takes over there, or the lights of the picture would come back as spots
                let slow = CIFilter.gammaAdjust(); slow.inputImage = ramp(0.0, 0.40, .white, .black); slow.power = 2.6
                let f = CIFilter.maskedVariableBlur(); f.inputImage = whole.clampedToExtent(); f.mask = slow.outputImage; f.radius = Float(h * 0.12)
                let calm = CIFilter.blendWithMask(); calm.inputImage = whole.clampedToExtent().applyingGaussianBlur(sigma: h * 0.14).cropped(to: all); calm.backgroundImage = f.outputImage?.cropped(to: all); calm.maskImage = ramp(0.02, 0.25, .white, .black); guard let soft = calm.outputImage?.cropped(to: all) else { return art }
                return Self.kit.createCGImage(ramp(-0.10, 0.36, CIColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 0.66), CIColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 0)).composited(over: soft), from: all, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
            let w = s.width * 2, h = s.height * 2, all = CGRect(x: 0, y: 0, width: w, height: h), k = max(w / CGFloat(art.width), h / CGFloat(art.height)) * 1.08; var i = CIImage(cgImage: art).transformed(by: .init(scaleX: k, y: k)); i = i.transformed(by: .init(translationX: (w - i.extent.width) / 2, y: (h - i.extent.height) / 2)).cropped(to: all)
            func ramp(_ from: CGFloat, _ to: CGFloat, _ a: CIColor, _ b: CIColor) -> CIImage { let g = CIFilter.smoothLinearGradient(); g.point0 = CGPoint(x: 0, y: from); g.point1 = CGPoint(x: 0, y: to); g.color0 = a; g.color1 = b; return g.outputImage!.cropped(to: all) }
            let f = CIFilter.maskedVariableBlur(); f.inputImage = i.clampedToExtent(); f.mask = ramp(h * 0.08, h * 0.4, .white, .black); f.radius = Float(h * 0.11); guard let soft = f.outputImage?.cropped(to: all) else { return art }
            return Self.kit.createCGImage(ramp(0, h * 0.5, CIColor(red: 0, green: 0, blue: 0, alpha: 0.42), CIColor(red: 0, green: 0, blue: 0, alpha: 0)).composited(over: soft), from: all, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }.value
        if let out { keep(out, Self.name(url, s)) }; return out
    }
}
/// Some pictures already have the film's name in them. Then it is not written on them a second time. The Mac reads the picture once and remembers the answer.
enum Written {
    private static var known = UserDefaults.standard.dictionary(forKey: "written") as? [String: Bool] ?? [:]
    @MainActor static func has(_ t: Title) -> Bool? { known[t.id] }
    @MainActor static func read(_ t: Title, _ i: CGImage?) async -> Bool {
        if let k = known[t.id] { return k }; guard let i else { return false }; let name = t.name
        let yes = await Task.detached(priority: .utility) { () -> Bool in
            var r = RecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.minimumTextHeightFraction = 0.04
            func plain(_ s: String) -> [String] { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init) }
            let words = Set(plain(name).filter { $0.count > 2 && !["the", "and"].contains($0) }), seen = Set(((try? await r.perform(on: i)) ?? []).flatMap { plain($0.topCandidates(1).first?.string ?? "") }); return !words.isEmpty && Double(words.intersection(seen).count) / Double(words.count) >= 0.5 }.value
        known[t.id] = yes; UserDefaults.standard.set(known, forKey: "written"); return yes
    }
}
/// A picture that arrives late settles into its place.
extension AnyTransition { static var focus: AnyTransition { Motion.calm ? .identity : AnyTransition(.blurReplace) }   // words that change go out of focus and the new ones come into it
    static var settle: AnyTransition { Motion.calm ? .identity : .asymmetric(insertion: .scale(scale: 1.07).combined(with: .opacity), removal: .identity) } }
final class ImageBox: ObservableObject {
    init(melted url: String, _ s: CGSize) { if let i = Images.shared.melted(ready: url, s) { image = i; key = url } }
    @MainActor func melt(_ url: String, _ s: CGSize) async { guard key != url || image == nil else { return }; key = url; let i = await Images.shared.melted(url, s); if key == url, !Task.isCancelled { withAnimation(Motion.rise) { image = i } } else if key == url { key = "" } }
    @Published var image: CGImage?; private var key = ""
    init() {}
    init(_ url: String, _ px: Int) { if let i = Images.shared.ready(url, px) { image = i; key = url } }
    @MainActor func load(_ url: String?, _ px: Int, clear: Bool) async {
        guard let url, !url.isEmpty else { image = nil; return }; guard key != url else { return }; key = url
        if let i = Images.shared.ready(url, px) { image = i; return }; if clear { image = nil }
        let i = await Images.shared.load(url, px); if key == url, !Task.isCancelled { withAnimation(Motion.rise) { image = i } } else if key == url { key = "" }
    }
}

/// Every motion in the app, by what it is for. Things under a finger answer at once, small things land with a little life, big things glide and never wobble, and whatever leaves goes quicker and calmer than it came.
enum Motion {
    static let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private static func spring(_ r: Double, _ d: Double) -> Animation? { calm ? nil : .spring(response: r, dampingFraction: d, blendDuration: 0) }
    static let push = spring(0.16, 1)           // a button going down
    static let lift = spring(0.38, 0.58)        // and coming back
    static let small = spring(0.34, 0.8)        // rows, values, marks
    static let reach = spring(0.4, 0.84)        // a film or an episode coming forward under the pointer
    static let panel = spring(0.36, 0.78)       // glass growing out of its button
    static let tuck = spring(0.24, 1)           // and going back into it
    static let jump = spring(0.46, 0.9)         // the played part running to a new place
    static let rise = spring(0.44, 0.84)        // the player's controls coming up
    static let sink = spring(0.4, 1)            // and leaving
    static let travel = spring(0.6, 0.93)       // the camera
    static let bloom = spring(0.5, 0.82)        // a poster rising out of its row into a card
    static let fold = spring(0.36, 1)           // and going back into it
    /// Films changing places between home and search: one movement of the camera, with the outer ones a breath behind.
    static func flow(_ order: Int) -> Animation? { spring(0.62, 0.92)?.delay(Double(min(order, 8)) * 0.016) }
    /// Neighbours follow one another, closest first.
    static func rise(_ on: Bool, _ order: Int) -> Animation? { on ? rise?.delay(Double(order) * 0.032) : sink?.delay(Double(max(0, 2 - order)) * 0.022) }
}

extension CGImage {
    /// True for artwork that is dark all over, which can't be read on a picture. A dark logo with a bright part, like a glowing ring, keeps its colours.
    /// Looked at once for each picture, because the cards ask every time they are drawn.
    var isDark: Bool { Self.lock.lock(); defer { Self.lock.unlock() }; if let k = Self.known.object(forKey: self) { return k.boolValue }; let k = dim; Self.known.setObject(NSNumber(value: k), forKey: self); return k }
    private static let lock = NSLock(); nonisolated(unsafe) private static let known = NSMapTable<CGImage, NSNumber>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private var dim: Bool {
        var px = [UInt8](repeating: 0, count: 48 * 24 * 4)
        guard let c = CGContext(data: &px, width: 48, height: 24, bitsPerComponent: 8, bytesPerRow: 48 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(self, in: CGRect(x: 0, y: 0, width: 48, height: 24)); var light = 0.0, solid = 0.0, bright = 0.0
        for i in stride(from: 0, to: px.count, by: 4) { let l = 0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2]), a = Double(px[i + 3]); light += l; solid += a; if l > a * 0.5 { bright += a } }
        return solid > 0 && light / solid < 0.36 && bright / solid < 0.05
    }
}
/// Everything a film shows on the wall.
struct Tile { var title: Title, art: CGImage?, logo: CGImage?, dark = false, sharp = false, glow: CGImage? = nil }
/// Where you are in the app and which film is in front of you. Home itself is in `Lobby`.
final class Browser: ObservableObject {
    static weak var shared: Browser?; init() { Self.shared = self }
    @Published var rows: [Row] = []
    @Published var marquee: [Title] = []      // the films Home opens with
    @Published var act = 0                    // which of them, counting on without end
    @Published var coming: [Premiere] = []     // what comes next in every series you watch
    @Published var news: [String: Premiere] = [:]   // the ones of them that are new, at the top of Home
    var heard: AnyCancellable?, asking: Task<Void, Never>?
    // what Home is doing under the pointer never makes the whole window draw itself again: it only tells the trailer
    var eyed: Title? { didSet { if eyed != oldValue { cue?() } } }     // the film that has risen
    var lone: Title? { didSet { if lone != oldValue { cue?() } } }     // the film that has the middle of the page to itself
    var high = true { didSet { if high != oldValue { cue?() } } }      // whether the films at the top are still in view
    var cue: (() -> Void)?
    @Published var tiles: [String: Tile] = [:]
    @Published var arrived = false
    @Published var open: Title? { didSet { if open == nil, !trail.isEmpty { trail = []; MainActor.assumeIsolated { Perch.shared.trim(0, after: 800) } }; if open != oldValue { peek = false } } }
    @Published var guest: Title?              // a film opened from search
    @Published var searching = false
    @Published var query = ""
    @Published var results: [Title] = []
    @Published var flow: [Drift] = []         // the films while they are away from home, in search
    @Published var spread = false             // whether they have left their places
    @Published var found = false              // whether the grid shows what was typed
    @Published var launching = false          // search opens from inside a film
    @Published var flying: String?            // the one that was opened from search
    @Published var turn = 0                   // counts the answers, each starts at the top
    @Published var nothing = ""               // what was typed when no film matches it
    var sink: CGFloat = 0                     // how far the grid is scrolled
    @Published var problem: String?
    @Published var full = false               // full screen has no window buttons
    // MARK: places. Home, the history and the settings lie on top of one another; the sidebar says where you are.
    enum Place { case home, ask, library, history, settings; var over: Bool { self == .ask || self == .library || self == .history } }   // over: a page that lies over Home and has films of its own
    @Published var place = Place.home { didSet { if place != oldValue { peek = false } } }
    @Published var strip = UserDefaults.standard.object(forKey: "strip") as? Bool ?? true { didSet { if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil { UserDefaults.standard.set(strip, forKey: "strip") } } }
    @Published var peek = false               // the sidebar lies over the page for a moment
    @Published var called: Title?             // a film opened from the history
    @Published var trail: [Title] = []        // the films this one was reached through. The first is the one that was opened out of a place of its own
    @Published var hop = false                // between two films: what belongs to a page is out of the way
    var base: Title? { trail.first ?? open }
    /// Into a film that stands close to this one. Its picture grows out of the strip over the page, and back leads to the film you came from.
    @MainActor func go(on t: Title, _ i: Int, _ r: CGRect) {
        guard let from = open, inside, !hop, t.id != from.id, !trail.contains(where: { $0.id == t.id }) else { return }; hop = true; Perch.shared.hop(t, i, r, self)
        Task { @MainActor in async let l: Void = load(t, sharp: true); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { trail.append(from); open = tiles[t.id]?.title ?? t }; try? await Task.sleep(for: .milliseconds(340)); withAnimation(Motion.travel) { hop = false }; await l }
    }
    @MainActor private func goBack() {
        guard !hop, let t = trail.last else { return }; Preview.shared.quiet = Date().addingTimeInterval(0.8); Perch.shared.door.at = nil; withAnimation(Motion.travel) { hop = true; trail.removeLast(); open = t }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(340)); withAnimation(Motion.travel) { hop = false }; try? await Task.sleep(for: .milliseconds(420)); Perch.shared.trim(trail.count) }
    }
    private(set) var under = Place.home       // what the settings were opened over
    var room = CGSize(width: 1280, height: 780)   // the whole window
    var side: CGFloat { strip ? Sidebar.wide : 0 }
    var inside: Bool { open != nil && place != .settings }   // a film has the whole window, so the sidebar makes room for it
    var shown: Bool { !inside || peek }   // the glass is always there, on the left or at the top. Only a film has the window to itself
    @MainActor func toggleStrip() { if inside { glance(!peek) } else { withAnimation(Motion.travel) { peek = false; strip.toggle() } } }
    /// The bar at the top holds the way up and the rows by name.
    var names: [String] { ["Home"] + rows.map(\.title) }
    @MainActor func show(kind k: Int) { if place != .home || searching || open != nil { home() }; if k == 0 { Hall.shared.up() } else if k <= rows.count { Hall.shared.go(rows[k - 1].id) } }
    /// Everything a person has made.
    @MainActor func find(person n: String) { withAnimation(Motion.travel) { peek = false }; if !searching || open != nil { toggleSearch() }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); guard searching else { return }; query = n } }
    /// The film whose trailer may run: the one you are in, the one that has risen, or the one at the top.
    var stage: Title? { inside ? open : place == .home && !searching && arrived ? eyed ?? (high ? hero.flatMap { news[$0.id] == nil ? $0 : nil } : lone) : nil }
    @MainActor func glance(_ on: Bool) { guard on != peek else { return }; withAnimation(on ? Motion.rise : Motion.sink) { peek = on } }
    /// Settings come up over whatever is there, even a film, and go back down to it. The history closes the film first.
    @MainActor func turn(to p: Place) {
        if p == .settings { Prefs.shared.go() }   // Settings again leads to the top of the page
        guard p != place || p.over && open != nil else { return }; let film = open != nil && p == .settings, from = place
        if !film { if searching { home() } }; under = p == .settings && from.over ? from : .home; if !film { Perch.shared.home(self) }; withAnimation(Motion.travel) { if !film { open = nil }; place = p }
    }
    /// Opens a film over the history. Back leads to the history again.
    @MainActor func call(_ t: Title) { called = t; Task { @MainActor in async let s: Void = load(t, sharp: true); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { open = t }; await s } }
    private var find: Task<Void, Never>?, settle: Task<Void, Never>?, tidy: Task<Void, Never>?, ahead: Task<Void, Never>?, turned: Task<Void, Never>?, loading = Set<String>()
    func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }
    var hero: Title? { marquee.isEmpty ? nil : marquee[wrap(act, marquee.count)] }
    var focus: Title? { eyed ?? hero }

    @MainActor func start() async {
        problem = nil
        let r = await Shelves.rows(Diary.shared.visits)
        guard !r.rows.isEmpty else { problem = Offline.shared.down ? "You\u{2019}re offline" : "Couldn\u{2019}t load titles. Check your internet connection."; return }
        rows = r.rows; marquee = r.lead; await take(Premiere.kept(Diary.shared.visits)); if let h = hero { await load(h, sharp: true) }; look()
        try? await Task.sleep(for: .milliseconds(500)); withAnimation(Motion.travel) { arrived = true }; listen()
        for x in r.rows { if let t = x.like { let near = await Alike.of(t, among: Array(Shelves.pool.values), leaving: Set(Diary.shared.visits.map(\.title.id)), calm: true); if near.count > 6, let k = rows.firstIndex(where: { $0.id == x.id }) { rows[k].titles = [t] + near.prefix(18) } } }   // what truly stands close to what you watched, worked out while the row is still out of sight
    }
    @MainActor func load(_ t: Title, sharp: Bool = false, little: Bool = false) async {
        if let x = tiles[t.id], x.sharp || !sharp { return }; guard loading.insert(t.id + (sharp ? "+" : "")).inserted else { return }; defer { loading.remove(t.id + (sharp ? "+" : "")) }
        async let f = little ? t : Catalog.details(t); async let a = Images.shared.load(t.background ?? t.poster ?? "", sharp ? 1920 : little ? 640 : 960); async let l = Images.shared.load(t.logo ?? (t.id.hasPrefix("tt") ? "https://images.metahub.space/logo/medium/\(t.id)/img" : ""), 800)
        let (art, logo) = await (a, l), dark = logo?.isDark ?? false; if tiles[t.id] == nil { tiles[t.id] = Tile(title: t, art: art, logo: logo, dark: dark) }   // the picture never waits for the text
        if little { return }; let full = await f; if let x = tiles[t.id], x.sharp, !sharp { return }
        let glow = sharp ? await Task.detached(priority: .userInitiated) { art?.glow }.value : nil; tiles[t.id] = Tile(title: full, art: art, logo: logo, dark: dark, sharp: sharp, glow: glow)
    }
    /// Loads the films at the top and the ones search opens with, and forgets the rest.
    @MainActor func look() {
        let n = marquee.count; guard n > 0 else { return }; let now = [0, 1, -1].map { marquee[wrap(act + $0, n)] }, next = seats().map(\.title)
        let keep = Set((now + next + rows.filter { $0.look == .single }.flatMap(\.titles) + flow.map(\.title) + [guest, called, open, eyed].compactMap { $0 } + trail + Perch.shared.cards.map(\.title)).map(\.id)), old = tiles.keys.filter { !keep.contains($0) }; if !old.isEmpty { var t = tiles; for k in old { t[k] = nil }; tiles = t }
        ahead?.cancel(); ahead = Task { @MainActor in for t in now { guard !Task.isCancelled else { return }; await load(t, sharp: true) }; try? await Task.sleep(for: .milliseconds(900)); for t in next where tiles[t.id] == nil { guard !Task.isCancelled else { return }; await load(t, little: true) } }
    }
    @MainActor private func drop(_ t: Title) { if t != called, t != guest, !marquee.contains(t), !rows.contains(where: { $0.look == .single && $0.titles.first == t }), !flow.contains(where: { $0.title.id == t.id }) { tiles[t.id] = nil } }
    /// The next film at the top.
    @MainActor func turn(by d: Int) { guard d != 0, open == nil, marquee.count > 1 else { return }; withAnimation(Motion.travel) { act += d }
        // the one you see is there already: what comes after it, and what can go, waits until the slide has come to rest
        turned?.cancel(); guard tiles[marquee[wrap(act, marquee.count)].id]?.sharp == true else { return look() }; turned = Task { @MainActor in try? await Task.sleep(for: .milliseconds(750)); guard !Task.isCancelled else { return }; look() } }
    /// The arrow keys: along the row you are in, and from row to row.
    @MainActor func move(_ dx: Int, _ dy: Int) {
        guard open == nil, place == .home, !rows.isEmpty else { return }; if dx != 0 { return high ? turn(by: dx) : Hall.shared.walk(dx, self) }
        let to = high ? (dy > 0 ? 0 : -1) : Hall.shared.mark.row + dy; if to < 0 { Hall.shared.up() } else if to < rows.count { Hall.shared.go(rows[to].id) }
    }
    @MainActor func enter() { if let c = Perch.shared.top, c.up { raise(c.title, from: c.seat) } else if high, let h = hero { raise(h, from: nil) } }
    /// Opens a film out of its row, or out of the top of Home. The same picture grows until it fills the window, and goes back to where it came from.
    @MainActor func raise(_ t: Title, from s: Hall.Seat?, veil: CGImage? = nil) {
        guard open == nil, place == .home, !searching else { return }; let c = Perch.shared.ready(t, s, self, veil: veil); if tiles[t.id]?.sharp != true, let x = c.tile { tiles[t.id] = x }; let full = tiles[t.id]?.title ?? t
        Task { @MainActor in async let l: Void = learn(t); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { open = full; Perch.shared.opened() }; eyed = nil; await l }
    }
    /// Picture and words of a film, whichever of them is still missing.
    @MainActor private func learn(_ t: Title) async { await load(t, sharp: true); if (tiles[t.id]?.title.description ?? "").isEmpty { let f = await Catalog.details(t); tiles[t.id]?.title = f } }
    /// A new row right below this one, with what stands closest to a film. As often as you like.
    @MainActor func grow(_ t: Title, below r: String?) {
        let id = "Like \(t.name)"; Perch.shared.lower(); if rows.contains(where: { $0.id == id }) { return Hall.shared.go(id) }
        Task { @MainActor in let near = await Alike.of(t, among: Array(Shelves.pool.values), leaving: []); guard near.count > 3, !rows.contains(where: { $0.id == id }) else { return }
            withAnimation(Motion.travel) { rows.insert(Row(id: id, titles: [t] + near.prefix(18), look: .near, like: t), at: (rows.firstIndex { $0.id == r } ?? -1) + 1) }; try? await Task.sleep(for: .milliseconds(60)); Hall.shared.go(id) }
    }
    /// A film in search grows from its seat until it fills the window.
    @MainActor func enter(_ p: Drift) { guard searching, open == nil, !p.gone else { return }; flying = p.id; guest = p.title; Task { @MainActor in await load(p.title, sharp: true) }; withAnimation(Motion.travel) { open = p.title } }
    @MainActor func enter(found t: Title) { if let p = flow.first(where: { $0.title.id == t.id && !$0.gone }) { return enter(p) }; let p = Drift(id: "s/" + t.id, title: t, park: 1); flow.append(p); Task { @MainActor in try? await Task.sleep(for: .milliseconds(20)); enter(p) } }
    @MainActor func home() {
        find?.cancel(); query = ""; if open != nil { Perch.shared.home(self) }; under = .home; withAnimation(Motion.travel) { open = nil; place = .home; searching = false; spread = false; launching = false; nothing = "" }
        settle?.cancel(); guard !flow.isEmpty else { return }
        settle = Task { @MainActor in try? await Task.sleep(for: .milliseconds(1100)); guard !Task.isCancelled, !spread else { return }; flow = []; found = false; flying = nil; results = []; guest = nil; look() }   // home again, and the films of the search are let go
    }
    /// The films search opens with: the first of every row, then the second, so there is something of everything.
    @MainActor private func seats() -> [Drift] {
        let n = Flow.count(room.width), c = Flow.cell(CGSize(width: max(200, room.width - side), height: room.height), room.width), many = n * max(3, Int(((room.height - Flow.top) / (c.height + Flow.gap)).rounded(.up))); var used = Set<String>(), out: [Title] = []
        for i in 0..<30 { for r in rows where out.count < many && i < r.titles.count { let t = r.titles[i]; if !(t.background ?? "").isEmpty, used.insert(t.id).inserted { out.append(t) } } }
        return out.enumerated().map { Drift(id: "h/" + $1.id, title: $1, seat: $0) }
    }
    /// They wait below the window. A film you search from is the first of them, and shrinks into its place.
    @MainActor private func gather() {
        guard flow.isEmpty else { return }; var all = seats()
        if place == .home, let t = open { all.removeAll { $0.title.id == t.id }; if !all.isEmpty { all.removeLast() }; all.insert(Drift(id: "h/" + t.id, title: t, start: CGRect(x: -side, y: 0, width: room.width, height: room.height)), at: 0); for k in all.indices { all[k].seat = k }; launching = true; Perch.shared.clear() } else { Perch.shared.lower() }
        flow = all; for p in all where tiles[p.title.id] == nil { let t = p.title; Task { @MainActor in await load(t, little: true) } }
    }
    @MainActor func back() { if place == .settings { withAnimation(Motion.travel) { place = under } } else if place.over, open == nil { withAnimation(Motion.travel) { place = .home } } else if open != nil { if !trail.isEmpty { return goBack() }; if !searching { Perch.shared.home(self) }; withAnimation(Motion.travel) { open = nil } } else if searching { home() } }
    @MainActor func toggleSearch() {
        if place != .home { under = .home; withAnimation(Motion.travel) { place = .home; if called == base { open = nil } }; if searching { return } }
        if searching { return open == nil ? home() : withAnimation(Motion.travel) { open = nil } }; settle?.cancel(); results = []; found = false; nothing = ""; sink = flow.isEmpty ? 0 : sink; if flow.isEmpty { gather() }
        withAnimation(Motion.travel) { open = nil; searching = true }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(20)); guard searching else { return }; withAnimation(Motion.travel) { spread = true; launching = false } }   // first they stand exactly where they were, then they move
    }
    @MainActor func queryChanged() {
        let q = query.trimmingCharacters(in: .whitespaces); guard searching else { return }
        find?.cancel(); guard q.count > 1 else { nothing = ""; guard found else { return }; withAnimation(Motion.travel) { found = false }; return clean() }
        find = Task { @MainActor in try? await Task.sleep(for: .milliseconds(180)); guard !Task.isCancelled, let r = try? await Shelves.search(q), !Task.isCancelled else { return }; var seen = Set<String>(); let new = Array(r.filter { seen.insert($0.id).inserted }.prefix(60))
            guard !new.isEmpty else { withAnimation(Motion.travel) { nothing = q }; return }; await bring(new)
            let made = await Tmdb.person(q, Shelves.pool); guard made.count > 2, !Task.isCancelled, searching else { return }; let have = Set(made.map(\.id)), all = Array((made + new.filter { !have.contains($0.id) }).prefix(60)); if all.map(\.id) != new.map(\.id) { await bring(all) } }   // a person: everything they made, the best known first
    }
    /// Return on more than a name: Velvet is asked.
    @MainActor func consult() { let q = query.trimmingCharacters(in: .whitespaces); guard searching, open == nil, q.count > 1, Usher.wish(q) || !nothing.isEmpty else { return }; find?.cancel(); Usher.shared.fresh(); ask(about: nil, q) }
    /// Talks with Velvet: about a film, or with something that is already said.
    @MainActor func ask(about t: Title? = nil, _ q: String = "") { let u = Usher.shared; u.open = { [weak self] t in guard let self, self.place == .ask, self.open == nil else { return }; self.call(t) }; turn(to: .ask); u.call(about: t, q) }
    /// Films take their places in the grid, and those that were there move on.
    @MainActor private func bring(_ new: [Title]) async {
            for t in new.prefix(16) { Task { @MainActor in await load(t, little: true) } }
            let began = Date(); while -began.timeIntervalSinceNow < 0.45, !new.prefix(12).allSatisfy({ tiles[$0.id]?.art != nil }) { try? await Task.sleep(for: .milliseconds(15)) }   // they come with their pictures
            guard !Task.isCancelled, searching else { return }; var to: [String: Int] = [:]
            for (i, t) in new.enumerated() { if let k = flow.firstIndex(where: { $0.title.id == t.id && to[$0.id] == nil }) { to[flow[k].id] = i } else { to["s/" + t.id] = i; flow.append(Drift(id: "s/" + t.id, title: t, park: i)) } }
            try? await Task.sleep(for: .milliseconds(20)); guard !Task.isCancelled, searching else { return }; var f = flow
            for k in f.indices { let i = to[f[k].id]; if i == nil, f[k].seat == nil { f[k].park = f[k].place ?? f[k].park; f[k].gone = true } else { f[k].gone = false }; f[k].place = i }
            turn += 1; withAnimation(Motion.travel) { results = new; found = true; nothing = ""; flow = f }; clean()
            try? await Task.sleep(for: .milliseconds(1000)); for t in new.dropFirst(16) { guard !Task.isCancelled, searching else { return }; await load(t, little: true) }
    }
    /// Films that have left the picture are let go.
    @MainActor private func clean() { tidy?.cancel(); tidy = Task { @MainActor in try? await Task.sleep(for: .milliseconds(1000)); guard !Task.isCancelled, spread else { return }; let out = flow.filter { $0.gone || !found && $0.seat == nil && $0.id != flying }; guard !out.isEmpty else { return }; flow.removeAll { p in out.contains { $0.id == p.id } }; if !found { results = [] }; out.map(\.title).forEach(drop) } }
    /// Home scrolls as any page on the Mac does. A film that has risen goes back into its row at the first touch.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        if place == .history, open == nil { return Past.hand.scroll(e) }
        if open == nil, place == .home, Perch.shared.up { Perch.shared.lower() }; return false
    }
}
