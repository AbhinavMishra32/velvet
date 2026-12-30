import Foundation

/// What stands on Home. The catalogue is thousands of titles deep, so a wide choice of it is kept on this Mac, and every visit picks other rows and other titles from it. No title is in two rows.
enum Shelves {
    private struct Kept: Codable { var made: Date, pages: [String: [Title]] }
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/shelves.json")
    private static let films = ["Action", "Comedy", "Thriller", "Horror", "Sci-Fi", "Animation", "Romance", "Crime", "Documentary", "Family", "Fantasy", "Mystery", "War", "History", "Adventure"], series = ["Drama", "Comedy", "Crime", "Sci-Fi", "Documentary", "Animation", "Thriller", "Fantasy", "Mystery"]
    /// Lists somebody else keeps: what people watch on each of the large services this week, what those who love films love most, and what belongs to the season.
    private static let houses = [("Netflix", "nfx"), ("Apple TV", "atp"), ("Disney+", "dnp"), ("Prime Video", "amp"), ("HBO Max", "hbm")]
    private static func chart(_ type: String, _ c: String) -> String { "https://7a82163c306e-stremio-netflix-catalog-addon.baby-beamup.club/catalog/\(type)/\(c).json" }
    private static let loved = "https://api.stremboxd.com/catalog/movie/letterboxd-top250.json", festive = "https://cinemeta-catalogs.strem.io/christmaspopular/catalog/movie/christmaspopular.json"
    private static var lists: [String] { houses.flatMap { [chart("movie", $0.1), chart("series", $0.1)] } + [loved] + (season(Date())?.path.map { [$0] } ?? []) }
    /// The few days and weeks of a year that ask for films of their own.
    private static func season(_ d: Date) -> (name: String, path: String?, kinds: [String])? {
        let c = Calendar.current.dateComponents([.month, .day], from: d)
        switch (c.month!, c.day!) { case (12, 1...25): return ("Christmas Films", festive, []); case (12, _): return ("A Little More Christmas", festive, []); case (10, 8...31): return ("For Dark October Nights", nil, ["Horror"]); case (2, 6...14): return ("For Valentine’s Day", nil, ["Romance"]); case (7, _), (8, _): return ("Summer Adventures", nil, ["Adventure"]); default: return nil }
    }
    @MainActor private(set) static var pool: [String: Title] = [:]   // everything known, for search
    private static let first = ["movie/top", "series/top", "movie/top/skip=50", "series/top/skip=50"] + ["Comedy", "Thriller", "Horror", "Sci-Fi", "Animation"].map { "movie/top/genre=\($0)" } + ["Crime", "Comedy", "Drama"].map { "series/top/genre=\($0)" }
    /// Other depths every time, so the choice itself changes from day to day.
    private static func wide() -> [String] {
        lists + first + ["movie/top/skip=100", "series/top/skip=100"] + Array(stride(from: 150, to: 2000, by: 50)).shuffled().prefix(12).map { "movie/top/skip=\($0)" } + Array(stride(from: 150, to: 800, by: 50)).shuffled().prefix(6).map { "series/top/skip=\($0)" }
            + films.flatMap { g in ["movie/top/genre=\(g)", "movie/top/genre=\(g)&skip=\([50, 100, 150, 200].randomElement()!)"] } + series.flatMap { g in ["series/top/genre=\(g)", "series/top/genre=\(g)&skip=\([50, 100].randomElement()!)"] }
    }
    /// Six at a time, and only two while somebody is already looking around, so it never gets in the way.
    private static func fetch(_ paths: [String], at once: Int = 6) async -> [String: [Title]] {
        var todo = Array(Set(paths))[...], got: [String: [Title]] = [:]
        await withTaskGroup(of: (String, [Title]).self) { g in
            func next() { if let p = todo.popFirst() { g.addTask { (p, ((try? await Catalog.load(p)) ?? []).map(slim)) } } }
            for _ in 0..<once { next() }; for await (p, l) in g { if !l.isEmpty { got[p] = l }; next() } }
        return got
    }
    private static func slim(_ t: Title) -> Title { var t = t; if t.description != nil { t.story = t.description }; t.description = nil; return t }   // everything else about a film is asked for when it is looked at
    private static func read() async -> Kept? { await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }.value }
    /// Today's rows, and the films that open Home. What was kept is there at once; a fresh choice is fetched quietly for the next visit.
    @MainActor static func rows(_ visits: [Visit]) async -> (rows: [Row], lead: [Title]) {
        var kept = await read(); if kept?.pages["movie/top"] == nil { kept = Kept(made: .distantPast, pages: await fetch(first + lists)) }
        guard let k = kept, !k.pages.isEmpty else { return ([], []) }; know(k.pages)
        if -k.made.timeIntervalSinceNow > 12 * 3600 || k.pages["movie/top"]?.contains(where: { $0.story != nil && $0.director != nil }) != true || k.pages[loved] == nil { Task { @MainActor in try? await Task.sleep(for: .seconds(8)); var p = await fetch(wide(), at: 2); guard p.count > 30 else { return }; know(p); for (n, l) in await Tmdb.rows(pool) { p[world + n] = l.map(slim) }; let all = p
            await Task.detached(priority: .utility) { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(Kept(made: Date(), pages: all)) { try? d.write(to: file, options: .atomic) } }.value } }
        let v = visits; return await Task.detached(priority: .userInitiated) { compose(k.pages, v) }.value
    }
    /// A key for TMDB was added: its rows are fetched now, for the next time Home is made.
    @MainActor static func more() async { guard var k = await read() else { return }; let r = await Tmdb.rows(pool); guard !r.isEmpty else { return }; for (n, l) in r { k.pages[world + n] = l.map(slim) }; let new = k; await Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(new) { try? d.write(to: file, options: .atomic) } }.value }
    private static let world = "tmdb:"   // these lists stay out of `pool`, which Velvet searches when you ask it for a film
    @MainActor private static func know(_ p: [String: [Title]]) { for (n, l) in p where !n.hasPrefix(world) { for t in l where pool[t.id] == nil || pool[t.id]!.director == nil { pool[t.id] = t } } }

    private static func year(_ t: Title) -> Int { t.year }
    private static func rating(_ t: Title) -> Double { Double(t.imdbRating ?? "") ?? 0 }
    private static func compose(_ p: [String: [Title]], _ visits: [Visit]) -> (rows: [Row], lead: [Title]) {
        let now = ISO8601DateFormatter().string(from: Date()), this = Calendar.current.component(.year, from: Date()), watched = Set(visits.map(\.title.id)); var used = Set<String>(), rows: [Row] = []
        func out(_ t: Title) -> Bool { (t.released.map { $0 < now } ?? true) && !(t.background ?? "").isEmpty }   // nothing that can't be seen yet
        func list(_ paths: [String]) -> [Title] { var s = Set<String>(); return paths.flatMap { p[$0] ?? [] }.filter { out($0) && s.insert($0.id).inserted } }
        /// Thirty of them. The best known are the likeliest, but never the same ones every time.
        func add(_ name: String, _ l: [Title], loose: Double = 1.6, least: Int = 12, like: Title? = nil) { let c = l.filter { !used.contains($0.id) }; guard c.count >= least else { return }
            let pick = c.enumerated().map { ($1, Double($0) + Double.random(in: 0...max(12, Double(c.count) * loose))) }.sorted { $0.1 < $1.1 }.prefix(30).map(\.0); used.formUnion(pick.map(\.id)); rows.append(Row(id: name, titles: pick, like: like)) }
        let films = list(p.keys.filter { $0.hasPrefix("movie/") }.sorted()), shows = list(p.keys.filter { $0.hasPrefix("series/") }.sorted()), good = films.filter { rating($0) >= 6.2 }
        func ten(_ name: String, _ path: String) -> Row? { let l = Array(list([path]).prefix(10)); guard l.count == 10 else { return nil }; used.formUnion(l.map(\.id)); return Row(id: name, titles: l, look: .ten) }
        // the films that open Home: well liked, known now, films and series in turn
        func lead(_ paths: [String]) -> [Title] { Array(list(paths).prefix(45).filter { rating($0) >= 6.9 && !watched.contains($0.id) && !($0.logo ?? "").isEmpty }.enumerated().map { ($1, Double($0) + Double.random(in: 0...26)) }.sorted { $0.1 < $1.1 }.prefix(4).map(\.0)) }
        let a = lead(["movie/top", "movie/top/skip=50"]), z = lead(["series/top", "series/top/skip=50"]), top = (0..<4).flatMap { i in [i < a.count ? a[i] : nil, i < z.count ? z[i] : nil].compactMap { $0 } }
        let tenFilms = ten("Top 10 Films", "movie/top"), tenShows = ten("Top 10 Series", "series/top"); used.formUnion(top.map(\.id))
        // what TMDB adds: what is watched everywhere right now, and films in other languages
        var world: [Row] = []; if Tmdb.on { for k in p.keys.filter({ $0.hasPrefix(Self.world) }).sorted(by: { a, b in (a.hasSuffix(Tmdb.trend) ? 0 : 1, a) < (b.hasSuffix(Tmdb.trend) ? 0 : 1, b) }) { let l = list([k]).filter { !used.contains($0.id) }; guard l.count >= 8 else { continue }; used.formUnion(l.map(\.id)); world.append(Row(id: String(k.dropFirst(Self.world.count)), titles: l, look: k.hasSuffix(Tmdb.trend) ? .grand : .poster)) }; if world.count > 1 { world = Array(world.prefix(1)) + world.dropFirst().shuffled() } }
        let known = Dictionary((films + shows).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), prizes = Row(id: "Best Picture Winners", titles: best.map { b in known[b.id] ?? Title(id: b.id, type: "movie", name: b.name) }, look: .grand, years: Dictionary(best.map { ($0.id, $0.year) }, uniquingKeysWith: { a, _ in a }))
        // what goes with a film: roughly by its kind for now, and by its story as soon as the Mac has compared them (`Alike`)
        func near(_ t: Title, _ name: String) -> Row { let mine = Set(t.genres ?? []); return Row(id: name, titles: [t] + (t.type == "series" ? shows : films).filter { $0.id != t.id && !watched.contains($0.id) && rating($0) >= 6.8 }.map { ($0, Double(mine.intersection($0.genres ?? []).count) * 2 + rating($0)) }.sorted { $0.1 > $1.1 }.prefix(16).map(\.0), look: .near, like: t) }
        func at<T: RandomAccessCollection>(_ l: T, _ i: Int) -> T.Element? where T.Index == Int { i < l.count ? l[l.startIndex + i] : nil }
        var timely: Row?, homes: [Row] = [], close: [Row] = [], told = Set<String>(); for v in visits where close.count < 2 && !(v.title.genres ?? []).isEmpty && told.insert(v.title.id).inserted { close.append(near(v.title, "Because You Watched \(v.title.name)")) }
        if let t = films.filter({ rating($0) >= 8.2 && ($0.genres ?? []).count > 1 && !told.contains($0.id) }).randomElement() { close.append(near(t, "If You Liked \(t.name)")) }
        // everything a director has made that is worth seeing, in the order it came out
        var by: [String: [Title]] = [:]; for t in films where rating(t) >= 6.3 { for d in t.director?.list ?? [] { by[d, default: []].append(t) } }
        let makers = by.filter { $0.value.count >= 5 && $0.value.map(rating).reduce(0, +) / Double($0.value.count) >= 7.1 }.shuffled().prefix(3).map { Row(id: "by " + $0.key, titles: $0.value.sorted { rating($0) > rating($1) }.prefix(10).sorted { ($0.year, $0.name) < ($1.year, $1.name) }, look: .maker, name: $0.key) }
        // the best of every year of a decade
        let times = [(1970, "The Seventies"), (1980, "The Eighties"), (1990, "The Nineties"), (2000, "The 2000s"), (2010, "The 2010s")].compactMap { d, n -> Row? in let l = (d...(d + 9)).flatMap { y in films.filter { $0.year == y && rating($0) >= 7 }.sorted { rating($0) > rating($1) }.prefix(3) }; return Set(l.map(\.year)).count >= 7 ? Row(id: n, titles: l, look: .time) : nil }.shuffled().prefix(2)
        // how late it gets, from the shortest to the longest
        let spare = films.filter { (62...175).contains($0.minutes) && rating($0) >= 7.2 && !used.contains($0.id) }.shuffled().prefix(16).sorted { $0.minutes < $1.minutes }, clock = spare.count >= 10 ? Row(id: "If You Start Now", titles: spare, look: .clock) : nil
        // what the season asks for, and what people watch where they pay for it: three of the houses each time
        if let s = season(Date()) { let l = (s.path.map { list([$0]) } ?? films.filter { t in s.kinds.allSatisfy { (t.genres ?? []).contains($0) } }).filter { rating($0) >= 6.4 && !used.contains($0.id) }; if l.count >= 8 { let pick = l.prefix(26).enumerated().map { ($1, Double($0) + Double.random(in: 0...14)) }.sorted { $0.1 < $1.1 }.prefix(14).map(\.0); used.formUnion(pick.map(\.id)); timely = Row(id: s.name, titles: pick, look: .grand) } }
        for (n, c) in houses.shuffled() where homes.count < 3 { let a = list([chart("movie", c)]).filter { rating($0) >= 6 && !used.contains($0.id) }.prefix(9), z = list([chart("series", c)]).filter { rating($0) >= 6.6 && !used.contains($0.id) && !a.contains($0) }.prefix(9), l = (0..<9).flatMap { i in [at(a, i), at(z, i)].compactMap { $0 } }; if l.count >= 12 { used.formUnion(l.map(\.id)); homes.append(Row(id: "On \(n)", titles: l, look: .house, name: n)) } }
        // one film alone
        var alone: [Row] = []; func one(_ n: String, _ l: [Title]) { if let t = l.filter({ !used.contains($0.id) && !watched.contains($0.id) && !($0.logo ?? "").isEmpty }).randomElement() { used.insert(t.id); alone.append(Row(id: "alone \(t.id)", titles: [t], look: .single, name: n)) } }
        one("A Hidden Gem", list(p.keys.filter { $0.hasPrefix("movie/top/skip=") && $0.count > 18 }.sorted()).filter { rating($0) >= 7.6 }); one("Among the Best Series Ever Made", shows.filter { rating($0) >= 8.8 }); one("Worth an Evening", films.filter { rating($0) >= 8.1 && $0.minutes >= 100 })
        used.formUnion(best.map(\.id) + spare.map(\.id) + makers.flatMap(\.titles).map(\.id))
        add("For People Who Love Films", list([loved]), loose: 0.9); let devoted = rows.popLast(); add("Popular Series", list(["series/top", "series/top/skip=50", "series/top/skip=100"]), loose: 0.5, least: 1); add("New Films", films.filter { year($0) >= this - 1 && rating($0) >= 5.8 }); add("New Series", shows.filter { year($0) >= this - 1 && rating($0) >= 6.5 }); add("Popular Films", list(["movie/top", "movie/top/skip=50", "movie/top/skip=100"]), loose: 0.5, least: 1)
        let names = ["Comedy": "Comedies", "Thriller": "Thrillers", "Horror": "Horror", "Documentary": "Documentaries", "Animation": "Animated Films", "Romance": "Romance", "Family": "For the Family", "War": "War Films", "History": "True Stories & History", "Mystery": "Mysteries", "Adventure": "Adventures"]
        let more: [(String, [Title])] = self.films.map { g in (names[g] ?? "\(g) Films", good.filter { ($0.genres ?? []).contains(g) }) } + series.map { g in (g == "Documentary" ? "Documentary Series" : "\(g) Series", shows.filter { ($0.genres ?? []).contains(g) && rating($0) >= 6.8 }) } + [("Acclaimed Films", films.filter { rating($0) >= 8 }), ("Acclaimed Series", shows.filter { rating($0) >= 8.6 })]
        for (n, l) in more.shuffled() where rows.count < 14 { add(n, l) }
        // no two of the same form in a row, and posters as the rest in between
        let front: [Row?] = [tenFilms, timely, at(world, 0), at(close, 0), at(homes, 0), at(rows, 0), at(world, 1), prizes, at(makers, 0), at(alone, 0), clock, tenShows, at(world, 2), at(homes, 1), devoted, at(times, 0), at(world, 3), at(close, 1), at(rows, 1), at(alone, 1), at(rows, 2), at(world, 4), at(makers, 1), at(homes, 2), at(rows, 3), at(world, 5), at(times, 1), at(world, 6), at(rows, 4), at(close, 2), at(rows, 5), at(alone, 2), at(rows, 6), at(makers, 2)]
        return (front.compactMap { $0 } + rows.dropFirst(7), top.isEmpty ? Array(films.prefix(6)) : top)
    }

    /// The Academy's best pictures, with the year of the ceremony, checked against Wikidata.
    private static let best: [(year: Int, id: String, name: String)] = [(2026, "tt30144839", "One Battle After Another"), (2025, "tt28607951", "Anora"), (2024, "tt15398776", "Oppenheimer"), (2023, "tt6710474", "Everything Everywhere All at Once"), (2022, "tt10366460", "CODA"), (2021, "tt9770150", "Nomadland"), (2020, "tt6751668", "Parasite"), (2019, "tt6966692", "Green Book"), (2018, "tt5580390", "The Shape of Water"), (2017, "tt4975722", "Moonlight"), (2016, "tt1895587", "Spotlight"), (2015, "tt2562232", "Birdman"), (2014, "tt2024544", "12 Years a Slave"), (2013, "tt1024648", "Argo"), (2012, "tt1655442", "The Artist"), (2011, "tt1504320", "The King's Speech"), (2010, "tt0887912", "The Hurt Locker"), (2009, "tt1010048", "Slumdog Millionaire"), (2008, "tt0477348", "No Country for Old Men"), (2007, "tt0407887", "The Departed"), (2005, "tt0405159", "Million Dollar Baby"), (2004, "tt0167260", "The Lord of the Rings: The Return of the King"), (2002, "tt0268978", "A Beautiful Mind"), (2001, "tt0172495", "Gladiator"), (2000, "tt0169547", "American Beauty"), (1998, "tt0120338", "Titanic"), (1995, "tt0109830", "Forrest Gump"), (1994, "tt0108052", "Schindler's List"), (1992, "tt0102926", "The Silence of the Lambs"), (1985, "tt0086879", "Amadeus"), (1977, "tt0075148", "Rocky"), (1975, "tt0071562", "The Godfather Part II"), (1973, "tt0068646", "The Godfather"), (1944, "tt0034583", "Casablanca")]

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
