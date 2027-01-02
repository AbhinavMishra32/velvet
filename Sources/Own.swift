import AVFoundation
import CryptoKit
import ImageIO
import SwiftUI

/// What the name of a file says: which film it is, or which episode of what.
struct Slate: Equatable {
    var name = "", year: Int?, season: Int?, episode: Int?
    /// Reads the name, and where it only says "S01E02" or "02", the folders it lies in.
    static func read(_ u: URL) -> Slate {
        var s = of(u.deletingPathExtension().lastPathComponent), d = u.deletingLastPathComponent(), hops = 0
        while hops < 2, s.name.isEmpty || s.episode != nil && s.name.allSatisfy({ !$0.isLetter }), d.path != "/" {
            let f = d.lastPathComponent; if let m = f.firstMatch(of: #/(?i)^(?:season|series|s)[ ._-]?(\d{1,2})$/#) { s.season = s.season ?? Int(m.1) } else { let p = of(f); if !p.name.isEmpty { s.name = p.name; s.year = s.year ?? p.year; s.season = s.season ?? p.season } }
            d.deleteLastPathComponent(); hops += 1 }
        return s
    }
    static func of(_ raw: String) -> Slate {
        var s = Slate(), t = raw.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression).replacingOccurrences(of: "^\\s*\\[[^\\]]*\\]\\s*", with: "", options: .regularExpression); var end = t.endIndex
        func cut(_ i: String.Index) { if i < end { end = i } }
        if let m = t.firstMatch(of: #/(?i)\bs(\d{1,2}) ?e(\d{1,3})/#) { s.season = Int(m.1); s.episode = Int(m.2); cut(m.range.lowerBound) }
        else if let m = t.firstMatch(of: #/\b(\d{1,2})x(\d{2,3})\b/#) { s.season = Int(m.1); s.episode = Int(m.2); cut(m.range.lowerBound) }
        // The last year is the one that counts: "2001 A Space Odyssey 1968", "Blade Runner 2049 2017". One at the very start is the title itself
        if let m = t[..<end].matches(of: #/\b(19[1-9]\d|20[0-4]\d)\b/#).last(where: { $0.range.lowerBound > t.startIndex && t[..<$0.range.lowerBound].contains { $0.isLetter || $0.isNumber } }) { s.year = Int(m.1); cut(m.range.lowerBound) }
        if let m = t.firstMatch(of: #/(?i)\b(2160p|1080[pi]|720p|576p|480p|4k|uhd|blu-?ray|b[dr]rip|web-?dl|web-?rip|hdtv|dvdrip|dvd|remux|hdr10|hdr|dovi|x26[45]|h ?26[45]|hevc|xvid|extended cut|director'?s cut|remastered|unrated|proper|repack)\b/#), m.range.lowerBound > t.startIndex { cut(m.range.lowerBound) }
        if let m = t.firstMatch(of: #/\bWEB\b/#), m.range.lowerBound > t.startIndex { cut(m.range.lowerBound) }   // in capitals it is a format, otherwise Charlotte's
        t = String(t[..<end]).replacingOccurrences(of: "[\\[\\(\\{]\\s*$|\\s[-–]\\s*$", with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -–([{")); s.name = t; return s
    }
    /// Two names are the same when they are the same letters.
    static func bare(_ s: String) -> String { String(s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en")).replacingOccurrences(of: "&", with: "and").unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init)) }
    /// The one title it can only be. A wrong film would be worse than none, so where it isn't plain, there is none.
    func pick(_ all: [Title]) -> Title? {
        let want = Self.bare(name), type = episode == nil ? "movie" : "series"; guard !want.isEmpty else { return nil }
        let same = all.filter { $0.type == type && Self.bare($0.name) == want }, from = { (t: Title) in t.releaseInfo.flatMap { Int($0.prefix(4)) } }
        if let year { return same.filter { from($0).map { abs($0 - year) <= 1 } ?? false }.min { abs(from($0)! - year) < abs(from($1)! - year) } }
        return episode != nil || same.count == 1 ? same.first : nil   // several films share the name, and the file doesn't say which
    }
}

/// The films and episodes on this Mac. Each is known by what it is and not by its file, so it has its own page, its place and its subtitles like any other.
@MainActor final class Own: ObservableObject {
    struct Film: Codable, Equatable { var path: String, title: Title, episode: Episode?, known: Bool, seen = Date()
        var id: String { episode?.id ?? title.id }; var here: Bool { FileManager.default.fileExists(atPath: path) } }
    private struct Book: Codable { var folders: [String] = [], films: [Film] = [] }
    static let shared = Own(); private nonisolated static let test = ProcessInfo.processInfo.environment["TEST_OWN"], off = test == nil && ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private nonisolated static let file = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/own.json")
    @Published private(set) var folders: [String] = []; @Published private(set) var films: [Film] = []; @Published private(set) var looking = false
    var play: ((Title) -> Void)?   // one that Velvet doesn't know has no page, so it simply starts
    var choose: (() -> Void)?   // asks for a film or a folder of them
    private var run: Task<Void, Never>?, looked = Date.distantPast, asked: [String: [Episode]] = [:]
    init() { defer { Finder.own = { [unowned self] in self.version($0) } }; guard !Self.off, let d = try? Data(contentsOf: Self.file) else { return }
        if let b = try? JSONDecoder().decode(Book.self, from: d) { folders = b.folders; films = b.films } else { try? FileManager.default.moveItem(at: Self.file, to: Self.file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json")) } }   // never written over
    private func save() { guard !Self.off, let d = try? JSONEncoder().encode(Book(folders: folders, films: films)) else { return }; try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: Self.file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path) }

    /// One film or series each, the latest first. What lies on a disk that isn't connected stays away until it is back.
    var titles: [Title] { var ids = Set<String>(); return films.sorted { $0.seen > $1.seen }.filter { $0.here && ids.insert($0.title.id).inserted }.map(\.title) }
    func film(_ id: String?) -> Film? { guard let id else { return nil }; return films.first { $0.id == id && $0.here } }
    /// The same film as something Play can start.
    func version(_ id: String?) -> Version? { film(id).flatMap(Self.version) }
    static func version(_ f: Film) -> Version? { let u = URL(fileURLWithPath: f.path), n = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard var v = Version(Raw(name: nil, title: u.lastPathComponent, description: nil, url: f.path, infoHash: nil, fileIdx: nil, sources: nil, behaviorHints: nil), source: "This Mac", order: 0) else { return nil }; v.bytes = Double(n); v.blocked = nil; v.score += 50_000_000; return v }   // it is yours and it is here: nothing comes before it

    /// Which film this file is. Known ones at once; the others are looked up by the name of the film alone.
    func know(_ file: URL) async -> Film { let u = URL(fileURLWithPath: Self.path(file))
        if let i = films.firstIndex(where: { $0.path == u.path }), films[i].known { return films[i] }; let s = Slate.read(u), f = await find(u, s); keep(f); return f
    }
    /// A frame out of the film, for one that nobody has a poster of. The first that isn't dark.
    private nonisolated static func still(_ u: URL) async -> String? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1280, height: 1280); guard let long = try? await g.asset.load(.duration).seconds, long > 0 else { return nil }; var best: CGImage?
        for p in [0.2, 0.35, 0.5] { if let i = try? await g.image(at: CMTime(seconds: long * p, preferredTimescale: 600)).image { best = i; if !i.isDark { break } } }
        guard let best else { return nil }; let room = file.deletingLastPathComponent().appendingPathComponent("own"), d = NSMutableData(), n = SHA256.hash(data: Data(u.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined(); guard let o = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) else { return nil }; CGImageDestinationAddImage(o, best, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary); guard CGImageDestinationFinalize(o) else { return nil }
        try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); let to = room.appendingPathComponent(n + ".jpg"); guard (try? (d as Data).write(to: to, options: .atomic)) != nil else { return nil }; try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path); return to.absoluteString
    }
    private func find(_ u: URL, _ s: Slate) async -> Film { var f = await match(u, s); if !f.known, let i = await Self.still(u) { f.title.poster = i; f.title.background = i }; return f }
    private func match(_ u: URL, _ s: Slate) async -> Film {
        let plain = Film(path: u.path, title: Title(id: "own/" + u.path, type: "movie", name: OwnFile.name(u)), episode: nil, known: false); guard !s.name.isEmpty, let all = try? await Catalog.search(s.name), let t = s.pick(all) else { return plain }
        guard let n = s.episode else { return Film(path: u.path, title: t, episode: nil, known: true) }
        var l = asked[t.id] ?? []; if l.isEmpty { l = await Finder.episodes(t); asked[t.id] = l }; guard let e = l.first(where: { ($0.season ?? 0) == (s.season ?? 1) && $0.index == n }) else { return plain }
        return Film(path: u.path, title: t, episode: e, known: true)
    }
    private func keep(_ f: Film) { var f = f; if let i = films.firstIndex(where: { $0.path == f.path }) { f.seen = films[i].seen; guard films[i] != f else { return }; films[i] = f } else { films.append(f) }; save() }

    /// One file has one path, whichever way somebody came to it.
    nonisolated static func path(_ u: URL) -> String { (try? u.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath ?? u.path }
    // MARK: folders
    func add(_ u: URL) { let p = Self.path(u); guard !folders.contains(p) else { return look(again: true) }; withAnimation(Motion.travel) { folders.append(p) }; save(); look(again: true) }
    func remove(_ p: String) { run?.cancel(); looking = false; withAnimation(Motion.travel) { folders.removeAll { $0 == p }; films.removeAll { f in f.path.hasPrefix(p + "/") && !folders.contains { f.path.hasPrefix($0 + "/") } } }; save() }   // only what Velvet knows of it goes, never a file
    /// Goes through the folders quietly, and again whenever you come back to the app.
    func look(again: Bool = false) {
        guard !folders.isEmpty, !looking || again, again || -looked.timeIntervalSinceNow > 300 else { return }; looked = Date(); run?.cancel(); looking = true; let all = folders
        run = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { all.flatMap(Self.walk) }.value; guard let self, !Task.isCancelled else { return }; let here = Set(found.map(\.path))
            let gone = films.filter { f in !here.contains(f.path) && all.contains { f.path.hasPrefix($0 + "/") && FileManager.default.fileExists(atPath: $0) } }.map(\.path); if !gone.isEmpty { withAnimation(Motion.travel) { films.removeAll { gone.contains($0.path) } }; save() }
            for u in found where !films.contains(where: { $0.path == u.path && ($0.known || -$0.seen.timeIntervalSinceNow < 86400) }) { let f = await find(u, Slate.read(u)); guard !Task.isCancelled else { return }; withAnimation(Motion.travel) { keep(f) } }   // one after the other: each arrives on its own, and nobody is asked a hundred things at once
            looking = false }
    }
    private nonisolated static func walk(_ p: String) -> [URL] {
        guard let all = FileManager.default.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }; var out: [URL] = [], seen = 0
        for case let u as URL in all { seen += 1; if seen > 50_000 || out.count >= 3000 { break }; guard OwnFile.is_(u), (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 > 40_000_000, u.lastPathComponent.range(of: "(?i)(^|[ ._-])(sample|trailer|featurette)([ ._-]|$)", options: .regularExpression) == nil else { continue }; out.append(u) }
        return out
    }
}
