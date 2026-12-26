import NaturalLanguage

/// What stands closest to a film. Apple's own language model reads the stories on this Mac; what a film is about counts as much as what kind it is. Nothing leaves the Mac for it.
enum Alike {
    private static let lock = NSLock(); private static var read: [String: [Float]] = [:]
    static func of(_ t: Title, among pool: [Title], leaving out: Set<String>, calm: Bool = false) async -> [Title] {
        await Task.detached(priority: calm ? .utility : .userInitiated) { () -> [Title] in
            func rate(_ x: Title) -> Double { Double(x.imdbRating ?? "") ?? 0 }; func year(_ x: Title) -> Double { Double((x.releaseInfo ?? "").prefix(4)) ?? 2000 }; func stem(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "the ", with: "").split { !$0.isLetter && !$0.isNumber }.first.map(String.init) ?? s }
            let all = pool.filter { $0.type == t.type }, n = Double(max(1, all.count)); var count: [String: Double] = [:]; for x in all { for g in x.genres ?? [] { count[g, default: 0] += 1 } }
            func rare(_ g: String) -> Double { log(n / max(1, count[g] ?? 1)) + 0.05 }; func weight(_ g: [String]) -> Double { sqrt(g.reduce(0) { $0 + rare($1) * rare($1) }) }
            let mine = t.genres ?? [], w = max(0.001, weight(mine)); func kind(_ x: Title) -> Double { let g = x.genres ?? [], both = g.filter(mine.contains).reduce(0) { $0 + rare($1) * rare($1) }; return both / (w * max(0.001, weight(g))) }
            let near = all.filter { $0.id != t.id && !out.contains($0.id) && rate($0) >= 6.5 && !($0.background ?? "").isEmpty }.map { ($0, kind($0)) }.filter { $0.1 > 0.2 }.sorted { ($0.1 + rate($0.0) * 0.03) > ($1.1 + rate($1.0) * 0.03) }.prefix(260); let list = [t] + near.map(\.0)
            await withTaskGroup(of: Void.self) { g in for p in 0..<3 { g.addTask { guard let e = NLEmbedding.sentenceEmbedding(for: .english) else { return }; for i in stride(from: p, to: list.count, by: 3) { let x = list[i], s = x.story ?? x.description ?? ""; if s.count < 20 || lock.withLock({ read[x.id] != nil }) { continue }; if let v = autoreleasepool(invoking: { e.vector(for: s) }) { lock.withLock { read[x.id] = v.map(Float.init) } } } } } }
            let known = lock.withLock { read }; var mean = [Float](repeating: 0, count: 512), m: Float = 0; for x in list { if let v = known[x.id], v.count == 512 { for i in 0..<512 { mean[i] += v[i] }; m += 1 } }; if m > 0 { for i in 0..<512 { mean[i] /= m } }
            func about(_ a: [Float], _ b: [Float]) -> Double { var s: Float = 0, p: Float = 0, q: Float = 0; for i in 0..<512 { let u = a[i] - mean[i], v = b[i] - mean[i]; s += u * v; p += u * u; q += v * v }; return p > 0 && q > 0 ? Double(s / (p * q).squareRoot()) : 0 }
            let ranked = near.map { x, k -> (Title, Double) in let a = known[t.id].flatMap { u in known[x.id].map { about(u, $0) } } ?? 0; return (x, 0.55 * k + 0.55 * a + 0.16 * max(0, 1 - abs(rate(x) - rate(t)) / 2.2) + 0.06 * exp(-abs(year(x) - year(t)) / 15)) }.sorted { $0.1 > $1.1 }
            var seen: Set<String> = [stem(t.name)]; return Array(ranked.map(\.0).filter { seen.insert(stem($0.name)).inserted }.prefix(20))   // not one series of sequels
        }.value
    }
}
