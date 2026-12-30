import SwiftUI

/// What people really say about a film. ChatGPT searches the web for it and opens the pages. A quote only counts if its page is one of those that were really opened or found; everything else is thrown away.
@MainActor final class Hearsay: ObservableObject {
    static let shared = Hearsay()
    struct Page: Identifiable, Equatable { let id: String, host: String, icon: CGImage?; static func == (a: Page, b: Page) -> Bool { a.id == b.id && (a.icon == nil) == (b.icon == nil) } }
    /// The places it is reading right now, newest last, each only once.
    @Published private(set) var pages: [Page] = []
    /// The quotes that stand in the piece of a film, by its id. Whoever sees one can go and read the page it is from.
    @Published private(set) var shown: [String: [Director.Quote]] = [:]
    func show(_ l: [Director.Quote], _ id: String) { if !l.isEmpty { shown[id] = l } }
    private var known: [String: Task<[Director.Quote], Never>] = [:], turn = 0
    func begin() { turn += 1; pages = [] }

    /// `show`: somebody is watching it being found.
    func about(_ t: Title, show: Bool) -> Task<[Director.Quote], Never> {
        if let k = known[t.id] { return k }; let mine = turn
        let w = Task { () -> [Director.Quote] in let t0 = Date(); do { let (text, opened) = try await Wire.search(Self.ask(t)) { u in if show, mine == self.turn { self.saw(u) } }; let l = Self.read(text, opened, t)
                Director.note(String(format: "%@: %d quotes, %d facts from %d pages after %.1f s\n", t.name, l.filter { $0.kind == .voice }.count, l.filter { $0.kind == .fact }.count, opened.count, -t0.timeIntervalSinceNow) + l.map { "    \"\($0.text)\" \($0.line) \($0.url)" }.joined(separator: "\n")); for q in l { _ = await Emblem.of(q.host) }; return l }
            catch { Director.note("\(t.name): nothing read on the web: \(error)"); return Self.told(t, nil) } }
        known[t.id] = w; Task { if await !w.value.contains(where: { $0.kind == .voice }) { known[t.id] = nil } }; return w }
    private func saw(_ u: String) { guard let h = URL(string: u)?.host?.replacingOccurrences(of: "www.", with: ""), !pages.contains(where: { $0.host == h }), pages.count < 12 else { return }; let id = h; withAnimation(Motion.travel) { pages.append(Page(id: id, host: h, icon: nil)) }; let mine = turn
        Task { guard let i = await Emblem.of(h), mine == turn, let k = pages.firstIndex(where: { $0.id == id }) else { return }; withAnimation(Motion.travel) { pages[k] = Page(id: id, host: h, icon: i) } } }

    private static func ask(_ t: Title) -> String { """
        Somebody who has never heard of the \(t.type == "series" ? "series" : "film") "\(t.name)" (\(t.year)) is about to see its trailer. While it runs, short words appear in the picture: what it is about, surprising facts, and what ordinary people say about it. Find them on the web. Be quick: somebody is waiting. At most three searches and six opened pages: discussions on Reddit first, then Letterboxd, then the trivia on IMDb or the article on Wikipedia.
        about: what it is about, in one plain sentence of 9 to 17 words, as one would tell it a friend: who, where, and what goes wrong. No praise, no name of the film, nothing that gives a twist or the ending away.
        facts: three true and surprising things about how it was made, what in it is real, or what happened around it. Each in your own plain words, 6 to 15 of them, understandable alone, and really written on the page you name. No box office, no awards, no release dates, no spoilers.
        quotes: eight to ten passages, at least six of them from Reddit, a critic at the very most once. Together they tell what it feels like and why one should watch it: the actor, the sound, the pictures, one scene nobody forgets, what it did to them afterwards. Every one says something else, is clearly about this film, and makes sense alone. Prefer how people really talk: honest, surprising, funny, a little too personal. No "a masterpiece", no star ratings, nothing rude, nothing about other films, not the title alone, no lines out of the film itself.
        Each quote is copied word for word from the page, one unbroken piece of 3 to 13 words, in English. Half of them have at most 7 words. Never improve, shorten in the middle or translate. If you didn't see the exact words, leave it out. Fewer is fine.
        Answer only with JSON, nothing before or after it: {"about":"the sentence","facts":[{"text":"the fact","place":"name of the site","url":"address of the page it stands on"}],"quotes":[{"text":"the exact words","who":"name of the critic, empty for users of Reddit or Letterboxd","place":"name of the newspaper or site","url":"address of the page it stands on"}]}
        """ }
    private static func bare(_ u: String) -> String { guard let c = URLComponents(string: u), let h = c.host else { return "" }; var p = c.path; while p.hasSuffix("/") { p.removeLast() }; return h.replacingOccurrences(of: "www.", with: "").replacingOccurrences(of: "old.reddit", with: "reddit").lowercased() + p.lowercased() }
    /// What the film is about always stands first. If nobody told it, the catalogue does.
    private static func told(_ t: Title, _ s: String?) -> [Director.Quote] {
        var x = (s ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \n\"“”")); if !(5...24).contains(x.split(separator: " ").count) { let d = t.description ?? t.story ?? ""; x = String(d.prefix(while: { !".!?".contains($0) })); var w = x.split(separator: " "); if w.count > 22 { let cut = x.split(separator: ",").first.map(String.init) ?? ""; w = cut.split(separator: " "); x = cut }; if !(4...22).contains(w.count) { return [] }; x += "." }
        return [Director.Quote(text: x, who: "", place: ((t.genres ?? []).prefix(2) + [t.year > 0 ? String(t.year) : ""]).filter { !$0.isEmpty }.joined(separator: " · "), url: "", kind: .about)] }
    private static func read(_ s: String, _ opened: Set<String>, _ t: Title) -> [Director.Quote] {
        guard let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b, let o = try? JSONSerialization.jsonObject(with: Data(s[a...b].utf8)) as? [String: Any] else { return told(t, nil) }; let seen = opened.map(bare).filter { $0.contains("/") }; var out: [Director.Quote] = []
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }; func there(_ k: String) -> Bool { k.contains("/") && seen.contains { $0 == k || $0.hasPrefix(k + "/") || k.hasPrefix($0 + "/") } }; let title = t.name
        let facts = (o["facts"] as? [[String: Any]] ?? []).compactMap { x -> Director.Quote? in guard let w = (x["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), let u = x["url"] as? String, (4...20).contains(w.split(separator: " ").count), there(bare(u)) else { return nil }; let h = bare(u).split(separator: "/").first.map(String.init) ?? ""; return Director.Quote(text: w, who: "", place: h.hasSuffix("imdb.com") ? "IMDb" : h.hasSuffix("wikipedia.org") ? "Wikipedia" : h.hasSuffix("reddit.com") ? "Reddit" : (x["place"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? h, url: u, kind: .fact) }
        for x in o["quotes"] as? [[String: Any]] ?? [] { guard var t = x["text"] as? String, let u = x["url"] as? String else { continue }; t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"“”")); let n = t.split(separator: " ").count, k = bare(u); guard n > 1, n < 18, k.contains("/"), seen.contains(where: { $0 == k || $0.hasPrefix(k + "/") || k.hasPrefix($0 + "/") }), !out.contains(where: { $0.text == t }), plain(t) != plain(title) else { continue }
            let h = k.split(separator: "/").map(String.init), real = (URLComponents(string: u)?.path ?? "").split(separator: "/").map(String.init), site = ["letterboxd.com": "Letterboxd", "imdb.com": "IMDb", "metacritic.com": "Metacritic", "rottentomatoes.com": "Rotten Tomatoes"][h[0]], sub = h[0].hasSuffix("reddit.com") ? real.firstIndex(of: "r").flatMap { real.indices.contains($0 + 1) ? "r/" + real[$0 + 1] : nil } ?? "Reddit" : nil
            out.append(Director.Quote(text: t, who: sub != nil || site == "Letterboxd" ? "" : (x["who"] as? String ?? "").trimmingCharacters(in: .whitespaces), place: sub ?? site ?? (x["place"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? h[0], url: u)) }
        // Ordinary people first. With enough of them, one critic is plenty
        let people = out.filter(\.plain), critics = out.filter { !$0.plain }; return told(t, o["about"] as? String) + facts.prefix(3) + Array((people + critics.prefix(people.count < 3 ? 3 : 1)).prefix(10)) }
}

/// The sign of a place on the web, the one it shows itself. Each one is loaded once.
enum Emblem {
    private actor Drawer { var all: [String: Task<CGImage?, Never>] = [:]; func get(_ h: String) -> Task<CGImage?, Never> { if let t = all[h] { return t }; let t = Task { await Emblem.load(h) }; all[h] = t; return t } }
    private static let drawer = Drawer()
    static func of(_ host: String) async -> CGImage? { await drawer.get(host.hasSuffix("reddit.com") ? "reddit.com" : host).value }
    private static func load(_ h: String) async -> CGImage? {
        guard !h.isEmpty else { return nil }; if h == "reddit.com", let i = await picture("https://www.redditstatic.com/shreddit/assets/favicon/192x192.png") { return i }
        if let i = await picture("https://\(h)/apple-touch-icon.png") { return i }
        // a site says in its first lines where its sign lies
        if let u = URL(string: "https://\(h)/"), let (d, r) = try? await line.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 { let s = String(decoding: d.prefix(200_000), as: UTF8.self); for m in s.matches(of: #/<link[^>]*rel=["'](?:apple-touch-icon[^"']*|icon)["'][^>]*>/#.ignoresCase()) { if let a = String(m.0).firstMatch(of: #/href=["']([^"']+)["']/#), let full = URL(string: String(a.1), relativeTo: u), let i = await picture(full.absoluteString) { return i } } }
        return nil }
    private static let line: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 5; c.timeoutIntervalForResource = 8; return URLSession(configuration: c) }()
    private static func picture(_ s: String) async -> CGImage? { guard let u = URL(string: s), let (d, r) = try? await line.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, let q = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(q, 0, nil), i.width >= 48 else { return nil }; return i }
}

/// The way to the pages the quotes are from: the sign of the place and its name.
struct Whence: View { let id: String; @ObservedObject private var h = Hearsay.shared
    var body: some View { let l = (h.shown[id] ?? []).filter { $0.url.hasPrefix("https://") }
        if !l.isEmpty { HStack(spacing: 8) { ForEach(l.prefix(l.count > 3 ? 2 : 3), id: \.self) { q in if let u = URL(string: q.url) { Link(destination: u) { HStack(spacing: 7) { Seal(host: q.host); Text(q.line).lineLimit(1); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).opacity(0.6) }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.leading, 9).padding(.trailing, 13).frame(height: 34).contentShape(Capsule()) }
            .modifier(Smoke(shape: Capsule())).buttonStyle(Press()).help(q.kind == .voice ? "\u{201C}\(q.text)\u{201D}" : q.text).accessibilityLabel("Read it on \(q.line)") } }
            if l.count > 3 { Menu { ForEach(l.dropFirst(2), id: \.self) { q in if let u = URL(string: q.url) { Link(destination: u) { Text(q.kind == .voice ? "\u{201C}\(q.text)\u{201D}" : q.text); Text(q.line) } } } } label: { Text("+\(l.count - 2)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 13).frame(height: 34).contentShape(Capsule()) }.menuStyle(.button).menuIndicator(.hidden).modifier(Smoke(shape: Capsule())).buttonStyle(Press()).accessibilityLabel("\(l.count - 2) more pages") } } } }
    struct Seal: View { let host: String; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var icon: CGImage? }
        var body: some View { ZStack { if let i = o.icon { Image(decorative: i, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: 18, height: 18).clipShape(.rect(cornerRadius: 4.5, style: .continuous)) } else { Image(systemName: "quote.opening").font(.system(size: 11, weight: .bold)).frame(width: 18, height: 18) } }.task(id: host) { o.icon = await Emblem.of(host) } } }
}
