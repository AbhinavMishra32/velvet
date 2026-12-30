import SwiftUI

/// What the critics and everybody else say about a film, each in its own measure. A film only shows the ones it has.
struct Rating: Equatable, Identifiable {
    enum Of: Int { case critics, crowd, imdb, meta, tmdb }
    let of: Of, value: String; var note = ""; var id: Int { of.rawValue }
    var name: String { ["Tomatometer", "Popcornmeter", "IMDb", "Metacritic", "TMDB"][of.rawValue] }
    /// IMDb's number belongs to the film from the start. The others join it where they belong.
    static func all(_ t: Title, _ more: [Rating]) -> [Rating] {
        let own = (t.imdbRating ?? "").isEmpty ? [] : [Rating(of: .imdb, value: t.imdbRating!, note: "out of 10")]
        var l = own + more.filter { $0.of != .imdb }; if !l.contains(where: { $0.of == .tmdb }), let s = t.tmdb { l.append(tmdb(s)) }; return l.sorted { $0.of.rawValue < $1.of.rawValue }
    }
    static func tmdb(_ s: Double) -> Rating { Rating(of: .tmdb, value: String(format: "%.1f", s), note: "out of 10") }
    static func of(_ f: Wiki.Film?, _ p: Tomatoes.Page?) -> [Rating] {
        var l: [Rating] = []; if let c = p?.critics ?? f?.fresh { l.append(Rating(of: .critics, value: "\(c)%", note: (p?.critics == nil ? f?.reviews : p?.reviews).map { "\($0.formatted()) reviews" } ?? "")) }
        if let a = p?.crowd { l.append(Rating(of: .crowd, value: "\(a)%", note: p?.votes ?? "")) }; if let m = f?.meta { l.append(Rating(of: .meta, value: "\(m)", note: "out of 100")) }; return l
    }
}

/// The two numbers on a film's own page at Rotten Tomatoes. It is read once a day at most, and only when somebody opens the film.
enum Tomatoes {
    struct Page: Codable, Equatable { var made = Date(), critics: Int?, reviews: Int?, crowd: Int?, votes: String?; var empty: Bool { critics == nil && crowd == nil } }
    private static let room = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/ratings")
    static func page(_ t: Title) async -> Page? {
        let id = String(t.id.prefix { $0.isLetter || $0.isNumber }); guard id.hasPrefix("tt") else { return nil }; let file = room.appendingPathComponent(id + ".json")
        if let d = try? Data(contentsOf: file), let p = try? JSONDecoder().decode(Page.self, from: d), -p.made.timeIntervalSinceNow < 86400 { return p }
        var found: Page?; if let p = await Wiki.page(t) { found = await read(p, nil) } else if t.type != "series", t.year > 0 { let s = slug(t.name); if !s.isEmpty { for p in ["m/\(s)_\(t.year)", "m/\(s)"] where found == nil && !Task.isCancelled { found = await read(p, t) } } }
        guard let found, !Task.isCancelled else { return nil }; try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(found) { try? d.write(to: file, options: .atomic) }; return found
    }
    static func slug(_ s: String) -> String { plain(s).split(separator: " ").joined(separator: "_") }
    private static func plain(_ s: String) -> String { String(s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "&", with: "and").compactMap { $0.isLetter || $0.isNumber ? $0 : " -".contains($0) ? " " : nil }).split(separator: " ").joined(separator: " ") }
    /// `sure`: the address was only guessed, so the page has to carry the film's name and its year.
    private static func read(_ p: String, _ sure: Title?) async -> Page? {
        guard p.hasPrefix("m/") || p.hasPrefix("tv/"), let u = URL(string: "https://www.rottentomatoes.com/\(p)") else { return nil }; var r = URLRequest(url: u, timeoutInterval: 9); r.setValue("FilmLibrary/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200, let s = String(data: d, encoding: .utf8) else { return nil }; return parse(s, sure)
    }
    static func parse(_ s: String, _ sure: Title?) -> Page? {
        func between(_ a: String, _ b: String) -> String? { guard let i = s.range(of: a), let j = s.range(of: b, range: i.upperBound..<s.endIndex) else { return nil }; return String(s[i.upperBound..<j.lowerBound]) }
        if let t = sure { guard let n = between("data-title=\"", "\""), let y = between("\"releaseYear\":\"", "\"").flatMap(Int.init), plain(n.replacingOccurrences(of: "&#39;", with: "").replacingOccurrences(of: "&amp;", with: "&")) == plain(t.name), abs(y - t.year) < 2 else { return nil } }
        guard let raw = between("id=\"media-scorecard-json\"", "</script>"), let from = raw.firstIndex(of: "{"), let o = try? JSONSerialization.jsonObject(with: Data(raw[from...].utf8)) as? [String: Any] else { return nil }
        func part(_ k: String) -> [String: Any] { o[k] as? [String: Any] ?? [:] }; func share(_ x: [String: Any]) -> Int? { (x["scorePercent"] as? String).flatMap { Int($0.filter(\.isNumber)) }.flatMap { (0...100).contains($0) ? $0 : nil } }
        let c = part("criticsScore"), v = part("audienceScore"); return Page(critics: share(c), reviews: (c["reviewCount"] as? NSNumber)?.intValue, crowd: share(v), votes: (v["bandedRatingCount"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() })
    }
}

private struct RatingsKey: EnvironmentKey { static let defaultValue: [Rating] = [] }
extension EnvironmentValues { var ratings: [Rating] { get { self[RatingsKey.self] } set { self[RatingsKey.self] = newValue } } }
