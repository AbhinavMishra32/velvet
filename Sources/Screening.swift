import AVFoundation
import SwiftUI

/// How Velvet shows what it found: a few films in one evening, in an order that means something. Each is its own trailer, made shorter, with what people wrote about it; the last one is the strongest.
struct Evening: Equatable, Codable { struct Part: Equatable, Codable { let id: String }; var wish = ""; var parts: [Part]; var thread: String? = nil }

/// Runs an evening, live. The first film is made while the room is still thinking, each other one while the one before it plays. Two films share the sound for a few seconds, so the music never stops.
@MainActor final class Screening: ObservableObject {
    static let shared = Screening()
    /// One film, cut and ready.
    @MainActor final class Reel { let title: Title, show: Projector.Show; init(_ t: Title, _ s: Projector.Show) { title = t; show = s }
        func close() { show.player.pause(); show.player.replaceCurrentItem(with: nil); show.cut.drop() } }
    private(set) var on = false { didSet { objectWillChange.send() } }       // the lights are out. It says so afterwards, for the same reason as the room
    @Published private(set) var at = 0           // which film
    @Published private(set) var count = 0
    @Published private(set) var held = false     // it waits
    @Published private(set) var named = false    // the film's name stands there, and there is time to choose it
    @Published private(set) var waits = false    // the next film isn't ready yet
    @Published private(set) var near = false     // somebody moves: the controls come
    /// For looking at them without watching them.
    var shows: [Projector.Show] { made.map(\.show) }
    private var plans: [String: Director.Script] = [:], made: [Reel] = [], making = false, plan: Evening?, why: [String: String] = [:], prep: Task<Void, Never>?, clock: Task<Void, Never>?, over: CheckedContinuation<Void, Never>?, under = false, since: Date?, rest: Task<Void, Never>?, turn = 0, eager = false   // eager: on to the next one as soon as it is there
    private(set) var trouble = ""                // why there was nothing to show
    var now: Usher.Pick? { made.indices.contains(at) ? Usher.Pick(title: made[at].title, why: why[made[at].title.id] ?? "") : nil }
    /// The name of the film in front stands in the middle.
    var middle: Bool { made.indices.contains(at) && made[at].show.cut.middle }
    /// How far the film in front is, from 0 to 1.
    var share: Double { guard made.indices.contains(at) else { return 0 }; let c = made[at].show.cut, from = 0.0; return min(1, max(0, (made[at].show.player.currentTime().seconds - from) / (c.end - from))) }

    // MARK: getting ready
    /// Begins to make an evening. It starts as soon as its films are known, while the answer is still being written.
    func prepare(_ e: Evening, _ known: [String: Title]) {
        guard plan != e || !making && made.isEmpty else { return }; end(); drop(); turn += 1; let mine = turn, all = e.parts.compactMap { p in known[p.id].map { (p, $0) } }; plan = e; at = 0; count = all.count; trouble = ""; guard !all.isEmpty else { trouble = "no films"; return }; making = true; let begun = Date(); Hearsay.shared.begin(); Loom.shared.begin(all.map(\.1)); let voices = all.enumerated().map { i, x in Hearsay.shared.about(x.1, show: i == 0) }; Making.shared.go(nil); Making.shared.go(.fetch); Task { [weak self] in while let f = self?.files.first, mine == self?.turn { _ = await f.value; if mine == self?.turn, Making.shared.step == .fetch { Making.shared.go(.watch) }; return } }
        var ahead: Task<URL?, Never>?, files: [Task<URL?, Never>] = []; for x in all { let first = ahead, t = Task.detached(priority: .userInitiated) { () -> URL? in _ = await first?.value; guard !Task.isCancelled else { return nil }; let j = Date(), f = await Self.fetch(x.1); await Director.note(String(format: "%@: trailer here after %.1f s, it took %.1f", x.1.name, -begun.timeIntervalSinceNow, -j.timeIntervalSinceNow)); return f }; ahead = t; files.append(t) }; self.files = files   // the first film has the whole line to itself: everybody waits for that one
        var before: Task<Splice.Study?, Never>?; let studies = files.enumerated().map { i, f in let last = before, t = Task.detached(priority: i == 0 ? .userInitiated : .utility) { () -> Splice.Study? in _ = await last?.value; guard !Task.isCancelled, let f = await f.value else { return nil }; return await Splice.study(f) }; before = t; return t }; jobs = files.map { t in { t.cancel() } } + studies.map { t in { t.cancel() } }   // one after the other, each one while the one before it is being directed
        // Each film is directed as soon as the one before it has been sent off: ChatGPT thinks about them side by side
        final class Row { var sketch: [Int: (form: String, story: String)?] = [:], done = Set<Int>(), sent = Set<Int>(); func failed(_ k: Int) -> Bool { if let x = sketch[k] { return x == nil }; return false } }; let row = Row()
        @MainActor func one(_ me: Screening, _ i: Int, _ x: (Evening.Part, Title)) async { defer { if row.sketch[i] == nil { row.sketch[i] = .some(nil) }; row.done.insert(i) }; let (p, t) = x, final = i == all.count - 1
            guard let s = await studies[i].value else { guard mine == me.turn else { return }; me.count -= 1; me.trouble += "no trailer for \(t.name). "; return }
            while i > 0, row.sketch[i - 1] == nil, !row.sent.contains(i - 1) { guard mine == me.turn, !Task.isCancelled else { return }; try? await Task.sleep(for: .milliseconds(60)) }; guard !Task.isCancelled, mine == me.turn else { return }
            let story = (0..<i).filter { !row.failed($0) }.map { k in (row.sketch[k] ?? nil)?.story ?? all[k].1.name }, first = story.isEmpty && !me.left
            let studied = -begun.timeIntervalSinceNow, key = t.id + e.wish
            if first { Making.shared.go(.plan) }; async let art = Images.shared.load(t.logo ?? "https://images.metahub.space/logo/medium/\(t.id)/img", 1400, now: true); let b = await Director.brief(s, t.name); if first, mine == me.turn { Loom.shared.hang(b.shots, s.roll.a, s.roll.v) }
            let told = "THE WISH: \(e.wish)\nTHE EVENING: \(e.thread ?? "")\nTHIS PIECE: film \(i + 1) of \(all.count), \(t.name) (\(t.year)). \(first ? "It opens the evening." : "")\(final ? " It is the last one, the one the evening was made for." : "")\nBEFORE IT TONIGHT: \(story.isEmpty ? "nothing" : story.joined(separator: "\n"))\nNOW: \(Date().formatted(.dateTime.weekday(.wide).hour().minute()))"
            row.sent.insert(i); var ahead: Task<URL?, Never>?, frames: [Double] = []; func forget() { if let a = ahead { a.cancel(); Task { if let u = await a.value { try? FileManager.default.removeItem(at: u) } } }; ahead = nil }
            @MainActor func cut(_ d: Director.Script) async -> Splice.Cut? { if first { Making.shared.go(.cut) }; let c = await Splice.lay(t.name, s, d); if first, mine == me.turn { Making.shared.go(.check) }
                if let c, ahead == nil || c.frames != frames { forget(); frames = c.frames; ahead = Task { var c = c; await c.press(); return c.flat } }; if c != nil { row.sketch[i] = (d.form, "\(t.name): \(d.idea) Quotes: " + d.quotes.map(\.text).joined(separator: " / ")) }; return c }
            var script = me.plans[key], c: Splice.Cut?; if let script { c = await cut(script) }
            if c == nil, let x = await Director.direct(s, b, told, within: first ? 58 : final ? 90 : 76, first: first, title: t, quotes: voices[i], lay: cut, heard: { _, _ in }) { script = x.0; c = x.1; me.plans[key] = x.0 }
            guard mine == me.turn, !Task.isCancelled else { forget(); c?.drop(); return }; if c == nil, let d = Director.own(s, b, t.name, await Splice.within(1, { await voices[i].value }) ?? []) { script = d; c = await cut(d) }
            let directed = -begun.timeIntervalSinceNow; guard var c, let script else { guard mine == me.turn else { return }; me.count -= 1; me.trouble += "\(t.name) couldn't be cut. "; return }
            var signs: [String: CGImage] = [:]; for q in script.quotes where signs[q.host] == nil { signs[q.host] = await Emblem.of(q.host) }; c.flat = await ahead?.value; ahead = nil
            let show = Projector.Show(c, await c.item(), Bill(title: t), await art, signs), r = Reel(t, show); guard mine == me.turn, !Task.isCancelled else { r.close(); return }; await Self.warm(show)
            while !(0..<i).allSatisfy(row.done.contains) { guard mine == me.turn, !Task.isCancelled else { break }; try? await Task.sleep(for: .milliseconds(60)) }; guard mine == me.turn, !Task.isCancelled else { r.close(); return }
            Hearsay.shared.show(script.quotes, t.id); if me.left { Foyer.shared.add(r) } else { me.made.append(r) }
            Director.note(String(format: "%@ ready after %.1f s: studied %.1f (watched %.1f, heard %.1f, wrote %.1f), directed %.1f, written to a file %.1f%@%@\n%@", t.name, -begun.timeIntervalSinceNow, studied, s.watched, s.heard, s.wrote, directed - studied, -begun.timeIntervalSinceNow - directed, c.flat == nil ? ", NO FILE" : "", script.mine ? ", WITHOUT THE AGENT" : "", c.notes)); print(String(format: "EVENING %@ ready %.1f s after it was planned", t.name, -begun.timeIntervalSinceNow)) }
        prep = Task { [weak self] in await withTaskGroup(of: Void.self) { g in for (i, x) in all.enumerated() { g.addTask { @MainActor [weak self] in if let self { await one(self, i, x) } } } }; if let self, mine == self.turn { self.making = false } }
    }
    /// Shows an evening and comes back when it is over. False: there was nothing to show, and `trouble` says why.
    func run(_ e: Evening, _ picks: [Usher.Pick]) async -> Bool {
        prepare(e, Dictionary(picks.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })); why = Dictionary(picks.map { ($0.id, $0.why) }, uniquingKeysWith: { a, _ in a }); let mine = turn, begun = Date()
        while made.isEmpty, making, mine == turn, !Task.isCancelled, -begun.timeIntervalSinceNow < 240 { try? await Task.sleep(for: .milliseconds(50)) }
        guard mine == turn, !Task.isCancelled, !made.isEmpty else { if mine == turn { if making, !Task.isCancelled { trouble += "it took too long"; left = true } else { drop() } }; print("EVENING none:", trouble); return false }
        start(); await withCheckedContinuation { over = $0 }; return true
    }
    /// The films of the evening that is over, for whoever goes on with them. `dark`: it ran to its very end.
    func take() -> (reels: [Reel], at: String?, dark: Bool) { let l = made, i = l.indices.contains(at) ? l[at] : l.last; made = []; plan = nil; left = making; return (l, i?.title.id, ended) }
    private var files: [Task<URL?, Never>] = []
    private var jobs: [() -> Void] = []   // what is being fetched and looked at
    private var ended = false, left = false   // left: the evening is over, and what gets ready now goes to the page
    /// Nobody wants it any more.
    func drop() { Loom.shared.end(); for j in jobs { j() }; jobs = []; turn += 1; left = false; prep?.cancel(); prep = nil; making = false; plan = nil; for r in made { r.close() }; made = [] }
    private static func line(_ s: String, _ most: Int) -> String { let w = s.replacingOccurrences(of: "\n", with: " ").split(separator: " "); return w.count > most ? "" : w.joined(separator: " ") }

    /// The first trailer that is a whole one. A film that comes back has it already; only the latest ones are kept.
    private static let shelf: URL = { let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("evenings", isDirectory: true); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }()
    nonisolated static func fetch(_ t: Title) async -> URL? {
        let m = FileManager.default, dir = await shelf, own = dir.appendingPathComponent(t.id.filter { $0.isLetter || $0.isNumber } + ".mp4"), old = m.fileExists(atPath: own.path) ? await lines(own) : 0
        if old >= 640 { try? m.setAttributes([.modificationDate: Date()], ofItemAtPath: own.path); return own }
        // How sharp each one is stands at its beginning, and how large it is, its server says
        let all = Array((await Trailers.links(t) ?? []).prefix(6)); var seen: [Offer] = []; await withTaskGroup(of: Offer.self) { g in for (i, u) in all.enumerated() { g.addTask { async let l = Splice.within(4) { await lines(u) }, b = Splice.within(4) { await bytes(u) }; return Offer(at: i, url: u, lines: (await l).flatMap { $0 > 0 ? $0 : nil }, bytes: (await b).flatMap { $0 > 0 ? $0 : nil }) } }; for await o in g { seen.append(o) } }
        seen.sort { ($0.place, $0.at) < ($1.place, $1.at) }
        for o in seen { let u = o.url; if old > 0, o.sharp <= old { return own }; guard !Task.isCancelled, let (f, a) = try? await URLSession.shared.download(from: u), (a as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { continue }; let to = dir.appendingPathComponent("new-\(UUID().uuidString).mp4"); guard (try? m.moveItem(at: f, to: to)) != nil else { continue }
            guard let d = try? await AVURLAsset(url: to).load(.duration).seconds, d > 40, d < 330 else { try? m.removeItem(at: to); continue }; try? m.removeItem(at: own); guard (try? m.moveItem(at: to, to: own)) != nil else { return to }
            let l = ((try? m.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "mp4" }.sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }; for x in l.dropFirst(16) { try? m.removeItem(at: x) }; return own }
        return old > 0 ? own : nil }
    /// A trailer as somebody offers it. Where nobody answered in time, its name says how sharp it is.
    private struct Offer: Sendable { let at: Int, url: URL, lines: Double?, bytes: Double?
        private static let most = 120.0   // megabytes
        var sharp: Double { let n = url.absoluteString.lowercased(); return lines ?? (n.contains("1080") ? 1080 : n.contains("480") || n.contains("360") ? 480 : 720) }
        /// The sharpest comes first. Only hundreds of megabytes for two minutes wait until there is nothing else that is sharp.
        var place: Double { let mb = (bytes ?? 50e6) / 1e6; if sharp < 640 { return 3180 - sharp / 100 }; if mb > Self.most { return 3000 + mb }; return mb < 16 ? 300 : sharp >= 1000 ? 100 : 200 } }
    nonisolated private static func bytes(_ u: URL) async -> Double { var r = URLRequest(url: u); r.httpMethod = "HEAD"; guard let (_, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200 else { return 0 }; return Double(a.expectedContentLength) }
    /// How many lines the picture has.
    nonisolated private static func lines(_ u: URL) async -> Double { guard let v = try? await AVURLAsset(url: u).loadTracks(withMediaType: .video).first, let z = try? await v.load(.naturalSize) else { return 0 }; return max(z.height, z.width * 9 / 16) }
    /// Everything it needs for its first second is there before it is asked to run.
    private static func warm(_ s: Projector.Show) async { for _ in 0..<100 where s.player.currentItem?.status != .readyToPlay { try? await Task.sleep(for: .milliseconds(20)) }; if s.player.currentItem?.status == .readyToPlay { _ = await s.player.preroll(atRate: 1) } }
    private static let quiet = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil   // a test is not heard

    // MARK: running
    private func start() {
        Loom.shared.end(); Making.shared.go(nil, ran: true); let s = made[0].show; ended = false; under = false; held = false; named = false; since = nil; Projector.shared.run(s); withAnimation(Motion.calm ? nil : .easeInOut(duration: 1.1)) { on = true }; play(s, 0, 0.45)
        clock = Task { [weak self] in while !Task.isCancelled { self?.tick(); try? await Task.sleep(for: .milliseconds(30)) } }
    }
    private func play(_ s: Projector.Show, _ from: Double, _ wait: Double) { if Self.quiet { let u = s.cut.sound, k = "/tmp/velvet-test-\(ProcessInfo.processInfo.processIdentifier)-\(u.lastPathComponent)"; try? FileManager.default.copyItem(at: u, to: URL(fileURLWithPath: k)); print(String(format: "EVENING plays %.3f %.3f %@", Date().timeIntervalSince1970 + wait, from, k)) }; s.player.volume = Self.quiet ? 0 : 1; s.player.setRate(1, time: CMTime(seconds: from, preferredTimescale: 600), atHostTime: CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: wait, preferredTimescale: 90000))) }
    private func tick() {
        guard on, !held, made.indices.contains(at) else { return }; if eager, made.count > at + 1 || !making { step(1); return }; let c = made[at].show.cut, t = made[at].show.player.currentTime().seconds, name = t > c.title + 1 && t < c.bridge - 0.9; if name != named { withAnimation(Motion.travel) { named = name } }
        if !under, made.count > at + 1 { let n = made[at + 1].show, left = c.end + n.cut.slip - t; if left < 0.8 { under = true; play(n, max(0, 0.15 - left), max(0.15, left)) } }   // the next film begins underneath this one
        guard t >= c.end - 0.04 else { return }
        if made.count > at + 1 { go(to: at + 1) } else if making { since = since ?? Date(); if !waits, -since!.timeIntervalSinceNow > 0.6 { withAnimation(Motion.travel) { waits = true } }; if -since!.timeIntervalSinceNow > 40 { ended = true; end() } } else { ended = true; end() }
    }
    private func go(to i: Int, fresh: Bool = false) { let n = made[i].show, runs = under && !fresh; at = i; under = false; since = nil; eager = false; if waits { withAnimation(Motion.travel) { waits = false } }; if named { withAnimation(Motion.travel) { named = false } }; Projector.shared.run(n); if !runs { play(n, 0, 0.12) } }

    // MARK: what you can do
    func hold() { guard on, made.indices.contains(at) else { return }; held.toggle(); stir(); let l = [made[at].show] + (under && made.count > at + 1 ? [made[at + 1].show] : []); if held { for s in l { s.player.pause() } } else { let h = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: 0.12, preferredTimescale: 90000)); for s in l { s.player.setRate(1, time: .invalid, atHostTime: h) } } }
    /// To the next film, or back. The one that runs goes out of focus first.
    func step(_ d: Int) { guard on, made.indices.contains(at) else { return }; stir(); let c = made[at].show.cut, t = made[at].show.player.currentTime().seconds, to = d > 0 ? at + 1 : t > 5 || at == 0 ? at : at - 1
        if to >= count || to >= made.count && !making { end(); return }; guard made.indices.contains(to) else { eager = true; return }; eager = false; held = false; let mine = turn, old = made[at].show, below = under && made.count > at + 1 ? made[at + 1].show : nil; under = true; Projector.shared.leave(); Self.fade(old, 0.45); if let below { Self.fade(below, 0.45) }; clock?.cancel()
        Task { try? await Task.sleep(for: .milliseconds(520)); guard mine == turn, on else { return }; go(to: to, fresh: true); clock = Task { [weak self] in while !Task.isCancelled { self?.tick(); try? await Task.sleep(for: .milliseconds(30)) } } } }
    /// This one it is.
    func choose() { guard let p = now else { return }; end(); Usher.shared.open?(p.title) }
    /// The evening is over, or somebody has seen enough. Its films stay for the page behind it.
    func end() {
        eager = false; clock?.cancel(); clock = nil; guard on else { return }; for r in made { Self.fade(r.show, ended ? 0.7 : 0.5, stop: false) }
        withAnimation(Motion.calm ? nil : .easeInOut(duration: 0.8)) { on = false; named = false; waits = false }; held = false; under = false; near = false; let o = over; over = nil; o?.resume() }
    private static func fade(_ s: Projector.Show, _ long: Double, stop: Bool = true) { Task { let v = s.player.volume; for i in 1...15 { try? await Task.sleep(for: .milliseconds(Int(long * 1000 / 15))); s.player.volume = v * Float(15 - i) / 15 }; if stop { s.player.pause() } } }
    /// Somebody moved. The controls come, and go again by themselves.
    func stir() { if !near { withAnimation(Motion.small) { near = true } }; rest?.cancel(); rest = Task { try? await Task.sleep(for: .seconds(2.4)); guard !Task.isCancelled, !held else { return }; withAnimation(Motion.travel) { near = false }
            #if !canImport(UIKit)
            if on { NSCursor.setHiddenUntilMouseMoves(true) }
            #endif
        } }
    /// True when the key was meant for the evening. Nothing else gets one while it runs.
    func key(_ code: UInt16) -> Bool { guard on else { return false }; switch code { case 49: hold(); case 123: step(-1); case 124: step(1); case 53: end(); case 36, 76: choose(); default: break }; return true }
}

/// The evening on the screen. It lies over everything, and the page behind it goes out of focus.
struct Curtain: View {
    @ObservedObject private var s = Screening.shared; let front: Bool, wide: Bool
    var body: some View {
        ZStack { if s.on { GeometryReader { g in ZStack(alignment: .topLeading) { Color.black; Veil(wide: wide || g.size.width > g.size.height); chosen(g.size); if s.waits { Text("The next film is almost ready").font(Fit.body.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.focus) }; if s.near { tools.transition(.opacity) } }.contentShape(Rectangle()).onTapGesture { s.stir() } }.ignoresSafeArea().transition(.opacity).accessibilityAddTraits(.isModal) } }
            .onChange(of: front) { _, f in if !f, s.on { s.end() } }.foregroundStyle(.white).environment(\.colorScheme, .dark)
            #if !canImport(UIKit)
            .onContinuousHover { if case .active = $0 { s.stir() } }
            #endif
    }
    /// Under the film's name: why it is for you, and the way to it.
    @ViewBuilder private func chosen(_ z: CGSize) -> some View { let wide = self.wide || z.width > z.height, mid = s.middle, left = wide && !mid, side: CGFloat = left ? max(48, z.width * 0.05) : 24, foot = mid ? z.height * 0.54 : z.height - (wide ? min(330, z.height * 0.40) : 330)
        if s.named, let p = s.now { VStack(alignment: left ? .leading : .center, spacing: 22) {
            Text(p.why).font(.system(size: wide ? 20 : 18, weight: .medium)).lineSpacing(3).multilineTextAlignment(left ? .leading : .center).shadow(color: .black.opacity(0.5), radius: 10)
            Button { s.choose() } label: { Text(p.title.type == "series" ? "Go to Show" : "Go to Film").modifier(White()) }.buttonStyle(Give())
        }.frame(maxWidth: 440, alignment: left ? .leading : .center).frame(maxWidth: left ? 440 : .infinity).padding(.horizontal, left ? 0 : 24).offset(x: left ? side : 0, y: foot + 28).transition(.focus) } }
    /// The top of a phone's screen belongs to its camera.
    private static var notch: CGFloat {
        #if canImport(UIKit)
        max(0, ((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 0) - 12)
        #else
        0
        #endif
    }
    private var tools: some View {
        ZStack { Button { s.end() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 40, height: 40).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Back to the Conversation (Esc)").accessibilityLabel("Back to the conversation").padding(18).padding(.top, Self.notch).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            HStack(spacing: 4) { button("backward.end.fill", "Previous Film") { s.step(-1) }; button(s.held ? "play.fill" : "pause.fill", s.held ? "Continue" : "Pause") { s.hold() }; button("forward.end.fill", "Next Film") { s.step(1) }
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in let q = s.share; HStack(spacing: 6) { ForEach(0..<s.count, id: \.self) { i in Capsule().fill(.white.opacity(0.28)).frame(width: 44, height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 44 * (i < s.at ? 1 : i == s.at ? q : 0), height: 4) }.clipShape(Capsule()) } } }.padding(.leading, 8).padding(.trailing, 14)
            }.padding(.leading, 6).frame(height: 48).modifier(Smoke(shape: Capsule())).overlay(alignment: .top) { if let p = s.now { Whence(id: p.id).fixedSize().offset(y: -46) } }.padding(.bottom, wide ? 30 : 44).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom) }
    }
    private func button(_ i: String, _ n: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: i).font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 40, height: 40).contentShape(Circle()) }.buttonStyle(Press()).help(n).accessibilityLabel(n) }
}

/// The wall the projector throws its picture at.
struct Veil { let wide: Bool; var live = true; @MainActor fileprivate func tell() { Projector.shared.aim(wide: wide, inset: 0) }
    @MainActor fileprivate static func dress(_ l: CAMetalLayer) { l.device = Reverie.device; l.pixelFormat = .bgra8Unorm_srgb; l.colorspace = CGColorSpace(name: CGColorSpace.sRGB); l.isOpaque = true; l.framebufferOnly = true; l.maximumDrawableCount = 3; l.backgroundColor = CGColor(gray: 0, alpha: 1) }
    @MainActor fileprivate static func fit(_ l: CAMetalLayer, _ s: CGSize, _ k: CGFloat) { guard s.width > 1, s.height > 1 else { return }; CATransaction.begin(); CATransaction.setDisableActions(true); l.contentsScale = k; let d = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded()); if l.drawableSize != d { l.drawableSize = d }; CATransaction.commit(); if Projector.shared.has(l) { Projector.shared.fit(s, k) } } }
#if canImport(UIKit)
extension Veil: UIViewRepresentable {
    final class Sheet: UIView { override static var layerClass: AnyClass { CAMetalLayer.self }; var metal: CAMetalLayer { layer as! CAMetalLayer }
        var live = true { didSet { if live, window != nil, !Projector.shared.has(metal) { Projector.shared.attach(metal); setNeedsLayout() } } }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; Veil.dress(metal) }; required init?(coder: NSCoder) { nil }
        override func layoutSubviews() { super.layoutSubviews(); Veil.fit(metal, bounds.size, min(2, window?.screen.scale ?? 2)) }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { if live { Projector.shared.attach(metal); setNeedsLayout() } } else { Projector.shared.detach(metal) } } }
    func makeUIView(context: Context) -> Sheet { tell(); let v = Sheet(frame: .zero); v.live = live; return v }
    func updateUIView(_ v: Sheet, context: Context) { if live { tell() }; if v.live != live { v.live = live } }
}
#else
extension Veil: NSViewRepresentable {
    final class Sheet: NSView { private let metal = CAMetalLayer(); var live = true { didSet { if live, window != nil, !Projector.shared.has(metal) { Projector.shared.attach(metal); size() } } }
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; Veil.dress(metal) }; required init?(coder: NSCoder) { nil }
        override func makeBackingLayer() -> CALayer { metal }; override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); size() }; override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); size() }
        private func size() { Veil.fit(metal, bounds.size, window?.backingScaleFactor ?? 2) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { if live { Projector.shared.attach(metal); size() } } else { Projector.shared.detach(metal) } } }
    func makeNSView(context: Context) -> Sheet { tell(); let v = Sheet(frame: .zero); v.live = live; return v }
    func updateNSView(_ v: Sheet, context: Context) { if live { tell() }; if v.live != live { v.live = live } }
}
#endif
