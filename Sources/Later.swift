import SwiftUI
import AVFoundation
import CryptoKit
import UserNotifications

/// A film somebody asked to have ready, or left while it was still loading.
struct Job: Codable, Identifiable {
    enum Step: String, Codable { case waiting, ready, failed }
    var id: String { last.key }; var title: Title, episode: Episode?, last: Last, labels: [String], bytes: Double, step = Step.waiting, why = "", key: String? = nil, long: Double? = nil, goal: Int64? = nil, from: Int64? = nil, sat: Double? = nil   // goal: so many bytes in a row made it ready, counted from `from`, which is the moment `sat` of the film
    var name: String { title.name }; var place: String { episode.map { "S\($0.season ?? 0), E\($0.index)" } ?? "" }
    var full: String { place.isEmpty ? name : "\(name) \(place)" }
    /// When it would be over if it began now.
    func ends(_ now: Date) -> Date? { let l = long ?? Double(title.type == "series" ? 0 : title.minutes * 60); return l > 60 ? now.addingTimeInterval(max(60, l - last.at)) : nil }
    var visit: Visit { Visit(title: title, episode: episode, last: last, at: last.at, long: long ?? 0) }
}

/// What is here of one version of a film, without asking anybody.
struct Stock: Equatable { var share = 0.0, seconds = 0.0, ready = false, whole = false }

/// Films get ready here while you do something else. One at a time, the others wait their turn, and a film you are watching always goes first. What has arrived is handed over as it is when you press Play, so nothing is fetched twice.
@MainActor final class Later: ObservableObject {
    static let shared = Later()
    /// What moves all the time, apart from the list, so that only the few signs showing it are drawn again.
    @MainActor final class Live: ObservableObject { @Published fileprivate(set) var id: String?; @Published fileprivate(set) var part = 0.0; @Published fileprivate(set) var words = ""; @Published fileprivate(set) var peers: Int?; @Published fileprivate(set) var speed = 0.0; @Published fileprivate(set) var paused = false }
    let live = Live()
    @Published private(set) var jobs: [Job] = [] { didSet { save(); pin(); known = [:]; told?() } }
    @Published private(set) var fresh: String?   // just added or just ready: the glass opens by itself for a moment
    var busy: () -> Bool = { false }, away: () -> Bool = { false }, told: (() -> Void)?, open: ((Job) -> Void)?, nudge: (() -> Void)?
    @Published private(set) var seen: String?   // what is being watched right now
    var light = false   // a phone: a film that is laid aside gives its memory back

    private var held: Torrent?, link: Kept?, work: Task<Void, Never>?, index: Task<Void, Never>?, marks: [(Double, Int)] = [], long = 0.0, size: Int64 = 0, from: Int64 = -1, pace = 0.0, moved = Date(), best: Int64 = 0, since = Date(), got: Int64 = -1, gotAt = Date(), opening = false, habit = 0.0, promised = Date.distantPast, was = false, sat: (String, Double)?, shows: Task<Void, Never>?
    private static let test = ProcessInfo.processInfo.environment["TEST_LATER"], off = test == nil && ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil, trace = ProcessInfo.processInfo.environment["TRACE"] != nil
    private static let file = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/later.json")
    private init() { if !Self.off, let d = try? Data(contentsOf: Self.file), let l = try? JSONDecoder().decode([Job].self, from: d) { jobs = l } }
    /// Once the store is open: what was ready and has gone since is loaded again, and what was waiting goes on.
    func start() { pin(); for i in jobs.indices where jobs[i].step == .ready && !Self.intact(jobs[i]) { jobs[i].step = .waiting }; Herald.shared.listen(); wake() }
    /// Whether a ready film still has on the disk what made it ready.
    private static func intact(_ j: Job) -> Bool { guard let k = j.key ?? key(j.last) else { return j.last.hash == nil }; var f = VaultFilm(); guard vault_film(k, -1, &f) != 0, f.size > 0 else { return j.last.hash == nil }
        guard let g = j.goal, let a = j.from, let long = j.long, long > 0 else { return stock(j.last, long: j.long)?.ready ?? false }   // where the player read last says nothing: it reads far ahead. What counts is the place you go on from
        let p = min(f.size - 1, max(0, a + Int64(Double(f.size) * max(0, j.last.at - (j.sat ?? 0)) / long))); vault_place(k, p); return vault_film(k, p, &f) != 0 && f.start != 0 && (f.run >= g / 3 || p + f.run >= f.size) }
    private func save() { guard !Self.off else { return }; let l = jobs, f = Self.file; DispatchQueue.global(qos: .utility).async { guard let d = try? JSONEncoder().encode(l) else { return }; try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: f, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path) } }
    private func pin() { vault_pin(jobs.compactMap { $0.key ?? Self.key($0.last) }.joined(separator: "\n")) }

    // MARK: asking for it
    func job(_ id: String?) -> Job? { id.flatMap { i in jobs.first { $0.id == i } } }
    /// The one that Play stands for, while it is getting ready.
    /// `pick`: a version chosen by hand. Play is about that one, so it only counts if it is the one that loads.
    func waiting(_ id: String?, _ v: Visit?, _ pick: Version? = nil) -> Job? { if let pick, !loads(pick, id) { return nil }; if let seen, seen == id || seen == v?.last.key { return nil }; return (job(id) ?? job(v?.last.key)).flatMap { $0.step == .waiting ? $0 : nil } }
    /// The page that is open. While Play there shows the only film that is getting ready, the glass has nothing to add.
    @Published var page: String?; @Published var pick: Version?; var quiet: Bool { jobs.count == 1 && jobs[0].id == seen || page != nil && jobs.count == 1 && waiting(page, nil, pick) != nil }
    /// Anything of this film or series.
    func any(_ t: Title) -> Job? { jobs.first { $0.title.id == t.id } }
    /// Load this version. Another version of the same film takes the place of the first. `torrent`: it had already begun in the player.
    func add(_ l: Last, _ t: Title, _ e: Episode?, labels: [String], bytes: Double, torrent s: Torrent? = nil) {
        var j = Job(title: t, episode: e, last: l, labels: labels, bytes: bytes); j.last.tries = 0; if let o = job(j.id) { if o.last.hash == l.hash, o.last.file == l.file, o.last.url == l.url, o.step != .failed, s == nil { return show(j.id) }; if s != nil, o.last.hash == l.hash, o.last.file == l.file, o.step != .failed { j.step = o.step == .ready && s?.opens != true ? .waiting : o.step; j.goal = o.goal; j.from = o.from; j.sat = o.sat; j.key = o.key; j.long = o.long }; drop(o.id) }   // back from the player: what was ready still is
        j.long = Diary.shared.visits.first { $0.last.key == j.id && $0.long > 0 }?.long ?? j.long; if s != nil { let_go(); jobs.insert(j, at: 0); begin(j, s) } else { jobs.append(j) }; show(j.id); Herald.shared.ask(); wake()
    }
    func add(_ v: Version, _ t: Title, _ e: Episode?, at: Double) {
        add(Last(url: v.url, hash: v.infoHash, trackers: v.trackers, file: v.fileIndex, name: e?.label ?? t.name, thing: e == nil ? "film" : "episode", type: t.type, id: e?.id ?? t.id, at: at, small: e.map { "\(t.name) · \($0.place)" }, kin: Kin(v)), t, e, labels: v.labels, bytes: v.bytes) }
    func add(_ v: Visit) { var l = v.last; l.at = v.done ? 0 : v.at; let k = l.kin; add(l, v.title, v.episode, labels: k.map { [$0.resolution, $0.look, $0.sound].filter { !$0.isEmpty } } ?? [], bytes: k?.bytes ?? 0) }
    func again(_ id: String) { guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }; jobs[i].step = .waiting; jobs[i].why = ""; wake() }
    /// Stop, or put away. What has arrived stays until its room is needed.
    func drop(_ id: String) { if live.id == id { let_go() }; withAnimation(Motion.travel) { jobs.removeAll { $0.id == id } } }
    func show(_ id: String) { shows?.cancel(); withAnimation(Motion.travel) { fresh = id }; shows = Task { [weak self] in try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { withAnimation(Motion.travel) { self?.fresh = nil } } } }
    /// Play: the film goes on with everything that is here, its connections too.
    func take(_ h: String, _ f: Int?) -> Torrent? { guard let s = held, let j = job(live.id), j.last.hash == h, j.last.file == f else { return nil }; held = nil; promised = .distantPast; let_go(); s.want(-1, 0); s.hint(-1); s.room(nil); return s }
    /// Left again, and it still waits here: it stays open as it is, so nothing of it is lost, also where the disk had no room for it.
    func back(_ l: Last, _ s: Torrent?) -> Bool { guard let s, let j = job(l.key), j.step == .ready, j.last.hash == l.hash, j.last.file == l.file else { return false }; let_go(); begin(j, s); live.words = "Ready"; live.part = 1; promised = Date(); wake(); return true }
    func holds(_ h: String?, _ f: Int?) -> Bool { h != nil && job(live.id).map { $0.last.hash == h && $0.last.file == f } == true }
    /// Its people are connected and the film runs in from them: then it goes on that way.
    func carries(_ h: String, _ f: Int?) -> Bool { held != nil && holds(h, f) }
    /// All of it is here from its torrent, so nobody needs to be asked.
    nonisolated static func whole(_ h: String, _ f: Int?) -> Bool { stock(own(h, f), long: 6900)?.whole == true }
    /// The player is about to open this one: until it has taken it, nobody closes it.
    func promise(_ h: String?, _ f: Int?) { if holds(h, f) { promised = Date() } }
    /// It is on the screen. That alone changes nothing: whoever goes straight back finds it as ready as before.
    func watched(_ id: String) { seen = id; sat = nil }
    /// After two minutes it is a film you are watching, and no longer one that waits for you. Until then its place moves along.
    func reached(_ l: Last) { guard let i = jobs.firstIndex(where: { $0.id == l.key }) else { return }; if sat?.0 != l.key { sat = (l.key, l.at) }; if abs(l.at - sat!.1) > 120 { return drop(l.key) }; if jobs[i].last.hash == l.hash, jobs[i].last.file == l.file, abs(jobs[i].last.at - l.at) > 10 { jobs[i].last.at = l.at } }

    /// For the test stand: as after a while, or after a new start of the app. Nothing is open any more, only the disk is left.
    func asleep() { let_go() }
    var holding: Bool { held != nil }

    // MARK: the work
    private func let_go() { index?.cancel(); index = nil; held?.close(); held = nil; link = nil; marks = []; size = 0; from = -1; pace = 0; best = 0; got = -1; opening = false; live.id = nil; live.part = 0; live.words = ""; live.peers = nil; live.speed = 0; live.paused = false }
    private func wake() { guard work == nil, !jobs.isEmpty else { return }; work = Task { [weak self] in while let self, !Task.isCancelled, self.step() { try? await Task.sleep(for: .milliseconds(500)) }; self?.work = nil } }
    /// Twice a second. False when there is nothing left to do.
    private func step() -> Bool {
        if busy() { was = true; if light, held != nil, -promised.timeIntervalSinceNow < 12 { return true }; if live.id != nil, !live.paused { if light { let i = live.id; let_go(); live.id = i } else { held?.room(0) }; live.paused = true; live.speed = 0; live.words = job(live.id)?.step == .ready ? "Ready" : "Paused" }; return !jobs.isEmpty }
        if was { was = false; seen = nil; for i in jobs.indices where jobs[i].step == .ready && (jobs[i].id != live.id || held == nil && link == nil) && !Self.intact(jobs[i]) { jobs[i].step = .waiting } }   // a film that was watched may have needed the room
        if live.paused { live.paused = false; if held != nil { held?.room(nil); moved = Date(); gotAt = Date(); got = -1 } else if link == nil { let_go() } }
        guard let id = live.id, let j = job(id) else { guard let n = jobs.first(where: { $0.step == .waiting }) else { return false }; begin(n, nil); return true }
        measure(j); return true
    }
    private func begin(_ j: Job, _ s: Torrent?) {
        live.id = j.id; live.words = "Connecting"; since = Date(); moved = Date(); gotAt = Date()
        if let s { held = s; return }; opening = true; let id = j.id, l = j.last
        if let h = l.hash { if Debrid.on, !Self.whole(h, l.file) { Task { [weak self] in let a = await Debrid.link(h, l.trackers, l.file); guard let self, self.live.id == id else { return }
                if case .link(let u) = a { self.fetch(u, Debrid.mark(h, l.file), id, Debrid.again(h, l.trackers, l.file)) } else if Debrid.peers { self.join(h, l, id) } else { self.opening = false; self.fail(id, a.words) } }; return }; join(h, l, id) }
        else if let u = l.url { fetch(u, u, id) }
    }
    private func join(_ h: String, _ l: Last, _ id: String) { if let w = Warm.shared.take(h, l.file) { held = w; opening = false; return }
            Task { [weak self] in let n = await Task.detached(priority: .utility) { Torrent(h, l.trackers, l.file) }.value; if let self, self.live.id == id, self.held == nil { self.held = n; self.opening = false } else { n.close() } } }
    private func fetch(_ u: String, _ name: String, _ id: String, _ again: (@Sendable () async -> String?)? = nil) { Task { [weak self] in let k = await Kept.open(u, again: again); guard let self, self.live.id == id else { return }; self.opening = false; if let k { self.link = k; Self.remember(name, k.key); if let i = self.jobs.firstIndex(where: { $0.id == id }) { self.jobs[i].key = k.key } } else { self.done(id) } } }   // it can't be kept, but it begins at once anyway
    private func byte(_ t: Double) -> Int64 {
        guard long > 0, size > 0 else { return 0 }; guard marks.count > 1 else { return Int64(Double(size) * min(1, max(0, t / long))) }; if t <= marks[0].0 { return 0 }
        guard let k = marks.firstIndex(where: { $0.0 > t }) else { let a = marks.last!; return Int64(a.1) + Int64(Double(size - Int64(a.1)) * min(1, max(0, (t - a.0) / max(1, long - a.0)))) }
        let a = marks[k - 1], b = marks[k]; return Int64(Double(a.1) + Double(b.1 - a.1) * (t - a.0) / max(0.01, b.0 - a.0)) }
    private func measure(_ j: Job) {
        guard !opening else { return }; let now = Date(), x = held?.status; if let x { live.peers = Int(x.peers); if x.state == 2 { return fail(j.id, held?.error ?? "") }; guard x.state == 1 else { live.words = -since.timeIntervalSinceNow > 25 ? "Waiting for peers" : x.peers > 0 ? "Connecting" : "Finding peers"; return }; size = x.size } else if let k = link { live.peers = nil; size = k.film(0)?.size ?? 0 } else { return let_go() }
        if index == nil {   // the index says where in the file the place you left is, and how long the film runs
            if let k = held?.key, !k.isEmpty, let i = jobs.firstIndex(where: { $0.id == j.id }), jobs[i].key != k { jobs[i].key = k }
            let u = held?.url ?? link!.url, id = j.id, l = j.long ?? (j.episode == nil ? 6900 : 2700)
            index = Task { [weak self] in var m: Media?, why: String?; do { m = try await Media.open(u) } catch { why = error.localizedDescription }; guard let self, !Task.isCancelled, self.live.id == id else { return }
                if let m { self.marks = m.marks; self.long = m.duration; if let i = self.jobs.firstIndex(where: { $0.id == id }) { self.jobs[i].long = m.duration } } else if let why, self.held?.opens ?? true, u.contains(".mp4") || u.contains(".m4v") || u.contains(".mov") { let d = await Self.length(u); guard self.live.id == id else { return }; self.long = d ?? l; if let d, let i = self.jobs.firstIndex(where: { $0.id == id }) { self.jobs[i].long = d }; _ = why } else if let why, why.contains("supported yet") || why.contains("no video") { return self.fail(id, why) } else { self.long = l }   // Apple's player reads the other kinds by itself, and brings their index along
                let at = j.last.at > 5 && j.last.at < self.long - 30 ? j.last.at - 2 : 0; self.from = self.byte(at) } }
        let all = held.map { Int64($0.status.received) } ?? link?.stats.fetched ?? 0; if got >= 0, all > got { moved = now }; if got >= 0 { let dt = now.timeIntervalSince(gotAt); if dt > 0.2 { let v = Double(max(0, all - got)) / dt; pace = pace == 0 ? v : pace * 0.85 + v * 0.15; got = all; gotAt = now } } else { got = all; gotAt = now }; live.speed = pace
        guard from >= 0 else { live.words = "Getting ready"; return }
        let run = held?.run(from) ?? link?.film(from)?.run ?? 0, rest = size - from, at = j.last.at, left = max(1, long - at), rate = Double(rest) / left, p = (-since.timeIntervalSinceNow < 8 ? max(pace, habit) : pace) / max(1, rate), room = Vault.limit
        let most = max(held == nil ? 0 : Torrent.memory * 7 / 10, room / 10 * 8), secs = p >= 1.15 ? 60 : min(left, max(60, left * (1 - p / 1.1))), full = max(1, min(rest, most, byte(at + secs) - from)), goal = -since.timeIntervalSinceNow < 20 ? min(full, j.goal ?? full) : full   // slower than the film: so much first that the rest arrives in time
        let kept = held == nil || room > goal + (64 << 20), ready = j.step == .ready
        let next = jobs.contains { $0.step == .waiting && $0.id != j.id }, wish = ready && kept ? rest : min(rest, goal + (96 << 20)); held?.want(from, wish); link?.haul(from, from + wish)
        if run > best { best = run; moved = now }
        if ready { live.words = "Ready"; live.part = 1; if run >= rest - 1 || kept && (next || now.timeIntervalSince(moved) > 60) { if kept { let_go() } }; return }
        if -since.timeIntervalSinceNow > 8 { habit = pace; if abs(Double(goal - (j.goal ?? 0))) > Double(goal) * 0.25, let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i].goal = goal } }
        let opens = held?.opens ?? (link?.film(0)?.start != 0), safe = held == nil || !kept || held!.kept(from) >= min(goal, rest) - 1   // ready is a promise: what opens the film is here too, and all of it is on the disk
        if opens, safe, run >= rest - 1 || run >= goal && -since.timeIntervalSinceNow > 4 { if let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i].goal = goal; jobs[i].from = from; jobs[i].sat = at }; return done(j.id) }
        live.part = max(live.part, min(0.98, Double(run) / Double(goal))); let s = Double(goal - run) / max(1, pace)
        live.words = now.timeIntervalSince(moved) > 10 ? (held == nil ? "Waiting for the server" : "Waiting for peers") : -since.timeIntervalSinceNow < 4 || pace < 1000 ? "Getting ready" : s < 45 ? "Almost ready" : s < 5400 ? "Ready in \(max(1, Int((s / 60).rounded()))) min" : "Ready in \(Int((s / 3600).rounded())) h"
        if Self.trace { print(String(format: "LATER %@ run %.1f of %.1f MB, %.2f MB/s, pace %.2f, room %.1f GB, %@", j.full, Double(run) / 1e6, Double(goal) / 1e6, pace / 1e6, p, Double(room) / 1e9, live.words)) }
    }
    /// How long an MP4 runs, by its own index.
    private static func length(_ u: String) async -> Double? { guard let x = URL(string: u), let d = try? await AVURLAsset(url: x).load(.duration).seconds, d.isFinite, d > 60 else { return nil }; return d }
    private func done(_ id: String) { guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].step != .ready else { return }; withAnimation(Motion.travel) { jobs[i].step = .ready }; live.part = 1; live.words = "Ready"; show(id); if away() { Herald.shared.tell(jobs[i]) }; if held == nil, link == nil { let_go() } }
    private func fail(_ id: String, _ why: String) { if live.id == id { let_go() }; guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }; withAnimation(Motion.travel) { jobs[i].step = .failed; jobs[i].why = why }; show(id) }

    // MARK: what is here
    enum Mark: Equatable { case none, loading, ready }
    private var known: [String: (Date, Stock?)] = [:]
    /// For the signs on cards and lists: a film or an episode by its name, and where it was left.
    func mark(_ id: String, _ v: Visit? = nil) -> Mark {
        if let j = job(id) { return j.step == .ready ? .ready : j.step == .failed ? .none : .loading }; guard let v, !v.done else { return .none }
        if let k = known[id], -k.0.timeIntervalSinceNow < 6 { return k.1?.ready == true ? .ready : .none }; let s = Self.stock(v.last, long: v.long); known[id] = (Date(), s); return s?.ready == true ? .ready : .none }
    func has(_ v: Version, _ id: String?, long: Double? = nil) -> Bool { if let j = job(id), j.last.hash == v.infoHash, j.last.file == v.fileIndex, j.last.url == v.url { return j.step == .ready }; return Self.stock(hash: v.infoHash, file: v.fileIndex, url: v.url, long: long ?? 6900)?.ready == true }
    func loads(_ v: Version, _ id: String?) -> Bool { job(id).map { $0.last.hash == v.infoHash && $0.last.file == v.fileIndex && $0.last.url == v.url && $0.step == .waiting } ?? false }

    /// In a list of versions, in place of who shares it: what counts more once it is here.
    static func said(_ v: Version, _ id: String?) -> String? { let l = shared; if l.has(v, id) { return "Ready" }; if l.loads(v, id) { return "Getting ready" }; return nil }
    nonisolated static func key(_ l: Last) -> String? { key(hash: l.hash, file: l.file, url: l.url) }
    /// The name the store knows a version by.
    nonisolated static func key(hash: String?, file: Int?, url: String?) -> String? { if let h = hash { if Debrid.on, !whole(h, file), let k = (UserDefaults.standard.dictionary(forKey: "links") as? [String: String])?[sign(Debrid.mark(h, file))] { return k }; return own(h, file) }; return url.flatMap { (UserDefaults.standard.dictionary(forKey: "links") as? [String: String])?[sign($0)] } }
    private nonisolated static func own(_ h: String, _ file: Int?) -> String { "t-" + h.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(64) + "-" + (file.map { $0 < 0 ? "x" : "\($0)" } ?? "x") }
    private nonisolated static func sign(_ u: String) -> String { SHA256.hash(data: Data(u.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() }   // links can hold private keys, so only a mark of them is noted
    static func remember(_ u: String, _ k: String) { var d = UserDefaults.standard.dictionary(forKey: "links") as? [String: String] ?? [:]; if d.count > 300 { d = [:] }; d[sign(u)] = k; UserDefaults.standard.set(d, forKey: "links") }
    nonisolated static func stock(_ l: Last, long: Double?) -> Stock? { stock(hash: l.hash, file: l.file, url: l.url, long: long ?? 6900) }
    nonisolated static func stock(hash: String?, file: Int?, url: String?, long: Double) -> Stock? {
        guard let k = key(hash: hash, file: file, url: url) else { return nil }; return stock(k, long: long) }
    private nonisolated static func stock(_ k: String, long: Double) -> Stock? {
        var f = VaultFilm(); guard vault_film(k, -1, &f) != 0, f.size > 0 else { return nil }
        let rate = Double(f.size) / max(600, long), s = Double(f.run) / rate; return Stock(share: Double(f.here) / Double(f.size), seconds: s, ready: f.start != 0 && (s >= 45 || f.play + f.run >= f.size), whole: f.here >= f.size / 1000 * 998) }
}

extension Kept {
    var key: String { var b = [CChar](repeating: 0, count: 128); link_key(raw, &b, 128); return String(cString: b) }
    func film(_ at: Int64) -> VaultFilm? { var f = VaultFilm(); return vault_film(key, at, &f) != 0 ? f : nil }
    func haul(_ a: Int64, _ z: Int64) { link_haul(raw, a, z) }
}

/// Says that a film is ready when you are somewhere else. In the app itself the glass does that.
final class Herald: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Herald(); private static let off = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil || Bundle.main.bundleIdentifier == nil
    @MainActor func listen() { if !Self.off { UNUserNotificationCenter.current().delegate = self } }
    /// Asked the first time a film is loaded for later, when the reason is plain to see.
    @MainActor func ask() { if !Self.off { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } } }
    @MainActor func tell(_ j: Job) { guard !Self.off else { return }; Later.shared.nudge?(); let c = UNMutableNotificationContent(); c.title = j.full; c.body = "Ready to play"; c.sound = .default; c.userInfo = ["id": j.id]; UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready/" + j.id, content: c, trigger: nil)) }
    @MainActor var show: ((String) -> Void)?
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async { if let s = r.notification.request.content.userInfo["show"] as? String { return await MainActor.run { show?(s) } }; guard let id = r.notification.request.content.userInfo["id"] as? String else { return }; await MainActor.run { if let j = Later.shared.job(id) { Later.shared.open?(j) } } }
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [] }
}

/// Have it ready, or stop that, for the menus of anything you haven't finished.
struct LaterMenu: View { let v: Visit; @ObservedObject private var later = Later.shared
    var body: some View { if let j = later.job(v.last.key) { Button(j.step == .waiting ? "Stop Getting Ready" : "Remove from Ready") { later.drop(j.id) } } else if !v.done, v.last.hash != nil || v.last.url?.hasPrefix("http") == true { Button("Get Ready") { later.add(v) } } } }

/// Play while its film gets ready: the button itself fills up from the left and says how long it takes. A press starts the film anyway, the cross at its end stops the loading. One button for one film.
struct PlayFill: View {
    let j: Job; var high: CGFloat = 36, side: CGFloat = 18, least: CGFloat = 130, most: CGFloat? = nil, font = Font.system(size: 15, weight: .semibold); @ObservedObject private var live = Later.shared.live
    var body: some View { let mine = live.id == j.id, p = mine ? 0.05 + 0.95 * min(1, max(0, live.part)) : 0
        face(mine ? live.words : "Next").foregroundStyle(.white).background(.white.opacity(0.24)).background(.black.opacity(0.34))
            .overlay { face(mine ? live.words : "Next").foregroundStyle(.black).background(.white).mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * p) } } }
            .clipShape(Capsule()).animation(Motion.calm ? nil : .spring(response: 0.9, dampingFraction: 1), value: p).animation(Motion.small, value: live.words).help(help(mine)).accessibilityElement(children: .ignore).accessibilityLabel("Play now, \(mine ? live.words : "next in line")") }
    private func face(_ s: String) -> some View { HStack(spacing: 8) { Image(systemName: "play.fill"); Text(s).monospacedDigit().contentTransition(.numericText()) }.font(font).lineLimit(1).minimumScaleFactor(0.75).padding(.leading, side).padding(.trailing, high + 3).frame(minWidth: least, maxWidth: most).frame(height: high).overlay(alignment: .trailing) { Image(systemName: "xmark").font(.system(size: high * 0.31, weight: .bold)).frame(width: high, height: high).padding(.trailing, 2) } }
    private func help(_ mine: Bool) -> String { ["Play now", mine ? live.peers.map { $0 == 1 ? "1 peer" : "\($0) peers" } ?? "" : "", mine && live.speed > 2000 ? ByteCountFormatter.string(fromByteCount: Int64(live.speed), countStyle: .file) + "/s" : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
}
/// The cross at the end of Play. It lies on top of the button, because a button can't live inside another one.
struct PlayStop: ViewModifier { let id: String?, visit: Visit?; var high: CGFloat = 36, pick: Version? = nil; @ObservedObject private var later = Later.shared
    func body(content: Content) -> some View { content.overlay(alignment: .trailing) { if let j = later.waiting(id, visit, pick) { Button { later.drop(j.id) } label: { Color.clear.frame(width: high + 4, height: high).contentShape(Rectangle()) }.buttonStyle(.plain).help("Stop getting ready").accessibilityLabel("Stop getting ready") } } } }
/// What to do with the version you take: the two halves of one question.
struct NowOrReady: View { @Binding var ready: Bool; var font = Font.system(size: 13, weight: .semibold), gap: CGFloat = 14, high: CGFloat = 26
    var body: some View { HStack(spacing: gap) { half("Play Now", false); half("Get Ready", true) }.font(font) }
    private func half(_ s: String, _ v: Bool) -> some View { Button { withAnimation(Motion.small) { ready = v } } label: { Text(s).foregroundStyle(.white.opacity(ready == v ? 1 : 0.5)).fixedSize().frame(height: high).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(ready == v ? [.isSelected] : []) } }

/// How near a film is to beginning: a play sign that is only a line at first, fills up from the left as the film gets ready, and is whole when it starts at once. Nothing is being put away here, so there is no arrow into a box.
struct LaterRing: View {
    let part: Double?, ready: Bool; var size: CGFloat = 18, thick: CGFloat = 1.6
    var body: some View { let p = ready ? 1 : part.map { 0.12 + 0.76 * min(1, max(0, $0)) } ?? 0
        ZStack { PlaySign().stroke(.primary.opacity(part == nil && !ready ? 1 : 0.55), style: .init(lineWidth: thick, lineJoin: .round)); PlaySign().fill(.primary).overlay { PlaySign().stroke(.primary, style: .init(lineWidth: thick, lineJoin: .round)) }.mask { GeometryReader { g in Rectangle().frame(width: (g.size.width + 2 * thick) * p).offset(x: -thick) }.padding(.vertical, -thick) } }
            .frame(width: size * 0.74, height: size * 0.82).offset(x: size * 0.05).scaleEffect(ready ? 1 : 0.94).frame(width: size, height: size).animation(Motion.calm ? nil : .spring(response: 0.9, dampingFraction: 1), value: p).animation(Motion.calm ? nil : .spring(response: 0.45, dampingFraction: 0.55), value: ready) }
}
/// A triangle with soft corners.
private struct PlaySign: Shape { func path(in r: CGRect) -> Path { var p = Path(); let k = r.width * 0.16, a = CGPoint(x: r.minX, y: r.minY), b = CGPoint(x: r.maxX, y: r.midY), c = CGPoint(x: r.minX, y: r.maxY); p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addArc(tangent1End: a, tangent2End: b, radius: k); p.addArc(tangent1End: b, tangent2End: c, radius: k); p.addArc(tangent1End: c, tangent2End: a, radius: k); p.closeSubpath(); return p } }
/// The small sign on a card or in a list: it is loading, or it is here and starts at once. Nothing otherwise.
struct LaterSign: View {
    let id: String; var visit: Visit?, size: CGFloat = 16, ink = false; @ObservedObject private var later = Later.shared
    var body: some View { sign.foregroundStyle(ink ? AnyShapeStyle(Paper.ink) : AnyShapeStyle(.white)) }
    @ViewBuilder private var sign: some View { switch later.mark(id, visit) { case .none: EmptyView(); case .ready: LaterRing(part: 1, ready: true, size: size).accessibilityLabel("Ready to play"); case .loading: Turning(id: id, size: size, live: later.live) } }
    private struct Turning: View { let id: String, size: CGFloat; @ObservedObject var live: Later.Live; var body: some View { LaterRing(part: live.id == id ? live.part : 0, ready: false, size: size).opacity(live.id == id ? 1 : 0.6).accessibilityLabel("Getting ready") } }
}
