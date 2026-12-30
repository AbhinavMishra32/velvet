import Foundation
import os

/// The keys to services of your own: a debrid service, and the film database TMDB. In a file only this user can read, like the sign-in to ChatGPT, and never in a log.
enum Purse {
    struct Card: Codable, Equatable { var house: Debrid.House?, debrid = "", peers = true, film = "" }   // peers: what the service doesn't have may come from other people
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/keys.json")
    static let off = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil   // tests never touch your keys
    private static let held = OSAllocatedUnfairLock<Card>(initialState: load())
    private static func load() -> Card {
        #if TESTS
        let e = ProcessInfo.processInfo.environment; if off { return Card(house: e["TEST_DEBRID"].flatMap(Debrid.House.init), debrid: e["TEST_DEBRID"] == nil ? "" : "stand-in", peers: e["TEST_PEERS"] != "0", film: e["TEST_TMDB"] == nil ? "" : "stand-in") }
        #endif
        guard !off, let d = try? Data(contentsOf: file) else { return Card() }; return (try? JSONDecoder().decode(Card.self, from: d)) ?? Card()
    }
    static var card: Card { held.withLock { $0 } }
    static func set(_ f: (inout Card) -> Void) throws {
        var c = card; f(&c); if !off { let m = FileManager.default, dir = file.deletingLastPathComponent(); try m.createDirectory(at: dir, withIntermediateDirectories: true); let new = dir.appendingPathComponent(".keys-\(UUID().uuidString)")
            guard m.createFile(atPath: new.path, contents: try JSONEncoder().encode(c), attributes: [.posixPermissions: 0o600]) else { throw Failure("The key couldn’t be saved.") }
            if m.fileExists(atPath: file.path) { _ = try m.replaceItemAt(file, withItemAt: new) } else { try m.moveItem(at: new, to: file) }; try m.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let done = c; held.withLock { $0 = done }
    }
}

/// A service that has already loaded a film hands it over from its own server, instead of many strangers doing it. The film is the same file. What it hasn't got comes from peers as before, if you allow that.
enum Debrid {
    enum House: String, Codable, CaseIterable, Identifiable { case torbox, realdebrid, premiumize, alldebrid
        var id: String { rawValue }
        var name: String { switch self { case .torbox: "TorBox"; case .realdebrid: "Real-Debrid"; case .premiumize: "Premiumize"; case .alldebrid: "AllDebrid" } }
        /// Where it shows you your key.
        var page: URL { let s = switch self { case .torbox: "https://torbox.app/settings"; case .realdebrid: "https://real-debrid.com/apitoken"; case .premiumize: "https://www.premiumize.me/account"; case .alldebrid: "https://alldebrid.com/apikeys" }; return URL(string: s)! }
        /// Only two of them still say beforehand what they have. The others are asked when you press Play.
        var tells: Bool { self == .torbox || self == .premiumize }
        fileprivate var base: String {
            #if TESTS
            if let t = ProcessInfo.processInfo.environment["TEST_DEBRID_AT"] { return t }
            #endif
            return switch self { case .torbox: "https://api.torbox.app/v1/api/"; case .realdebrid: "https://api.real-debrid.com/rest/1.0/"; case .premiumize: "https://www.premiumize.me/api/"; case .alldebrid: "https://api.alldebrid.com/" } } }
    /// link: it plays from there. absent: it hasn't got it. trouble: something is wrong with the service or the account, in words.
    enum Answer: Equatable, Sendable { case link(String), absent, trouble(String)
        var words: String { if case .trouble(let s) = self { return s }; return "\(house?.name ?? "Your debrid service") doesn’t have this version." } }

    static var house: House? { let c = Purse.card; return c.debrid.isEmpty ? nil : c.house }
    static var on: Bool { house != nil }; static var peers: Bool { !on || Purse.card.peers }
    /// How a film says where it comes from, everywhere in the same words: `short` where it begins, `long` where somebody asks.
    static func aside(_ a: Answer) -> (short: String, long: String) { let n = house?.name ?? "the service"; if case .trouble(let s) = a { return ("\(n) isn’t available", s) }; return ("Not on \(n)", "\(n) doesn’t have this version.") }
    /// Whether looking for the people who share it ahead of time is of any use, and allowed.
    static func crowd(_ held: Bool, _ hash: String? = nil) -> Bool { guard let h = house else { return true }; return Purse.card.peers && !held && (h.tells || lacks(hash)) }
    /// It was asked, and hasn't got it.
    static func lacks(_ hash: String?) -> Bool { guard let h = house, !h.tells, let x = hash?.lowercased() else { return false }; return ledger.has(h.rawValue, x) == false }
    static func mark(_ hash: String, _ file: Int?) -> String { "debrid/\(hash.lowercased())/\(file.map(String.init) ?? "x")" }

    // MARK: which file
    /// What the add-on said about a file. Without it, a whole season in one torrent would be guesswork.
    struct Hint: Codable, Equatable, Sendable { var name: String?, season: Int?, episode: Int? }
    struct Leaf: Equatable { let id: String, path: String, size: Int64; var place: Int? = nil, link: String? = nil   // place: its number in the torrent, where the service keeps to that
        var name: String { (path as NSString).lastPathComponent } }
    private static let films: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "webm", "wmv", "mpg", "mpeg"]
    static func isFilm(_ p: String) -> Bool { films.contains((p as NSString).pathExtension.lowercased()) }
    /// Season and episode, as file names write them: S01E05, 1x05, S01E05E06.
    static func numbers(_ s: String) -> (season: Int, episodes: ClosedRange<Int>)? {
        guard let m = s.firstMatch(of: #/(?i)(?:^|[^a-z0-9])s(\d{1,2})[ ._-]*e(\d{1,3})(?:[ ._]*-?[ ._]*e(\d{1,3}))?(?![0-9])/#), let a = Int(m.1), let b = Int(m.2) else {
            guard let m = s.firstMatch(of: #/(?:^|[^A-Za-z0-9])(\d{1,2})x(\d{2,3})(?![0-9])/#), let a = Int(m.1), let b = Int(m.2) else { return nil }; return (a, b...b) }
        let c = m.3.flatMap { Int($0) } ?? b; return (a, b...max(b, c)) }
    /// The file that was meant, or nil if that isn't certain. Never another episode than the one you chose.
    static func pick(_ all: [Leaf], _ index: Int?, _ h: Hint?) -> Leaf? {
        let l = all.filter { isFilm($0.path) && $0.name.range(of: "(^|[^a-z])sample([^a-z]|$)", options: [.regularExpression, .caseInsensitive]) == nil }; guard !l.isEmpty else { return nil }
        if let n = h?.name.map({ ($0 as NSString).lastPathComponent.lowercased() }), isFilm(n) { let same = l.filter { $0.name.lowercased() == n }; if same.count == 1 { return same[0] }; if let i = index, let x = same.first(where: { $0.place == i }) { return x } }
        if let s = h?.season, let e = h?.episode { let hit = l.filter { numbers($0.name).map { $0.season == s && $0.episodes.contains(e) } ?? false }; if let i = index, let x = hit.first(where: { $0.place == i }) { return x }; if let x = hit.max(by: { $0.size < $1.size }) { return x }
            if l.contains(where: { numbers($0.name) != nil }) { return nil } }   // the files say which episode they are, and this one isn't among them
        if let i = index, let x = l.first(where: { $0.place == i }) { return x }
        let big = l.sorted { $0.size > $1.size }; if big.count == 1 { return big[0] }; if h?.episode == nil, index == nil || big[0].size > big[1].size * 3 { return big[0] }; return nil
    }

    // MARK: what it remembers
    private struct Memory { var hints: [String: Hint] = [:], held: [String: (Date, Bool)] = [:], links: [String: (Date, Answer)] = [:], runs: [String: (UUID, Task<Answer, Never>)] = [:], mine: (Date, Set<String>)?, lies: (hashes: Set<String>, ids: Set<String>) = ([], []), peeks: [String: (UUID, Task<Void, Never>)] = [:], beats: [Double] = [], guests: [String: String] = [:], played: Set<String> = [] }   // lies: everything in the account, also what isn't finished. peeks: what is being looked at just now. beats: when something was asked. guests: what this app put into the account, by its number there. played: opened, so it stays
    private static let memory = OSAllocatedUnfairLock<Memory>(initialState: Memory())
    private static let place = "debrid.files"   // hints outlive the app: a film from the history is opened without asking the add-on again
    private static func hint(_ hash: String, _ file: Int?) -> Hint? { let k = mark(hash, file); return memory.withLock { $0.hints[k] } ?? (UserDefaults.standard.dictionary(forKey: place)?[k] as? Data).flatMap { try? JSONDecoder().decode(Hint.self, from: $0) } }
    private static func keep(_ h: Hint, _ hash: String, _ file: Int?) { guard !Purse.off, let d = try? JSONEncoder().encode(h) else { return }; var all = UserDefaults.standard.dictionary(forKey: place) ?? [:]; if all.count > 400 { all = [:] }; all[mark(hash, file)] = d; UserDefaults.standard.set(all, forKey: place) }
    /// Another key, or none: nothing that was known holds any more.
    static func forget() { let old = memory.withLock { m in let r = m.runs.values.map(\.1); m.held = [:]; m.links = [:]; m.runs = [:]; m.mine = nil; m.lies = ([], []); m.guests = [:]; return r }; ledger.clear(); old.forEach { $0.cancel() } }

    // MARK: asking
    /// Copies that the service has are marked: they start at once, however few people share them.
    static func look(_ l: [Version], _ id: String) async -> [Version] {
        guard let house, !l.isEmpty else { return l }; let p = id.split(separator: ":"), s = p.count == 3 ? Int(p[1]) : nil, e = p.count == 3 ? Int(p[2]) : nil
        memory.withLock { m in if m.hints.count > 4000 { m.hints = [:] }; for v in l { if let h = v.infoHash { m.hints[mark(h, v.fileIndex)] = Hint(name: isFilm(v.file) ? v.file : nil, season: s, episode: e) } } }
        guard house.tells else { let own = await account(of: house), then = { ledger.has(house.rawValue, $0) == true }; return l.map { v in guard v.url == nil, let h = v.infoHash?.lowercased(), own.contains(h) || then(h) else { return v }; var v = v; v.settle(house.name); return v }.map(sink) }
        let all = Array(Set(l.compactMap { $0.url == nil ? $0.infoHash?.lowercased() : nil })), now = Date()
        let ask = memory.withLock { m in all.filter { m.held[$0].map { now.timeIntervalSince($0.0) > 600 } ?? true } }
        if !ask.isEmpty, let got = await holds(house, ask) { memory.withLock { m in if m.held.count > 6000 { m.held = [:] }; for h in ask { m.held[h] = (now, got.contains(h)) } } }
        let has = memory.withLock { m in Set(all.filter { m.held[$0]?.1 == true }) }; return l.map { v in guard v.url == nil, let h = v.infoHash?.lowercased(), has.contains(h) else { return v }; var v = v; v.settle(house.name); return v }
    }
    // Two of them don't say what they have. What is certain is what they have given you before, and what lies in your account; add-ons mark the same things, from what others have played. The rest is found out by looking.
    private static let ledger = Ledger(Purse.off ? nil : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/debrid.json"))
    /// Worth asking about: nobody has, or it was too long ago.
    static func asks(_ hash: String) -> Bool { guard let h = house, !h.tells else { return false }; return ledger.stale(h.rawValue, hash.lowercased()) }
    private static func prove(_ h: House, _ hash: String, _ a: Answer) { guard !h.tells else { return }; let x = hash.lowercased(); switch a { case .link: ledger.put(h.rawValue, x, true); case .absent: ledger.put(h.rawValue, x, false); memory.withLock { m in _ = m.mine?.1.remove(x) }; case .trouble: return } }
    /// What was found out since the list came is marked, without asking anybody. Where nobody else may be asked, what it hasn't got goes to the end.
    static func learn(_ l: [Version]) -> [Version] { guard let h = house, !h.tells else { return l }; let own = memory.withLock { $0.mine?.1 ?? [] }; return l.map { v in guard v.url == nil, let x = v.infoHash?.lowercased(), own.contains(x) || ledger.has(h.rawValue, x) == true else { return sink(v) }; var v = v; v.settle(h.name); return v } }
    private static func sink(_ v: Version) -> Version { guard v.isTorrent, !peers, lacks(v.infoHash) else { return v }; var v = v; v.miss(); return v }
    private static func account(of h: House) async -> Set<String> {
        guard h == .realdebrid else { return [] }; if let (d, s) = memory.withLock({ $0.mine }), -d.timeIntervalSinceNow < 300 { return s }
        guard let l = try? await everything(h) else { return memory.withLock { $0.mine?.1 ?? [] } }; return keep(l) }
    private static func everything(_ h: House) async throws -> [[String: Any]] { var all: [[String: Any]] = []; for p in 1...10 { let l = (try await call(h, "torrents?limit=500&page=\(p)", wait: 6))[list] as? [[String: Any]] ?? []; all += l; if l.count < 500 { break } }; return all }
    @discardableResult private static func keep(_ l: [[String: Any]]) -> Set<String> { func hash(_ x: [String: Any]) -> String? { (x["hash"] as? String)?.lowercased() }; let s = Set(l.filter { $0["status"] as? String == "downloaded" }.compactMap(hash)); memory.withLock { $0.mine = (Date(), s); $0.lies = (Set(l.compactMap(hash)), Set(l.compactMap { $0["id"] as? String })) }; return s }
    private static func holds(_ h: House, _ l: [String]) async -> Set<String>? {
        await withTaskGroup(of: Set<String>?.self) { g in for i in stride(from: 0, to: l.count, by: 100) { let part = Array(l[i..<min(l.count, i + 100)]); g.addTask {
            if h == .torbox { guard let r = try? await call(h, "torrents/checkcached?format=list", json: ["hashes": part], wait: 6) else { return nil }; return Set((r["data"] as? [[String: Any]] ?? []).compactMap { ($0["hash"] as? String)?.lowercased() }) }
            guard let r = try? await call(h, "cache/check", form: part.map { ("items[]", $0) }, wait: 6), let a = r["response"] as? [Bool], a.count == part.count else { return nil }; return Set(zip(part, a).filter(\.1).map(\.0)) } }
            var all = Set<String>(), any = false; for await x in g { if let x { all.formUnion(x); any = true } }; return any ? all : nil } }
    /// The film's address at the service. Asked twice at the same time, it is fetched once.
    static func link(_ hash: String, _ trackers: [String], _ file: Int?) async -> Answer { memory.withLock { m in m.played.insert(hash.lowercased()); m.guests[hash.lowercased()] = nil }; return await glance(hash, trackers, file) }
    /// It was only looked at: what this app put into the account for that goes out again. What you had there yourself is never touched.
    static func back(_ hash: String) async { let x = hash.lowercased(); let id: String? = memory.withLock { m in guard !m.played.contains(x), let i = m.guests.removeValue(forKey: x) else { return nil }; for k in m.links.keys where k.hasPrefix("debrid/\(x)/") { m.links[k] = nil }; m.mine?.1.remove(x); return i }
        if let id { _ = try? await call(.realdebrid, "torrents/delete/\(id)", method: "DELETE") } }
    /// The same, without opening it.
    static func glance(_ hash: String, _ trackers: [String], _ file: Int?) async -> Answer {
        guard let house else { return .absent }; let k = mark(hash, file), mine = UUID()
        let t: Task<Answer, Never> = memory.withLock { m in
            if let (d, a) = m.links[k], -d.timeIntervalSinceNow < (a == .absent ? 180 : 1200) { return Task { a } }; if let r = m.runs[k] { return r.1 }
            let look = m.peeks[hash.lowercased()]?.1, t = Task { await look?.value; let h = hint(hash, file); var a: Answer; do { a = try await fetch(house, hash.lowercased(), trackers, file, h) } catch let r as Refused { a = r.words.map { .trouble($0) } ?? .absent } catch { a = Task.isCancelled ? .absent : .trouble("\(house.name) can’t be reached right now.") }
                if case .link(let s) = a { if let u = URL(string: s), u.scheme == "https" || u.host == "127.0.0.1" { if let h { keep(h, hash, file) } } else { a = .trouble("\(house.name) gave an address that can’t be used.") } }
                let done = a; if !Task.isCancelled { prove(house, hash, done) }; memory.withLock { m in guard m.runs[k]?.0 == mine else { return }; m.runs[k] = nil; if case .trouble = done {} else { if m.links.count > 200 { m.links = [:] }; m.links[k] = (Date(), done) } }; return done }
            m.runs[k] = (mine, t); return t }
        return await t.value
    }
    /// These addresses are good for some hours. This fetches the next one, for the same file.
    static func again(_ hash: String, _ trackers: [String], _ file: Int?) -> @Sendable () async -> String? { { spoil(hash, file); if case .link(let u) = await link(hash, trackers, file) { return u }; return nil } }
    /// An address that didn't work is not used a second time.
    static func spoil(_ hash: String, _ file: Int?) { memory.withLock { $0.links[mark(hash, file)] = nil } }

    /// Who the key belongs to, for the settings. Throws in words when the service refuses it.
    static func account(_ h: House, _ key: String) async throws -> String { do { return try await whose(h, key) } catch let r as Refused { throw Failure(r.status == 401 || r.status == 403 || r.words?.contains("key") == true ? "\(h.name) doesn’t accept this key." : r.words ?? "\(h.name) refused it.") } catch let f as Failure { throw f } catch { throw Failure("\(h.name) can’t be reached right now.") } }
    private static func whose(_ h: House, _ key: String) async throws -> String {
        func day(_ d: Date?) -> String { d.map { $0 < Date() ? "The plan has run out." : "Until \($0.formatted(date: .long, time: .omitted))" } ?? "" }; func iso(_ s: Any?) -> Date? { guard let s = s as? String else { return nil }; let f = ISO8601DateFormatter(); if let d = f.date(from: s) { return d }; f.formatOptions.insert(.withFractionalSeconds); return f.date(from: s) }
        switch h {
        case .torbox: let r = try await call(h, "user/me", key: key), d = r["data"] as? [String: Any] ?? [:]; guard let p = (d["plan"] as? NSNumber)?.intValue else { throw Failure("TorBox answered something unexpected.") }; if p == 0 { throw Failure("This TorBox account has no plan that other apps can use.") }; return day(iso(d["premium_expires_at"]))
        case .realdebrid: let r = try await call(h, "user", key: key); guard r["id"] != nil else { throw Failure("Real-Debrid answered something unexpected.") }; guard ((r["premium"] as? NSNumber)?.doubleValue ?? 0) > 0 else { throw Failure("This Real-Debrid account isn’t premium.") }; return day(iso(r["expiration"]))
        case .premiumize: let r = try await call(h, "account/info", key: key); guard let u = (r["premium_until"] as? NSNumber)?.doubleValue, u > Date().timeIntervalSince1970 else { throw Failure("This Premiumize account isn’t premium.") }; return day(Date(timeIntervalSince1970: u))
        case .alldebrid: let r = try await call(h, "v4/user", key: key), u = (r["data"] as? [String: Any])?["user"] as? [String: Any] ?? [:]; guard u["isPremium"] as? Bool == true || u["isTrial"] as? Bool == true else { throw Failure("This AllDebrid account isn’t premium.") }; return day((u["premiumUntil"] as? NSNumber).flatMap { $0.doubleValue > 0 ? Date(timeIntervalSince1970: $0.doubleValue) : nil }) }
    }

    // MARK: the four of them
    private static func fetch(_ h: House, _ hash: String, _ trackers: [String], _ file: Int?, _ hint: Hint?) async throws -> Answer {
        let magnet = magnet(hash, trackers)
        switch h {
        case .torbox:
            let made: [String: Any]; do { made = try await call(h, "torrents/createtorrent", form: [("magnet", magnet), ("add_only_if_cached", "true"), ("allow_zip", "false")], parts: true) } catch let e as Refused where e.code == "DOWNLOAD_NOT_CACHED" { return .absent }
            guard let id = ((made["data"] as? [String: Any])?["torrent_id"] as? NSNumber)?.intValue else { return .absent }
            let item = (try await call(h, "torrents/myitem?id=\(id)&bypass_cache=true"))["data"] as? [String: Any] ?? [:]
            let l = (item["files"] as? [[String: Any]] ?? []).compactMap { f -> Leaf? in guard let i = (f["id"] as? NSNumber)?.intValue, f["infected"] as? Bool != true, f["zipped"] as? Bool != true else { return nil }; return Leaf(id: "\(i)", path: f["name"] as? String ?? f["short_name"] as? String ?? "", size: (f["size"] as? NSNumber)?.int64Value ?? 0) }
            guard let x = pick(l, file, hint) else { return .absent }
            guard let u = (try await call(h, "torrents/requestdl?token=\(escape(Purse.card.debrid))&torrent_id=\(id)&file_id=\(x.id)&append_name=true"))["data"] as? String else { return .absent }; return .link(u)
        case .realdebrid: return try await real(hash, magnet, file, hint)
        case .premiumize:
            guard let r = try? await call(h, "cache/check", form: [("items[]", hash)]), (r["response"] as? [Bool])?.first == true else { _ = try await call(h, "account/info"); return .absent }   // a refused key says so here
            let d = try await call(h, "transfer/directdl", form: [("src", magnet)]), l = (d["content"] as? [[String: Any]] ?? []).map { Leaf(id: "", path: $0["path"] as? String ?? "", size: ($0["size"] as? NSNumber)?.int64Value ?? Int64($0["size"] as? String ?? "") ?? 0, link: $0["link"] as? String) }
            return pick(l, file, hint)?.link.map { .link($0) } ?? .absent
        case .alldebrid:
            let up = try await call(h, "v4/magnet/upload", form: [("magnets[]", magnet)]), m = ((up["data"] as? [String: Any])?["magnets"] as? [[String: Any]])?.first ?? [:]
            if let e = m["error"] as? [String: Any] { throw Refused(h, 200, e["code"] as? String ?? "", e["message"] as? String ?? "") }; guard let id = (m["id"] as? NSNumber)?.intValue else { return .absent }
            guard m["ready"] as? Bool == true else { _ = try? await call(h, "v4/magnet/delete", form: [("id", "\(id)")]); return .absent }   // it would begin to load it: not asked for, so taken back
            let f = try await call(h, "v4/magnet/files", form: [("id[]", "\(id)")]), top = ((f["data"] as? [String: Any])?["magnets"] as? [[String: Any]])?.first?["files"] as? [[String: Any]] ?? []; var l: [Leaf] = []
            func walk(_ n: [[String: Any]], _ at: String) { for x in n { let p = at + "/" + (x["n"] as? String ?? ""); if let e = x["e"] as? [[String: Any]] { walk(e, p) } else { l.append(Leaf(id: "", path: p, size: (x["s"] as? NSNumber)?.int64Value ?? 0, link: x["l"] as? String)) } } }; walk(top, "")
            guard let x = pick(l, file, hint)?.link else { return .absent }; let r = (try await call(h, "v4/link/unlock", form: [("link", x)]))["data"] as? [String: Any] ?? [:]
            if let u = r["link"] as? String, !u.isEmpty { return .link(u) }; guard let wait = (r["delayed"] as? NSNumber)?.intValue, wait > 0 else { return .absent }
            for _ in 0..<3 { try await Task.sleep(for: .seconds(5)); let d = (try await call(h, "v4/link/delayed", form: [("id", "\(wait)")]))["data"] as? [String: Any] ?? [:]; if let u = d["link"] as? String, !u.isEmpty { return .link(u) }; if (d["status"] as? NSNumber)?.intValue == 3 { break } }; return .absent
        }
    }
    /// Real-Debrid doesn't say what it has. The torrent is added with all its films, and if it isn't there at once, it is taken out again. One that already lies in the account is used as it is.
    private static func real(_ hash: String, _ magnet: String, _ file: Int?, _ hint: Hint?) async throws -> Answer {
        let h = House.realdebrid; func info(_ id: String) async throws -> [String: Any] { try await call(h, "torrents/info/\(id)") }
        func leaves(_ t: [String: Any]) -> [(leaf: Leaf, on: Bool)] { (t["files"] as? [[String: Any]] ?? []).compactMap { f in guard let i = (f["id"] as? NSNumber)?.intValue else { return nil }; return (Leaf(id: "\(i)", path: f["path"] as? String ?? "", size: (f["bytes"] as? NSNumber)?.int64Value ?? 0, place: i - 1), (f["selected"] as? NSNumber)?.intValue == 1) } }
        /// The links stand in the order of the files that were chosen. If there are fewer, it has packed them together, and nobody knows which is which.
        func open(_ t: [String: Any]) async throws -> Answer { let all = leaves(t), mine = all.filter(\.on).map(\.leaf), links = t["links"] as? [String] ?? []; guard let x = pick(all.map(\.leaf), file, hint), let i = mine.firstIndex(of: x), links.count == mine.count else { return .absent }
            guard let u = (try await call(h, "unrestrict/link", form: [("link", links[i])]))["download"] as? String, !u.isEmpty else { return .absent }; return .link(u) }
        let there = try await everything(h), old = there.filter { ($0["hash"] as? String)?.lowercased() == hash && $0["status"] as? String == "downloaded" }.compactMap { $0["id"] as? String }
        for id in old.prefix(3) { if let t = try? await info(id) { let a = try await open(t); if a != .absent { return a } } }
        guard let id = (try await call(h, "torrents/addMagnet", form: [("magnet", magnet)]))["id"] as? String else { return .absent }
        let own = there.contains { $0["id"] as? String == id }; func away() async { if own { return }; _ = await Task.detached { try? await call(h, "torrents/delete/\(id)", method: "DELETE") }.value }   // also when nobody waits any more. What you had there yourself stays
        do { var t = try await info(id); for _ in 0..<6 where t["status"] as? String == "magnet_conversion" { try await Task.sleep(for: .milliseconds(500)); t = try await info(id) }
            if t["status"] as? String == "waiting_files_selection" { let l = leaves(t).map(\.leaf); guard pick(l, file, hint) != nil else { await away(); return .absent }
                _ = try await call(h, "torrents/selectFiles/\(id)", form: [("files", l.filter { isFilm($0.path) }.map(\.id).joined(separator: ","))]); t = try await info(id)
                for _ in 0..<3 where ["queued", "waiting_files_selection"].contains(t["status"] as? String ?? "") { try await Task.sleep(for: .milliseconds(400)); t = try await info(id) } }
            guard t["status"] as? String == "downloaded" else { await away(); return .absent }; let a = try await open(t); if a == .absent { await away() } else { memory.withLock { m in if !own, !m.played.contains(hash) { m.guests[hash] = id } } }; return a
        } catch { await away(); throw error }
    }

    // MARK: the whole list
    /// has, hasn't: it answered. unsure: nothing to be said about this one. wait: it wants to be left alone for so many seconds.
    enum Word: Equatable, Sendable { case has, hasnt, unsure, wait(Double) }
    /// Before a list is gone through: what lies in the account is known, and what an earlier look has left there is taken out. False when it can't be reached.
    static func ready() async -> Bool { guard let h = house, h == .realdebrid else { return false }; if let d = memory.withLock({ $0.mine?.0 }), -d.timeIntervalSinceNow < 300 { return true }
        for id in ledger.left(h.rawValue) where !memory.withLock({ m in m.guests.values.contains(id) }) { await out(id) }
        guard let l = try? await everything(h) else { return false }; keep(l); return true }
    private static func out(_ id: String) async { _ = await Task.detached { do { _ = try await call(.realdebrid, "torrents/delete/\(id)", method: "DELETE"); ledger.gone(id) } catch let r as Refused where r.status == 404 || r.code == "7" { ledger.gone(id) } catch {} }.value }
    private static let most = 180, once = 6   // it answers 250 questions a minute, and whoever goes on asking is shut out for a while. The rest is kept for Play and for what is recommended, which never wait here. once: what one copy may need
    /// Whether it has a copy, and nothing else: it is put into the account, looked at and taken out again. No address is fetched, and nothing begins to load.
    static func peek(_ v: Version) async -> Word {
        guard let h = house, h == .realdebrid, let hash = v.infoHash?.lowercased() else { return .unsure }
        while true { let now = ProcessInfo.processInfo.systemUptime, rest: Double? = memory.withLock { m in m.beats.removeAll { now - $0 > 60 }; if m.beats.count + once * m.peeks.count + once <= most { return nil }; return max(0.2, 60.2 - now + (m.beats.first ?? now)) }
            guard let rest else { break }; do { try await Task.sleep(for: .seconds(min(rest, 2))) } catch { return .unsure } }
        let me = UUID(), t: Task<Word, Never>? = memory.withLock { m in
            if m.lies.hashes.contains(hash) || m.guests[hash] != nil || m.played.contains(hash) || m.peeks[hash] != nil || m.runs.keys.contains(where: { $0.hasPrefix("debrid/\(hash)/") }) { return nil }
            let t = Task { () -> Word in let w: Word; do { w = try await look(h, hash, v.trackers, v.fileIndex) } catch let r as Refused { w = r.status == 429 || r.code == "34" || r.code == "5" ? .wait(60) : r.words != nil ? .wait(300) : r.status == 451 || r.code == "35" || r.code.uppercased().contains("INFRING") ? .hasnt : .unsure } catch { w = Task.isCancelled ? .unsure : .wait(20) }
                if w == .has { ledger.put(h.rawValue, hash, true) } else if w == .hasnt { ledger.put(h.rawValue, hash, false) }; memory.withLock { m in if m.peeks[hash]?.0 == me { m.peeks[hash] = nil } }; return w }
            m.peeks[hash] = (me, Task { _ = await t.value }); return t }
        guard let t else { return .unsure }; return await t.value
    }
    private static func look(_ h: House, _ hash: String, _ trackers: [String], _ file: Int?) async throws -> Word {
        guard let id = (try await call(h, "torrents/addMagnet", form: [("magnet", magnet(hash, trackers))]))["id"] as? String else { return .unsure }
        if memory.withLock({ $0.lies.ids.contains(id) }) { return .unsure }; ledger.add(h.rawValue, id)   // yours: not touched
        do { let w = try await sight(h, id, file, hint(hash, file)); await out(id); return w } catch { await out(id); throw error }
    }
    private static func sight(_ h: House, _ id: String, _ file: Int?, _ hint: Hint?) async throws -> Word {
        func info() async throws -> [String: Any] { try await call(h, "torrents/info/\(id)") }; func state(_ t: [String: Any]) -> String { t["status"] as? String ?? "" }
        var t = try await info(); if state(t) == "magnet_conversion" { try await Task.sleep(for: .milliseconds(900)); t = try await info() }; if state(t) == "downloaded" { return .has }; guard state(t) == "waiting_files_selection" else { return .hasnt }   // it doesn't even know what is in it
        let l = (t["files"] as? [[String: Any]] ?? []).compactMap { f -> Leaf? in (f["id"] as? NSNumber).map { Leaf(id: "\($0.intValue)", path: f["path"] as? String ?? "", size: (f["bytes"] as? NSNumber)?.int64Value ?? 0, place: $0.intValue - 1) } }; guard pick(l, file, hint) != nil else { return .unsure }
        _ = try await call(h, "torrents/selectFiles/\(id)", form: [("files", l.filter { isFilm($0.path) }.map(\.id).joined(separator: ","))]); t = try await info()
        if ["queued", "waiting_files_selection"].contains(state(t)) { try await Task.sleep(for: .milliseconds(500)); t = try await info() }; return state(t) == "downloaded" ? .has : .hasnt
    }
    private static func magnet(_ hash: String, _ trackers: [String]) -> String { "magnet:?xt=urn:btih:\(hash)" + trackers.filter { $0.hasPrefix("tracker:") }.prefix(12).map { "&tr=" + escape(String($0.dropFirst(8))) }.joined() }

    // MARK: the line
    private static let list = "\u{0}list"   // an answer that is a list and not an object
    private static let line: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 12; c.urlCache = nil; c.httpCookieStorage = nil; return URLSession(configuration: c, delegate: Stay(), delegateQueue: nil) }()
    /// A key never follows a redirect to somebody else.
    private final class Stay: NSObject, URLSessionTaskDelegate { func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest) async -> URLRequest? { n.url?.host == task.originalRequest?.url?.host && n.url?.scheme == task.originalRequest?.url?.scheme ? n : nil } }
    private static func escape(_ s: String) -> String { var ok = CharacterSet.alphanumerics; ok.formIntersection(CharacterSet(charactersIn: "\u{0}"..."\u{7f}")); ok.insert(charactersIn: "-._~"); return s.addingPercentEncoding(withAllowedCharacters: ok) ?? "" }
    /// It answered, and the answer was no.
    private struct Refused: LocalizedError { let house: House, status: Int, code: String, said: String; init(_ h: House, _ s: Int, _ c: String, _ m: String) { house = h; status = s; code = c; said = m }
        /// The words for it, or nil when it is only about this one film.
        var words: String? { let c = code.uppercased(), n = house.name
            if status == 451 || c == "35" || c.contains("INFRING") || ["24", "28", "29", "30", "DOWNLOAD_NOT_CACHED", "ITEM_NOT_FOUND", "MAGNET_INVALID_URI", "MAGNET_NO_SERVER", "LINK_DOWN", "NOT_FOUND", "7"].contains(c) || status == 404 { return nil }
            if status == 401 || ["8", "BAD_TOKEN", "NO_AUTH", "AUTH_BAD_APIKEY", "AUTH_MISSING_APIKEY"].contains(c) || said.lowercased().contains("not logged in") { return "\(n) doesn’t accept the key any more. Enter it again in Settings." }
            if status == 429 || ["5", "34", "RATE_LIMIT_EXCEEDED", "RATE_LIMIT_REACHED"].contains(c) { return "\(n) asks for a short break. Try again in a minute." }
            if ["21", "ACTIVE_LIMIT", "MAGNET_TOO_MANY_ACTIVE"].contains(c) { return "Too much is loading in your \(n) account." }; if ["23", "36", "DOWNLOAD_LIMIT_REACHED"].contains(c) { return "Your \(n) limit is used up for now." }
            if ["MUST_BE_PREMIUM", "20", "PLAN_RESTRICTED_FEATURE", "9", "14"].contains(c) || status == 403 { return "Your \(n) plan doesn’t allow this." }; if status >= 500 { return "\(n) has a problem right now." }; return nil }
        var errorDescription: String? { words ?? "\(house.name) refused it." } }
    private static func call(_ h: House, _ path: String, form: [(String, String)]? = nil, json: [String: Any]? = nil, parts: Bool = false, key: String? = nil, method: String? = nil, wait: Double = 12) async throws -> [String: Any] {
        guard let u = URL(string: h.base + path) else { throw Failure("") }; var r = URLRequest(url: u, timeoutInterval: wait); r.setValue("Bearer " + (key ?? Purse.card.debrid), forHTTPHeaderField: "Authorization"); r.setValue("Velvet/1.0", forHTTPHeaderField: "User-Agent"); r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json { r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: json) }
        if let form { r.httpMethod = "POST"; if parts { let b = "velvet-\(UUID().uuidString)"; r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type"); r.httpBody = Data((form.map { "--\(b)\r\nContent-Disposition: form-data; name=\"\($0.0)\"\r\n\r\n\($0.1)\r\n" }.joined() + "--\(b)--\r\n").utf8) }
            else { r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); r.httpBody = Data(form.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&").utf8) } }
        if let method { r.httpMethod = method }
        if h == .realdebrid { let now = ProcessInfo.processInfo.systemUptime; memory.withLock { m in m.beats.append(now); if m.beats.count > 600 { m.beats.removeAll { now - $0 > 60 } } } }
        let (d, a) = try await line.data(for: r), status = (a as? HTTPURLResponse)?.statusCode ?? 0, x = try? JSONSerialization.jsonObject(with: d), o = x as? [String: Any] ?? [:]
        let e = o["error"] as? [String: Any], code = (o["error_code"] as? NSNumber)?.stringValue ?? e?["code"] as? String ?? o["code"] as? String ?? o["error"] as? String ?? "", said = e?["message"] as? String ?? o["message"] as? String ?? o["detail"] as? String ?? ""
        guard (200..<300).contains(status), o["success"] as? Bool != false, o["status"] as? String != "error" else { throw Refused(h, status, code, said) }
        if let l = x as? [Any] { return [list: l] }; return o
    }
}
