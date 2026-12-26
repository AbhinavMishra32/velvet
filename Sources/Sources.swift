import SwiftUI

/// An add-on the user pasted. Speaks the open Stremio add-on format. Links can contain private keys, so they are never logged.
struct Source: Codable, Identifiable, Hashable {
    var id: String { base }; var plays: Bool? = nil, texts: Bool? = nil   // absent in older saved lists
    let base: String, name: String, about: String, types: [String], prefixes: [String]
    func handles(_ type: String, _ id: String) -> Bool { types.contains(type) && (prefixes.isEmpty || prefixes.contains { id.hasPrefix($0) }) }

    static func add(_ link: String) async throws -> Source {
        var s = link.trimmingCharacters(in: .whitespacesAndNewlines); if s.hasPrefix("stremio://") { s = "https://" + s.dropFirst(10) }
        if !s.hasSuffix("/manifest.json") { s = s.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/manifest.json" }
        guard let u = URL(string: s), let host = u.host, u.scheme == "https" || (u.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)) else { throw Failure("Paste a full add-on link that starts with https://") }
        guard let (d, _) = try? await URLSession.shared.data(from: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let name = j["name"] as? String else { throw Failure("No add-on was found at that link.") }
        var types = j["types"] as? [String] ?? [], prefixes = j["idPrefixes"] as? [String] ?? [], streams = false, texts = false
        for r in j["resources"] as? [Any] ?? [] {
            if r as? String == "stream" { streams = true }; if r as? String == "subtitles" || (r as? [String: Any])?["name"] as? String == "subtitles" { texts = true }
            if let o = r as? [String: Any], o["name"] as? String == "stream" { streams = true; types = o["types"] as? [String] ?? types; prefixes = o["idPrefixes"] as? [String] ?? prefixes }
        }
        guard streams || texts else { throw Failure("\(name) doesn't provide films or subtitles.") }
        return Source(plays: streams, texts: texts, base: String(s.dropLast("/manifest.json".count)), name: name, about: j["description"] as? String ?? "", types: types, prefixes: prefixes)
    }
    static let open = Source(plays: false, texts: true, base: "https://opensubtitles-v3.strem.io", name: "OpenSubtitles", about: "", types: ["movie", "series"], prefixes: ["tt"])   // built in, needs no account
    func subtitles(_ type: String, _ id: String) async -> [Track] {
        struct Reply: Decodable { struct S: Decodable { let id: String?, url: String?, lang: String?, subtitleFileName: String? }; let subtitles: [S]? }
        guard let u = URL(string: "\(base)/subtitles/\(type)/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id).json") else { return [] }
        var r = URLRequest(url: u); r.timeoutInterval = 15; guard let (d, _) = try? await URLSession.shared.data(for: r), let x = try? JSONDecoder().decode(Reply.self, from: d) else { return [] }
        return (x.subtitles ?? []).compactMap { s in guard let l = s.url, let v = URL(string: l), v.scheme == "https" || ["127.0.0.1", "localhost"].contains(v.host ?? "") else { return nil }; return Track(id: "out/" + l, lang: s.lang ?? "", note: s.subtitleFileName ?? name, link: l) }
    }
    func streams(_ type: String, _ id: String) async -> [Version] {
        struct Reply: Decodable { let streams: [Raw]? }
        guard let u = URL(string: "\(base)/stream/\(type)/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id).json") else { return [] }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        guard let (d, _) = try? await URLSession.shared.data(for: r), let x = try? JSONDecoder().decode(Reply.self, from: d) else { return [] }
        return (x.streams ?? []).enumerated().compactMap { Version($1, source: name, order: $0) }
    }
}
struct Raw: Decodable { struct Hints: Decodable { var filename: String?, videoSize: Double?, bingeGroup: String? }
    var name: String?, title: String?, description: String?, url: String?, infoHash: String?, fileIdx: Int?, sources: [String]?, behaviorHints: Hints? }

/// One playable version. Labels come from the source's own text; the player's badge shows what is really playing.
struct Version: Identifiable {
    let id = UUID(), source: String; var origin = ""   // where the copy was made from
    let file: String, detail: String, url: String?, infoHash: String?, fileIndex: Int?, trackers: [String]
    var resolution = "", picture = "", sound = "", bytes = 0.0, peers: Int?, blocked: String?, score = 0
    var group: String?   // the add-on's own mark for copies that belong together from episode to episode ("bingeGroup")
    /// Who made this copy: the name at the end of the file, as in "…x265-NAME.mkv".
    let crew: String
    static func crew(_ f: String) -> String { let s = f.replacingOccurrences(of: "\\.(mkv|mp4|m4v|avi|mov|ts|webm)$", with: "", options: [.regularExpression, .caseInsensitive]); guard let r = s.range(of: "-[A-Za-z0-9]{2,20}(\\[[^\\]]*\\])?$", options: .regularExpression) else { return "" }; return s[r].dropFirst().prefix { $0 != "[" }.lowercased() }
    /// How well this copy carries on from the one before: the same pack, then the add-on's own series mark, then the same makers, then the same formats and size.
    func like(_ k: Kin) -> Int {
        var n = 0; if let h = infoHash, h == k.hash { n += 1000 }; if source == k.source { n += 40; if let g = group, g == k.group { n += 600 } }; if !crew.isEmpty, crew == k.crew { n += 200 }
        if resolution == k.resolution { n += 120 }; if look == k.look { n += 60 }; if sound == k.sound { n += 60 }; if origin == k.origin { n += 20 }
        if bytes > 0, k.bytes > 0 { n += max(0, 30 - Int(abs(log2(bytes / k.bytes)) * 15)) }; if let p = peers, p < 5 { n -= infoHash == k.hash ? 100 : 300 }; return n
    }
    var isTorrent: Bool { url == nil }
    var look: String { picture == "HDR10" ? "HDR" : picture }
    var labels: [String] { [resolution, picture, sound].filter { !$0.isEmpty } }
    var reach: String { isTorrent ? peers.map { $0 == 0 ? "Nobody sharing" : $0 < 10 ? "Slow to start" : $0 < 40 ? "Good" : "Fast" } ?? "" : "Instant" }
    var size: String { bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : "" }

    init?(_ r: Raw, source: String, order: Int) {
        guard r.url != nil || r.infoHash != nil else { return nil }
        let text = [r.name, r.title, r.description, r.behaviorHints?.filename].compactMap { $0 }.joined(separator: "\n"), t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: "(?<![a-z0-9])(\(p))(?![a-z0-9])", options: .regularExpression) != nil }
        func number(_ p: String) -> (Double, String)? {
            guard let x = try? NSRegularExpression(pattern: p), let m = x.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let a = Range(m.range(at: 1), in: t), let v = Double(t[a]) else { return nil }
            return (v, m.numberOfRanges > 2 ? Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? "" : "") }
        self.source = source; group = r.behaviorHints?.bingeGroup; url = r.url; infoHash = r.infoHash; fileIndex = r.fileIdx; trackers = r.sources ?? []
        let lines = (r.title ?? r.description ?? r.name ?? "Untitled").split(separator: "\n").map(String.init)
        file = r.behaviorHints?.filename ?? lines.first ?? "Untitled"; detail = text; crew = Self.crew(file)
        if has("2160p|4k|uhd") { resolution = "4K"; score = 4000 } else if has("1080p|1080i|fhd") { resolution = "1080p"; score = 3000 } else if has("720p") { resolution = "720p"; score = 2000 } else if has("480p|576p|sd") { resolution = "SD"; score = 1000 } else { score = 1500 }
        if has("dv|dovi|dolby[ .-]?vision") { picture = "Dolby Vision"; score += 60 } else if t.contains("hdr10+") || has("hdr10plus|hdr10p") { picture = "HDR10+"; score += 52 } else if has("hdr10") { picture = "HDR10"; score += 50 } else if has("hdr") { picture = "HDR"; score += 50 }
        let plus = has("ddpa?|ddp[ .]?[257][ .][01]|ddpa?[257][ .][01]|dd\\+|dd\\+[ .]?[257][ .][01]|e-?ac-?3"), basic = has("ac3|dd[ .]?[25][ .][01]|aac|aac[ .]?[257][ .][01]"), disc = has("truehd|dts|dts-?hd|dts-?x|dts-?hd[ .]ma")
        if has("atmos|ddpa|ddpa[57][ .]1"), !(disc && !plus) { sound = "Atmos"; score += 150 } else if plus || has("5[ .]1|7[ .]1"), !disc { sound = "Surround"; score += 60 }
        origin = has("remux") ? "Disc copy" : has("blu-?ray|bdrip|brrip|uhd") ? "From Blu-ray" : has("web|web-?dl|web-?rip") ? "From streaming" : ""
        if disc, !plus, !basic { sound = has("atmos") ? "TrueHD Atmos" : "Disc audio"; blocked = "Sound not supported yet" }
        if has("av1") { blocked = "Not supported on this Mac" }
        if has("cam|camrip|hdcam|telesync|hdts|telecine") { score -= 10000; resolution = "Cinema recording" }
        if let b = r.behaviorHints?.videoSize { bytes = b } else if let (n, u) = number("([0-9]+(?:\\.[0-9]+)?)\\s*(gb|mb|gib|mib)(?![a-z])") { bytes = n * (u.hasPrefix("g") ? 1e9 : 1e6) }
        score += Int(min(bytes / 1e9, 25)) + (origin == "Disc copy" ? 8 : origin == "From streaming" ? 5 : 0)   // more data for the same picture is a better picture
        if has("vp9") { blocked = "Not supported on this Mac" }; if has("h-?sbs|half-?sbs|h-?ou|half-?ou") { score -= 10000 }
        if isTorrent { peers = (number("👤\\s*([0-9]+)") ?? number("(?:seeders|seeds|peers)[: ]+([0-9]+)")).map { Int($0.0) }; if let p = peers { score -= p == 0 ? 6000 : p < 5 ? 1500 : p < 15 ? 40 : 0; if bytes > 25e9, p < 40 { score -= 1200 } } }
        score = score * 100 - min(order, 99)   // ties keep the source's own order
    }
}

/// What a version was like, so the next episode can carry on from the same people in the same quality.
struct Kin: Codable { var source: String, group: String?, hash: String?, crew: String, resolution: String, look: String, sound: String, origin: String, bytes: Double
    init(_ v: Version) { source = v.source; group = v.group; hash = v.infoHash; crew = v.crew; resolution = v.resolution; look = v.look; sound = v.sound; origin = v.origin; bytes = v.bytes } }

struct Episode: Codable, Identifiable, Hashable { let id: String; var season: Int?, episode: Int?, number: Int?, name: String?, title: String?, overview: String?, description: String?, thumbnail: String?, released: String?, still: String?, minutes: Int?, part: String?   // part: the season's own name, if it has one
    var index: Int { episode ?? number ?? 0 }; var label: String { name ?? title ?? "Episode \(index)" } }

final class Finder: ObservableObject {
    @Published var sources: [Source] = []
    @Published var episodes: [Episode] = []
    @Published var episode: Episode?
    var dead = Set<String>()   // versions that didn't start; never suggested again on this visit
    let guide = Guide(); var go: (() -> Void)?   // starts what the Play button shows
    @Published var versions: [Version] = [] { didSet { sort() } }
    @Published var searching = false
    @Published var eager = false        // Play was pressed before a version was there: it starts as soon as one is
    @Published var link = ""
    @Published var note = ""
    private var title: Title?, work: Task<Void, Never>?, saves = true
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/sources.json")
    init() { if let t = ProcessInfo.processInfo.environment["TEST_SOURCE"] { saves = false; Task { @MainActor in if let s = try? await Source.add(t) { sources = [s] } } }
        else if let d = try? Data(contentsOf: Self.file) { sources = (try? JSONDecoder().decode([Source].self, from: d)) ?? [] } }

    @Published var quality = false       // the bubbles are open
    // MARK: choosing a version. People choose what they'll see and hear, then how big; the app finds the file.
    @Published var chosen: Version?
    /// One combination of formats that exists for this film, with its copies from small to big.
    struct Kind: Identifiable { let id: String, labels: [String], all: [Version], top: Version }
    /// An answer to "what should I play?": a name, the reason for it, and the copy it stands for.
    struct Pick: Identifiable { let id: String, why: String, v: Version }
    @Published var every = false       // the full list instead of the few answers
    private(set) var picks: [Pick] = []
    var copies: [Version] { kinds.flatMap(\.all) }
    /// The answers, with the copy taken from the full list among them if it is another one. There are never more rows than before, so the panel keeps its size.
    var answers: [Pick] { guard let c = chosen, !picks.contains(where: { $0.v.id == c.id }) else { return picks }; return (picks.count < 2 ? picks : Array(picks.dropLast())) + [Pick(id: "Your Pick", why: "From the full list. \(Self.start(c)).", v: c)] }
    private static func start(_ v: Version) -> String { ["Instant": "Starts at once", "Fast": "Starts quickly", "Good": "Starts in a moment", "Slow to start": "Slow to start"][v.reach] ?? "Speed unknown" }
    private static func names(_ x: String) -> String { x == "Atmos" ? "Dolby Atmos" : x == "Surround" ? "surround sound" : x }
    private func answer() {
        picks = []; guard let b = match ?? good.first(where: { fits($0) }) ?? good.first else { return }; let all = copies.filter { ($0.peers ?? 99) >= 8 && fits($0) }
        func add(_ n: String, _ w: String, _ v: Version) { if picks.count < 4, !picks.contains(where: { $0.v.id == v.id }) { picks.append(Pick(id: n, why: w, v: v)) } }
        func clear(_ v: Version) -> Int { ["4K": 3, "1080p": 2, "720p": 1][v.resolution] ?? 0 }; func colour(_ v: Version) -> Int { ["Dolby Vision": 3, "HDR10+": 2, "HDR": 1][v.look] ?? 0 }
        func speed(_ v: Version) -> Double { (v.isTorrent ? Double(v.peers ?? 0) : 5000) / max(0.7, v.bytes / 1e9) }
        func times(_ x: Double) -> String { x >= 1.8 ? "\(Int(x.rounded())) times" : "half as much again" }
        add("Recommended", match != nil ? "The same kind as last time. \(Self.start(b))." : clear(b) == 3 ? "Best mix of picture and speed. \(Self.start(b))." : "The best there is right now. \(Self.start(b)).", b)
        if let v = all.max(by: { (clear($0), colour($0) > 0 ? 1 : 0, $0.bytes) < (clear($1), colour($1) > 0 ? 1 : 0, $1.bytes) }), v.bytes > 0, (clear(v), v.bytes) > (clear(b), b.bytes * 1.4) {
            add("Sharpest", clear(v) > clear(b) ? "\(v.resolution) instead of \(b.resolution). Needs faster internet." : "\(times(v.bytes / max(1, b.bytes)).capitalizedFirst) the detail. Needs fast internet.", v) }
        if b.sound != "Atmos", let v = all.filter({ $0.sound == "Atmos" && clear($0) >= clear(b) }).max(by: { $0.score < $1.score }) { add("Best Sound", "\(Self.names(v.sound)) instead of \(b.sound.isEmpty ? "plain sound" : Self.names(b.sound)).", v) }
        if let v = all.filter({ clear($0) >= 2 }).max(by: { speed($0) < speed($1) }), speed(v) > speed(b) * 2 { add("Fastest", clear(v) < clear(b) ? "\(v.resolution), a little softer. Best on slow internet." : "Just as sharp in a smaller file.", v) }
        if let v = all.filter({ $0.resolution == "4K" && $0.bytes > 1e9 && $0.bytes < b.bytes * 0.5 }).max(by: { $0.score < $1.score }) { add("Smaller", "Still 4K, with \(Int((1 - v.bytes / b.bytes) * 100))% less to load.", v) }
    }
    private(set) var kinds: [Kind] = []; private var good: [Version] = [], match: Version?
    var last: String? { match.map(Self.mark) }   // the combination of the last sitting
    private static func mark(_ v: Version) -> String { [v.resolution, v.look, v.sound].joined(separator: "|") }
    var now: Kind? { best.flatMap { b in kinds.first { $0.id == Self.mark(b) } } }
    /// Worked out once whenever copies arrive, and never while something is drawn: comparing hundreds of file names takes too long for that.
    func sort() {
        let ok = versions.filter { $0.blocked == nil && $0.peers != 0 }, films = ok.filter { $0.resolution != "Cinema recording" }; good = films.isEmpty ? ok : films
        match = kin.flatMap { k in good.map { ($0, $0.like(k)) }.max { ($0.1, $0.0.score) < ($1.1, $1.0.score) }?.0 }
        let clear = good.contains { ["4K", "1080p", "720p"].contains($0.resolution) }, groups = Dictionary(grouping: good.filter { !clear || ["4K", "1080p", "720p"].contains($0.resolution) || $0.id == match?.id }, by: Self.mark)
        kinds = groups.compactMap { k, l in guard let top = l.max(by: { $0.score < $1.score }) else { return nil }; return Kind(id: k, labels: top.labels, all: Self.spread(l, top), top: top) }.sorted { $0.top.score > $1.top.score }; answer()
    }
    /// At most four sizes that differ enough to matter. Of copies about the same size, the one with the most peers.
    private static func spread(_ l: [Version], _ top: Version) -> [Version] {
        var out: [Version] = []; for v in l.sorted(by: { $0.bytes < $1.bytes }) { if let a = out.last, v.bytes < a.bytes * 1.25 + 1e8 { if a.id != top.id, v.id == top.id || (v.peers ?? 9999) > (a.peers ?? 9999) { out[out.count - 1] = v } } else { out.append(v) } }
        while out.count > 4 { var k = 1, near = Double.infinity; for i in 1..<(out.count - 1) where out[i].id != top.id { let d = out[i + 1].bytes / max(1, out[i - 1].bytes); if d < near { near = d; k = i } }; out.remove(at: k) }
        return out
    }
    func testKin() { if let v = versions.first(where: { $0.blocked == nil }) { kin = Kin(v) } }   // tests only
    private func fits(_ v: Version) -> Bool { v.resolution != "4K" || UserDefaults.standard.string(forKey: "picture") != "1080" }
    private var kin: Kin? { didSet { sort() } }   // the version of the last sitting with this film or series
    var best: Version? { chosen ?? match ?? good.first { fits($0) } ?? good.first }
    var want: String?, fresh = false   // an episode to open the page with; and play from the beginning, once
    /// The copy of another episode that carries on best from this one.
    @MainActor func every(_ type: String, _ id: String) async -> [Version] { await withTaskGroup(of: [Version].self) { g in for s in sources where s.plays != false && s.handles(type, id) { g.addTask { await s.streams(type, id) } }; var a: [Version] = []; for await v in g { a += v }; return a } }
    @MainActor func closest(_ type: String, _ id: String, to k: Kin?) async -> Version? {
        let all = await every(type, id), ok = all.filter { $0.blocked == nil && $0.peers != 0 && $0.resolution != "Cinema recording" }; if let k { return ok.max { ($0.like(k), $0.score) < ($1.like(k), $1.score) } }; let top = ok.sorted { $0.score > $1.score }; return top.first { fits($0) } ?? top.first
    }
    @MainActor func choose(_ v: Version) { if v.id != best?.id { chosen = v } }   // nothing but the tick moves, so the page behind has nothing to animate
    /// Arrow keys: up and down through what is listed, right to the full list and left back.
    @MainActor func step(_ x: Int, _ y: Int) {
        if x != 0 { withAnimation(Self.grow) { every = x > 0 }; return }; let l = every ? copies : answers.map(\.v)
        if let i = l.firstIndex(where: { $0.id == best?.id }) { if l.indices.contains(i + y) { choose(l[i + y]) } } else if let v = l.first { choose(v) }
    }
    static let grow: Animation? = Motion.calm ? nil : .spring(response: 0.36, dampingFraction: 0.86)
    @MainActor func toggleQuality(_ on: Bool? = nil) { let o = on ?? !quality; if o, !quality { every = false }; withAnimation(Self.grow) { quality = o } }
    @MainActor func opened(_ t: Title?) {
        guard t != title else { return }; work?.cancel(); eager = false; title = t; if t == nil { return }; note = ""; versions = []; episodes = []; episode = nil; quality = false; dead = []; guide.clear(); guide.chose = { [weak self] in self?.pick($0) }; load()
    }
    @MainActor func pick(_ e: Episode) { episode = e; load() }
    @MainActor private func load() {
        work?.cancel(); versions = []; chosen = nil; guard let t = title else { return }; kin = Diary.shared.kin(t); searching = !sources.isEmpty
        work = Task { @MainActor in
            if t.type == "series", episodes.isEmpty { let e = await Self.episodes(t); if Task.isCancelled { return }; episodes = e; episode = e.first { $0.id == want } ?? Diary.shared.next(t, in: e) ?? e.first { ($0.season ?? 0) > 0 } ?? e.first; want = nil; guide.fill(e, episode)
                Task { @MainActor in let n = await Seasons.names(t, e); guard title == t, !n.isEmpty else { return }; episodes = episodes.map { $0.named(n) }; episode = episode?.named(n); guide.name(n) }
                Task { @MainActor in let x = await Seasons.extras(t); guard title == t, !x.isEmpty else { return }; episodes = episodes.map { $0.filled(x) }; episode = episode?.filled(x); guide.fill(x) } }
            if t.type == "series", episode == nil { searching = false; return }
            let id = episode?.id ?? t.id
            await withTaskGroup(of: [Version].self) { g in   // each source appears as soon as it answers
                for s in sources where s.plays != false && s.handles(t.type, id) { g.addTask { await s.streams(t.type, id) } }
                for await v in g where !Task.isCancelled { withAnimation(Motion.travel) { versions = (versions + v).sorted { ($0.blocked == nil ? 1 : 0, $0.score) > ($1.blocked == nil ? 1 : 0, $1.score) } } }
            }
            if !Task.isCancelled { searching = false; if best == nil { eager = false } }
        }
    }
    /// Your languages first with a few alternatives each, then one of every other language.
    func subtitles(_ type: String, _ id: String) async -> [Track] {
        let from = sources.filter { $0.texts != false && $0.base != Source.open.base && $0.handles(type, id) } + [Source.open]; var all: [Track] = []
        await withTaskGroup(of: (Int, [Track]).self) { g in for (i, s) in from.enumerated() { g.addTask { (i, await s.subtitles(type, id)) } }; var got: [(Int, [Track])] = []; for await x in g { got.append(x) }; all = got.sorted { $0.0 < $1.0 }.flatMap(\.1) }
        let mine = ([UserDefaults.standard.string(forKey: "textLanguage") ?? ""] + Locale.preferredLanguages).filter { !$0.isEmpty }.map(Track.language); var n: [String: Int] = [:], ids = Set<String>()
        let kept = all.filter { t in guard ids.insert(t.id).inserted else { return false }; n[t.name, default: 0] += 1; return n[t.name]! <= (mine.contains(t.name) ? 6 : 1) }
        return kept.enumerated().sorted { a, b in let x = mine.firstIndex(of: a.element.name) ?? 99, y = mine.firstIndex(of: b.element.name) ?? 99; return x != y ? x < y : a.element.name != b.element.name ? a.element.name < b.element.name : a.offset < b.offset }.map(\.element)
    }
    @MainActor func add() { let l = link; note = "Checking…"; Task { @MainActor in
        do { let s = try await Source.add(l); withAnimation(Motion.travel) { sources.removeAll { $0.id == s.id }; sources.append(s) }; link = ""; note = "\(s.name) added."; save(); if title != nil { load() } } catch { note = error.localizedDescription } } }
    @MainActor func remove(_ s: Source) { withAnimation(Motion.travel) { sources.removeAll { $0.id == s.id } }; save(); load() }
    private func save() { guard saves, let d = try? JSONEncoder().encode(sources) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: Self.file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path) }
    static func episodes(_ t: Title) async -> [Episode] {
        struct M: Decodable { struct V: Decodable { let videos: [Episode]? }; let meta: V? }
        guard let u = URL(string: "https://v3-cinemeta.strem.io/meta/series/\(t.id).json"), let (d, _) = try? await URLSession.shared.data(from: u) else { return [] }
        return ((try? JSONDecoder().decode(M.self, from: d))?.meta?.videos ?? []).sorted { (($0.season ?? 0) == 0 ? 999 : $0.season!, $0.index) < (($1.season ?? 0) == 0 ? 999 : $1.season!, $1.index) }
    }
}

/// Glass that flows out of the button that opened it: a drop lifts off, widens and becomes the panel, a touch too large, then settles. Going back it is the same way without the bounce. Only the glass changes its shape. What is on it stands still at its full size and comes into focus.
struct Popout<Content: View>: View {
    let open: Bool, right: CGFloat; @ViewBuilder let content: Content   // how far the button's middle is from the right edge
    static var slow: Double { ProcessInfo.processInfo.environment["TEST_SLOW"].flatMap(Double.init) ?? 1 }
    var body: some View {
        GeometryReader { g in GlassEffectContainer { ZStack { if open {
            content.frame(width: g.size.width, height: g.size.height, alignment: .top).transition(Motion.calm ? .identity : .modifier(active: Drop(p: 0, full: g.size, x: g.size.width - right), identity: Drop(p: 1, full: g.size, x: g.size.width - right)))
        } } } }.environment(\.colorScheme, .dark).foregroundStyle(.white).animation(Motion.calm ? nil : .spring(response: (open ? 0.52 : 0.38) * Self.slow, dampingFraction: open ? 0.76 : 1), value: open).allowsHitTesting(open).accessibilityHidden(!open)
    }
}
struct Drop: ViewModifier, Animatable { var p: Double; let full: CGSize, x: CGFloat; var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View {
        let q = max(0, p), wide = pow(q, 0.85), tall = pow(q, 1.25), w = max(40, 46 + (full.width - 46) * wide), h = max(30, 34 + (full.height - 34) * tall), see = min(1, max(0, (q - 0.30) / 0.55)), soft = see * see * (3 - 2 * see)
        let mid = x + (full.width / 2 - x) * min(1, wide) , low = full.height + 44 * (1 - min(1, pow(q, 0.6))) + (h - full.height > 0 ? (h - full.height) / 2 : 0), shape = RoundedRectangle(cornerRadius: min(30, h / 2), style: .continuous)
        return content.frame(width: full.width, height: full.height).scaleEffect(0.96 + 0.04 * q, anchor: .bottom).blur(radius: 14 * (1 - soft)).opacity(soft)
            .offset(x: full.width / 2 - mid, y: full.height / 2 - (low - h / 2)).frame(width: w, height: h).clipShape(shape).contentShape(shape)
            .glassEffect(.regular.tint(.black.opacity(0.42)), in: shape).opacity(min(1, q * 9)).position(x: mid, y: low - h / 2)
    }
}

/// The add-ons, as lines of the settings.
struct AddOns: View {
    @ObservedObject var f: Finder
    var body: some View {
        ForEach(f.sources) { s in LabeledContent { Button("Remove") { f.remove(s) }.accessibilityLabel("Remove \(s.name)") } label: { Text(s.name); if !s.about.isEmpty { Text(s.about).lineLimit(1) } } }
        HStack { TextField("Add-on link", text: $f.link, prompt: Text("Paste an add-on link")).labelsHidden().onSubmit(f.add); Button("Add", action: f.add).disabled(f.link.isEmpty) }
    }
}

/// The round button beside Play. While copies are being looked for, it says so with nothing but a small wheel.
struct Tune: View {
    @ObservedObject var f: Finder
    var body: some View { let b = f.best
        Button { f.toggleQuality() } label: { ZStack { if b == nil { ProgressView().controlSize(.small).transition(.scale(scale: 0.01)) } else { Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .medium)).transition(.scale(scale: 0.01)) } }.animation(Motion.small, value: b == nil).frame(width: 36, height: 36).contentShape(Circle()) }
            .modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Choose a version").accessibilityLabel("Choose a version").allowsHitTesting(b != nil).offset(y: b == nil && !f.searching ? 200 : 0).animation(Motion.travel, value: b == nil && !f.searching)
    }
}

/// "What should I play?", answered in words. The app has already chosen; the others say what they are better at. A click ticks one, and Play beside it plays what is ticked. Everything there is waits one step to the right, in the same frame.
struct Versions: View {
    @ObservedObject var f: Finder; let room: CGFloat, openFile: () -> Void, play: () -> Void
    static let wide: CGFloat = 320, row: CGFloat = 54, foot: CGFloat = 46, shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    static let slim: CGFloat = 36
    /// The few answers are as tall as they need to be. The full list shows six copies and half of the next, so it is clear that it goes on.
    @MainActor static func tall(_ f: Finder, _ room: CGFloat) -> CGFloat { let few = max(row * 2 + foot, min(CGFloat(max(2, f.picks.count)) * row + foot, room)); return f.every ? max(few, min(min(CGFloat(f.copies.count), 6.5) * slim + foot, room)) : few }
    var body: some View {
        let on = f.quality && f.best != nil, b = f.best?.id, h = Self.tall(f, room)
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ScrollView { VStack(spacing: 0) { ForEach(f.answers) { p in answer(p, p.v.id == b) } } }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).padding(.top, 6)
                HStack { Button { withAnimation(Finder.grow) { f.every = true } } label: { HStack(spacing: 5) { Text("More"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }.frame(height: 32).contentShape(Rectangle()) }.accessibilityLabel("All \(f.copies.count) versions"); Spacer() }.modifier(Foot())
            }.frame(width: Self.wide, height: h).offset(x: f.every ? -Self.wide : 0).allowsHitTesting(!f.every).accessibilityHidden(f.every)
            VStack(spacing: 0) {
                ScrollViewReader { r in ScrollView { LazyVStack(spacing: 0) { ForEach(f.copies) { v in copy(v, v.id == b).id(v.id) } } }.scrollBounceBehavior(.basedOnSize).onChange(of: b) { _, i in if f.every { r.scrollTo(i) } }.onChange(of: f.every) { _, e in if e { r.scrollTo(b, anchor: .center) } } }.padding(.top, 6)
                HStack { Button { withAnimation(Finder.grow) { f.every = false } } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)); Text("Back") }.frame(height: 32).contentShape(Rectangle()) }; Spacer(); Button("Open a File…", action: openFile).frame(height: 32) }.modifier(Foot())
            }.frame(width: Self.wide, height: h).offset(x: f.every ? 0 : Self.wide).allowsHitTesting(f.every).accessibilityHidden(!f.every)
        }.frame(width: Self.wide, height: h).clipShape(Self.shape).modifier(Smoke(shape: Self.shape, still: true))
            .scaleEffect(on ? 1 : 0.001, anchor: UnitPoint(x: 0.44, y: 1.08)).animation(Finder.grow, value: on).allowsHitTesting(on).accessibilityHidden(!on)
    }
    private struct Foot: ViewModifier { func body(content: Content) -> some View { content.buttonStyle(Press()).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).padding(.leading, 40).padding(.trailing, 16).frame(height: 36) } }
    private func tick(_ me: Bool) -> some View { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).scaleEffect(me ? 1 : 0.001).animation(Motion.small, value: me).frame(width: 14) }
    private func weight(_ v: Version) -> some View { VStack(alignment: .trailing, spacing: 3) { Text(v.size).font(.system(size: 12, weight: .medium)); if let p = v.peers { Text(p == 1 ? "1 peer" : "\(p) peers").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) } }.monospacedDigit().lineLimit(1).fixedSize() }
    private func answer(_ p: Finder.Pick, _ me: Bool) -> some View {
        line(p.v, me, Self.row, "\(p.id). \(p.why)") {
            VStack(alignment: .leading, spacing: 5) { Text(p.id).font(.system(size: 14, weight: .semibold)).fixedSize(); Badges(labels: p.v.labels.filter { $0 != "Surround" }, k: 1.05, all: true).frame(height: 15) } }   // the reason is only read out by VoiceOver
    }
    private func copy(_ v: Version, _ me: Bool) -> some View { line(v, me, Self.slim, v.labels.joined(separator: ", "), flat: true) { Badges(labels: v.labels.filter { $0 != "Surround" }, k: 1.05, all: true).frame(width: 138, alignment: .leading) } }   // every column has its own width, whatever stands in it
    private func line<C: View>(_ v: Version, _ me: Bool, _ h: CGFloat, _ say: String, flat: Bool = false, @ViewBuilder _ words: () -> C) -> some View {
        Button { f.choose(v) } label: { HStack(spacing: flat ? 8 : 10) { tick(me); words(); Spacer(minLength: 0); if flat { Text(v.size).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize().frame(width: 56, alignment: .trailing); Text(v.peers.map { $0 == 1 ? "1 peer" : "\($0) peers" } ?? "").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8).frame(width: 56, alignment: .trailing) } else { weight(v) } }.padding(.horizontal, 10).frame(height: h).modifier(Glow(on: me)).padding(.horizontal, 6).contentShape(Rectangle()) }
            .buttonStyle(.plain).simultaneousGesture(TapGesture(count: 2).onEnded { f.choose(v); play() }).accessibilityLabel("\(say), \(v.size), \(v.peers.map { "\($0) peers" } ?? "plays directly")").accessibilityAddTraits(me ? .isSelected : [])
    }
    private struct Glow: ViewModifier { let on: Bool; @StateObject private var hand = Hand(); func body(content: Content) -> some View { content.background(.white.opacity(hand.on ? 0.12 : on ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).onHover { hand.on = $0 } } }
}
private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
