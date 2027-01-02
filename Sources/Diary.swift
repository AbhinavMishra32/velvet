import SwiftUI

/// One sitting with a film: what it was, when, which parts ran, and the exact place it stopped. Each has its own small file, so noting a place never rewrites the rest.
struct Visit: Codable, Identifiable {
    var id = UUID(); var title: Title, episode: Episode?, last: Last   // last knows how to start exactly this version again
    var began = Date(), ended = Date(), at = 0.0, long = 0.0, parts: [[Double]] = [], told: Bool?   // told: you said so, or it came from elsewhere. It counts, but it was no evening here
    var seen: Double { parts.reduce(0) { $0 + $1[1] - $1[0] } }
    var done: Bool { long > 0 && at > long * 0.94 }
    var share: Double { long > 0 ? min(1, max(0, at / long)) : 0 }
    var headline: String { episode?.label ?? title.name }                                          // an episode goes by its own name
    var small: String { episode.map { "\(title.name) · \($0.place)" } ?? "" }
    /// The film goes on, or it has jumped and a new stretch begins.
    mutating func reach(_ t: Double) { if let p = parts.last, t >= p[1] - 1, t - p[1] < 6 { parts[parts.count - 1][1] = max(p[1], t) } else { parts.append([t, t]) }; at = t; ended = Date() }
    /// The stretches that ran, joined where they touch.
    var joined: [ClosedRange<Double>] { parts.map { $0[0]...$0[1] }.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { a, p in if let l = a.last, p.lowerBound <= l.upperBound + 2 { a[a.count - 1] = l.lowerBound...max(l.upperBound, p.upperBound) } else { a.append(p) } } }
}

extension Last { var key: String { id ?? hash ?? url ?? name } }

/// Everything you watched, with the place and the time. It stays on this Mac and only you can read it.
final class Diary: ObservableObject {
    struct Day: Identifiable { let id: Date, visits: [Visit]; var seen: Double { visits.reduce(0) { $0 + $1.seen } }
        var name: String { let c = Calendar.current; if c.isDateInToday(id) { return "Today" }; if c.isDateInYesterday(id) { return "Yesterday" }
            if -id.timeIntervalSinceNow < 6 * 86400 { return id.formatted(.dateTime.weekday(.wide)) }
            return c.isDate(id, equalTo: Date(), toGranularity: .year) ? id.formatted(.dateTime.weekday(.wide).day().month(.wide)) : id.formatted(.dateTime.day().month(.wide).year()) } }
    static let shared = Diary()
    @Published private(set) var visits: [Visit] = [] { didSet { let c = Calendar.current; days = Dictionary(grouping: visits.filter { $0.told != true }) { c.startOfDay(for: $0.ended) }.map { Day(id: $0.key, visits: $0.value) }.sorted { $0.id > $1.id }; var k = Set<String>(); finished = Set(visits.filter { k.insert($0.last.key).inserted && $0.done }.map(\.last.key)) } }   // newest first
    private(set) var finished = Set<String>()   // everything whose last sitting went to the end
    @Published private(set) var days: [Day] = []
    private(set) var who: (title: Title, episode: Episode?)?; private var now: Visit?, written = Date.distantPast; private weak var kept: CGImage?
    private static let test = ProcessInfo.processInfo.environment["TEST_HISTORY"]; static let off = test == nil && ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    static let room = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/history")
    private static let desk = DispatchQueue(label: "diary", qos: .utility)
    private static func page(_ id: UUID) -> URL { room.appendingPathComponent("\(id.uuidString).json") }
    static func scene(_ id: UUID) -> URL { room.appendingPathComponent("\(id.uuidString).jpg") }
    /// The picture of the place you left, as a link that changes when the picture does.
    static func scene(_ v: Visit) -> String { scene(v.id).absoluteString + "#\(Int(v.ended.timeIntervalSince1970))" }
    var keeps: Bool { UserDefaults.standard.object(forKey: "history") as? Bool ?? true }

    init() {
        guard !Self.off else { return }
        Self.desk.async { let all = ((try? FileManager.default.contentsOfDirectory(at: Self.room, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap { u in (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Visit.self, from: $0) } }.sorted { $0.ended > $1.ended }
            for v in all.dropFirst(400) { try? FileManager.default.removeItem(at: Self.scene(v.id)) }   // every sitting is kept, pictures only for the latest ones
            DispatchQueue.main.async { self.visits = self.visits + all.filter { v in !self.visits.contains { $0.id == v.id } } } }
    }
    // MARK: keeping it
    /// Play says who is coming on.
    @MainActor func begin(_ t: Title, _ e: Episode?) { end(); who = (Browser.shared?.coming.first { $0.id == t.id }?.show ?? t, e); Later.shared.watched(e?.id ?? t.id) }
    /// Called about every two seconds while a film runs.
    @MainActor func mark(_ l: Last, long: Double, picture: CGImage?) {
        if long > 0 { Later.shared.reached(l) }; guard !Self.off, keeps, long > 0 else { return }
        if now?.last.key != l.key { end(quietly: true); let old = visits.first { $0.last.key == l.key }
            if var v = old, -v.ended.timeIntervalSinceNow < 900 { v.last = l; now = v }   // a short break is still the same sitting
            else if let w = who ?? old.map({ ($0.title, $0.episode) }) { now = Visit(title: w.title, episode: w.episode, last: l) } else { return } }
        now!.reach(l.at); now!.long = long; now!.last = l
        guard let v = now, v.seen >= 5, -written.timeIntervalSinceNow > 6 else { return }; written = Date(); let new = picture !== kept; kept = picture; Self.write(v, new ? picture : nil)
    }
    /// The film is over or was left: its line in the list is up to date from here on.
    @MainActor func end(quietly: Bool = false) {
        defer { now = nil; kept = nil; written = .distantPast; if !quietly { who = nil } }
        guard let v = now, v.seen >= 5 else { return }; Self.write(v, nil); visits = [v] + visits.filter { $0.id != v.id }
    }
    private static func write(_ v: Visit, _ i: CGImage?) { desk.async {
        let m = FileManager.default; try? m.createDirectory(at: room, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        func put(_ d: Data, _ u: URL) { try? d.write(to: u, options: .atomic); try? m.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path) }
        if let d = try? JSONEncoder().encode(v) { put(d, page(v.id)) }
        if let i { let d = NSMutableData(); if let o = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) { CGImageDestinationAddImage(o, i, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary); if CGImageDestinationFinalize(o) { put(d as Data, scene(v.id)) } } }
    } }
    @MainActor func remove(_ v: Visit) { withAnimation(Motion.travel) { visits.removeAll { $0.id == v.id } }; Self.desk.async { for u in [Self.page(v.id), Self.scene(v.id)] { try? FileManager.default.removeItem(at: u) } } }
    @MainActor func clear() { let all = visits; Premiere.forget(); withAnimation(Motion.travel) { visits = [] }; Self.desk.async { for v in all { for u in [Self.page(v.id), Self.scene(v.id)] { try? FileManager.default.removeItem(at: u) } } } }
    // MARK: asking it
    /// The version of the last sitting with a film or a series.
    func kin(_ t: Title) -> Kin? { visits.first { $0.title.id == t.id }?.last.kin }
    /// Where a film or an episode was left, if it's worth going back there.
    /// The sitting to go on with, if there is one.
    func rest(_ id: String?) -> Visit? { guard place(id) != nil else { return nil }; return visits.first { $0.last.key == id && $0.long > 0 } }
    func place(_ id: String?) -> Double? { guard let id, let v = visits.first(where: { $0.last.key == id }), !v.done, v.at > 30 else { return nil }; return v.at }
    /// The episode to go on with: the one you were in, or the next one if it was finished.
    func next(_ t: Title, in all: [Episode]) -> Episode? {
        guard let v = visits.first(where: { $0.title.id == t.id && $0.episode != nil }), let i = all.firstIndex(where: { $0.id == v.episode?.id }) else { return nil }
        guard v.done else { return all[i] }; return all.indices.contains(i + 1) && !all[i + 1].upcoming && all[i + 1].season != 0 ? all[i + 1] : all[i]
    }
}
/// What you tell it yourself. Only the Mac has this so far: the phone takes the class above as it is.
extension Diary {
    /// Takes over what was seen elsewhere, or what you say you have seen. What this Mac knows better stays as it is.
    @MainActor @discardableResult func settle(_ l: [Bring.Seen], firm: Bool = false) -> Int {
        let have = Dictionary(visits.map { ($0.last.key, $0) }, uniquingKeysWith: { a, _ in a }); var new: [Visit] = []
        for s in l { let id = s.episode?.id ?? s.title.id; if let h = have[id], h.done || !firm && h.ended >= s.when { continue }
            var v = Visit(title: s.title, episode: s.episode, last: Last(name: s.episode?.label ?? s.title.name, thing: s.episode == nil ? "film" : "episode", type: s.title.type, id: id, at: s.at)); v.began = s.when; v.ended = s.when; v.at = s.at; v.long = s.long; v.told = true; new.append(v); Self.write(v, nil) }
        if !new.isEmpty { withAnimation(Motion.travel) { visits = (visits + new).sorted { $0.ended > $1.ended } } }; return new.count
    }
    /// You have seen this one, and with `all` everything before it as well.
    @MainActor func watched(_ t: Title, _ e: Episode?, all: [Episode] = []) {
        let now = Date(), before = e.flatMap { e in all.firstIndex { $0.id == e.id } }.map { all[..<$0].filter { ($0.season ?? 0) > 0 && !$0.upcoming } } ?? []
        settle(before.reversed().enumerated().map { k, x in .init(title: t, episode: x, when: now.addingTimeInterval(-Double(k + 1)), at: 2700, long: 2700) } + [.init(title: t, episode: e, when: now, at: 2700, long: 2700)], firm: true); Later.shared.watched(e?.id ?? t.id)
    }
    @MainActor func unwatched(_ id: String) { for v in visits where v.last.key == id && v.done { remove(v) } }
}
