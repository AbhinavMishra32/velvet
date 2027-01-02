import SwiftUI
import os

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
    /// The answers of the last quarter of an hour, so going back to a film shows its versions at once. Only in memory: the links in them are private and don't last.
    private static let lately = OSAllocatedUnfairLock<[URL: (Date, Data)]>(initialState: [:])
    func streams(_ type: String, _ id: String) async -> [Version] {
        struct Reply: Decodable { let streams: [Raw]? }
        guard let u = URL(string: "\(base)/stream/\(type)/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id).json") else { return [] }
        let known = Self.lately.withLock { $0[u].flatMap { $0.0.timeIntervalSinceNow > -900 ? $0.1 : nil } }; var r = URLRequest(url: u); r.timeoutInterval = 20; let got: Data; if let known { got = known } else { guard let (d, _) = try? await URLSession.shared.data(for: r) else { return [] }; got = d }
        guard let x = try? JSONDecoder().decode(Reply.self, from: got) else { return [] }
        if known == nil, x.streams?.isEmpty == false { Self.lately.withLock { if $0.count > 40 { $0.removeAll() }; $0[u] = (Date(), got) } }
        return await Debrid.look((x.streams ?? []).enumerated().compactMap { Version($1, source: name, order: $0) }, id)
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
    var isTorrent: Bool { url == nil && held == nil }   // depends on how many people share it
    var held: String?; private var toll = 0   // held: the debrid service that has it. toll: what having few peers cost it
    /// The service has it, so how many people share it no longer matters.
    mutating func settle(_ house: String) { guard held == nil else { return }; held = house; peers = nil; score += (toll + 90) * 100 + (missed ? Self.deep : 0); toll = 0; missed = false }
    /// The service hasn't got it, and nobody else may be asked: it can't be played, so it goes to the end.
    mutating func miss() { guard !missed, held == nil else { return }; missed = true; score -= Self.deep }
    private(set) var missed = false; private static let deep = 5_000_000
    private(set) var pack = ""   // how a disc packs its sound: TrueHD, DTS
    private(set) var make = Make.plain   // what it was made from
    let tongues: [String], many: Bool   // the languages it says it has; many: it only says there are several
    var talk: String { Tongues.said(tongues, many: many, first: Tongues.mine) }
    /// Can be heard in a language. "Several" only counts where they are not listed. Copies that name none are taken for English, the way they are named.
    func speaks(_ l: String) -> Bool { tongues.contains(l) || many && tongues.count < 2 || tongues.isEmpty && l == "en" }
    /// How well those who share it keep up with this copy, as on a phone, from one to four. The same number of people is plenty for a small file and few for a large one. An estimate, nothing measured.
    var bars: Int? { guard isTorrent, let p = peers else { return nil }; let r = Double(p) * 60_000 * 7200 / max(bytes, 7e8); return p < 5 ? 1 : r > 4 ? 4 : r > 1.2 ? 3 : r > 0.6 ? 2 : 1 }
    var look: String { picture == "HDR10" ? "HDR" : picture }
    var labels: [String] { [resolution, picture, sound, pack].filter { !$0.isEmpty } }
    var reach: String { isTorrent ? peers.map { $0 == 0 ? "Nobody sharing" : $0 < 10 ? "Slow to start" : $0 < 40 ? "Good" : "Fast" } ?? "" : "Instant" }
    /// As exact as anybody needs it: "23 GB", "6.5 GB", "850 MB".
    var size: String { bytes <= 0 ? "" : bytes >= 9.95e9 ? "\(Int((bytes / 1e9).rounded())) GB" : bytes >= 9.995e8 ? String(format: "%.1f GB", bytes / 1e9).replacingOccurrences(of: ".0", with: "") : "\(Int((bytes / 1e6).rounded())) MB" }
    private(set) var channels = ""   // "7.1", "5.1", "2.0"; empty where the name doesn't say
    /// Its sound in a word or a number. Empty where the name doesn't say, and never a guess.
    var heard: String { sound == "Atmos" ? "Dolby Atmos" : !channels.isEmpty ? channels == "2.0" ? "Stereo" : channels : sound == "Surround" && pack.isEmpty ? "Dolby Digital+" : "" }

    init?(_ r: Raw, source: String, order: Int) {
        guard r.url != nil || r.infoHash != nil else { return nil }
        let text = [r.name, r.title, r.description, r.behaviorHints?.filename].compactMap { $0 }.joined(separator: "\n"), t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: "(?<![a-z0-9])(\(p))(?![a-z0-9])", options: .regularExpression) != nil }
        func number(_ p: String) -> (Double, String)? {
            guard let x = try? NSRegularExpression(pattern: p), let m = x.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let a = Range(m.range(at: 1), in: t), let v = Double(t[a]) else { return nil }
            return (v, m.numberOfRanges > 2 ? Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? "" : "") }
        self.source = source; group = r.behaviorHints?.bingeGroup; url = r.url; infoHash = r.infoHash; fileIndex = r.fileIdx; trackers = r.sources ?? []
        let lines = (r.title ?? r.description ?? r.name ?? "Untitled").split(separator: "\n").map(String.init)
        file = r.behaviorHints?.filename ?? lines.first ?? "Untitled"; detail = text; crew = Self.crew(file); (tongues, many) = Tongues.read(text, file: file)
        if has("2160p|4k|uhd") { resolution = "4K"; score = 4000 } else if has("1080p|1080i|fhd") { resolution = "1080p"; score = 3000 } else if has("720p") { resolution = "720p"; score = 2000 } else if has("480p|576p|sd") { resolution = "SD"; score = 1000 } else { score = 1500 }
        if has("dv|dovi|dolby[ .-]?vision") { picture = "Dolby Vision"; score += 60 } else if t.contains("hdr10+") || has("hdr10plus|hdr10p") { picture = "HDR10+"; score += 52 } else if has("hdr10") { picture = "HDR10"; score += 50 } else if has("hdr") { picture = "HDR"; score += 50 }
        let bare = t.replacingOccurrences(of: "[0-9]+([.,][0-9]+)?\\s*([gmt]i?b|[mk]bps)(?![a-z])", with: " ", options: .regularExpression)   // "5.1 GB" is a size and no sound
        func tone(_ p: String) -> Bool { bare.range(of: "(?<![a-z0-9])(\(p))(?![a-z0-9])", options: .regularExpression) != nil }
        channels = ["7.1", "5.1", "2.0"].first { bare.range(of: "(?<![0-9])\($0.replacingOccurrences(of: ".", with: $0 == "2.0" ? "[.]" : "[ .]"))(?![0-9])", options: .regularExpression) != nil } ?? (tone("stereo") ? "2.0" : "")
        let plus = has("ddpa?|ddp[ .]?[257][ .][01]|ddpa?[257][ .][01]|dd\\+|dd\\+[ .]?[257][ .][01]|e-?ac-?3"), basic = has("ac3|dd[ .]?[25][ .][01]|aac|aac[ .]?[257][ .][01]"), pure = has("truehd|true-hd"), disc = pure || has("dts|dts-?hd|dts-?x|dts-?hd[ .]ma")
        if has("atmos|ddpa|ddpa[57][ .]1"), !disc || plus || pure { sound = "Atmos"; score += 150 } else if plus || pure || channels == "7.1" || channels == "5.1", !disc || pure { sound = "Surround"; score += 60 }
        pack = pure ? "TrueHD" : plus || !disc ? "" : has("dts[ .:-]?x") ? "DTS:X" : has("dts[ .-]?hd|dts[ .-]?hd[ .-]?ma|dts[ .-]?ma") ? "DTS-HD" : "DTS"
        make = Make.read([r.behaviorHints?.filename, r.title, r.description].compactMap { $0 }.joined(separator: "\n"), tags: r.name ?? ""); origin = make.origin
        if disc, !pure, !plus, !basic { sound = "Disc audio"; blocked = "Sound not supported yet" }
        if has("av1") { blocked = "Not supported on this Mac" }
        if make.poor { score -= make == .cam ? 10000 : 6000; resolution = make.instead; picture = "" }
        if let b = r.behaviorHints?.videoSize { bytes = b } else if let (n, u) = number("([0-9]+(?:\\.[0-9]+)?)\\s*(gb|mb|gib|mib)(?![a-z])") { bytes = n * (u.hasPrefix("g") ? 1e9 : 1e6) }
        score += Int(min(bytes / 1e9, 25)) + (make == .remux ? 8 : make == .web ? 5 : 0)   // more data for the same picture is a better picture
        if has("vp9") { blocked = "Not supported on this Mac" }; if has("h-?sbs|half-?sbs|h-?ou|half-?ou") { score -= 10000 }
        if isTorrent { peers = (number("👤\\s*([0-9]+)") ?? number("(?:seeders|seeds|peers)[: ]+([0-9]+)")).map { Int($0.0) }; if let p = peers { toll = (p == 0 ? 6000 : p < 5 ? 1500 : p < 15 ? 40 : 0) + (bytes > 25e9 && p < 40 ? 1200 : 0); score -= toll } }
        if r.url != nil, let m = (r.name ?? "").firstMatch(of: #/\[(RD|TB|PM|AD)\s?(\+|⚡|download)/#) { if m.2 == "download" { score -= 1500 } else { held = ["RD": "Real-Debrid", "TB": "TorBox", "PM": "Premiumize", "AD": "AllDebrid"][String(m.1)] } }   // an add-on with a debrid service of its own says so like this
        if !tongues.isEmpty, !speaks(Tongues.mine), !speaks("en") { score -= 400 }   // a dub in a language you don't listen in is not what to suggest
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
    let guide = Guide(); var fetch: (() -> Void)?, go: (() -> Void)?   // fetch: has it ready for later. go: starts what the Play button shows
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
    struct Kind: Identifiable { let id: String, labels: [String], lines: [Line], top: Version }
    /// An answer to "what should I play?": a name, the reason for it, and the copy it stands for.
    struct Pick: Identifiable { let id: String, why: String, v: Version }
    @Published var every = false       // the full list instead of the few answers
    private(set) var picks: [Pick] = []; private var here: Version?, played: Version?   // starts at once; and the very copy of last time
    var spot: String? { episode?.id ?? title?.id }
    @MainActor func refresh() { guard !versions.isEmpty else { return }; if Debrid.on { versions = Debrid.learn(versions); if let c = chosen, let v = versions.first(where: { $0.id == c.id }), v.held != c.held || v.missed != c.missed { chosen = v } } else { objectWillChange.send(); sort() } }
    var copies: [Version] { shelves.flatMap(\.all) }
    /// The full list, in the order of the picture: every copy that looks the same stands under one heading.
    struct Shelf: Identifiable { let id: String, labels: [String], lines: [Line]; var all: [Version] { lines.flatMap(\.all) } }
    /// One line of it. Copies that look and sound the same to you are one thing to choose, however many files there are. How large it is, is chosen on the line itself.
    struct Line: Identifiable { let id: String, mine: Bool, all: [Version], top: Version }
    func shown(_ l: Line) -> Version { let b = best?.id; return l.all.first { $0.id == b } ?? l.top }
    /// The full list as it is shown: one line after the other. By size and by peers every file has a line of its own, because then it is the files you compare.
    enum Order: String, CaseIterable { case best = "Best First", large = "Largest First", small = "Smallest First", peers = "Most Peers" }
    @Published var order = Order.best { didSet { if order != oldValue { arrange() } } }
    private(set) var flat: [Line] = []
    private func arrange() {
        let l = shelves.flatMap(\.lines); guard order != .best, order != .peers || Debrid.peers else { return lay(l.sorted { ($0.top.missed ? 0 : 1, $0.mine ? 1 : 0, $0.top.score) > ($1.top.missed ? 0 : 1, $1.mine ? 1 : 0, $1.top.score) }) }
        let want = tongue ?? Tongues.mine, one = good.filter { order == .peers ? $0.peers != nil : $0.bytes > 0 }.map { Line(id: "file|" + $0.id.uuidString, mine: $0.speaks(want), all: [$0], top: $0) }
        lay(one.sorted { a, b in let a = a.top, b = b.top; return order == .peers ? (a.peers ?? 0, a.score) > (b.peers ?? 0, b.score) : a.bytes != b.bytes ? (a.bytes > b.bytes) == (order == .large) : a.score > b.score })
    }
    /// Answers keep coming in while the list is open. Under the pointer nothing changes its place: it is put in order as soon as the pointer has left.
    var steady = false { didSet { if oldValue, !steady, quality { withAnimation(Motion.travel) { objectWillChange.send(); arrange() } } } }
    private var laid = Order.best
    private func lay(_ l: [Line]) { defer { laid = order }; guard steady, laid == order, !flat.isEmpty else { flat = l; return }; let at = Dictionary(flat.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }); flat = l.enumerated().sorted { (at[$0.element.id] ?? Int.max, $0.offset) < (at[$1.element.id] ?? Int.max, $1.offset) }.map(\.element) }
    /// The copies to ask the service about, and only while they are open: the few answers, or in the full list the twenty largest files and no more. It only takes so many questions. Any other one is asked about when it is ticked.
    var wanted: [Version] { !quality ? [] : every ? largest : answers.map(\.v).filter { $0.url == nil && $0.infoHash != nil } }
    var largest: [Version] { var seen = Set<String>(); return Array(versions.filter { $0.url == nil && $0.blocked == nil && $0.peers != 0 && $0.bytes > 0 && $0.resolution != "Cinema recording" }.sorted { $0.bytes > $1.bytes }.filter { seen.insert($0.infoHash?.lowercased() ?? "").inserted }.prefix(20)) }
    private(set) var shelves: [Shelf] = [], spoken: [String] = []   // spoken: every language there is a copy in
    @Published var tongue: String? { didSet { if tongue != oldValue { chosen = nil; sort() } } }   // only copies in this language
    /// The answers, with the copy taken from the full list among them if it is another one. There are never more rows than before, so the panel keeps its size.
    var answers: [Pick] { guard let c = chosen, !picks.contains(where: { $0.v.id == c.id }) else { return picks }; return (picks.count < 2 ? picks : Array(picks.dropLast())) + [Pick(id: "Your Pick", why: "From the full list. \(Self.start(c)).", v: c)] }
    private static func start(_ v: Version) -> String { ["Instant": "Starts at once", "Fast": "Starts quickly", "Good": "Starts in a moment", "Slow to start": "Slow to start"][v.reach] ?? "Speed unknown" }
    private static func names(_ x: String) -> String { x == "Atmos" ? "Dolby Atmos" : x == "Surround" ? "surround sound" : x }   // read out only
    private func answer() {
        picks = []; guard let b = here ?? match ?? good.first(where: { fits($0) }) ?? good.first else { return }; let mine = Tongues.mine, all = copies.filter { ($0.peers ?? 99) >= 8 && !$0.missed && fits($0) && (tongue != nil || $0.speaks(mine) || !b.speaks(mine)) }
        func add(_ n: String, _ w: String, _ v: Version) { if picks.count < 4, !picks.contains(where: { $0.v.id == v.id }) { picks.append(Pick(id: n, why: w, v: v)) } }
        func clear(_ v: Version) -> Int { ["4K": 3, "1080p": 2, "720p": 1][v.resolution] ?? 0 }; func colour(_ v: Version) -> Int { ["Dolby Vision": 3, "HDR10+": 2, "HDR": 1][v.look] ?? 0 }
        func speed(_ v: Version) -> Double { (v.isTorrent ? Double(v.peers ?? 0) : 5000) / max(0.7, v.bytes / 1e9) }
        func times(_ x: Double) -> String { x >= 1.8 ? "\(Int(x.rounded())) times" : "half as much again" }
        if let h = here { add("Ready Now", h.id == played?.id ? "Already here, and the one you watched last." : "Already here. Starts at once.", h); if let p = played { add("Last Played", "The one you watched last. \(Self.start(p)).", p) }; if let r = match ?? good.first(where: { fits($0) }) { add("Recommended", "Best mix of picture and speed. \(Self.start(r)).", r) } }
        else if let p = played, p.id == b.id { add("Last Played", "The one you watched last. \(Self.start(p)).", p); if let r = good.first(where: { fits($0) }) { add("Recommended", "Best mix of picture and speed. \(Self.start(r)).", r) } }
        else { add("Recommended", match != nil ? "The same kind as last time. \(Self.start(b))." : clear(b) == 3 ? "Best mix of picture and speed. \(Self.start(b))." : "The best there is right now. \(Self.start(b)).", b) }
        if let v = all.max(by: { (clear($0), colour($0) > 0 ? 1 : 0, $0.bytes) < (clear($1), colour($1) > 0 ? 1 : 0, $1.bytes) }), v.bytes > 0, (clear(v), v.bytes) > (clear(b), b.bytes * 1.4) {
            add("Sharpest", clear(v) > clear(b) ? "\(v.resolution) instead of \(b.resolution). Needs faster internet." : "\(times(v.bytes / max(1, b.bytes)).capitalizedFirst) the detail. Needs fast internet.", v) }
        if b.sound != "Atmos", let v = all.filter({ $0.sound == "Atmos" && clear($0) >= clear(b) }).max(by: { $0.score < $1.score }) { add("Best Sound", "\(Self.names(v.sound)) instead of \(b.sound.isEmpty ? "plain sound" : Self.names(b.sound)).", v) }
        if let v = all.filter({ clear($0) >= 2 }).max(by: { speed($0) < speed($1) }), speed(v) > speed(b) * 2 { add("Fastest", clear(v) < clear(b) ? "\(v.resolution), a little softer. Best on slow internet." : "Just as sharp in a smaller file.", v) }
        if let v = all.filter({ $0.resolution == "4K" && $0.bytes > 1e9 && $0.bytes < b.bytes * 0.5 }).max(by: { $0.score < $1.score }) { add("Smaller", "Still 4K, with \(Int((1 - v.bytes / b.bytes) * 100))% less to load.", v) }
    }
    private(set) var kinds: [Kind] = []; private var good: [Version] = [], match: Version?
    var last: String? { match.map(Self.mark) }   // the combination of the last sitting
    private static func mark(_ v: Version) -> String { [v.resolution, v.look, v.sound, v.pack, v.sound == "Atmos" ? "" : v.channels].joined(separator: "|") }
    var now: Kind? { best.flatMap { b in kinds.first { $0.id == Self.mark(b) } } }
    /// Worked out once whenever copies arrive, and never while something is drawn: comparing hundreds of file names takes too long for that.
    func sort() {
        let ok = versions.filter { $0.blocked == nil && $0.peers != 0 }, films = ok.filter { $0.resolution != "Cinema recording" }; good = films.isEmpty ? ok : films
        var n: [String: Int] = [:]; for v in good { for l in v.tongues { n[l, default: 0] += 1 } }; let mine = Tongues.mine
        spoken = n.keys.sorted { a, b in (a == mine) != (b == mine) ? a == mine : n[a]! != n[b]! ? n[a]! > n[b]! : a < b }
        if let t = tongue { good = good.filter { $0.speaks(t) } }
        match = kin.flatMap { k in good.map { ($0, $0.like(k)) }.max { ($0.1, $0.0.score) < ($1.1, $1.0.score) }?.0 }
        let id = spot, seen = Diary.shared.visits.first { $0.last.key == id }; played = seen.flatMap { s in good.first { s.last.hash != nil ? $0.infoHash == s.last.hash && $0.fileIndex == s.last.file : $0.url != nil && $0.url == s.last.url } }
        here = good.first { $0.source == "This Mac" } ?? MainActor.assumeIsolated { let l = Later.shared; return [played].compactMap { $0 }.first { l.has($0, id, long: seen?.long) } ?? good.first { l.has($0, id, long: seen?.long) } }
        let clear = good.contains { ["4K", "1080p", "720p"].contains($0.resolution) }, groups = Dictionary(grouping: good.filter { !clear || ["4K", "1080p", "720p"].contains($0.resolution) || $0.id == match?.id || $0.id == here?.id || $0.id == played?.id }, by: Self.mark)
        let want = tongue ?? mine
        kinds = groups.compactMap { k, l in guard let top = l.max(by: { $0.score < $1.score }) else { return nil }
            let lines = Dictionary(grouping: l) { $0.speaks(want) ? "" : $0.speaks("en") ? "en" : $0.tongues.sorted().joined(separator: "+") }.compactMap { t, c in c.max { $0.score < $1.score }.map { Line(id: k + "|" + t, mine: t.isEmpty, all: Self.spread(c, $0), top: $0) } }.sorted { ($0.mine ? 1 : 0, $0.top.score) > ($1.mine ? 1 : 0, $1.top.score) }
            return Kind(id: k, labels: top.labels, lines: lines, top: top) }.sorted { $0.top.score > $1.top.score }
        var rows: [Shelf] = []; for k in kinds { let l = [k.top.resolution, k.top.look].filter { !$0.isEmpty }, id = l.joined(separator: "|"); if let i = rows.firstIndex(where: { $0.id == id }) { rows[i] = Shelf(id: id, labels: l, lines: rows[i].lines + k.lines) } else { rows.append(Shelf(id: id, labels: l, lines: k.lines)) } }
        shelves = rows.map { s in Shelf(id: s.id, labels: s.labels, lines: s.lines.filter(\.mine) + s.lines.filter { !$0.mine }) }; arrange(); answer()   // what you can follow comes first
    }
    /// At most six copies that differ enough to matter. Of copies about the same size in the same languages, the one with the most peers.
    private static func spread(_ l: [Version], _ top: Version) -> [Version] {
        var out: [Version] = []; for v in l.sorted(by: { $0.bytes < $1.bytes }) { if let a = out.last, a.tongues == v.tongues, v.bytes < a.bytes * 1.25 + 1e8 { if a.id != top.id, v.id == top.id || (v.peers ?? 9999) > (a.peers ?? 9999) { out[out.count - 1] = v } } else { out.append(v) } }
        while out.count > 6 { var k = 1, near = Double.infinity; for i in 1..<(out.count - 1) where out[i].id != top.id { let d = out[i + 1].bytes / max(1, out[i - 1].bytes); if d < near { near = d; k = i } }; out.remove(at: k) }
        return out
    }
    func testKin() { if let v = versions.first(where: { $0.blocked == nil }) { kin = Kin(v) } }   // tests only
    private func fits(_ v: Version) -> Bool { v.resolution != "4K" || UserDefaults.standard.string(forKey: "picture") != "1080" }
    private var kin: Kin? { didSet { sort() } }   // the version of the last sitting with this film or series
    var best: Version? { chosen ?? here ?? match ?? good.first { fits($0) } ?? good.first }
    var want: String?, fresh = false   // an episode to open the page with; and play from the beginning, once
    /// The copy of another episode that carries on best from this one.
    @MainActor func every(_ type: String, _ id: String) async -> [Version] { await withTaskGroup(of: [Version].self) { g in for s in sources where s.plays != false && s.handles(type, id) { g.addTask { await s.streams(type, id) } }; var a: [Version] = []; for await v in g { a += v }; return a } }
    @MainActor func closest(_ type: String, _ id: String, to k: Kin?) async -> Version? {
        let all = await every(type, id), ok = all.filter { $0.blocked == nil && $0.peers != 0 && $0.resolution != "Cinema recording" }; if let k { return ok.max { ($0.like(k), $0.score) < ($1.like(k), $1.score) } }; let top = ok.sorted { $0.score > $1.score }; return top.first { fits($0) } ?? top.first
    }
    @MainActor func choose(_ v: Version) { if v.id != best?.id { chosen = v } }   // nothing but the tick moves, so the page behind has nothing to animate
    /// Arrow keys: up and down through what is listed, right to the full list and left back.
    @MainActor func step(_ x: Int, _ y: Int) {
        if x != 0 { withAnimation(Self.grow) { every = x > 0 }; return }; let l = every ? flat.map(shown) : answers.map(\.v)
        if let i = l.firstIndex(where: { $0.id == best?.id }) { if l.indices.contains(i + y) { choose(l[i + y]) } } else if let v = l.first { choose(v) }
    }
    static let grow: Animation? = Motion.calm ? nil : .spring(response: 0.36, dampingFraction: 0.86)
    @MainActor func toggleQuality(_ on: Bool? = nil) { let o = on ?? !quality; if o, !quality { every = false; if Debrid.on { refresh() } }; withAnimation(Self.grow) { quality = o } }
    @MainActor func opened(_ t: Title?) {
        guard t != title else { return }; work?.cancel(); eager = false; title = t; if t == nil { return }; note = ""; versions = []; episodes = []; episode = nil; quality = false; dead = []; guide.clear(); guide.title = t; guide.chose = { [weak self] in self?.pick($0) }; load()
    }
    @MainActor func pick(_ e: Episode) { episode = e; load() }
    /// Your own copy of something, if this device keeps a folder of films, see `Own`.
    @MainActor static var own: @MainActor (String?) -> Version? = { _ in nil }
    /// Nothing that could play this, and nobody to ask.
    var bare: Bool { sources.isEmpty && best == nil }
    /// A film of your own was found while its page is open.
    @MainActor func mine() { guard title != nil, !versions.contains(where: { $0.source == "This Mac" }), let v = Self.own(spot) else { return }; withAnimation(Motion.travel) { versions.insert(v, at: 0) } }
    @MainActor private func load() {
        work?.cancel(); versions = []; chosen = nil; tongue = nil; guard let t = title else { return }; kin = Diary.shared.kin(t); searching = !sources.isEmpty
        work = Task { @MainActor in
            if t.type == "series", episodes.isEmpty { let e = await Self.episodes(t); if Task.isCancelled { return }; episodes = e; episode = e.first { $0.id == want } ?? Diary.shared.next(t, in: e) ?? e.first { ($0.season ?? 0) > 0 } ?? e.first; want = nil; guide.fill(e, episode)
                Task { @MainActor in let n = await Seasons.names(t, e); guard title == t, !n.isEmpty else { return }; episodes = episodes.map { $0.named(n) }; episode = episode?.named(n); guide.name(n) }
                Task { @MainActor in let x = await Seasons.extras(t); guard title == t, !x.isEmpty else { return }; episodes = episodes.map { $0.filled(x) }; episode = episode?.filled(x); guide.fill(x) } }
            if t.type == "series", episode == nil { searching = false; return }
            let id = episode?.id ?? t.id; if let v = Self.own(id) { versions = [v] }   // your own copy is there before anybody is asked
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
        let l = ((try? JSONDecoder().decode(M.self, from: d))?.meta?.videos ?? []).sorted { (($0.season ?? 0) == 0 ? 999 : $0.season!, $0.index) < (($1.season ?? 0) == 0 ? 999 : $1.season!, $1.index) }
        guard l.contains(where: { $0.upcoming && $0.date!.timeIntervalSinceNow < 8 * 86400 }) else { return l }; let x = await Seasons.extras(t); return l.map { $0.filled(x) }   // the catalogue knows the day it is on television. Often it has been out for days by then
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

/// The debrid service has this version, so it starts without anybody sharing it. The bolt is the same one as in the player.
struct On: View { let house: String; var body: some View { HStack(spacing: 3) { Image(systemName: "bolt.fill").font(.system(size: 9)); Text(house).font(.system(size: 11)) }.accessibilityElement(children: .ignore).accessibilityLabel("On \(house)") } }

/// The round button beside Play. While copies are being looked for, it says so with nothing but a small wheel.
struct Tune: View {
    @ObservedObject var f: Finder
    var body: some View { let b = f.best
        Button { f.toggleQuality() } label: { ZStack { if b == nil { ProgressView().controlSize(.small).transition(.scale(scale: 0.01)) } else { Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .medium)).transition(.scale(scale: 0.01)) } }.animation(Motion.small, value: b == nil).frame(width: 36, height: 36).contentShape(Circle()) }
            .modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Choose a version").accessibilityLabel("Choose a version").allowsHitTesting(b != nil).offset(y: b == nil && !f.searching ? 200 : 0).animation(Motion.travel, value: b == nil && !f.searching)
    }
}

/// All the signs of a copy together: picture, then sound. Where the name doesn't say how it sounds, it says nothing.
struct Specs: View { let v: Version; var k: CGFloat = 1.05
    var body: some View { HStack(spacing: 8 * k) { Badges(labels: v.labels.filter { $0 != "Surround" }, k: k, all: true); if v.sound != "Atmos", !v.heard.isEmpty { Badges.line(v.heard, k).monospacedDigit() } }.fixedSize() } }

/// "What should I play?", answered in words. The app has already chosen; the others say what they are better at. A click ticks one, and Play beside it plays what is ticked. Everything there is waits one step to the right, in the same frame.
struct Versions: View {
    @ObservedObject var f: Finder; @ObservedObject private var tale = Tale.shared; @ObservedObject private var asker = Asker.shared; let room: CGFloat, openFile: () -> Void, play: () -> Void
    static let wide: CGFloat = 312, row: CGFloat = 54, foot: CGFloat = 46, shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    static let slim: CGFloat = 36, more: CGFloat = 18   // more: what the ticked line opens up by
    @Namespace private var slab
    /// The few answers are as tall as they need to be. The full list ends in the middle of a line, so it is clear that it goes on.
    @MainActor private static func long(_ f: Finder) -> CGFloat { let y = 10 + slim * CGFloat(f.flat.count); return y > 330 ? 10 + slim * 8.5 - 10 + more : max(y + more, 80) }
    @MainActor static func tall(_ f: Finder, _ room: CGFloat) -> CGFloat { let few = max(row * 2 + foot, min(CGFloat(max(2, f.picks.count)) * row + foot, room)); return f.every ? max(few, min(long(f) + foot, room)) : few }
    var body: some View {
        let on = f.quality && (f.best != nil || f.tongue != nil), b = f.best?.id, h = Self.tall(f, room)
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ScrollView { VStack(spacing: 0) { ForEach(f.answers) { p in answer(p, p.v.id == b) } }.animation(Motion.small, value: b) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).padding(.top, 6)
                HStack { Button { withAnimation(Finder.grow) { f.every = true } } label: { HStack(spacing: 5) { Text("All Versions"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }.frame(height: 32).contentShape(Rectangle()) }; Spacer(); Button("Open a File…", action: openFile).frame(height: 32) }.modifier(Foot())
            }.frame(width: Self.wide, height: h).offset(x: f.every ? -Self.wide : 0).allowsHitTesting(!f.every).accessibilityHidden(f.every)
            VStack(spacing: 0) {
                ScrollViewReader { r in ScrollView { LazyVStack(alignment: .leading, spacing: 0) { ForEach(f.flat) { l in let v = f.shown(l); copy(l, v, v.id == b).id(l.id) }; if f.copies.isEmpty { Text("No copy in this language").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).padding(.leading, 40).padding(.top, 14) } }.animation(Motion.small, value: b) }.scrollBounceBehavior(.basedOnSize).onChange(of: b) { _, _ in if f.every, f.chosen != nil || !f.steady, let l = line { withAnimation(Motion.small) { r.scrollTo(l) } } }.onChange(of: f.every) { _, e in if e, let l = line { r.scrollTo(l, anchor: .center) } }.onChange(of: f.order) { _, _ in if let l = f.flat.first?.id { r.scrollTo(l, anchor: .top) } } }.padding(.top, 6)
                HStack { Button { withAnimation(Finder.grow) { f.every = false } } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)); Text("Back") }.frame(height: 32).contentShape(Rectangle()) }; Spacer(); if f.spoken.count > 1 || f.tongue != nil { languages; Spacer() }; orders }.modifier(Foot())
            }.frame(width: Self.wide, height: h).offset(x: f.every ? 0 : Self.wide).allowsHitTesting(f.every).accessibilityHidden(!f.every)
        }.frame(width: Self.wide, height: h).clipShape(Self.shape).modifier(Smoke(shape: Self.shape, still: true)).onHover { f.steady = $0 && f.quality }.onChange(of: f.quality) { _, q in if !q { f.steady = false } }
            .scaleEffect(on ? 1 : 0.001, anchor: UnitPoint(x: tale.spot / Self.wide, y: 1 + 30 / h)).animation(Finder.grow, value: on).allowsHitTesting(on).accessibilityHidden(!on)
    }
    /// The line of what is ticked.
    private var line: String? { let b = f.best?.id; return f.flat.first { $0.all.contains { $0.id == b } }?.id }
    private struct Foot: ViewModifier { func body(content: Content) -> some View { content.buttonStyle(Press()).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).padding(.leading, 40).padding(.trailing, 16).frame(height: 36) } }
    /// Draws itself, as if somebody ticked it by hand.
    @ViewBuilder private func tick(_ me: Bool) -> some View { let i = Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)); Group { if Motion.calm { i.opacity(me ? 1 : 0) } else { i.symbolEffect(.drawOn, isActive: !me) } }.frame(width: 14) }
    /// One small sign for how it will play: ready here, a bolt for what the service has, or the bars every phone has. What it hasn't got fades, and the line says so. Where nobody else is asked, who shares it is no news and stays away.
    private func reach(_ v: Version) -> some View { ZStack(alignment: .trailing) { Color.clear.frame(height: 1)   // its place stays, so the sizes stand in one column
        if Later.said(v, f.spot) == "Ready" { Image(systemName: "play.fill").font(.system(size: 9)) } else if Later.said(v, f.spot) != nil, v.held == nil { ProgressView().controlSize(.mini) }
        else if v.held != nil || !v.missed && v.isTorrent && (!Debrid.peers || asker.eyed == v.id || asker.busy(v)) { Bolt(state: v.held != nil ? .lit : asker.busy(v) ? .asks : asker.eyed == v.id ? .fills : .dark).transition(.opacity) }
        else if Debrid.peers, let n = v.bars { if f.every, f.order == .peers, let p = v.peers { Text(p.formatted()).font(.system(size: 11, weight: .medium)).monospacedDigit().fixedSize() } else { Image(systemName: "cellularbars", variableValue: (Double(n) - 0.5) / 4).font(.system(size: 11, weight: .semibold)) } }
    }.foregroundStyle(.white.opacity(0.85)).frame(width: f.every && f.order == .peers ? 34 : 18, alignment: .trailing).animation(Motion.small, value: v.held == nil).animation(Motion.small, value: v.missed) }
    /// What the service has. Dark while nobody knows. While the pointer rests on its line it fills with light, and that is how long it takes until it is asked about; then it breathes until the answer comes, and lights up.
    private struct Bolt: View { enum Is { case dark, fills, asks, lit }; let state: Is
        var body: some View { let i = Image(systemName: "bolt.fill").font(.system(size: 11)), up = state != .dark
            i.opacity(0.16).overlay { i.symbolEffect(.pulse, options: .repeating, isActive: state == .asks && !Motion.calm).opacity(state == .lit ? 1 : 0.62).mask(alignment: .bottom) { Rectangle().scaleEffect(y: up ? 1 : 0, anchor: .bottom) }.animation(state == .fills ? .linear(duration: Asker.dwell) : .easeOut(duration: 0.22), value: state) }
                .scaleEffect(state == .lit ? 1 : 0.94).animation(Motion.calm ? nil : .spring(response: 0.3, dampingFraction: 0.45), value: state == .lit) } }
    private func people(_ v: Version) -> String { if let s = Later.said(v, f.spot) { return s }; if let h = v.held { return h }; if asker.busy(v) { return "Checking" }; if !Debrid.peers { return Debrid.lacks(v.infoHash) ? "Not on \(Debrid.house?.name ?? "your service")" : "" }; return v.peers.map { $0 == 1 ? "1 peer" : "\($0.formatted()) peers" } ?? "" }
    /// What only matters once it is ticked, in small print. The bolt has said already where it comes from.
    private func extra(_ v: Version) -> String { [Tongues.codes(v.tongues, many: v.many, first: f.tongue ?? Tongues.mine), v.origin, v.held != nil && Later.said(v, f.spot) == nil ? "" : people(v)].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
    /// Everything about a copy in words, for whoever rests on its line.
    private func about(_ v: Version) -> String { [Tongues.said(v.tongues, many: v.many, first: Tongues.mine, most: 12), v.origin, people(v)].filter { !$0.isEmpty }.joined(separator: " · ") }
    private func answer(_ p: Finder.Pick, _ me: Bool) -> some View {
        line(p.v, me, Self.row, "\(p.id). \(p.why)") {
            VStack(alignment: .leading, spacing: 5) { HStack(spacing: 7) { Text(p.id).font(.system(size: 14, weight: .semibold)).fixedSize(); }; Specs(v: p.v).foregroundStyle(me ? .white : Lines.second).frame(height: 15) } }   // the reason is only read out by VoiceOver
    }
    /// Narrows everything down to one language, the suggestions too. It is a side matter, so it stands in the foot.
    private var languages: some View { Menu { Picker("Language", selection: $f.tongue) { Text("Any Language").tag(String?.none); ForEach(f.spoken, id: \.self) { Text(Tongues.name($0)).tag(String?.some($0)) } }.pickerStyle(.inline).labelsHidden() } label: { HStack(spacing: 4) { Text(f.tongue.map(Tongues.name) ?? "Any Language"); Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.7) }.frame(height: 32).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Language") }
    /// What the list is in order of. Without peers there is nothing to sort by them.
    private var orders: some View { Menu { Picker("Sort By", selection: $f.order) { ForEach(Finder.Order.allCases.filter { $0 != .peers || Debrid.peers }, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline) } label: { HStack(spacing: 4) { Text(f.order == .peers && !Debrid.peers ? Finder.Order.best.rawValue : f.order.rawValue); Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.7) }.frame(height: 32).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Sort By") }
    /// Everything you will see and hear in its signs, how large it is, and one sign for how it plays. The ticked line opens and says the rest. A copy you couldn't follow says so at once.
    private func copy(_ l: Finder.Line, _ v: Version, _ me: Bool) -> some View { let x = extra(v), open = me && !x.isEmpty
        return line(v, me, Self.slim + (open ? Self.more : 0), (v.labels + [about(v)]).joined(separator: ", "), slim: true) {
            HStack(spacing: 8) { Specs(v: v).foregroundStyle(me ? .white : Lines.first).opacity(v.missed ? 0.36 : 1)
                if !l.mine, !me { Text(Tongues.codes(v.tongues, many: v.many, first: nil)).font(.system(size: 9.5, weight: .semibold)).tracking(0.3).foregroundStyle(.white.opacity(0.5)) } }.lineLimit(1).frame(height: Self.slim)
        }.overlay(alignment: .topLeading) { if open { Text(x).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.62)).lineLimit(1).frame(height: Self.more).padding(.leading, 40).padding(.trailing, 16).padding(.top, Self.slim - 5).allowsHitTesting(false).accessibilityHidden(true).transition(.opacity) } }
        .overlay(alignment: .topTrailing) { if me, l.all.count > 1 { sizes(l, v).frame(height: Self.slim).padding(.trailing, 16 + 18 + 8) } }.help(about(v))
    }
    /// The same picture and sound in other sizes: a menu of the system, on the number itself.
    private func sizes(_ l: Finder.Line, _ v: Version) -> some View {
        Menu { ForEach(l.all.reversed()) { c in Toggle(isOn: Binding(get: { c.id == v.id }, set: { _ in f.choose(c) })) { Text([c.size, about(c)].filter { !$0.isEmpty }.joined(separator: "   ")) } } } label: { amount(v, true, more: true).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Size").accessibilityValue(v.size)
    }
    private func amount(_ v: Version, _ me: Bool, more: Bool) -> some View { HStack(spacing: 4) { if more { Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.6) }; Text(v.size).font(.system(size: 12, weight: .medium)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(.white.opacity(v.missed ? 0.3 : me ? 0.95 : 0.6)) }.lineLimit(1).fixedSize().frame(height: 26) }
    private func line<C: View>(_ v: Version, _ me: Bool, _ h: CGFloat, _ say: String, slim: Bool = false, @ViewBuilder _ words: () -> C) -> some View {
        Button { f.choose(v) } label: { HStack(alignment: slim ? .top : .center, spacing: 10) { tick(me).frame(height: slim ? Self.slim : h); words(); Spacer(minLength: 0); HStack(spacing: 8) { amount(v, me, more: false).opacity(slim && me && menu(v) ? 0 : 1); reach(v) }.frame(height: slim ? Self.slim : h) }.padding(.horizontal, 10).frame(height: h, alignment: .top)
                .background { if me { RoundedRectangle(cornerRadius: slim ? 12 : 14, style: .continuous).fill(.white.opacity(0.09)).matchedGeometryEffect(id: slim ? "all" : "few", in: slab) } }.modifier(Glow(round: slim ? 12 : 14)).padding(.horizontal, 6).contentShape(Rectangle()) }
            .buttonStyle(.plain).onHover { asker.hover(v, $0, f) }.simultaneousGesture(TapGesture(count: 2).onEnded { f.choose(v); play() }).accessibilityLabel("\(say), \(v.size)").accessibilityAddTraits(me ? .isSelected : [])
    }
    private func menu(_ v: Version) -> Bool { f.flat.contains { $0.all.count > 1 && $0.all.contains { $0.id == v.id } } }
    /// The pointer only warms a line. The slab under what is ticked is another one, and glides from line to line.
    private struct Glow: ViewModifier { let round: CGFloat; @StateObject private var hand = Hand(); func body(content: Content) -> some View { content.background(.white.opacity(hand.on ? 0.07 : 0), in: RoundedRectangle(cornerRadius: round, style: .continuous)).onHover { hand.on = $0 } } }
}
private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
