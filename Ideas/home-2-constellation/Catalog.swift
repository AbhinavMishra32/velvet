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
    /// True for artwork that is dark all over, which can't be read on a picture. A dark logo with a bright part, like a glowing ring, keeps its colours.
    var isDark: Bool {
        var px = [UInt8](repeating: 0, count: 48 * 24 * 4)
        guard let c = CGContext(data: &px, width: 48, height: 24, bitsPerComponent: 8, bytesPerRow: 48 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(self, in: CGRect(x: 0, y: 0, width: 48, height: 24)); var light = 0.0, solid = 0.0, bright = 0.0
        for i in stride(from: 0, to: px.count, by: 4) { let l = 0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2]), a = Double(px[i + 3]); light += l; solid += a; if l > a * 0.5 { bright += a } }
        return solid > 0 && light / solid < 0.36 && bright / solid < 0.05
    }
}
/// Everything a film shows on the wall.
struct Tile { var title: Title, art: CGImage?, logo: CGImage?, dark = false, sharp = false }
/// A film in the constellation. Seat -1 is the middle; `out` waits beyond the window's edge.
struct Star: Identifiable { let title: Title; var seat: Int, out = false; var id: String { title.id } }
extension Title {
    var year: Double { Double((releaseInfo ?? "").prefix(4)) ?? 2015 }
    /// How alike two films are: shared genres first, then kind, era and rating.
    func likeness(_ o: Title) -> Double {
        let a = Set(genres ?? []), b = Set(o.genres ?? []), all = a.union(b).count
        return (all == 0 ? 0 : 3 * Double(a.intersection(b).count) / Double(all)) + (type == o.type ? 0.5 : 0) + 0.7 * exp(-abs(year - o.year) / 12) + 0.08 * (Double(o.imdbRating ?? "") ?? 6)
    }
}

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
    @Published var mode = UserDefaults.standard.string(forKey: "home") ?? "stars" { didSet { UserDefaults.standard.set(mode, forKey: "home") } }
    @Published var stars: [Star] = []
    /// Where films float around the middle one: x and y as parts of the window, then width. Nearest and largest first.
    static let seats: [(x: CGFloat, y: CGFloat, w: CGFloat)] = [(0.150, 0.400, 0.200), (0.850, 0.550, 0.200), (0.335, 0.178, 0.165), (0.665, 0.815, 0.165), (0.605, 0.165, 0.140), (0.395, 0.820, 0.140), (0.160, 0.665, 0.150), (0.840, 0.285, 0.150), (0.110, 0.180, 0.115), (0.890, 0.810, 0.115), (0.190, 0.880, 0.100), (0.810, 0.110, 0.095), (0.000, 0.560, 0.085), (1.000, 0.415, 0.085)]
    private var seen: [String] = [], sweep: Task<Void, Never>?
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
    var focus: Title? { if mode == "stars" { return stars.first { $0.seat == -1 && !$0.out }?.title }; return rows.isEmpty ? nil : film(row, cols[kind(row)]) }

    @MainActor func start() async {
        problem = nil
        do {
            async let a = Catalog.load("movie/top"); async let b = Catalog.load("series/top"); async let c = Catalog.load("movie/imdbRating"); async let d = Catalog.load("series/imdbRating")
            let r = try await [Row(id: "Popular Films", titles: Array(a.prefix(30))), Row(id: "Popular Series", titles: Array(b.prefix(30))), Row(id: "Top Rated Films", titles: Array(c.prefix(30))), Row(id: "Top Rated Series", titles: Array(d.prefix(30)))].filter { !$0.titles.isEmpty }
            guard !r.isEmpty else { problem = "No titles were found."; return }
            cols = r.map { min(1, $0.titles.count - 1) }; rows = r; await load(film(0, cols[0]), sharp: true); if mode == "stars" { gather(film(0, cols[0])) } else { look() }
            try? await Task.sleep(for: .milliseconds(500)); withAnimation(Motion.travel) { arrived = true }
        } catch { problem = "Couldn't load titles. Check your internet connection." }
    }
    @MainActor func load(_ t: Title, sharp: Bool = false) async {
        if let x = tiles[t.id], x.sharp || !sharp { return }; guard loading.insert(t.id + (sharp ? "+" : "")).inserted else { return }; defer { loading.remove(t.id + (sharp ? "+" : "")) }
        async let f = Catalog.details(t); async let a = Images.shared.load(t.background ?? "", sharp ? 1920 : 960); async let l = Images.shared.load(t.logo ?? "", 800)
        let (art, logo) = await (a, l), dark = logo?.isDark ?? false; if tiles[t.id] == nil { tiles[t.id] = Tile(title: t, art: art, logo: logo, dark: dark) }   // the picture never waits for the text
        let full = await f; if let x = tiles[t.id], x.sharp, !sharp { return }
        tiles[t.id] = Tile(title: full, art: art, logo: logo, dark: dark, sharp: sharp)
    }
    /// Loads what the camera can see, and forgets what is far away.
    @MainActor private func look() {
        guard let f = focus else { return }; let wide = zoom < 0.4 ? 3 : 2, tall = zoom < 0.4 ? 3 : 1; var keep = Set([f.id, guest?.id ?? ""])
        for r in (row - tall)...(row + tall) { let at = cols[kind(r)]; for c in (at - wide)...(at + wide) { let t = film(r, c); keep.insert(t.id); Task { @MainActor in await load(t) } } }
        for k in tiles.keys where !keep.contains(k) { tiles[k] = nil }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); if focus == f { await load(f, sharp: true) } }
    }
    // MARK: constellation
    /// Brings a film to the middle and lets its closest relatives settle around it. The film you came from stays, on the opposite side.
    @MainActor func gather(_ t: Title) {
        guard open == nil || stars.isEmpty else { return }; let old = focus, from = stars.first { $0.id == t.id && !$0.out }?.seat ?? -1
        if !rows.isEmpty, !rows[kind(row)].titles.contains(t), let k = rows.firstIndex(where: { $0.titles.contains(t) }) { withAnimation(Motion.travel) { row = k } }   // the glass at the top follows
        seen.removeAll { $0 == t.id }; seen.append(t.id); if seen.count > 12 { seen.removeFirst() }
        var pool: [String: Title] = [:]; for r in rows { for x in r.titles where x.id != t.id { pool[x.id] = x } }; for s in stars where s.id != t.id && pool[s.id] == nil { pool[s.id] = s.title }
        let n = Self.seats.count; var kin = pool.values.sorted { (a, b) in let x = t.likeness(a) - (seen.contains(a.id) ? 0.6 : 0), y = t.likeness(b) - (seen.contains(b.id) ? 0.6 : 0); return x == y ? a.id < b.id : x > y }
        if let old, old.id != t.id { kin.removeAll { $0.id == old.id }; kin.insert(old, at: 0) }; kin = Array(kin.prefix(n))
        var seat: [String: Int] = [:], free = Set(0..<n)
        if let old, old.id != t.id { var home = 0; if from >= 0 { let a = Self.seats[from]; home = (0..<8).min { hypot(Self.seats[$0].x - (1 - a.x), Self.seats[$0].y - (1 - a.y)) < hypot(Self.seats[$1].x - (1 - a.x), Self.seats[$1].y - (1 - a.y)) }! }; seat[old.id] = home; free.remove(home) }
        for s in stars where !s.out && s.seat >= 0 && free.contains(s.seat) && s.id != t.id && kin.contains(where: { $0.id == s.id }) { seat[s.id] = s.seat; free.remove(s.seat) }   // films that still belong stay where they are
        for k in kin where seat[k.id] == nil { let i = free.min()!; seat[k.id] = i; free.remove(i) }
        let wanted = [t] + kin; for w in wanted where !stars.contains(where: { $0.id == w.id }) { stars.append(Star(title: w, seat: w.id == t.id ? 0 : seat[w.id]!, out: true)) }
        for w in wanted { Task { @MainActor in await load(w) } }
        sweep?.cancel(); sweep = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { pan = .zero; for i in stars.indices { if stars[i].id == t.id { stars[i].seat = -1; stars[i].out = false } else if let s = seat[stars[i].id] { stars[i].seat = s; stars[i].out = false } else { stars[i].out = true; if stars[i].seat < 0 { stars[i].seat = 0 } } } }
            try? await Task.sleep(for: .milliseconds(420)); if !Task.isCancelled { await load(t, sharp: true) }
            try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { stars.removeAll { $0.out }; let keep = Set(stars.map(\.id) + [guest?.id ?? ""]); for k in tiles.keys where !keep.contains(k) { tiles[k] = nil } }
        }
    }
    /// The film that lies most directly in a direction.
    @MainActor func reach(_ dx: CGFloat, _ dy: CGFloat) {
        let l = max(hypot(dx, dy), 0.001); func fit(_ s: Star) -> CGFloat { let p = Self.seats[s.seat], x = (p.x - 0.5) * size.width, y = (p.y - 0.48) * size.height, d = max(hypot(x, y), 1); return (x * dx + y * dy) / (d * l) - d / size.width * 0.25 }
        if let s = stars.filter({ $0.seat >= 0 && !$0.out }).max(by: { fit($0) < fit($1) }) { gather(s.title) }
    }
    @MainActor func choose(_ m: String) { guard m != mode, let f = focus else { mode = m; return }; mode = m; zoom = Self.near; pan = .zero
        if m == "stars" { stars = []; gather(f) } else { for k in rows.indices { if let c = rows[k].titles.firstIndex(of: f) { row = k; cols[k] = c; break } }; look() } }
    @MainActor func go(_ r: Int, _ c: Int, near: Bool = false) {
        guard !rows.isEmpty else { return }
        withAnimation(Motion.travel) { row = r; cols[kind(r)] = c; pan = .zero; if near { zoom = Self.near } }; look()
    }
    @MainActor func move(_ dx: Int, _ dy: Int) { guard open == nil, !rows.isEmpty else { return }; if mode == "stars" { return reach(CGFloat(dx), CGFloat(dy)) }; go(row + dy, cols[kind(row + dy)] + dx) }
    @MainActor func tap(_ r: Int, _ c: Int) { guard open == nil else { return }; if r == row, c == cols[kind(r)], zoom > 0.4 { enter() } else { go(r, c, near: true) } }
    @MainActor func enter() { guard let f = focus, open == nil else { return }; withAnimation(Motion.travel) { pan = .zero; zoom = Self.near; open = f } }
    @MainActor func enter(found t: Title) { Task { @MainActor in guest = t; await load(t, sharp: true); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { open = t } } }
    @MainActor func visit(_ id: String) { if open != nil || searching { home() }; if let k = rows.firstIndex(where: { $0.id == id }) { if mode == "stars" { row = k; gather(film(k, cols[k])); return }; let r = (row - 1...row + 2).first { kind($0) == k } ?? k; go(r, cols[k], near: true) } }   // the shortest way there
    @MainActor func home() { find?.cancel(); query = ""; withAnimation(Motion.travel) { open = nil; searching = false; pan = .zero } }
    @MainActor func back() { if open != nil { withAnimation(Motion.travel) { open = nil } } else if searching { home() } else if zoom < 0.4 { withAnimation(Motion.travel) { zoom = Self.near } } }
    @MainActor func toggleSearch() { if searching, open == nil { home() } else { if !searching { results = [] }; withAnimation(Motion.travel) { open = nil; searching = true } } }
    @MainActor func queryChanged() {
        find?.cancel(); let q = query.trimmingCharacters(in: .whitespaces); guard searching else { return }; guard q.count > 1 else { withAnimation(Motion.travel) { results = [] }; return }
        find = Task { @MainActor in try? await Task.sleep(for: .milliseconds(220)); guard !Task.isCancelled, let r = try? await Catalog.search(q), !Task.isCancelled else { return }; withAnimation(Motion.travel) { results = r } }
    }
    // MARK: camera
    @MainActor func pinch(_ m: CGFloat, from z: CGFloat) { guard open == nil, !searching else { return }; zoom = min(max(z * m, mode == "stars" ? 0.6 : 0.2), 0.95) }
    @MainActor func pinched() { guard open == nil, !searching else { return }; if zoom > 0.78 { enter() } else { withAnimation(Motion.travel) { zoom = zoom > 0.44 || mode == "stars" ? Self.near : Self.far }; if mode != "stars" { look() } } }
    /// The wall moves with the fingers along one axis, then glides to the nearest film.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        guard open == nil, !searching, !rows.isEmpty else { return false }
        if e.phase.isEmpty, e.momentumPhase.isEmpty {   // a mouse wheel turns in steps
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? (e.scrollingDeltaX, 0.0) : (0.0, e.scrollingDeltaY); guard abs(d.0) + abs(d.1) > 0.3, -notch.timeIntervalSinceNow > 0.22 else { return true }; notch = Date(); move(d.0 == 0 ? 0 : d.0 < 0 ? 1 : -1, d.1 == 0 ? 0 : d.1 < 0 ? 1 : -1); return true }
        if !e.momentumPhase.isEmpty { return true }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) { axis = 0; sum = .zero; speed = 0; grabbed = true }
        guard grabbed else { return true }; sum.width += e.scrollingDeltaX; sum.height += e.scrollingDeltaY
        if mode == "stars" {   // drag the whole sky; let go and the film you were heading for arrives
            if e.phase.contains(.changed) { pan.width += e.scrollingDeltaX; pan.height += e.scrollingDeltaY; speed = 1 }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) { grabbed = false; if hypot(pan.width, pan.height) > 50 { reach(-pan.width, -pan.height) } else { withAnimation(Motion.travel) { pan = .zero } } }
            return true }
        if axis == 0, max(abs(sum.width), abs(sum.height)) > 6 { axis = abs(sum.width) > abs(sum.height) ? 1 : 2 }
        let side = axis == 1, cell = (side ? size.width : size.height) * zoom, at = side ? cols[kind(row)] : row
        if axis > 0, e.phase.contains(.changed) { let d = side ? e.scrollingDeltaX : e.scrollingDeltaY; speed = speed * 0.6 + d * 0.4; if side { pan.width += d * 1.3 } else { pan.height += d * 1.3 } }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { grabbed = false; guard axis > 0 else { return true }
            let n = Int((-((side ? pan.width : pan.height) + speed * 14) / cell).rounded()), to = at + min(max(n, -4), 4); side ? go(row, to) : go(to, cols[kind(to)]) }
        return true
    }
}
