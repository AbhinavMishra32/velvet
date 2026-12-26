import SwiftUI
import ImageIO

struct Title: Codable, Identifiable, Hashable {
    let id: String, type: String, name: String
    var poster: String?, background: String?, logo: String?, description: String?, releaseInfo: String?, imdbRating: String?, runtime: String?, genres: [String]?, released: String?
    var facts: String { [releaseInfo, runtime, genres?.prefix(2).joined(separator: ", "), (imdbRating ?? "").isEmpty ? nil : "IMDb \(imdbRating!)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "   ") }
}
extension Title {
    /// "Film · Action · Adventure", and below the story "2021 · 2h 35m · IMDb 8.0".
    var kind: String { ([type == "series" ? "TV Show" : "Film"] + (genres ?? []).prefix(2)).joined(separator: " · ") }
    var when: String { [releaseInfo.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "–-")) }, runtime.map(Page.long), (imdbRating ?? "").isEmpty ? nil : "IMDb \(imdbRating!)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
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
    func forget(_ urls: [String?], _ px: Int) { for u in urls { if let u { cache.removeObject(forKey: "\(px)|\(u)" as NSString) } } }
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
    /// Films changing places between home and search: one movement of the camera, with the outer ones a breath behind.
    static func flow(_ order: Int) -> Animation? { spring(0.62, 0.92)?.delay(Double(min(order, 8)) * 0.016) }
    /// Neighbours follow one another, closest first.
    static func rise(_ on: Bool, _ order: Int) -> Animation? { on ? rise?.delay(Double(order) * 0.032) : sink?.delay(Double(max(0, 2 - order)) * 0.022) }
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
struct Tile { var title: Title, art: CGImage?, logo: CGImage?, dark = false, sharp = false, glow: CGImage? = nil }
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
    @Published var open: Title? { didSet { if open != oldValue { peek = false } } }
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
    enum Place { case home, history, settings }
    @Published var place = Place.home { didSet { if place != oldValue { peek = false } } }
    @Published var strip = UserDefaults.standard.object(forKey: "strip") as? Bool ?? true { didSet { if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil { UserDefaults.standard.set(strip, forKey: "strip") } } }
    @Published var peek = false               // the sidebar lies over the page for a moment
    @Published var called: Title?             // a film opened from the history
    private(set) var under = Place.home       // what the settings were opened over
    var room = CGSize(width: 1280, height: 780)   // the whole window
    var side: CGFloat { strip ? Sidebar.wide : 0 }
    var size: CGSize { room }   // the wall fills the window. The sidebar lies over it
    var nudge: CGFloat { strip ? (room.width * 0.045).rounded() : 0 }   // the camera looks a little to the side, so the film in the middle stands clear of the words
    var inside: Bool { open != nil && place != .settings }   // a film has the whole window, so the sidebar makes room for it
    var shown: Bool { !inside || peek }   // the glass is always there, on the left or at the top. Only a film has the window to itself
    @MainActor func toggleStrip() { if inside { glance(!peek) } else { withAnimation(Motion.travel) { peek = false; strip.toggle() } } }
    /// The kinds in the bar at the top are the rows of the wall. It goes the short way round.
    @MainActor func show(kind k: Int) { guard !rows.isEmpty else { return }; let n = rows.count; var d = wrap(k - kind(row), n); if d > n / 2 { d -= n }; if place != .home || searching || open != nil { home() }; if d != 0 { go(row + d, cols[kind(row + d)]) } else if zoom < 0.4 { withAnimation(Motion.travel) { zoom = Self.near } } }
    /// Everything a person has made.
    @MainActor func find(person n: String) { withAnimation(Motion.travel) { peek = false }; if !searching || open != nil { toggleSearch() }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(250)); guard searching else { return }; query = n } }
    /// The film whose trailer may run: the one you are in, or the one the wall rests on.
    var stage: Title? { inside ? open : place == .home && !searching && arrived && zoom >= 0.4 && called == nil ? focus : nil }
    @MainActor func glance(_ on: Bool) { guard on != peek else { return }; withAnimation(on ? Motion.rise : Motion.sink) { peek = on } }
    /// Settings come up over whatever is there, even a film, and go back down to it. The history closes the film first.
    @MainActor func turn(to p: Place) {
        guard p != place || p == .history && open != nil else { return }; let film = open != nil && p == .settings, from = place
        if !film { if searching { home() } }; under = p == .settings && from == .history ? .history : .home; withAnimation(Motion.travel) { if !film { open = nil }; place = p }
    }
    /// Opens a film over the history. Back leads to the history again.
    @MainActor func call(_ t: Title) { called = t; Task { @MainActor in async let s: Void = load(t, sharp: true); try? await Task.sleep(for: .milliseconds(20)); withAnimation(Motion.travel) { open = t }; await s } }
    private var find: Task<Void, Never>?, settle: Task<Void, Never>?, tidy: Task<Void, Never>?, ahead: Task<Void, Never>?, loading = Set<String>(), axis = 0, sum = CGSize.zero, speed: CGFloat = 0, grabbed = false, notch = Date.distantPast
    func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }
    func kind(_ r: Int) -> Int { wrap(r, max(rows.count, 1)) }
    func film(_ r: Int, _ c: Int) -> Title { let t = rows[kind(r)].titles; return t[wrap(c, t.count)] }
    var focus: Title? { return rows.isEmpty ? nil : film(row, cols[kind(row)]) }

    @MainActor func start() async {
        problem = nil
        let r = await Shelves.rows(Diary.shared.visits)
        guard !r.isEmpty else { problem = "Couldn't load titles. Check your internet connection."; return }
        cols = r.map { min(1, $0.titles.count - 1) }; rows = r; await load(film(0, cols[0]), sharp: true); look()
        try? await Task.sleep(for: .milliseconds(500)); withAnimation(Motion.travel) { arrived = true }
    }
    @MainActor func load(_ t: Title, sharp: Bool = false, little: Bool = false) async {
        if let x = tiles[t.id], x.sharp || !sharp { return }; guard loading.insert(t.id + (sharp ? "+" : "")).inserted else { return }; defer { loading.remove(t.id + (sharp ? "+" : "")) }
        async let f = little ? t : Catalog.details(t); async let a = Images.shared.load(t.background ?? t.poster ?? "", sharp ? 1920 : little ? 640 : 960); async let l = Images.shared.load(t.logo ?? (t.id.hasPrefix("tt") ? "https://images.metahub.space/logo/medium/\(t.id)/img" : ""), 800)
        let (art, logo) = await (a, l), dark = logo?.isDark ?? false; if tiles[t.id] == nil { tiles[t.id] = Tile(title: t, art: art, logo: logo, dark: dark) }   // the picture never waits for the text
        if little { return }; let full = await f; if let x = tiles[t.id], x.sharp, !sharp { return }
        let glow = sharp ? await Task.detached(priority: .userInitiated) { art?.glow }.value : nil; tiles[t.id] = Tile(title: full, art: art, logo: logo, dark: dark, sharp: sharp, glow: glow)
    }
    /// Loads what the camera can see, and forgets what is far away.
    @MainActor private func look() {
        guard let f = focus else { return }; let wide = zoom < 0.4 ? 3 : 2, tall = zoom < 0.4 ? 3 : 1; var keep = Set([f.id, guest?.id ?? "", called?.id ?? ""] + flow.map(\.title.id))
        for r in (row - tall)...(row + tall) { let at = cols[kind(r)]; for c in (at - wide)...(at + wide) { let t = film(r, c); keep.insert(t.id); Task { @MainActor in await load(t) } } }
        let next = seats().0.map(\.title); keep.formUnion(next.map(\.id)); let old = tiles.keys.filter { !keep.contains($0) }; if !old.isEmpty { var t = tiles; for k in old { t[k] = nil }; tiles = t }
        ahead?.cancel(); ahead = Task { @MainActor in try? await Task.sleep(for: .milliseconds(900)); for t in next where tiles[t.id] == nil { guard !Task.isCancelled else { return }; await load(t, little: true) } }   // the films search will show, so it opens with every picture there
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); if focus == f { await load(f, sharp: true) } }
    }
    @MainActor private func drop(_ t: Title) { if t != called, t != focus, t != guest, !flow.contains(where: { $0.title.id == t.id }) { tiles[t.id] = nil } }
    @MainActor func go(_ r: Int, _ c: Int, near: Bool = false) {
        guard !rows.isEmpty else { return }
        withAnimation(Motion.travel) { row = r; cols[kind(r)] = c; pan = .zero; if near { zoom = Self.near } }; look()
    }
    @MainActor func move(_ dx: Int, _ dy: Int) { guard open == nil, place == .home, !rows.isEmpty else { return }; go(row + dy, cols[kind(row + dy)] + dx) }
    @MainActor func tap(_ r: Int, _ c: Int) { guard open == nil else { return }; if r == row, c == cols[kind(r)], zoom > 0.4 { enter() } else { go(r, c, near: true) } }
    @MainActor func enter() { guard let f = focus, open == nil else { return }
        withAnimation(Motion.travel) { pan = .zero; zoom = Self.near; open = f } }
    /// A film in search grows from its seat until it fills the window.
    @MainActor func enter(_ p: Drift) { guard searching, open == nil, !p.gone else { return }; flying = p.id; guest = p.title; Task { @MainActor in await load(p.title, sharp: true) }; withAnimation(Motion.travel) { open = p.title } }
    @MainActor func enter(found t: Title) { if let p = flow.first(where: { $0.title.id == t.id && !$0.gone }) { return enter(p) }; let p = Drift(id: "s/" + t.id, title: t, park: 1); flow.append(p); Task { @MainActor in try? await Task.sleep(for: .milliseconds(20)); enter(p) } }
    @MainActor func home() {
        find?.cancel(); query = ""; if !flow.isEmpty { gather() }; under = .home; withAnimation(Motion.travel) { open = nil; place = .home; searching = false; pan = .zero; spread = false; launching = false; nothing = "" }
        settle?.cancel(); guard !flow.isEmpty else { return }
        settle = Task { @MainActor in try? await Task.sleep(for: .milliseconds(1100)); guard !Task.isCancelled, !spread else { return }; flow = []; found = false; flying = nil; results = []; guest = nil; look() }   // home, and the wall's own pictures take over again
    }
    /// Finds out where every film in view lives, and which seat it gets. On the wall it is the block around the film in the middle, so going to search is nothing but the camera moving back.
    @MainActor private func seats() -> ([Drift], String?) {
        guard !rows.isEmpty else { return ([], nil) }; let n = Flow.count(room.width), c = Flow.cell(CGSize(width: max(200, room.width - side), height: room.height), room.width), lines = max(3, Int(((size.height - Flow.top) / (c.height + Flow.gap)).rounded(.up))), window = CGRect(x: -side, y: 0, width: room.width, height: room.height); var full: String?, all: [Drift] = []
        let z = zoom, w = size.width * z, h = size.height * z, gx = 22 * min(1, z * 1.6), gy: CGFloat = z < 0.4 ? 46 : 66, left = (n - 1) / 2; full = "\(row)/\(cols[kind(row)])"
            for r in (row - 4)...(row + max(4, lines)) { let at = cols[kind(r)]
                for k in (at - 4)...(at + max(4, n)) { let x = size.width / 2 + nudge + CGFloat(k - at) * (w + gx), y = size.height / 2 + CGFloat(r - row) * (h + gy), f = CGRect(x: x - w / 2 - side, y: y - h / 2, width: w, height: h), i = r - row + 1, j = k - at + left, seated = i >= 0 && i < lines && j >= 0 && j < n
                    if seated || f.intersects(window) { all.append(Drift(id: "\(r)/\(k)", title: film(r, k), home: f, depth: (x - size.width / 2) / size.width, big: z >= 0.4, quiet: r != row && z >= 0.4, seat: seated ? i * n + j : nil)) } } }
        // a film has only one seat. Seats that lie outside the picture on the wall go to the next film along that isn't there yet
        var used = Set(all.filter { $0.home!.intersects(window) && $0.seat != nil }.map(\.title.id)), ids = Set(all.map(\.id)); let twin = all.indices.filter { all[$0].seat != nil && !all[$0].home!.intersects(window) }
        for i in twin { if used.insert(all[i].title.id).inserted { continue }; let part = all[i].id.split(separator: "/"), r = Int(part[0])!, k = Int(part[1])!; for d in 1..<rows[kind(r)].titles.count { let t = film(r, k + d), id = "\(r)/\(k + d)"; if !used.contains(t.id), !ids.contains(id) { let f = all[i].home!; used.insert(t.id); ids.insert(id); all[i] = Drift(id: id, title: t, home: f.offsetBy(dx: CGFloat(d) * (f.width + 22 * min(1, zoom * 1.6)), dy: 0), depth: all[i].depth, big: all[i].big, quiet: all[i].quiet, seat: all[i].seat); break } } }
        return (all, full)
    }
    @MainActor private func gather() {
        var (all, full) = seats(); if flow.isEmpty { if open != nil, let full, let k = all.firstIndex(where: { $0.id == full }) { all[k].start = CGRect(x: -side, y: 0, width: room.width, height: room.height); launching = true }; flow = all }
        else { let now = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); for k in flow.indices { let q = now[flow[k].id]; flow[k].home = q?.home; flow[k].depth = q?.depth ?? 0 } }   // the window may have changed its shape meanwhile
        for p in all where tiles[p.title.id] == nil { let t = p.title; Task { @MainActor in await load(t, little: true) } }
    }
    @MainActor func back() { if place == .settings { withAnimation(Motion.travel) { place = under } } else if place == .history, open == nil { withAnimation(Motion.travel) { place = .home } } else if open != nil { withAnimation(Motion.travel) { open = nil } } else if searching { home() } else if zoom < 0.4 { withAnimation(Motion.travel) { zoom = Self.near } } }
    @MainActor func toggleSearch() {
        if place != .home { under = .home; withAnimation(Motion.travel) { place = .home; if called == open { open = nil } }; if searching { return } }
        if searching { return open == nil ? home() : withAnimation(Motion.travel) { open = nil } }; settle?.cancel(); results = []; found = false; nothing = ""; sink = flow.isEmpty ? 0 : sink; if flow.isEmpty { gather() }
        withAnimation(Motion.travel) { open = nil; searching = true }
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(20)); guard searching else { return }; withAnimation(Motion.travel) { spread = true; launching = false } }   // first they stand exactly where they were, then they move
    }
    @MainActor func queryChanged() {
        find?.cancel(); let q = query.trimmingCharacters(in: .whitespaces); guard searching else { return }
        guard q.count > 1 else { nothing = ""; guard found else { return }; withAnimation(Motion.travel) { found = false }; return clean() }
        find = Task { @MainActor in try? await Task.sleep(for: .milliseconds(180)); guard !Task.isCancelled, let r = try? await Shelves.search(q), !Task.isCancelled else { return }; var seen = Set<String>(); let new = Array(r.filter { seen.insert($0.id).inserted }.prefix(60))
            guard !new.isEmpty else { withAnimation(Motion.travel) { nothing = q }; return }
            for t in new.prefix(16) { Task { @MainActor in await load(t, little: true) } }
            let began = Date(); while -began.timeIntervalSinceNow < 0.45, !new.prefix(12).allSatisfy({ tiles[$0.id]?.art != nil }) { try? await Task.sleep(for: .milliseconds(15)) }   // they come with their pictures
            guard !Task.isCancelled, searching else { return }; var to: [String: Int] = [:]
            for (i, t) in new.enumerated() { if let k = flow.firstIndex(where: { $0.title.id == t.id && to[$0.id] == nil }) { to[flow[k].id] = i } else { to["s/" + t.id] = i; flow.append(Drift(id: "s/" + t.id, title: t, park: i)) } }
            try? await Task.sleep(for: .milliseconds(20)); guard !Task.isCancelled, searching else { return }; var f = flow
            for k in f.indices { let i = to[f[k].id]; if i == nil, f[k].seat == nil, f[k].home == nil { f[k].park = f[k].place ?? f[k].park; f[k].gone = true } else { f[k].gone = false }; f[k].place = i }
            turn += 1; withAnimation(Motion.travel) { results = new; found = true; nothing = ""; flow = f }; clean()
            try? await Task.sleep(for: .milliseconds(1000)); for t in new.dropFirst(16) { guard !Task.isCancelled, searching else { return }; await load(t, little: true) } }
    }
    /// Films that have left the picture are let go.
    @MainActor private func clean() { tidy?.cancel(); tidy = Task { @MainActor in try? await Task.sleep(for: .milliseconds(1000)); guard !Task.isCancelled, spread else { return }; let out = flow.filter { $0.gone || !found && $0.seat == nil && $0.home == nil && $0.id != flying }; guard !out.isEmpty else { return }; flow.removeAll { p in out.contains { $0.id == p.id } }; if !found { results = [] }; out.map(\.title).forEach(drop) } }
    // MARK: camera
    @MainActor func pinch(_ m: CGFloat, from z: CGFloat) { guard open == nil, !searching else { return }; zoom = min(max(z * m, 0.2), 0.95) }
    @MainActor func pinched() { guard open == nil, !searching else { return }; if zoom > 0.78 { enter() } else { withAnimation(Motion.travel) { zoom = zoom > 0.44 ? Self.near : Self.far }; look() } }
    /// The wall moves with the fingers along one axis, then glides to the nearest film.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        guard open == nil, place == .home, !searching, !rows.isEmpty else { return false }
        if place == .history, open == nil { return Past.hand.scroll(e) }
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
