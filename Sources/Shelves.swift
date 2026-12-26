import Foundation

/// What stands on the wall. The catalogue is thousands of titles deep, so a wide choice of it is kept on this Mac, and every visit picks other rows and other titles from it. No title is on the wall twice.
enum Shelves {
    private struct Kept: Codable { var made: Date, pages: [String: [Title]] }
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/shelves.json")
    private static let films = ["Action", "Comedy", "Thriller", "Horror", "Sci-Fi", "Animation", "Romance", "Crime", "Documentary", "Family", "Fantasy", "Mystery", "War", "History", "Adventure"], series = ["Drama", "Comedy", "Crime", "Sci-Fi", "Documentary", "Animation", "Thriller", "Fantasy", "Mystery"]
    @MainActor private(set) static var pool: [String: Title] = [:]   // everything known, for search
    private static let first = ["movie/top", "series/top", "movie/top/skip=50", "series/top/skip=50"] + ["Comedy", "Thriller", "Horror", "Sci-Fi", "Animation"].map { "movie/top/genre=\($0)" } + ["Crime", "Comedy", "Drama"].map { "series/top/genre=\($0)" }
    /// Other depths every time, so the choice itself changes from day to day.
    private static func wide() -> [String] {
        first + ["movie/top/skip=100", "series/top/skip=100"] + Array(stride(from: 150, to: 2000, by: 50)).shuffled().prefix(12).map { "movie/top/skip=\($0)" } + Array(stride(from: 150, to: 800, by: 50)).shuffled().prefix(6).map { "series/top/skip=\($0)" }
            + films.flatMap { g in ["movie/top/genre=\(g)", "movie/top/genre=\(g)&skip=\([50, 100, 150, 200].randomElement()!)"] } + series.flatMap { g in ["series/top/genre=\(g)", "series/top/genre=\(g)&skip=\([50, 100].randomElement()!)"] }
    }
    /// Six at a time, so it never gets in the way of a film.
    private static func fetch(_ paths: [String]) async -> [String: [Title]] {
        var todo = Array(Set(paths))[...], got: [String: [Title]] = [:]
        await withTaskGroup(of: (String, [Title]).self) { g in
            func next() { if let p = todo.popFirst() { g.addTask { (p, ((try? await Catalog.load(p)) ?? []).map(slim)) } } }
            for _ in 0..<6 { next() }; for await (p, l) in g { if !l.isEmpty { got[p] = l }; next() } }
        return got
    }
    private static func slim(_ t: Title) -> Title { var t = t; t.description = nil; return t }   // the story is asked for when a film is looked at
    private static func read() async -> Kept? { await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }.value }
    /// Today's wall. What was kept is there at once; a fresh choice is fetched quietly for the next visit.
    @MainActor static func rows(_ visits: [Visit]) async -> [Row] {
        var kept = await read(); if kept?.pages["movie/top"] == nil { kept = Kept(made: .distantPast, pages: await fetch(first)) }
        guard let k = kept, !k.pages.isEmpty else { return [] }; know(k.pages)
        if -k.made.timeIntervalSinceNow > 12 * 3600 { Task { @MainActor in try? await Task.sleep(for: .seconds(4)); let p = await fetch(wide()); guard p.count > 30 else { return }; know(p)
            await Task.detached(priority: .utility) { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(Kept(made: Date(), pages: p)) { try? d.write(to: file, options: .atomic) } }.value } }
        let v = visits; return await Task.detached(priority: .userInitiated) { compose(k.pages, v) }.value
    }
    @MainActor private static func know(_ p: [String: [Title]]) { for l in p.values { for t in l { pool[t.id] = t } } }

    private static func year(_ t: Title) -> Int { Int((t.releaseInfo ?? "").prefix(4)) ?? 0 }
    private static func rating(_ t: Title) -> Double { Double(t.imdbRating ?? "") ?? 0 }
    private static func compose(_ p: [String: [Title]], _ visits: [Visit]) -> [Row] {
        let now = ISO8601DateFormatter().string(from: Date()), this = Calendar.current.component(.year, from: Date()), watched = Set(visits.map(\.title.id)); var used = Set<String>(), rows: [Row] = []
        func out(_ t: Title) -> Bool { (t.released.map { $0 < now } ?? true) && !(t.background ?? "").isEmpty }   // nothing that can't be seen yet
        func list(_ paths: [String]) -> [Title] { var s = Set<String>(); return paths.flatMap { p[$0] ?? [] }.filter { out($0) && s.insert($0.id).inserted } }
        /// Thirty of them. The best known are the likeliest, but never the same ones every time.
        func add(_ name: String, _ l: [Title], loose: Double = 1.6, least: Int = 12) { let c = l.filter { !used.contains($0.id) }; guard c.count >= least else { return }
            let pick = c.enumerated().map { ($1, Double($0) + Double.random(in: 0...max(12, Double(c.count) * loose))) }.sorted { $0.1 < $1.1 }.prefix(30).map(\.0); used.formUnion(pick.map(\.id)); rows.append(Row(id: name, titles: pick)) }
        let films = list(p.keys.filter { $0.hasPrefix("movie/") }.sorted()), shows = list(p.keys.filter { $0.hasPrefix("series/") }.sorted()), good = films.filter { rating($0) >= 6.2 }
        add("Popular Films", list(["movie/top", "movie/top/skip=50", "movie/top/skip=100"]), loose: 0.5, least: 1); add("Popular Series", list(["series/top", "series/top/skip=50", "series/top/skip=100"]), loose: 0.5, least: 1)
        add("New Films", films.filter { year($0) >= this - 1 && rating($0) >= 5.8 }); add("New Series", shows.filter { year($0) >= this - 1 && rating($0) >= 6.5 })
        var told = Set<String>(); for v in visits where told.count < 2 { guard let g = v.title.genres, !g.isEmpty, told.insert(v.title.id).inserted else { continue }; let mine = Set(g), need = min(2, mine.count)
            add("Because You Watched \(v.title.name)", (films + shows).filter { !watched.contains($0.id) && mine.intersection($0.genres ?? []).count >= need && rating($0) >= 6.5 }.sorted { (mine.intersection($0.genres ?? []).count, rating($0)) > (mine.intersection($1.genres ?? []).count, rating($1)) }.prefix(90).map { $0 }) }
        let names = ["Comedy": "Comedies", "Thriller": "Thrillers", "Horror": "Horror", "Documentary": "Documentaries", "Animation": "Animated Films", "Romance": "Romance", "Family": "For the Family", "War": "War Films", "History": "True Stories & History", "Mystery": "Mysteries", "Adventure": "Adventures"]
        var more: [(String, [Title])] = self.films.map { g in (names[g] ?? "\(g) Films", good.filter { ($0.genres ?? []).contains(g) }) } + series.map { g in (g == "Documentary" ? "Documentary Series" : "\(g) Series", shows.filter { ($0.genres ?? []).contains(g) && rating($0) >= 6.8 }) }
        more += [("Hidden Gems", list(p.keys.filter { $0.hasPrefix("movie/top/skip=") && $0.count > 18 }.sorted()).filter { rating($0) >= 7.4 }), ("From the Nineties", good.filter { (1990...1999).contains(year($0)) }), ("From the Eighties", good.filter { (1980...1989).contains(year($0)) }), ("Classics", films.filter { (1900...1979).contains(year($0)) && rating($0) >= 7.4 }),
                 ("Acclaimed Films", films.filter { rating($0) >= 8 }), ("Acclaimed Series", shows.filter { rating($0) >= 8.6 }), ("Under 95 Minutes", good.filter { let m = Int(($0.runtime ?? "").prefix { $0.isNumber }) ?? 0; return m > 40 && m < 95 })]
        for (n, l) in more.shuffled() where rows.count < 18 { add(n, l) }; return rows
    }

    // MARK: search
    /// Films by name or by who made them, by kind and time ("90s horror", "funny films", "1994"), and then what goes with them.
    @MainActor static func search(_ q: String) async throws -> [Title] {
        let ask = Ask(q), low = q.lowercased(), all = Array(pool.values)
        async let named = Catalog.search(q); async let pages = fetch(ask?.paths ?? [])
        let byKind = await pages; var names: [Title] = []; do { names = try await named } catch { if byKind.isEmpty { throw error } }
        var seen = Set<String>(), found: [Title] = []; func put(_ l: [Title]) { for t in l where seen.insert(t.id).inserted { found.append(t) } }
        if let a = ask { put(names.filter { $0.name.lowercased() == low }); let l = byKind.sorted { $0.key.count < $1.key.count }.flatMap(\.value).filter(a.fits); put(l); put(all.filter { a.fits($0) && rating($0) >= 6 }.sorted { rating($0) > rating($1) }); return Array(found.prefix(60)) }
        let about = names.filter { $0.name.lowercased().contains(low) }, others = names.filter { !$0.name.lowercased().contains(low) }
        if low.contains(" "), others.count >= 5, !names.contains(where: { $0.name.lowercased() == low }) { func known(_ t: Title) -> Double { (pool[t.id].map { 10 + rating($0) } ?? 0) + (t.type == "movie" ? 3 : 0) }; put(others.sorted { known($0) > known($1) }); put(about) } else { put(names) }   // a person: their films first, then films about them
        if let t = about.first ?? names.first, let g = pool[t.id]?.genres ?? t.genres, g.count > 1 { let mine = Set(g); func like(_ t: Title) -> Double { Double(mine.intersection(t.genres ?? []).count) * 3 + rating(t) }
            put(all.filter { mine.intersection($0.genres ?? []).count > 1 && rating($0) >= 6.5 }.sorted { like($0) > like($1) }.prefix(20).map { (t: Title) -> Title in t }) }
        return Array(found.prefix(60))
    }
    /// A question about a kind of film rather than one film. Only when every word is understood.
    private struct Ask: Sendable {
        var genres: [String] = [], years: ClosedRange<Int>?, type: String?
        init?(_ q: String) {
            let kinds = ["horror": "Horror", "scary": "Horror", "comedy": "Comedy", "comedies": "Comedy", "funny": "Comedy", "scifi": "Sci-Fi", "sci-fi": "Sci-Fi", "romance": "Romance", "romantic": "Romance", "animated": "Animation", "animation": "Animation", "cartoon": "Animation", "cartoons": "Animation", "documentary": "Documentary", "documentaries": "Documentary", "action": "Action", "adventure": "Adventure", "crime": "Crime", "drama": "Drama", "dramas": "Drama", "family": "Family", "kids": "Family", "fantasy": "Fantasy", "historical": "History", "history": "History", "mystery": "Mystery", "thriller": "Thriller", "thrillers": "Thriller", "war": "War", "western": "Western", "westerns": "Western"]
            let times = ["twenties": 1920, "thirties": 1930, "forties": 1940, "fifties": 1950, "sixties": 1960, "seventies": 1970, "eighties": 1980, "nineties": 1990]
            for w in q.lowercased().replacingOccurrences(of: "sci fi", with: "scifi").replacingOccurrences(of: "science fiction", with: "scifi").split(separator: " ").map(String.init) {
                if let g = kinds[w] { genres.append(g) } else if let t = times[w] { years = t...(t + 9) }
                else if w.hasSuffix("s"), let n = Int(w.dropLast()), n % 10 == 0, n < 100 || (1900...2020).contains(n) { let y = n >= 100 ? n : n < 30 ? 2000 + n : 1900 + n; years = y...(y + 9) }
                else if let n = Int(w), (1920...2040).contains(n) { years = n...n }
                else if ["movies", "movie", "films", "film"].contains(w) { type = "movie" } else if ["series", "shows", "show", "tv"].contains(w) { type = "series" } else if !["best", "top", "good", "new", "from", "the"].contains(w) { return nil } }
            if genres.isEmpty, years == nil { return nil }
        }
        var paths: [String] { let t = type.map { [$0] } ?? ["movie", "series"]; if let g = genres.first { return t.flatMap { t in [0, 50, 100].map { "\(t)/top/genre=\(g)&skip=\($0)" } } }; return t.flatMap { t in [0, 200, 400].map { "\(t)/top/skip=\($0)" } } }
        func fits(_ t: Title) -> Bool { (type == nil || t.type == type) && genres.allSatisfy { (t.genres ?? []).contains($0) } && (years?.contains(Shelves.year(t)) ?? true) }
    }
}
