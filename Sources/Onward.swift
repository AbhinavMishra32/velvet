import AVFoundation
import SwiftUI

/// Parts of an episode one may want to pass over. A wrong skip is worse than none, so where the evidence is thin there simply is none.
struct Part: Equatable { enum Kind { case recap, intro, credits }; let kind: Kind; var from: Double, to: Double }
enum Parts {
    /// What a chapter is called in the film file itself. That is the best source there is: it was made for this very file.
    static func named(_ c: [Media.Chapter], _ long: Double) -> [Part] {
        guard long > 0 else { return [] }
        return c.compactMap { x in let n = x.name.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted); func says(_ p: String) -> Bool { n.range(of: "^(\(p))$", options: .regularExpression) != nil }
            let k: Part.Kind? = says("recap|previously( on.*)?|last time.*") ? .recap : says("intro|introduction|opening|op|opening (credits|theme|titles?)|main titles?|title sequence|theme song") ? .intro : says("credits|end credits|closing( credits)?|ending|ed|outro|end titles?") ? .credits : nil
            return k.flatMap { fits(Part(kind: $0, from: x.from, to: x.to), long) } }
    }
    /// Only lengths and places that such a part really has.
    static func fits(_ p: Part, _ long: Double) -> Part? {
        let n = p.to - p.from, ok = switch p.kind { case .intro: n >= 8 && n <= 210 && p.from >= 0 && p.to < long * 0.5; case .recap: n >= 8 && n <= 300 && p.from >= 0 && p.to < long * 0.4; case .credits: p.from > long * 0.6 && p.from < long - 8 && n > 5 }; return ok ? p : nil
    }
    /// What a public list says about an episode. `sure`: more than one person sent the same.
    struct Word { var part: Part, open = false, sure = false }   // open: no end was given, so it goes on to the last second
    /// Two lists that know nothing of each other, held against each other and against the length of this file.
    static func judge(_ lists: [[Word]], _ long: Double) -> [Part] {
        guard long > 120 else { return [] }; var kept: [[Word]] = []
        for l in lists { if l.contains(where: { $0.part.from > long - 8 || !$0.open && $0.part.to > long + 4 }) { continue }   // it runs on past the end of this file: another cut of the episode
            kept.append(l) }
        return [Part.Kind.recap, .intro, .credits].compactMap { k in let all = kept.compactMap { l in l.first { $0.part.kind == k }.map { ($0, 0) } }; guard let a = all.first else { return nil }; var p = a.0.part; if a.0.open { p.to = long }
            if all.count > 1 { let b = all[1].0.part; guard abs(p.from - b.from) <= 8, k == .credits || abs(p.to - b.to) <= 4 else { p = a.0.sure ? p : b; if !a.0.sure, all[1].0.open { p.to = long }; if k != .credits { p.to -= 0.6 }; return fits(p, long) }; p.from = max(p.from, b.from); if k != .credits { p.to = min(p.to, b.to) } else if !all[1].0.open { p.to = a.0.open ? b.to : min(p.to, b.to) } }   // they agree: the later start and the earlier end. They don't: the one several people sent, otherwise the list Stremio Enhanced goes by
            if k != .credits { p.to -= 0.6 }; return fits(p, long) }   // rather half a second of the titles than a missed first word
    }
    /// Both are free to read and need no key. They are told the public number of the series or film, the season, the episode and the length, and nothing else. Films are only in the second. introdb.app: use allowed, credit appreciated. theintrodb.org: the list Stremio Enhanced's own skip plugin reads; only its public format is used here, none of its code.
    static func ask(_ id: String, _ season: Int, _ episode: Int, _ long: Double) async -> [[Word]] {
        let film = season == 0 && episode == 0; guard id.hasPrefix("tt"), film || season > 0 && episode > 0 else { return [] }; let place = film ? "" : "&season=\(season)&episode=\(episode)"
        func get<T: Decodable>(_ s: String, _ type: T.Type) async -> T? { guard let u = URL(string: s) else { return nil }; guard let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 8)), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }; return try? JSONDecoder().decode(T.self, from: d) }
        struct A: Decodable { struct S: Decodable { let start_ms: Double?, end_ms: Double?, confidence: Double?, submission_count: Int? }; let intro: S?, recap: S?, outro: S? }; struct B: Decodable { struct S: Decodable { let start_ms: Double?, end_ms: Double? }; let intro: [S]?, recap: [S]?, credits: [S]? }
        async let a = film ? nil : get("https://api.introdb.app/segments?imdb_id=\(id)\(place)", A.self); async let b = get("https://api.theintrodb.org/v4/media?imdb_id=\(id)\(place)&duration_ms=\(Int(long * 1000))", B.self); let (x, y) = await (a, b)
        func word(_ k: Part.Kind, _ s: Double?, _ e: Double?, _ sure: Bool) -> Word? { s == nil && e == nil ? nil : Word(part: Part(kind: k, from: (s ?? 0) / 1000, to: (e ?? long * 1000) / 1000), open: e == nil, sure: sure) }
        func one(_ k: Part.Kind, _ s: A.S?) -> Word? { s.flatMap { ($0.confidence ?? 0) < 0.5 ? nil : word(k, $0.start_ms, $0.end_ms, ($0.submission_count ?? 0) > 1 && ($0.confidence ?? 0) >= 0.7) } }; func many(_ k: Part.Kind, _ s: [B.S]?) -> Word? { let all = (s ?? []).filter { ($0.start_ms ?? 0) > 0 || ($0.end_ms ?? 0) > 0 }.compactMap { word(k, $0.start_ms, $0.end_ms, false) }; return (k == .credits ? all.reversed() : all).first { fits($0.part, long) != nil } }   // several entries: the one that can be true
        return [[one(.recap, x?.recap), one(.intro, x?.intro), one(.credits, x?.outro)].compactMap { $0 }, [many(.recap, y?.recap), many(.intro, y?.intro), many(.credits, y?.credits)].compactMap { $0 }].filter { !$0.isEmpty }
    }
    /// The file's own chapters first. The lists only fill in what it doesn't say, and a chapter called just "Intro" gives way when they name another place.
    static func join(_ own: [Part], _ told: [Part]) -> [Part] { [Part.Kind.recap, .intro, .credits].compactMap { k in let a = own.first { $0.kind == k }, b = told.first { $0.kind == k }; if k == .intro, let a, let b, a.to < b.from || b.to < a.from { return b }; return a ?? b } }
}

/// Another episode, got ready out of sight: its file read, its first seconds in memory, a player standing on its first picture, and that picture already prepared for the lens. It holds little, and goes without a trace when it isn't wanted.
@MainActor final class Ahead {
    let title: Title, episode: Episode; private(set) var last: Last?, stream: Torrent?, kept: Kept?, media: Media?, engine: Engine?, link: URL?, item: AVPlayerItem?, eye: AVPlayerItemVideoOutput?, view: Vista?, at = 0.0, long = 0.0
    let q = AVPlayer(); private(set) var ready = false, failed: String?, taken = false, looked = false, loading = false; private var work: Task<Void, Never>?, find: Task<Version?, Never>; private let asked = Date()
    static let trace = ProcessInfo.processInfo.environment["TEST_PART"] == "onward"
    private(set) var pure = false, house = "", aside = ""   // pure: in Dolby's own colours. house, aside: see `Signal`
    init(_ t: Title, _ e: Episode, find f: @escaping () async -> Version?) { title = t; episode = e; q.volume = 0; q.automaticallyWaitsToMinimizeStalling = false; find = Task { await f() } }
    private var spot: Double?, length = 0.0, aim: ((Ahead) -> Double)?; private(set) var cut = false   // aim: says where it begins, asked as soon as the file is open. cut: it is another cut of the film
    private let ruler = Signal()
    /// Seconds of film that lie ready from where it stands.
    func cushion(_ rate: Double) -> Double {
        if let s = stream { let z = s.status.size; guard z > 0, long > 0, media != nil || link != nil else { return 0 }; ruler.marks = media?.marks ?? []; ruler.duration = long; let p = ruler.byte(at, z), end = p + s.run(p); var lo = at, hi = long; for _ in 0..<18 { let m = (lo + hi) / 2; if ruler.byte(m, z) <= end { lo = m } else { hi = m } }; return max(0, lo - at) }
        return item?.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= at + 0.1 && $0.end.seconds > at }.map { $0.end.seconds - at } ?? 0
    }
    /// The same, where the place is only settled once it is known how quickly this one answers. It is given in the seconds of this copy.
    convenience init(_ t: Title, _ e: Episode?, _ v: Version, long d: Double, thing: String, aim: @escaping (Ahead) -> Double) { self.init(t, e, v, at: 0, long: d, thing: thing); self.aim = aim }
    private(set) var copy: Version?   // which file it is
    /// Another version of the same film, at exactly this second.
    init(_ t: Title, _ e: Episode?, _ v: Version, at s: Double, long d: Double, thing: String) { title = t; episode = e ?? Episode(id: t.id); q.volume = 0; q.automaticallyWaitsToMinimizeStalling = false; find = Task { v }; spot = s; length = d; looked = true; copy = v
        last = Last(url: v.url, hash: v.infoHash, trackers: v.trackers, file: v.fileIndex, name: RootView.name(t, e), thing: thing, type: t.type, id: e?.id ?? t.id, at: s, small: RootView.small(t, e), kin: Kin(v)) }
    /// The film ran on in the meantime: this one goes to the same second again.
    func move(to t: Double) { spot = t; last?.at = t; guard ready, !taken, let i = item, let o = eye else { return }; ready = false; let t = min(t, max(0, long - 2)); if let s = stream, long > 0 { s.jump(Int64(t / long * Double(s.status.size))) }; engine?.jump(to: t); at = t
        work = Task { @MainActor [weak self] in guard let self else { return }; let v = try? await self.picture(t, o, i); guard !Task.isCancelled, !self.taken else { return }; if let v { self.view = v }; _ = await i.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); if self.q.status == .readyToPlay { _ = await self.q.preroll(atRate: 1) }; if !Task.isCancelled { self.ready = true } } }
    /// Where it begins: a little before the place you left it, or exactly where the other version stands.
    private func start(_ l: Last) throws -> Double { if let spot { guard abs(long - length) < max(4, length * 0.004) else { cut = true; throw Failure("") }; var spot = spot; if let a = aim { spot = a(self); self.spot = spot; last?.at = spot }; return min(spot, max(0, long - 2)) }; return l.at > 5 && l.at < long - 30 ? l.at - 2 : 0 }   // another cut of the film has other seconds
    /// Which file it will be. Only the sources are asked, nothing of the film is fetched.
    @discardableResult func look() async -> Bool { let v = await find.value; if !looked { looked = true; copy = v; if let v { last = Last(url: v.url, hash: v.infoHash, trackers: v.trackers, file: v.fileIndex, name: RootView.name(title, episode), thing: "episode", type: title.type, id: episode.id, at: Diary.shared.place(episode.id) ?? 0, small: RootView.small(title, episode), kin: Kin(v)) } else { failed = "No version of this episode was found." } }; return last != nil }
    func load() { guard !loading, failed == nil, !taken else { return }; loading = true
        work = Task { @MainActor [weak self] in do { try await self?.prepare() } catch is CancellationError {} catch { if let self, !self.taken, !Task.isCancelled { self.failed = "This episode couldn't be loaded." } }; if let self, Self.trace { print(String(format: "ahead: E%d ", self.episode.index) + (self.ready ? "ready" : self.failed ?? "let go") + String(format: " after %.2f s, from %.2f, %d MB", -self.asked.timeIntervalSinceNow, self.at, (self.engine?.bufferedBytes ?? 0) >> 20)) } } }
    private func prepare() async throws {
        guard await look(), let l = last else { return }; try Task.checkCancellation(); var source = l.url ?? ""
        var direct: String?; if let h = l.hash, Debrid.on, !Later.shared.carries(h, l.file), !Later.whole(h, l.file) { let a = await Debrid.link(h, l.trackers, l.file); try Task.checkCancellation(); if case .link(let u) = a { direct = u; house = Debrid.house?.name ?? "" } else if !Debrid.peers { throw Failure("") } else { aside = Debrid.aside(a).long } }
        if let direct, let h = l.hash { source = direct; if let k = await Kept.open(direct, again: Debrid.again(h, l.trackers, l.file)) { try Task.checkCancellation(); Later.remember(Debrid.mark(h, l.file), k.key); kept = k; source = k.url } }
        else if let h = l.hash { let s = Later.shared.take(h, l.file) ?? Torrent(h, l.trackers, l.file, room: spot == nil ? 48 : 96); stream = s; let began = Date(); while s.status.state == 0 { try await Task.sleep(for: .milliseconds(100)); if -began.timeIntervalSinceNow > 30 { throw Failure("") } }; if s.status.state == 2 { throw Failure("") }; source = s.url } else if let k = await Kept.open(source) { try Task.checkCancellation(); kept = k; source = k.url }
        let i: AVPlayerItem, size: CGSize, wide: Bool
        if source.hasPrefix("http"), let u = URL(string: source), ["mp4", "m4v", "mov", "m3u8"].contains(u.pathExtension.lowercased()), let (a, raw) = await PlayerModel.readable(u, stream.map { s in { s.label($0) } } ?? kept.map { k in { k.label($0) } }) { link = u; pure = raw; i = AVPlayerItem(asset: a); let t = try? await a.loadTracks(withMediaType: .video).first; size = (try? await t?.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080); wide = ((try? await a.loadTracks(withMediaCharacteristic: .containsHDRVideo)) ?? []).isEmpty == false; long = ((try? await a.load(.duration)) ?? .zero).seconds }
        else { let m = try await Media.open(source); try Task.checkCancellation(); let e = Engine(m, limit: stream == nil ? 160 << 20 : 48 << 20); media = m; pure = m.dolbyVision == 5; engine = e; long = m.duration; at = try start(l); if at > 0, let s = stream { s.jump(Int64(at / long * Double(s.status.size))) }; i = AVPlayerItem(url: try await e.start(at: at)); size = CGSize(width: m.width, height: m.height); wide = m.range != "SDR" || m.dolbyVision == 5 }
        try Task.checkCancellation(); if media == nil { at = try start(l) }
        i.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; i.preferredForwardBufferDuration = 8; if engine == nil { Swell.shared.film(i) }; let o = Signal().eye(size, wide, dolby: pure); i.add(o); eye = o; item = i; q.replaceCurrentItem(with: i)
        while i.status == .unknown { try await Task.sleep(for: .milliseconds(12)) }; guard i.status == .readyToPlay else { throw Failure("") }
        var v = try await picture(at, o, i)
        // Many episodes begin in the dark. If nothing can be heard there either, it starts where the first picture is
        if at == 0, let e = engine, v.map({ $0.mean < 0.004 }) ?? true { for t in stride(from: 0.5, through: 4, by: 0.5) { guard let x = try await picture(t, o, i) else { continue }; if x.mean >= 0.004 { if Self.quiet(e, to: t) { at = t; v = x } else { v = try await picture(0, o, i) }; break } } }
        view = v; _ = await i.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); try Task.checkCancellation(); if q.status == .readyToPlay { _ = await q.preroll(atRate: 1) }; try Task.checkCancellation(); ready = true
    }
    private func picture(_ t: Double, _ o: AVPlayerItemVideoOutput, _ i: AVPlayerItem) async throws -> Vista? {
        let c = CMTime(seconds: t, preferredTimescale: 600); _ = await i.seek(to: c, toleranceBefore: .zero, toleranceAfter: .zero); let from = Date()
        while -from.timeIntervalSinceNow < 1.2 { try Task.checkCancellation(); if let b = o.copyPixelBuffer(forItemTime: c, itemTimeForDisplay: nil) { return await Task.detached(priority: .utility) { Lamp.shared.make(Dolby.picture(b), exact: true) }.value }; try await Task.sleep(for: .milliseconds(16)) }; return nil
    }
    private static func quiet(_ e: Engine, to t: Double) -> Bool { final class Box: @unchecked Sendable { var loud = true }; let b = Box(), s = DispatchSemaphore(value: 0)
        e.sound(from: 0, to: t, wait: false) { d in DispatchQueue.global(qos: .utility).async { defer { s.signal() }; guard let ear = Ear(e.ears), !d.isEmpty else { return }; var top: Float = 0; for x in d { guard let (_, p) = ear.hear(x, from: 0, to: t), let c = p.floatChannelData else { continue }; for k in 0..<Int(p.format.channelCount) { for n in stride(from: 0, to: Int(p.frameLength), by: 3) { top = max(top, abs(c[k][n])) } } }; b.loud = top > 0.004 } }
        return s.wait(timeout: .now() + 0.25) == .success && !b.loud }
    /// Not wanted any more, while the picture is already on its way there.
    func callOff() { if !taken { off = true; failed = "" } }; private(set) var off = false
    func take() { taken = true; work?.cancel(); work = nil; stream?.room(nil) }
    func drop() { guard !taken else { return }; taken = true; work?.cancel(); find.cancel(); q.replaceCurrentItem(with: nil); view = nil; let e = engine, s = stream; engine = nil; stream = nil; kept = nil; DispatchQueue.global(qos: .utility).async { e?.stop(); s?.close() }; if Self.trace { print("ahead: E\(episode.index) dropped") } }
}

/// What comes next, inside the player: parts to pass over, the next episode, and any other one you choose.
@MainActor final class Onward: ObservableObject {
    enum Offer: Equatable { case skip(Part), next }
    @Published private(set) var offer: Offer?
    @Published private(set) var line: String?        // one calm sentence when something couldn't be had
    @Published private(set) var coming: Episode?     // the one after this
    @Published private(set) var still: CGImage?
    var parts: [Part] = [] { didSet { if Ahead.trace { print("parts:", parts.map { "\($0.kind) \(Int($0.from))-\(Int($0.to))" }) } } }
    let reach = Reach(); private(set) var ahead: Ahead?, title: Title?, now: Episode?; private weak var player: PlayerModel?; private var work: [Task<Void, Never>] = [], hush: Task<Void, Never>?, pass: (() -> Void)?, search: ((Episode) async -> Version?)?, begun: ((Last, Episode) -> Void)?, settled = false   // settled: it is known that nothing comes after this
    static let lazy = ProcessInfo.processInfo.environment["TEST_LAZY"] != nil   // tests compare with nothing loaded beforehand
    var credits: Double? { parts.first { $0.kind == .credits }?.from }

    /// An episode has begun. `known`: its series' episodes, if a page has them. `find`: the version that carries on best from this one. `began`: another episode runs from here on.
    func follow(_ t: Title, _ e: Episode, _ p: PlayerModel, known: @escaping () -> [Episode], find: @escaping (Episode) async -> Version?, began: @escaping (Last, Episode) -> Void) {
        let same = title?.id == t.id; clear(all: !same); player = p; title = t; now = e; search = find; begun = began; reach.owner = self; if same { reach.playing(e); p.series = reach.many }
        work.append(Task { @MainActor [weak self, weak p] in   // nothing here takes anything from the film while it loads
            while let p, !p.ready { try? await Task.sleep(for: .milliseconds(120)); if Task.isCancelled { return } }; try? await Task.sleep(for: .milliseconds(900)); guard !Task.isCancelled, let self else { return }
            if !same || !self.reach.many { var all = known(); if all.isEmpty { all = await Finder.episodes(t) }; guard !Task.isCancelled else { return }; self.reach.fill(t, all, e); p?.series = self.reach.many
                let n = await Seasons.names(t, all), x = await Seasons.extras(t); guard !Task.isCancelled else { return }; self.reach.name(n, x) } })
        times(t, e, p); p.soon = { [weak self] in self?.lookup(after: e) }
    }
    /// A film has nothing after it, but it has parts to pass over too.
    func film(_ t: Title, _ p: PlayerModel) { clear(); player = p; settled = true; times(t, nil, p) }
    private func times(_ t: Title, _ e: Episode?, _ p: PlayerModel) {
        work.append(Task { @MainActor [weak self, weak p] in
            while let p, !p.ready || p.duration <= 0 { try? await Task.sleep(for: .milliseconds(120)); if Task.isCancelled { return } }; guard let p else { return }; let long = p.duration; var own: [Media.Chapter] = p.engine?.media.chapters ?? []
            if p.engine == nil, let a = p.player.currentItem?.asset, let g = try? await a.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages) { for c in g { if let i = c.items.first(where: { $0.commonKey == .commonKeyTitle }), let n = try? await i.load(.stringValue) { own.append(.init(from: c.timeRange.start.seconds, to: c.timeRange.end.seconds, name: n)) } } }
            let mine = Parts.named(own, long); guard !Task.isCancelled else { return }; self?.parts = mine; var told = Parts.judge(await Parts.ask(t.id, e?.season ?? 0, e?.index ?? 0, long), long); if e == nil { told.removeAll { $0.kind == .credits && $0.to > long - 10 } }   // a film: often there is one more scene after the credits, so they are only passed over when it is known where they end
             guard !Task.isCancelled else { return }; self?.parts = Parts.join(mine, told) })
    }
    /// Everything goes when the film is left; the list of episodes stays as long as it is the same series.
    func clear(all: Bool = true) { work.forEach { $0.cancel() }; work = []; ahead?.drop(); ahead = nil; forget(); settled = false; parts = []; coming = nil; still = nil; pass = nil; if offer != nil { offer = nil }; if all { title = nil; now = nil; hush?.cancel(); if line != nil { line = nil }; reach.clear(); player?.series = false } }
    /// Near the end the next episode is looked up, in the version that carries on best from this one. It starts from its card, or by itself when this one is over, as before.
    private func lookup(after e: Episode) { work.append(Task { @MainActor [weak self] in
        guard let self, let t = self.title else { return }; for _ in 0..<40 where self.reach.g.parts.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }; let all = self.reach.line
        guard !Task.isCancelled, let i = all.firstIndex(where: { $0.id == e.id }), all.indices.contains(i + 1), !all[i + 1].upcoming, (all[i + 1].season ?? 0) > 0 || (e.season ?? 0) == 0 else { self.settled = true; return }; let n = all[i + 1]
        let a = self.ahead?.episode.id == n.id ? self.ahead! : self.make(n); if self.ahead !== a { self.ahead?.drop(); self.ahead = a }; let found = await a.look(); guard !Task.isCancelled else { return }; guard found, let p = self.player, p.visible else { self.settled = true; self.ahead = nil; return }
        self.coming = n; for l in [n.thumbnail, n.still] where self.still == nil { if let l { self.still = await Images.shared.load(l, 800) } }; guard !Task.isCancelled, self.title?.id == t.id else { return }; p.next = .init(name: RootView.name(t, n)) { [weak self] in self?.go(n) }
        guard !Self.lazy else { return }; var calm = 0   // it is only got ready while this one has all it needs, and lets go as soon as it doesn't
        while !Task.isCancelled, !a.taken, a.failed == nil, !a.ready { if p.crossing == nil { if a.loading { if p.short { a.drop(); self.ahead = nil; if Ahead.trace { print("ahead: this film needs the line") }; try? await Task.sleep(for: .seconds(6)); if Task.isCancelled { return }; return self.lookup(after: e) } } else { calm = p.plenty ? calm + 1 : 0; if calm >= 3 { a.load() } } }; try? await Task.sleep(for: .milliseconds(500)) }
    }) }
    private func make(_ e: Episode) -> Ahead { let f = search; return Ahead(title!, e) { await f?(e) } }

    // MARK: what is offered now
    func tick(_ t: Double, _ long: Double) {
        guard let p = player, p.ready, long > 0 else { return }; let end = credits ?? long; if let f = p.soon, end - t < max(60, min(300, long * 0.12)) { p.soon = nil; f() }
        var o: Offer?; if let x = parts.first(where: { $0.kind != .credits && t >= $0.from && t < $0.to - 2 }) { o = .skip(x) } else if p.next != nil, coming != nil, t >= (credits ?? long - 40) { o = .next } else if let c = parts.first(where: { $0.kind == .credits }), t >= c.from, t < min(c.to, long) - 4, settled { o = .skip(c) }
        if p.crossing != nil { o = nil }; if o != offer { offer = o; if o != nil, let i = p.player.currentItem { p.net.tap(i, wide: p.wide, dolby: p.pure) } }   // the lens has the running picture at hand, so a press shows at once
    }
    func accept() { guard let p = player else { return }; switch offer { case .skip(let x): offer = nil; p.seek(to: x.kind == .credits ? min(x.to, p.duration - 1) : x.to); case .next: p.next?.go(); case nil: break } }
    func say(_ s: String) { hush?.cancel(); line = s; hush = Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { self?.line = nil } } }

    func close() { if player?.tray == .episodes { player?.show(.none) } }

    // MARK: going there
    /// An episode at rest under the eye is looked up already, so choosing it is answered at once.
    func consider(_ e: Episode) { guard e.id != now?.id, !e.upcoming, e.id != ahead?.episode.id, e.id != other?.episode.id else { return }; other?.drop(); other = make(e); Task { [other] in await other?.look() } }
    private var other: Ahead?
    func forget() { if let o = other, o !== player?.crossing { o.drop() }; other = nil }
    /// To any episode. The running picture melts into it. If it can't be had, the running film simply goes on.
    func go(_ e: Episode) {
        guard let p = player, p.crossing == nil, e.id != now?.id, !e.upcoming, title != nil else { return }; let a = [ahead, other].compactMap { $0 }.first { $0.episode.id == e.id && $0.failed == nil } ?? make(e); if a !== ahead { if other !== a { other?.drop() }; other = a }
        Task { @MainActor [weak self] in let from = Date(); if p.tray == .episodes, !a.looked { Task { await a.look() }; while !a.looked, -from.timeIntervalSinceNow < 0.7 { try? await Task.sleep(for: .milliseconds(20)) } }   // most answers come at once. Then a missing version never disturbs the film
            guard let self, p.visible, p.crossing == nil else { return }; if a.looked, let f = a.failed { self.lost(a, f); return }
            if a !== self.ahead { self.ahead?.drop(); self.ahead = nil }; a.load(); self.offer = nil
            p.cross(a, taken: { [weak self] in guard let self, let l = a.last else { return }; if self.ahead === a { self.ahead = nil }; if self.other === a { self.other = nil }; self.begun?(l, e) }, back: { [weak self] why in guard let self else { return }; if let why { self.lost(a, why) } else { self.coming = nil; p.next = nil; if self.ahead === a { self.ahead = nil }; self.forget(); a.drop(); self.lookup(after: self.now ?? e) } }) }
    }
    /// It says so, once, and nothing starts by itself any more.
    private func lost(_ a: Ahead, _ why: String) { if ahead === a { ahead = nil }; if other === a { other = nil }; a.drop(); if player?.next != nil, coming?.id == a.episode.id { player?.next = nil; coming = nil; settled = true }; offer = nil; if player?.tray == .episodes { reach.say(why) } else { say(why) } }
    /// Two fingers on the trackpad belong to the strip while it is open.
    func scroll(_ e: NSEvent) -> Bool { player?.visible == true && player?.tray == .episodes && reach.scroll(e) }
    /// Keys, before the player gets them.
    func key(_ e: NSEvent) -> Bool { guard let p = player ?? nil, p.visible else { return false }
        if p.crossing != nil { if e.keyCode == 53 { p.callOff(); return true }; return [36, 76, 123, 124, 14].contains(e.keyCode) }
        if p.tray == .episodes { return reach.key(e.keyCode) }; if e.keyCode == 14, p.series, p.ready { p.show(.episodes); return true }; if [36, 76].contains(e.keyCode), offer != nil, p.tray == .none { accept(); return true }; if [36, 76].contains(e.keyCode), p.better.shows, p.tray == .none { p.better.accept(); return true }; return false }
}

// MARK: how it looks
/// One quiet button at the right moment, or the next episode as a picture of it. Both come up from below and leave the same way.
struct Offers: View {
    @ObservedObject var o: Onward; let free: Bool, up: Bool, act: () -> Void; @StateObject private var kept = Kept()
    final class Kept: ObservableObject { var words = "Skip Intro"; var over = false { willSet { objectWillChange.send() } } }
    private func words(_ x: Onward.Offer?) -> String { if case .skip(let p) = x { return p.kind == .intro ? "Skip Intro" : p.kind == .recap ? "Skip Recap" : "Skip Credits" }; return kept.words }
    var body: some View {
        let skip = { if case .skip = o.offer { return free }; return false }(), next = o.offer == .next && free, w = words(o.offer); let _ = kept.words = w
        GeometryReader { g in ZStack(alignment: .bottomTrailing) {
            Button(action: act) { HStack(spacing: 9) { Text(w); Image(systemName: "forward.end.fill").font(.system(size: 12, weight: .bold)) }.font(.system(size: 15, weight: .semibold)).padding(.horizontal, 20).frame(height: 44).contentShape(Capsule()) }.buttonStyle(Press()).modifier(Smoke(shape: Capsule())).help("\(w) (Return)").modifier(Up(on: skip, far: 260))
            if let e = o.coming { let wide = min(300, max(220, g.size.width * 0.2)).rounded()
                Button(action: act) { Card(e: e, still: o.still, wide: wide) }.buttonStyle(Press()).scaleEffect(kept.over ? 1.05 : 1, anchor: .bottomTrailing).animation(Motion.reach, value: kept.over).onHover { kept.over = $0 }.help("Next Episode (Return)").accessibilityLabel("Next Episode, \(e.label)").modifier(Up(on: next, far: wide * 9 / 16 + 260)) }
            if let l = o.line { Text(l).font(.system(size: 17, weight: .semibold)).shadow(color: .black.opacity(0.6), radius: 10).frame(maxWidth: .infinity).transition(.offset(y: 200)) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(32).offset(y: up ? -106 : 0).animation(up ? Motion.rise : Motion.sink, value: up).animation(Motion.rise, value: o.line) }
    }
    private struct Up: ViewModifier { let on: Bool, far: CGFloat; func body(content: Content) -> some View { content.offset(y: on ? 0 : far).animation(on ? Motion.rise : Motion.sink, value: on).allowsHitTesting(on).accessibilityHidden(!on) } }
    private struct Card: View { let e: Episode, still: CGImage?, wide: CGFloat
        var body: some View { let high = (wide * 9 / 16).rounded(); ZStack(alignment: .bottomLeading) { Color(white: 0.13); if let still { Image(decorative: still, scale: 2).resizable().scaledToFill().frame(width: wide, height: high).clipped() }; LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 10) { VStack(alignment: .leading, spacing: 2) { Text("Next Episode").font(.system(size: 12, weight: .semibold)).opacity(0.8); Text(e.label).font(.system(size: 17, weight: .bold)).lineLimit(1) }; Spacer(minLength: 0); Image(systemName: "play.fill").font(.system(size: 17)).padding(.bottom, 2) }.padding(14) }
            .frame(width: wide, height: high).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.45), radius: 18, y: 6).contentShape(Rectangle()) } }
}
