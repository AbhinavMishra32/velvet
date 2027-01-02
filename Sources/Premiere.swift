import UserNotifications
import SwiftUI
import Combine
import CoreImage.CIFilterBuiltins

/// The episode after the last one you saw, for every series you watch. One that came out since then is news and has the top of Home. The first time, the episode you saw last is still there, goes out of focus, and the new one comes into focus in its place.
struct Premiere: Codable, Identifiable, Equatable {
    /// `title` carries the episode's own picture and story, `show` is the series as it is.
    var title: Title, show: Title, episode: Episode, after: String, before: String?, first: Bool, final: Bool, many: Int, seen: Date, out: Date, shown = false
    var id: String { title.id }
    var ready: Bool { out <= Date() }
    var fresh: Bool { ready && out > seen && -out.timeIntervalSinceNow < 21 * 86400 }
    var head: String { first ? "New Season" : final ? "Season Finale" : "New Episode" }
    var short: String { "S\(episode.season ?? 1), E\(episode.index)" }
    /// "S2, E8 · Rule Number One", and below the story "Monday · 53m".
    var line: String { short + (episode.label == "Episode \(episode.index)" ? "" : " · " + episode.label) }
    var when: String {
        let c = Calendar.current, d = c.isDateInToday(out) ? "Today" : c.isDateInYesterday(out) ? "Yesterday" : -out.timeIntervalSinceNow < 6 * 86400 ? out.formatted(.dateTime.weekday(.wide)) : out.formatted(.dateTime.day().month(.wide))
        return [d, episode.minutes.map { Page.long("\($0) min") } ?? show.runtime.map(Page.long)].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: finding them
    private static let file = Diary.room.appendingPathComponent("ahead.next")
    /// What was known the last time. The next date is known long before, so on the day itself nobody has to be asked.
    static func kept(_ visits: [Visit]) -> [Premiere] { guard !Diary.off, let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([Premiere].self, from: d) else { return [] }; return l.filter { $0.holds(visits) } }
    static func keep(_ l: [Premiere]) { guard !Diary.off, let d = try? JSONEncoder().encode(l) else { return }; try? d.write(to: file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    static func forget() { try? FileManager.default.removeItem(at: file) }
    private func holds(_ visits: [Visit]) -> Bool { guard let v = visits.first(where: { $0.title.id == id && $0.episode != nil }) else { return false }; return v.done && v.episode?.id == after }
    /// Asks the catalogue about the series you watched last, one after the other.
    static func look(_ visits: [Visit], _ old: [Premiere]) async -> [Premiere] {
        var ids = Set<String>(), out: [Premiere] = []
        for v in visits.filter({ $0.episode != nil && ids.insert($0.title.id).inserted }).prefix(10) where v.done {
            let x = await Seasons.extras(v.title), all = await Finder.episodes(v.title).map { $0.filled(x) }; guard !Task.isCancelled else { return old }
            guard let i = all.firstIndex(where: { $0.id == v.episode?.id }), all.indices.contains(i + 1), let d = all[i + 1].date, let s = all[i + 1].season, s != 0 else { if all.isEmpty, let o = old.first(where: { $0.id == v.title.id }) { out.append(o) }; continue }
            var t = v.title; t.description = nil; t = await Catalog.details(t); let e = all[i + 1], few = all.filter { $0.season == s }
            var p = Premiere(title: t, show: t, episode: e, after: v.episode!.id, before: Self.large(all[i].thumbnail), first: e.index == 1, final: few.last?.id == e.id && few.count > 3, many: few.count, seen: v.ended, out: d, shown: old.contains { $0.episode.id == e.id && $0.shown })
            if p.ready { var still = Self.large(e.thumbnail)
                if p.fresh { if let u = e.still { still = u }; if let u = all[i].still { p.before = u }
                    var good = false; for u in [still, Self.large(e.thumbnail)].compactMap({ $0 }) where !good { if let i = await Images.shared.load(u, 1920), i.width >= 900 { still = u; good = true } }; if !good { still = nil } }   // without a good picture of its own, the series lends it one
                if let still { p.title.background = still }; if !e.story.isEmpty { p.title.description = e.story } }
            out.append(p)
        }
        return out.sorted { ($0.fresh ? $0.out : $0.seen, $0.fresh ? 1 : 0) > ($1.fresh ? $1.out : $1.seen, $1.fresh ? 1 : 0) }.sorted { $0.fresh && !$1.fresh }
    }
    private static func large(_ u: String?) -> String? { u?.replacingOccurrences(of: "/w780.jpg", with: "/w1280.jpg") }

    // MARK: the moment itself
    /// 0: the episode before stands there. 1: it goes out of focus. 2: the new one is behind it, and its words come. 3: it comes into focus. 4: over.
    final class Act: ObservableObject {
        static let shared = Act(); @Published private(set) var id: String?; @Published private(set) var step = 4; private(set) var old: CGImage?, dim: CGImage?, haze: CGImage?
        func step(_ n: Premiere?) -> Int { n != nil && n?.episode.id == id ? step : 4 }
        /// Has both pictures ready, or lets it be.
        @MainActor func ready(_ n: Premiere) async -> Bool {
            guard !Motion.calm, !n.shown, let b = n.before, let u = n.title.background, u != n.show.background else { return false }
            async let x = Images.shared.load(b, 1920); async let y = Images.shared.load(u, 1920); guard let a = await x, let c = await y else { return false }
            let (p, q) = await Task.detached(priority: .userInitiated) { (a.hazy, c.hazy) }.value; guard let p, let q else { return false }; old = a; dim = p; haze = q; id = n.episode.id; step = 0; return true
        }
        @MainActor func play(_ b: Browser) async {
            for _ in 0..<200 where !b.arrived || Opening.now?.superview != nil { try? await Task.sleep(for: .milliseconds(60)) }
            try? await Task.sleep(for: .milliseconds(1100)); for (k, rest) in [(1, 420), (2, 460), (3, 1000)] { withAnimation(Motion.travel) { step = k }; try? await Task.sleep(for: .milliseconds(rest)) }
            let e = id; step = 4; id = nil; old = nil; dim = nil; haze = nil; if let k = b.coming.firstIndex(where: { $0.episode.id == e }) { b.coming[k].shown = true; let l = b.coming; Task.detached(priority: .utility) { Premiere.keep(l) } }
        }
    }
}
extension CGImage {
    /// The same picture far out of focus, as bright as it is.
    fileprivate var hazy: CGImage? {
        let w: CGFloat = 480, h = (w * CGFloat(height) / CGFloat(max(1, width))).rounded(), all = CGRect(x: 0, y: 0, width: w, height: h), i = CIImage(cgImage: self).transformed(by: .init(scaleX: w / CGFloat(width), y: h / CGFloat(height)), highQualityDownsample: true).clampedToExtent().applyingGaussianBlur(sigma: 13).cropped(to: all)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(i, from: all, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
/// The pictures of the moment, one lens for both: each lies over the next and gives way to it.
struct Bow: View {
    let n: Premiere, size: CGSize; @ObservedObject private var act = Premiere.Act.shared
    var body: some View { let k = act.step(n); if k < 4 { ZStack { pic(act.haze, k < 3, 1.05); pic(act.dim, k < 2, 1.08); pic(act.old, k < 1, 1.05) }.frame(width: size.width, height: size.height).clipped().transition(.identity) } }
    @ViewBuilder private func pic(_ i: CGImage?, _ on: Bool, _ far: CGFloat) -> some View { if let i { Image(decorative: i, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: size.width * 1.08, height: size.height * 1.02).frame(width: size.width, height: size.height).scaleEffect(on ? 1 : far).opacity(on ? 1 : 0) } }
}
/// The season as a fine line in parts: what you saw, the new one, and what is still to come.
struct Marks: View {
    let n: Premiere; @ObservedObject private var act = Premiere.Act.shared
    var body: some View { let many = max(n.many, n.episode.index), w = min(13, (124 - 3 * CGFloat(many - 1)) / CGFloat(many)), lit = act.step(n) >= 2
        if w >= 2 { HStack(spacing: 3) { ForEach(1...many, id: \.self) { i in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(i < n.episode.index ? 0.6 : 0.2)); if i == n.episode.index { Capsule().fill(.white).frame(width: lit ? w : 0) } }.frame(width: w, height: 3) } }.animation(Motion.bloom?.delay(0.35), value: lit).accessibilityLabel("Episode \(n.episode.index) of \(many)") } }
}

extension Browser {
    /// Listens for new episodes as long as the app is open: at the start, when you have watched something, and at the minute the next one comes out.
    @MainActor func listen() {
        guard !Diary.off, heard == nil else { return }; heard = Diary.shared.$visits.dropFirst().debounce(for: .seconds(2), scheduler: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.ask() } }; ask()
    }
    @MainActor private func ask() {
        asking?.cancel(); asking = Task { @MainActor [weak self] in
            while !Task.isCancelled { guard let self else { return }; let l = await Premiere.look(Diary.shared.visits, coming); guard !Task.isCancelled else { return }; Task.detached(priority: .utility) { Premiere.keep(l) }; Herald.shared.expect(l); await take(l)
                let next = l.map(\.out).filter { $0 > Date() }.min()?.timeIntervalSinceNow ?? .infinity; try? await Task.sleep(for: .seconds(min(max(60, next + 5), 3 * 3600))) } }
    }
    /// Puts the news at the top. While you are looking at another film there, it comes right after that one, and if nothing else is going on Home turns to it.
    @MainActor func take(_ l: [Premiere]) async {
        let new = l.filter(\.fresh).prefix(2), come = new.filter { news[$0.id]?.episode.id != $0.episode.id }, gone = news.keys.filter { k in !new.contains { $0.id == k } }; if coming != l { withAnimation(Motion.travel) { coming = l } }
        guard !come.isEmpty || !gone.isEmpty else { return }; let now = hero; for id in come.map(\.id) + gone where open?.id != id { tiles[id] = nil }
        var ready = false; if let n = come.first { ready = await Premiere.Act.shared.ready(n); await load(n.title, sharp: true) }
        var m = marquee.filter { t in !gone.contains(t.id) && !come.contains { $0.id == t.id } }; let at = m.firstIndex { $0.id == now?.id }; m.insert(contentsOf: come.map(\.title), at: arrived ? at.map { $0 + 1 } ?? 0 : 0)
        news = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); act = arrived ? at ?? 0 : 0; marquee = m; if arrived { look() }; guard ready else { return }
        Task { @MainActor in if arrived, at != nil { try? await Task.sleep(for: .milliseconds(700)); if high, open == nil, place == .home, !searching, !Perch.shared.up { turn(by: 1) } }; await Premiere.Act.shared.play(self) }
    }
}

extension Herald {
    /// The next episodes of what you watch, told the minute they are out, also when Velvet is closed. Permission is only asked for right after an episode whose next one isn't out yet, when the reason is plain.
    @MainActor func expect(_ l: [Premiere]) {
        guard ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil, Bundle.main.bundleIdentifier != nil else { return }; let on = UserDefaults.standard.object(forKey: "alerts") as? Bool ?? true, soon = on ? l.filter { $0.out > Date() && $0.out.timeIntervalSinceNow < 90 * 86400 } : [], just = soon.contains { -$0.seen.timeIntervalSinceNow < 300 }
        let all = soon.map { p in let c = UNMutableNotificationContent(); c.title = p.show.name; c.body = p.first ? "Season \(p.episode.season ?? 1) begins now" : p.final ? "The season finale is out" : "\(p.episode.label) is out"; c.sound = .default; c.userInfo = ["show": p.show.id]
            return UNNotificationRequest(identifier: "episode/" + p.episode.id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(60, p.out.timeIntervalSinceNow), repeats: false)) }
        nonisolated(unsafe) let some = all; Task { let n = UNUserNotificationCenter.current(), ids = Set(some.map(\.identifier)); n.removePendingNotificationRequests(withIdentifiers: await n.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("episode/") && !ids.contains($0) })
            guard !some.isEmpty else { return }; if await n.notificationSettings().authorizationStatus == .notDetermined { guard just, (try? await n.requestAuthorization(options: [.alert, .sound])) == true else { return } }; for r in some { try? await n.add(r) } }
    }
}
