import Foundation
import os

/// TMDB, the film database people all over the world fill in, with your own free key. It knows which films belong together, what is watched right now, films in every language, and has pictures where the first catalogue has none.
/// Only numbers, order and pictures are taken from it. Names and stories always come from the catalogue, so nothing TMDB wrote ever reaches ChatGPT: its terms don't allow that.
enum Tmdb {
    static var on: Bool { !Purse.card.film.isEmpty }
    /// Where it gives you a key.
    static let page = URL(string: "https://www.themoviedb.org/settings/api")!
    private static let base: String = {
        #if TESTS
        if let t = ProcessInfo.processInfo.environment["TEST_TMDB"] { return t }
        #endif
        return "https://api.tmdb.org/3/" }()   // this address also works where the site itself is blocked
    private static let pictures: String = {
        #if TESTS
        if let t = ProcessInfo.processInfo.environment["TEST_TMDB"] { return t + "pictures/" }
        #endif
        return "https://image.tmdb.org/t/p/" }()

    // MARK: what is known already
    /// Numbers of one house in those of the other, and where the pictures are. Kept for five months: TMDB allows six.
    private struct Known: Codable { var made = Date(), ids: [String: String] = [:], finds: [String: Find] = [:], signs: [String: String] = [:] }   // "" : it has none
    private struct Find: Codable { var id: Int, tv: Bool, back: String?, poster: String?, score: Double?, tongue: String?, at = Date() }
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/tmdb.json")
    private static let known = OSAllocatedUnfairLock<Known>(initialState: { guard !Purse.off, let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Known.self, from: d), k.made.timeIntervalSinceNow > -150 * 86400 else { return Known() }; return k }())
    private static let saving = OSAllocatedUnfairLock(initialState: false)
    private static func note(_ f: @Sendable (inout Known) -> Void) { known.withLock(f); guard !Purse.off, saving.withLock({ let s = $0; $0 = true; return !s }) else { return }
        Task.detached(priority: .background) { try? await Task.sleep(for: .seconds(6)); saving.withLock { $0 = false }; var k = known.withLock { $0 }; k.finds = k.finds.filter { $0.value.id != 0 }; k.signs = k.signs.filter { !$0.value.isEmpty }; try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(k) { try? d.write(to: file, options: .atomic) } } }

    // MARK: asking
    private static let line: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8; c.httpMaximumConnectionsPerHost = 6; return URLSession(configuration: c) }()
    private static func get(_ path: String, _ q: [String: String] = [:], key: String? = nil) async throws -> [String: Any] {
        let k = key ?? Purse.card.film; guard !k.isEmpty, var c = URLComponents(string: base + path) else { throw Failure("") }; let long = k.contains(".")   // it gives out two kinds of key, and both work here
        c.queryItems = (q.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) + (long ? [] : [URLQueryItem(name: "api_key", value: k)]); var r = URLRequest(url: c.url!); if long { r.setValue("Bearer " + k, forHTTPHeaderField: "Authorization") }
        for turn in 0..<2 { let (d, a) = try await line.data(for: r), h = a as? HTTPURLResponse, s = h?.statusCode ?? 0; if s == 429, turn == 0 { try await Task.sleep(for: .seconds(min(5, Double(h?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1.5))); continue }
            if s == 401 || s == 403 { throw Failure("TMDB doesn’t accept this key.") }; guard s == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Failure("TMDB can’t be reached right now.") }; return o }
        throw Failure("TMDB can’t be reached right now.") }
    static func check(_ key: String) async throws { do { _ = try await get("authentication", key: key) } catch let f as Failure { throw f } catch { throw Failure("TMDB can’t be reached right now.") } }
    /// Six at a time, in the order they were given.
    private static func each<A: Sendable, B: Sendable>(_ l: [A], _ f: @escaping @Sendable (A) async -> B?) async -> [B] {
        await withTaskGroup(of: (Int, B?).self) { g in var i = 0, out: [Int: B] = [:]; func next() { guard i < l.count, !Task.isCancelled else { return }; let n = i, x = l[n]; i += 1; g.addTask { (n, await f(x)) } }
            for _ in 0..<6 { next() }; for await (n, b) in g { if let b { out[n] = b }; next() }; return out.sorted { $0.key < $1.key }.map(\.value) } }

    // MARK: pictures
    private static func find(_ tt: String) async -> Find? {
        if let f = known.withLock({ $0.finds[tt] }), f.at.timeIntervalSinceNow > -14 * 86400 { return f.id == 0 ? nil : f }; guard on, tt.hasPrefix("tt"), let r = try? await get("find/\(tt)", ["external_source": "imdb_id"]) else { return nil }
        let m = (r["movie_results"] as? [[String: Any]])?.first, x = m ?? (r["tv_results"] as? [[String: Any]])?.first, votes = (x?["vote_count"] as? NSNumber)?.intValue ?? 0
        let f = Find(id: (x?["id"] as? NSNumber)?.intValue ?? 0, tv: m == nil, back: x?["backdrop_path"] as? String, poster: x?["poster_path"] as? String, score: votes >= 10 ? (x?["vote_average"] as? NSNumber)?.doubleValue : nil, tongue: x?["original_language"] as? String); note { $0.finds[tt] = f }; return f.id == 0 ? nil : f }
    /// The same kind of picture as one the first catalogue hasn't got.
    static func instead(of u: URL) async -> URL? {
        guard on, u.host == "images.metahub.space" else { return nil }; let p = u.pathComponents; guard p.count > 3, p[3].hasPrefix("tt"), let f = await find(p[3]) else { return nil }
        func at(_ size: String, _ s: String?) -> URL? { s.flatMap { $0.isEmpty ? nil : URL(string: pictures + size + $0) } }
        switch p[1] { case "background": return at("w1280", f.back); case "poster": return at("w500", f.poster)
        case "logo": if let s = known.withLock({ $0.signs[p[3]] }) { return at("w500", s) }
            guard let r = try? await get("\(f.tv ? "tv" : "movie")/\(f.id)/images", ["include_image_language": "en,null" + (f.tongue.map { $0 == "en" ? "" : ",\($0)" } ?? "")]) else { return nil }
            let l = (r["logos"] as? [[String: Any]] ?? []).filter { ($0["file_path"] as? String)?.hasSuffix(".svg") == false }; func worth(_ x: [String: Any]) -> Double { (x["iso_639_1"] as? String == "en" ? 100 : x["iso_639_1"] as? String == f.tongue ? 50 : 0) + ((x["vote_average"] as? NSNumber)?.doubleValue ?? 0) }
            let s = l.max { worth($0) < worth($1) }?["file_path"] as? String ?? ""; note { $0.signs[p[3]] = s }; return at("w500", s)
        default: return nil } }
    /// What the people there give it, for films IMDb has no number for.
    static func score(_ tt: String) async -> Double? { guard on else { return nil }; return await find(tt)?.score.flatMap { $0 > 0 ? $0 : nil } }

    // MARK: films
    private struct Lead: Sendable { let id: Int, tv: Bool }
    private static func leads(_ l: Any?, tv: Bool? = nil) -> [Lead] { (l as? [[String: Any]] ?? []).compactMap { x in guard let i = (x["id"] as? NSNumber)?.intValue, x["adult"] as? Bool != true, x["media_type"] as? String != "person" else { return nil }; return Lead(id: i, tv: tv ?? (x["media_type"] as? String == "tv")) } }
    /// The films as the catalogue knows them. What it doesn't know stays out: there would be nothing to tell about it.
    private static func titles(_ l: [Lead], _ have: [String: Title]) async -> [Title] {
        var seen = Set<String>(); return await each(l) { x -> Title? in let k = (x.tv ? "s" : "m") + "\(x.id)"; var tt = known.withLock { $0.ids[k] }
            if tt == nil { guard let r = try? await get("\(x.tv ? "tv" : "movie")/\(x.id)/external_ids") else { return nil }; let t = r["imdb_id"] as? String ?? ""; note { $0.ids[k] = t }; tt = t }
            guard let tt, tt.hasPrefix("tt") else { return nil }; if let t = have[tt] { return t }; let t = await Catalog.details(Title(id: tt, type: x.tv ? "series" : "movie", name: "")); return t.name.isEmpty ? nil : t }.filter { seen.insert($0.id).inserted } }
    /// What people who like this one like as well.
    static func near(_ t: Title, _ have: [String: Title]) async -> [Title] {
        guard on, let f = await find(t.id), let r = try? await get("\(f.tv ? "tv" : "movie")/\(f.id)/recommendations") else { return [] }; return await titles(Array(leads(r["results"], tv: f.tv).prefix(16)), have) }
    /// Everything worth seeing that a person made or is in, the best known first. Empty unless it is clearly a person's name.
    static func person(_ q: String, _ have: [String: Title]) async -> [Title] {
        guard on, q.contains(" "), let r = try? await get("search/person", ["query": q]), let p = (r["results"] as? [[String: Any]])?.first, let id = (p["id"] as? NSNumber)?.intValue, let n = p["name"] as? String else { return [] }
        func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0 == " " } }; guard plain(n) == plain(q), let c = try? await get("person/\(id)/combined_credits") else { return [] }
        let work = p["known_for_department"] as? String ?? "Acting", all = work == "Acting" ? (c["cast"] as? [[String: Any]] ?? []).filter { let s = ($0["character"] as? String ?? "").lowercased(); return !s.hasPrefix("self") && !s.hasPrefix("himself") && !s.hasPrefix("herself") } : (c["crew"] as? [[String: Any]] ?? []).filter { ($0["department"] as? String) == work && (work != "Directing" || $0["job"] as? String == "Director") }
        var once = Set<Int>(); return await titles(Array(leads(all.filter { ($0["episode_count"] as? NSNumber)?.intValue ?? 9 > 2 }.sorted { ($0["vote_count"] as? NSNumber)?.intValue ?? 0 > ($1["vote_count"] as? NSNumber)?.intValue ?? 0 }).filter { once.insert($0.id * 2 + ($0.tv ? 1 : 0)).inserted }.prefix(28)), have) }

    // MARK: rows for Home
    /// The languages of the place you are in, apart from English.
    private static var home: [String] {
        let here = TimeZone.current.identifier.hasPrefix("Asia/Kolkata") || TimeZone.current.identifier == "Asia/Calcutta" ? "IN" : Locale.current.region?.identifier ?? ""
        if here == "IN" { return ["hi", "ta", "te", "ml", "kn", "bn", "mr", "pa"] }; return Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }.filter { $0 != "en" } }
    private static let world = ["ja", "ko", "fr", "it", "es", "de", "fa", "da", "sv", "zh", "pt", "pl", "hi"]
    static let trend = "Trending This Week", quiet = "Loved by Those Who Found Them"
    /// Other ones every time. Under the name each has on Home.
    static func rows(_ have: [String: Title]) async -> [String: [Title]] {
        guard on else { return [:] }; let day = { (d: Int) in Date(timeIntervalSinceNow: Double(d) * 86400).formatted(.iso8601.year().month().day()) }; func tongue(_ c: String) -> String { Locale(identifier: "en").localizedString(forLanguageCode: c) ?? c }
        var ask: [(String, String, [String: String])] = [(trend, "trending/all/week", [:]), (quiet, "discover/movie", ["vote_average.gte": "7.4", "vote_count.gte": "120", "vote_count.lte": "900", "with_runtime.gte": "60", "sort_by": "vote_average.desc", "page": "\(Int.random(in: 1...6))"])]
        let mine = home; for (i, c) in (Array(mine.prefix(1)) + mine.dropFirst().shuffled().prefix(2)).enumerated() { ask.append((i == 0 ? "New in \(tongue(c))" : "\(tongue(c)) Films", "discover/movie", i == 0 ? ["with_original_language": c, "sort_by": "popularity.desc", "vote_count.gte": "10", "primary_release_date.gte": day(-540), "primary_release_date.lte": day(0)] : ["with_original_language": c, "sort_by": "vote_count.desc", "vote_average.gte": "6.5", "page": "\(Int.random(in: 1...3))"])) }
        for c in world.filter({ !mine.contains($0) }).shuffled().prefix(2) { ask.append(("The Best of \(tongue(c)) Cinema", "discover/movie", ["with_original_language": c, "sort_by": "vote_average.desc", "vote_count.gte": "400", "page": "\(Int.random(in: 1...2))"])) }
        var out: [String: [Title]] = [:]; for (n, p, q) in ask { guard let r = try? await get(p, q) else { continue }; let l = await titles(leads(r["results"], tv: p.hasPrefix("discover") ? false : nil), have); if l.count >= 8 { out[n] = l } }; return out }
}
