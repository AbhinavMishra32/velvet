import Foundation

/// What Wikidata knows about a film: its prizes and who won them, what the critics say, and from what age it is meant to be seen. It is asked one thing at a time and with nothing but the film's number, and the answer is kept for a month.
enum Wiki {
    struct Film: Codable, Equatable { struct Prize: Codable, Equatable { let name: String, won: Bool, year: Int?, who: [String] }; var made = Date(), prizes: [Prize] = [], fresh: Int?, reviews: Int?, meta: Int?, mean: String?, ages: [String: String] = [:], page: String?   // page: its place at Rotten Tomatoes
        /// The rating of the country you are in, or else the American one, which nearly every film has.
        var age: String? { ages[Locale.current.region?.identifier ?? ""] ?? ages["US"] } }
    private static let desk = Desk(), room = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/films")
    static func film(_ t: Title) async -> Film? {
        let id = String(t.id.prefix { $0.isLetter || $0.isNumber }); guard id.hasPrefix("tt") else { return nil }; let file = room.appendingPathComponent(id + ".json")
        if let d = try? Data(contentsOf: file), let f = try? JSONDecoder().decode(Film.self, from: d), -f.made.timeIntervalSinceNow < 30 * 86400, f.page != nil && f.meta != nil || f.made.timeIntervalSince1970 > 1_798_572_000 { return f }
        guard let f = await desk.ask(id) else { return nil }; try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(f) { try? d.write(to: file, options: .atomic) }; return f
    }
    /// Where the film's page at Rotten Tomatoes is. It is known before the rest of the answer.
    static func page(_ t: Title) async -> String? { let id = String(t.id.prefix { $0.isLetter || $0.isNumber }), all = Task { await film(t) }; for _ in 0..<160 { if let p = await desk.pages[id] { return p.isEmpty ? nil : p }; if let d = try? Data(contentsOf: room.appendingPathComponent(id + ".json")), let f = try? JSONDecoder().decode(Film.self, from: d), f.page != nil { return f.page }; try? await Task.sleep(for: .milliseconds(60)); if Task.isCancelled { return nil } }; return await all.value?.page }
    /// One question after the other, as Wikidata asks of everybody.
    private actor Desk {
        var pages: [String: String] = [:]; private var free = Date.distantPast, line: Task<Void, Never>?
        private func get(_ q: [String: String]) async -> [String: Any]? {
            var u = URLComponents(string: "https://www.wikidata.org/w/api.php")!; u.queryItems = ([("format", "json")] + q.map { ($0.key, $0.value) }).map { .init(name: $0.0, value: $0.1) }; var r = URLRequest(url: u.url!, timeoutInterval: 10); r.setValue("FilmLibrary/1.0", forHTTPHeaderField: "User-Agent")
            for _ in 0..<2 { let rest = free.timeIntervalSinceNow; if rest > 0 { try? await Task.sleep(for: .seconds(min(20, rest))) }; if Task.isCancelled { return nil }
                guard let (d, a) = try? await URLSession.shared.data(for: r), let h = a as? HTTPURLResponse else { return nil }; if h.statusCode == 200 { return try? JSONSerialization.jsonObject(with: d) as? [String: Any] }
                guard h.statusCode == 429 || h.statusCode == 503 else { return nil }; free = Date().addingTimeInterval(min(20, Double(h.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 4)) }
            return nil
        }
        func ask(_ id: String) async -> Film? {
            guard let s = await get(["action": "query", "list": "search", "srsearch": "haswbstatement:P345=\(id)", "srlimit": "1"]), let hits = (s["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return nil }; guard let q = hits.first?["title"] as? String else { pages[id] = ""; return Film() }   // nobody has written it down
            guard let e = await get(["action": "wbgetentities", "ids": q, "props": "claims"]), let c = ((e["entities"] as? [String: Any])?[q] as? [String: Any])?["claims"] as? [String: [[String: Any]]] else { return nil }
            func value(_ s: [String: Any]?) -> Any? { (s?["datavalue"] as? [String: Any])?["value"] }; func ident(_ v: Any?) -> String? { (v as? [String: Any])?["id"] as? String }; func more(_ s: [String: Any], _ p: String) -> [Any] { ((s["qualifiers"] as? [String: Any])?[p] as? [[String: Any]] ?? []).compactMap { value($0) } }; func time(_ s: [String: Any]) -> String { ((more(s, "P585").first as? [String: Any])?["time"] as? String) ?? "" }
            var f = Film(); f.page = (c["P1258"] ?? []).compactMap { value($0["mainsnak"] as? [String: Any]) as? String }.first; pages[id] = f.page ?? ""; var raw: [(String, Bool, Int?, [String])] = [], ages: [String: String] = [:]
            for (p, won) in [("P166", true), ("P1411", false)] { for s in c[p] ?? [] { if let a = ident(value(s["mainsnak"] as? [String: Any])) { raw.append((a, won, Int(time(s).dropFirst().prefix(4)), (more(s, "P1346") + more(s, "P2453")).compactMap(ident))) } } }
            for s in (c["P444"] ?? []).filter({ s in more(s, "P447").contains { ident($0) == "Q105584" } }).sorted(by: { time($0) < time($1) }) { guard let v = value(s["mainsnak"] as? [String: Any]) as? String else { continue }   // Rotten Tomatoes, the latest word last
                if v.hasSuffix("%"), let n = Int(v.dropLast()) { f.fresh = n; f.reviews = ((more(s, "P7887").first as? [String: Any])?["amount"] as? String).flatMap { Int($0.drop { $0 == "+" }) } } else if v.hasSuffix("/10") { f.mean = String(v.dropLast(3)) } }
            f.meta = (c["P444"] ?? []).filter { s in more(s, "P447").contains { ident($0) == "Q150248" } }.sorted { time($0) < time($1) }.compactMap { (value($0["mainsnak"] as? [String: Any]) as? String).flatMap { $0.hasSuffix("/100") ? Int($0.dropLast(4)) : nil } }.last   // Metacritic
            for (p, k) in [("P1657", "US"), ("P6452", "IN"), ("P2629", "GB"), ("P1981", "DE")] { if let a = (c[p] ?? []).compactMap({ ident(value($0["mainsnak"] as? [String: Any])) }).first { ages[k] = a } }
            let all = Array(Set(raw.flatMap { [$0.0] + $0.3 } + ages.values)); var name: [String: String] = [:]
            for k in stride(from: 0, to: all.count, by: 50) { guard let l = await get(["action": "wbgetentities", "ids": all[k..<min(all.count, k + 50)].joined(separator: "|"), "props": "labels", "languages": "en|mul"]), let d = l["entities"] as? [String: [String: Any]] else { return nil }
                for (i, x) in d { let w = x["labels"] as? [String: [String: Any]]; name[i] = (w?["en"] ?? w?["mul"])?["value"] as? String } }
            f.prizes = raw.compactMap { r in name[r.0].map { .init(name: $0, won: r.1, year: r.2, who: r.3.compactMap { name[$0] }) } }
            for (k, a) in ages { if let n = name[a]?.replacingOccurrences(of: " certificate", with: ""), n.count < 10 { f.ages[k] = n } }
            return f
        }
    }
}
