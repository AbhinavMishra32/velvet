import SwiftUI
import ImageIO

struct Title: Decodable, Identifiable, Hashable {
    let id: String, type: String, name: String
    var poster: String?, background: String?, logo: String?, description: String?, releaseInfo: String?, imdbRating: String?, runtime: String?, genres: [String]?
    var facts: String { [releaseInfo, runtime, genres?.prefix(2).joined(separator: ", "), (imdbRating ?? "").isEmpty ? nil : "IMDb \(imdbRating!)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "   ") }
}
struct Row: Identifiable { let id: String, titles: [Title] }

/// Stremio's public catalogue. Needs no account.
enum Catalog {
    private struct Page: Decodable { let metas: [Title]? }
    static func load(_ path: String) async throws -> [Title] {
        let (d, _) = try await URLSession.shared.data(from: URL(string: "https://v3-cinemeta.strem.io/catalog/\(path).json")!)
        var seen = Set<String>(); return (try JSONDecoder().decode(Page.self, from: d).metas ?? []).filter { seen.insert($0.id).inserted }
    }
    private struct One: Decodable { let meta: Title? }
    static func details(_ t: Title) async -> Title {
        guard (t.description ?? "").isEmpty, let u = URL(string: "https://v3-cinemeta.strem.io/meta/\(t.type)/\(t.id).json"), let (d, _) = try? await URLSession.shared.data(from: u) else { return t }
        return (try? JSONDecoder().decode(One.self, from: d))?.meta ?? t
    }
    static func search(_ q: String) async throws -> [Title] {
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~"); let s = q.addingPercentEncoding(withAllowedCharacters: ok)!
        async let m = load("movie/top/search=\(s)"); async let t = load("series/top/search=\(s)")
        let (a, b) = try await (m, t); return (0..<max(a.count, b.count)).flatMap { i in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap { $0 } }
    }
}

/// Decodes images at the size they are shown and keeps at most 96 MB of them.
final class Images {
    static let shared = Images(); private let cache = NSCache<NSString, CGImage>()
    init() { cache.totalCostLimit = 96 << 20 }
    func ready(_ url: String, _ px: Int) -> CGImage? { cache.object(forKey: "\(px)|\(url)" as NSString) }
    func load(_ url: String, _ px: Int) async -> CGImage? {
        if let i = ready(url, px) { return i }
        guard let u = URL(string: url), let (d, _) = try? await URLSession.shared.data(from: u), !Task.isCancelled else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) }.value
        if let image { cache.setObject(image, forKey: "\(px)|\(url)" as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }
}
final class ImageBox: ObservableObject {
    @Published var image: CGImage?; private var key = ""
    @MainActor func load(_ url: String?, _ px: Int, clear: Bool) async {
        guard let url, !url.isEmpty else { image = nil; return }; guard key != url else { return }; key = url
        if let i = Images.shared.ready(url, px) { image = i; return }; if clear { image = nil }
        let i = await Images.shared.load(url, px); if key == url, !Task.isCancelled { image = i } else if key == url { key = "" }
    }
}

/// Every motion in the app uses these springs.
enum Motion {
    static let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    static let travel: Animation? = calm ? nil : .spring(response: 0.62, dampingFraction: 0.92)
    static let small: Animation? = calm ? nil : .spring(response: 0.36, dampingFraction: 0.8)
}

extension CGImage {
    /// True for artwork that is almost black, which can't be read on the dark page.
    var isDark: Bool {
        var px = [UInt8](repeating: 0, count: 48 * 24 * 4)
        guard let c = CGContext(data: &px, width: 48, height: 24, bitsPerComponent: 8, bytesPerRow: 48 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(self, in: CGRect(x: 0, y: 0, width: 48, height: 24)); var light = 0, solid = 0
        for i in stride(from: 0, to: px.count, by: 4) { light += max(Int(px[i]), Int(px[i + 1]), Int(px[i + 2])); solid += Int(px[i + 3]) }
        return solid > 0 && Double(light) / Double(solid) < 0.22
    }
}
/// Everything a film shows on the wall.
struct Tile { var title: Title, art: CGImage?, logo: CGImage?, dark = false, sharp = false }

/// Home is one wall of films seen through a camera. Sideways is more of the same kind, up and down are other kinds, and opening a film flies into it.
final class Browser: ObservableObject {
    static let near: CGFloat = 0.64, far: CGFloat = 0.27
    @Published var rows: [Row] = []
    @Published var row = 0                    // counts on without end; the wall repeats in both directions
    @Published var cols: [Int] = []           // where each row was left
    @Published var zoom = Browser.near
    @Published var pan = CGSize.zero          // follows the fingers
    @Published var tiles: [String: Tile] = [:]
    @Published var arrived = false
    @Published var open: Title?
    @Published var guest: Title?              // a film opened from search
    @Published var searching = false
    @Published var query = ""
    @Published var results: [Title] = []
    @Published var problem: String?
    @Published var full = false               // full screen has no window buttons
    var size = CGSize(width: 1280, height: 780)
    private var find: Task<Void, Never>?, loading = Set<String>(), axis = 0, sum = CGSize.zero, speed: CGFloat = 0, grabbed = false, notch = Date.distantPast
    func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }
    func kind(_ r: Int) -> Int { wrap(r, max(rows.count, 1)) }
    func film(_ r: Int, _ c: Int) -> Title { let t = rows[kind(r)].titles; return t[wrap(c, t.count)] }
    var focus: Title? { rows.isEmpty ? nil : film(row, cols[kind(row)]) }

    @MainActor func start() async {
        problem = nil
        do {
            async let a = Catalog.load("movie/top"); async let b = Catalog.load("series/top"); async let c = Catalog.load("movie/imdbRating"); async let d = Catalog.load("series/imdbRating")
            let r = try await [Row(id: "Popular Films", titles: Array(a.prefix(30))), Row(id: "Popular Series", titles: Array(b.prefix(30))), Row(id: "Top Rated Films", titles: Array(c.prefix(30))), Row(id: "Top Rated Series", titles: Array(d.prefix(30)))].filter { !$0.titles.isEmpty }
            guard !r.isEmpty else { problem = "No titles were found."; return }
            cols = r.map { min(1, $0.titles.count - 1) }; rows = r; await load(focus!, sharp: true); look()
            try? await Task.sleep(for: .milliseconds(500)); withAnimation(Motion.travel) { arrived = true }
        } catch { problem = "Couldn't load titles. Check your internet connection." }
    }
    @MainActor func load(_ t: Title, sharp: Bool = false) async {
        if let x = tiles[t.id], x.sharp || !sharp { return }; guard loading.insert(t.id + (sharp ? "+" : "")).inserted else { return }; defer { loading.remove(t.id + (sharp ? "+" : "")) }
        async let f = Catalog.details(t); async let a = Images.shared.load(t.background ?? "", sharp ? 1920 : 960); async let l = Images.shared.load(t.logo ?? "", 800)
        let (full, art, logo) = await (f, a, l); if let x = tiles[t.id], x.sharp, !sharp { return }
        tiles[t.id] = Tile(title: full, art: art, logo: logo, dark: logo?.isDark ?? false, sharp: sharp)
    }
    /// Loads what the camera can see, and forgets what is far away.
    @MainActor private func look() {
        guard let f = focus else { return }; let wide = zoom < 0.4 ? 3 : 2, tall = zoom < 0.4 ? 3 : 1; var keep = Set([f.id, guest?.id ?? ""])
        for r in (row - tall)...(row + tall) { let at = cols[kind(r)]; for c in (at - wide)...(at + wide) { let t = film(r, c); keep.insert(t.id); Task { @MainActor in await load(t) } } }
        for k in tiles.keys where !keep.contains(k) { tiles[k] = nil }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); if focus == f { await load(f, sharp: true) } }
    }
    @MainActor func go(_ r: Int, _ c: Int, near: Bool = false) {
        guard !rows.isEmpty else { return }
        withAnimation(Motion.travel) { row = r; cols[kind(r)] = c; pan = .zero; if near { zoom = Self.near } }; look()
    }
    @MainActor func move(_ dx: Int, _ dy: Int) { guard open == nil, !rows.isEmpty else { return }; go(row + dy, cols[kind(row + dy)] + dx) }
    @MainActor func tap(_ r: Int, _ c: Int) { guard open == nil else { return }; if r == row, c == cols[kind(r)], zoom > 0.4 { enter() } else { go(r, c, near: true) } }
    @MainActor func enter() { guard let f = focus, open == nil else { return }; withAnimation(Motion.travel) { pan = .zero; zoom = Self.near; open = f } }
    @MainActor func enter(found t: Title) { Task { @MainActor in guest = t; await load(t, sharp: true); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { open = t } } }
    @MainActor func visit(_ id: String) { if open != nil || searching { home() }; if let k = rows.firstIndex(where: { $0.id == id }) { let r = (row - 1...row + 2).first { kind($0) == k } ?? k; go(r, cols[k], near: true) } }   // the shortest way there
    @MainActor func home() { find?.cancel(); query = ""; withAnimation(Motion.travel) { open = nil; searching = false; pan = .zero } }
    @MainActor func back() { if open != nil { withAnimation(Motion.travel) { open = nil } } else if searching { home() } else if zoom < 0.4 { withAnimation(Motion.travel) { zoom = Self.near } } }
    @MainActor func toggleSearch() { if searching, open == nil { home() } else { if !searching { results = [] }; withAnimation(Motion.travel) { open = nil; searching = true } } }
    @MainActor func queryChanged() {
        find?.cancel(); let q = query.trimmingCharacters(in: .whitespaces); guard searching else { return }; guard q.count > 1 else { withAnimation(Motion.travel) { results = [] }; return }
        find = Task { @MainActor in try? await Task.sleep(for: .milliseconds(220)); guard !Task.isCancelled, let r = try? await Catalog.search(q), !Task.isCancelled else { return }; withAnimation(Motion.travel) { results = r } }
    }
    // MARK: camera
    @MainActor func pinch(_ m: CGFloat, from z: CGFloat) { guard open == nil, !searching else { return }; zoom = min(max(z * m, 0.2), 0.95) }
    @MainActor func pinched() { guard open == nil, !searching else { return }; if zoom > 0.78 { enter() } else { withAnimation(Motion.travel) { zoom = zoom > 0.44 ? Self.near : Self.far }; look() } }
    /// The wall moves with the fingers along one axis, then glides to the nearest film.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        guard open == nil, !searching, !rows.isEmpty else { return false }
        if e.phase.isEmpty, e.momentumPhase.isEmpty {   // a mouse wheel turns in steps
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? (e.scrollingDeltaX, 0.0) : (0.0, e.scrollingDeltaY); guard abs(d.0) + abs(d.1) > 0.3, -notch.timeIntervalSinceNow > 0.22 else { return true }; notch = Date(); move(d.0 == 0 ? 0 : d.0 < 0 ? 1 : -1, d.1 == 0 ? 0 : d.1 < 0 ? 1 : -1); return true }
        if !e.momentumPhase.isEmpty { return true }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) { axis = 0; sum = .zero; speed = 0; grabbed = true }
        guard grabbed else { return true }; sum.width += e.scrollingDeltaX; sum.height += e.scrollingDeltaY
        if axis == 0, max(abs(sum.width), abs(sum.height)) > 6 { axis = abs(sum.width) > abs(sum.height) ? 1 : 2 }
        let side = axis == 1, cell = (side ? size.width : size.height) * zoom, at = side ? cols[kind(row)] : row
        if axis > 0, e.phase.contains(.changed) { let d = side ? e.scrollingDeltaX : e.scrollingDeltaY; speed = speed * 0.6 + d * 0.4; if side { pan.width += d * 1.3 } else { pan.height += d * 1.3 } }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { grabbed = false; guard axis > 0 else { return true }
            let n = Int((-((side ? pan.width : pan.height) + speed * 14) / cell).rounded()), to = at + min(max(n, -4), 4); side ? go(row, to) : go(to, cols[kind(to)]) }
        return true
    }
}
