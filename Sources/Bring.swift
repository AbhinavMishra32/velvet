import SwiftUI
import UniformTypeIdentifiers

/// Comes over from somewhere else with everything you have seen, so the first evening in Velvet isn't the first evening. It happens once; nothing stays connected.
@MainActor final class Bring: ObservableObject {
    /// One thing somebody saw, whoever wrote it down.
    struct Seen: Equatable { var title: Title, episode: Episode?, when: Date, at: Double, long: Double }
    struct Load: Equatable { var seen: [Seen] = [], kept: [Title] = [] }
    static let shared = Bring(); @Published private(set) var busy = false; @Published private(set) var note = ""; private var run: Task<Void, Never>?
    private func say(_ s: String) { withAnimation(Motion.small) { note = s } }
    private func put(_ l: Load) {
        Library.shared.add(l.kept); let n = Diary.shared.settle(l.seen), films = Set(l.seen.filter { $0.title.type == "movie" }.map(\.title.id)).count, shows = Set(l.seen.filter { $0.title.type == "series" }.map(\.title.id)).count
        func many(_ k: Int, _ a: String, _ b: String) -> String? { k == 0 ? nil : "\(k) \(k == 1 ? a : b)" }; let all = [many(films, "film", "films"), many(shows, "show", "shows")].compactMap { $0 }.joined(separator: " and ")
        say(l.seen.isEmpty && l.kept.isEmpty ? "There was nothing to bring over." : n == 0 && l.kept.isEmpty ? "Everything was here already." : all.isEmpty ? "Your library is here." : "\(all) came over. Velvet carries on where you were.")
    }
    func stop() { run?.cancel(); run = nil; busy = false; say("") }

    // MARK: Stremio. You say yes in the browser, where you are signed in. Velvet never sees the password, and the key it gets is given back when it is done
    func stremio() {
        guard !busy else { return }; busy = true; say("Say yes in your browser, and come back.")
        run = Task { defer { busy = false }
            do {
                struct R<T: Decodable>: Decodable { let result: T? }; struct Link: Decodable { let code: String, link: String }; struct Key: Decodable { let authKey: String? }
                let l: R<Link> = try await Self.get("https://link.stremio.com/api/v2/create?type=Create"); guard let l = l.result, let u = URL(string: l.link), u.scheme == "https", u.host?.hasSuffix("stremio.com") == true, let c = l.code.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw Failure("Stremio didn\u{2019}t answer. Try again in a little while.") }
                NSWorkspace.shared.open(u); var key: String?; let from = Date()
                while key == nil { try await Task.sleep(for: .seconds(2)); guard -from.timeIntervalSinceNow < 300 else { throw Failure("Nobody said yes, so nothing was brought over.") }; key = (try? await Self.get("https://link.stremio.com/api/v2/read?type=Read&code=" + c) as R<Key>)?.result?.authKey }
                NSApp.activate(ignoringOtherApps: true); say("Bringing everything over"); defer { let k = key!; Task.detached { _ = try? await Self.post("https://api.strem.io/api/logout", ["type": "Logout", "authKey": k]) } }
                let d = try await Self.post("https://api.strem.io/api/datastoreGet", ["type": "DatastoreGet", "authKey": key!, "collection": "libraryItem", "ids": [String](), "all": true]); var load = try Self.stremio(d)
                let open = load.seen.filter { $0.title.type == "series" && $0.episode != nil }; var lists: [String: [Episode]] = [:]
                for some in stride(from: 0, to: open.count, by: 6).map({ open[$0..<min($0 + 6, open.count)] }) { try Task.checkCancellation(); await withTaskGroup(of: (String, [Episode]).self) { g in for s in some { g.addTask { (s.title.id, await Finder.episodes(s.title)) } }; for await (i, l) in g { lists[i] = l } } }
                load.seen = load.seen.flatMap { s in s.episode == nil ? [s] : Self.until(s, lists[s.title.id] ?? []) }; try Task.checkCancellation(); put(load)
            } catch is CancellationError {} catch { say((error as? Failure)?.errorDescription ?? "Stremio couldn\u{2019}t be reached. Check your internet connection.") } }
    }
    private static func get<T: Decodable>(_ s: String) async throws -> T { let (d, _) = try await URLSession.shared.data(for: URLRequest(url: URL(string: s)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)); return try JSONDecoder().decode(T.self, from: d) }
    private nonisolated static func post(_ s: String, _ b: [String: Any]) async throws -> Data { var r = URLRequest(url: URL(string: s)!, timeoutInterval: 40); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: b); return try await URLSession.shared.data(for: r).0 }
    /// The library as Stremio keeps it. Of a series it says which episode you were in.
    nonisolated static func stremio(_ d: Data) throws -> Load {
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let l = j["result"] as? [[String: Any]] else { throw Failure("Stremio\u{2019}s answer couldn\u{2019}t be read.") }; var out = Load()
        func num(_ x: Any?) -> Double { (x as? NSNumber)?.doubleValue ?? 0 }
        for i in l { guard let id = i["_id"] as? String, id.hasPrefix("tt"), let name = i["name"] as? String, let type = i["type"] as? String, ["movie", "series"].contains(type) else { continue }
            let t = title(id, type, name, poster: i["poster"] as? String), s = i["state"] as? [String: Any] ?? [:]; if i["removed"] as? Bool != true, i["temp"] as? Bool != true { out.kept.append(t) }
            guard let when = (s["lastWatched"] as? String).flatMap(day) else { continue }; let at = num(s["timeOffset"]) / 1000, long = num(s["duration"]) / 1000, over = num(s["flaggedWatched"]) > 0 || num(s["timesWatched"]) > 0
            if type == "movie" { if over || long > 0 && at > 30 { let m = long > 0 ? long : 6000; out.seen.append(Seen(title: t, episode: nil, when: when, at: over && at < 30 ? m : min(at, m), long: m)) } }
            else if let v = s["video_id"] as? String { let p = v.split(separator: ":"); if p.count == 3, let n = Int(p[1]), let e = Int(p[2]) { let m = long > 0 ? long : 2700; out.seen.append(Seen(title: t, episode: Episode(id: v, season: n, episode: e), when: when, at: over && at < 30 ? m : min(at, m), long: m)) } } }
        return out
    }
    /// Everything before the episode you are in counts as seen, and that one stays where you left it.
    nonisolated static func until(_ s: Seen, _ all: [Episode]) -> [Seen] {
        guard let e = s.episode, let i = all.firstIndex(where: { $0.id == e.id }) else { return [s] }; var me = s; me.episode = all[i]
        return all[..<i].filter { ($0.season ?? 0) > 0 }.reversed().enumerated().map { k, x in Seen(title: s.title, episode: x, when: s.when.addingTimeInterval(-Double(k + 1)), at: 2700, long: 2700) } + [me]
    }

    // MARK: Trakt. It lets you take your history along as files
    func trakt() {
        guard !busy else { return }; let p = NSOpenPanel(); p.message = "Choose the export you downloaded from Trakt"; p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.allowedContentTypes = [.json, .zip, .folder]; guard p.runModal() == .OK else { return }; let urls = p.urls
        busy = true; say("Reading your history"); run = Task { defer { busy = false }; let l = await Task.detached(priority: .userInitiated) { Self.trakt(files: urls) }.value; if !Task.isCancelled { l == Load() ? say("No watch history was found in there.") : put(l) } }
    }
    private nonisolated static func trakt(files: [URL]) -> Load {
        var out = Load(), rooms: [URL] = []; defer { for r in rooms { try? FileManager.default.removeItem(at: r) } }
        func read(_ u: URL) { guard u.pathExtension.lowercased() == "json", (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 < 200 << 20, let d = try? Data(contentsOf: u) else { return }; let l = trakt(d, wish: u.lastPathComponent.lowercased().contains("watchlist")); out.seen += l.seen; out.kept += l.kept }
        func walk(_ u: URL) { for case let f as URL in FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) ?? .init() { read(f) } }
        for u in files { if u.pathExtension.lowercased() == "zip" { let r = FileManager.default.temporaryDirectory.appendingPathComponent("velvet-" + UUID().uuidString), p = Process(); rooms.append(r); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", u.path, r.path]; p.standardError = FileHandle.nullDevice; if (try? p.run()) != nil { p.waitUntilExit(); walk(r) } } else if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { walk(u) } else { read(u) } }
        var last: [String: Seen] = [:]; for s in out.seen { let k = s.episode?.id ?? s.title.id; if last[k].map({ $0.when < s.when }) ?? true { last[k] = s } }; out.seen = Array(last.values); return out   // seen twice is seen
    }
    /// The same three ways of saying it that Trakt uses: one line for each sitting, or whole films and shows with a count.
    nonisolated static func trakt(_ d: Data, wish: Bool = false) -> Load {
        guard let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return Load() }; var out = Load()
        func name(_ x: Any?, _ type: String) -> Title? { guard let m = x as? [String: Any], let i = (m["ids"] as? [String: Any])?["imdb"] as? String, i.hasPrefix("tt"), let n = m["title"] as? String else { return nil }; var t = title(i, type, n, poster: nil); t.releaseInfo = (m["year"] as? Int).map(String.init); return t }
        func add(_ t: Title, _ s: Int?, _ e: Int?, _ w: Any?, _ n: String? = nil) { let m = s == nil ? 6000.0 : 2700; out.seen.append(Seen(title: t, episode: s.flatMap { s in e.map { Episode(id: "\(t.id):\(s):\($0)", season: s, episode: $0, name: n) } }, when: (w as? String).flatMap(day) ?? .distantPast, at: m, long: m)) }
        for x in l {
            if wish { if let t = name(x["movie"], "movie") ?? name(x["show"], "series") { out.kept.append(t) }; continue }
            if let t = name(x["movie"], "movie") { if let w = x["watched_at"] ?? x["last_watched_at"] { add(t, nil, nil, w) } }
            else if let t = name(x["show"], "series") {
                if let e = x["episode"] as? [String: Any], let s = e["season"] as? Int, let n = e["number"] as? Int, let w = x["watched_at"] { add(t, s, n, w, e["title"] as? String) }
                for s in x["seasons"] as? [[String: Any]] ?? [] { guard let n = s["number"] as? Int else { continue }; for e in s["episodes"] as? [[String: Any]] ?? [] { if let k = e["number"] as? Int { add(t, n, k, e["last_watched_at"] ?? x["last_watched_at"]) } } } } }
        return out
    }
    private nonisolated static func title(_ id: String, _ type: String, _ name: String, poster: String?) -> Title { Title(id: id, type: type, name: name, poster: poster ?? "https://images.metahub.space/poster/medium/\(id)/img", background: "https://images.metahub.space/background/medium/\(id)/img") }
    private nonisolated static func day(_ s: String) -> Date? { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; if let d = f.date(from: s) { return d }; f.formatOptions = [.withInternetDateTime]; return f.date(from: s) }
}
