import SwiftUI

/// One sitting with a film: what it was, when, which parts ran, and the exact place it stopped. Each has its own small file, so noting a place never rewrites the rest.
struct Visit: Codable, Identifiable {
    var id = UUID(); var title: Title, episode: Episode?, last: Last   // last knows how to start exactly this version again
    var began = Date(), ended = Date(), at = 0.0, long = 0.0, parts: [[Double]] = []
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
    @Published private(set) var visits: [Visit] = [] { didSet { let c = Calendar.current; days = Dictionary(grouping: visits) { c.startOfDay(for: $0.ended) }.map { Day(id: $0.key, visits: $0.value) }.sorted { $0.id > $1.id } } }   // newest first
    @Published private(set) var days: [Day] = []
    @Published var asking = false   // really clear everything?
    private var now: Visit?, who: (title: Title, episode: Episode?)?, written = Date.distantPast; private weak var kept: CGImage?
    private static let test = ProcessInfo.processInfo.environment["TEST_HISTORY"], off = test == nil && ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private static let room = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/history")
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
    @MainActor func begin(_ t: Title, _ e: Episode?) { end(); who = (t, e) }
    /// Called about every two seconds while a film runs.
    @MainActor func mark(_ l: Last, long: Double, picture: CGImage?) {
        guard !Self.off, keeps, long > 0 else { return }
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
    @MainActor func clear() { let all = visits; withAnimation(Motion.travel) { visits = [] }; Self.desk.async { for v in all { for u in [Self.page(v.id), Self.scene(v.id)] { try? FileManager.default.removeItem(at: u) } } } }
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

/// History as one big picture and a plain list. The film under the pointer is the one in focus behind it. Every line is a whole film: bright where it ran, and it ends where you left.
struct Past: View {
    @ObservedObject var d: Diary; let size: CGSize, side: CGFloat, play: (Visit, Double) -> Void, show: (Title) -> Void; @StateObject private var f = Focus(); @ObservedObject private var hand = Past.hand
    final class Which: ObservableObject { @Published var id: UUID? }; static let hand = Which()
    private var now: Visit? { d.visits.first { $0.id == hand.id } ?? d.visits.first }
    var body: some View {
        let page = size.width - side - 2 * Flow.side, wide = min(450, page), pic = CGSize(width: max(700, (size.width - side) * 0.86), height: max(700, (size.width - side) * 0.86) * 9 / 16)
        ZStack(alignment: .topLeading) {
            Color.black
            if let s = f.shot { Image(decorative: s.picture, scale: 2).resizable().scaledToFill().frame(width: pic.width, height: pic.height).clipped().blur(radius: f.near ? 0 : 44, opaque: true)
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0.16), .init(color: .black, location: 0.86)], startPoint: .leading, endPoint: .trailing).mask { LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) } }
                .offset(x: size.width - pic.width).allowsHitTesting(false).accessibilityHidden(true) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if d.visits.isEmpty { Text("Films you play appear here, with the exact place you stopped.").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)).padding(.top, 8) }
                    ForEach(d.days) { day in
                        HStack(alignment: .firstTextBaseline, spacing: 10) { Text(day.name).font(.system(size: 15, weight: .semibold)); Text(Self.words(day.seen)).font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.6)) }.frame(height: day.id == d.days.first?.id ? 24 : 62, alignment: .bottomLeading).padding(.bottom, 4).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                        ForEach(day.visits) { v in Sitting(v: v, wide: wide, on: now?.id == v.id, play: { v.done ? show(v.title) : play(v, v.at) })
                            .onHover { if $0 { withAnimation(Motion.reach) { hand.id = v.id } } }
                            .contextMenu {
                                if !v.done { Button("Continue at \(clock(v.at))") { play(v, v.at) } }
                                Button("Play from the Beginning") { play(v, 0) }; Button(v.title.type == "series" ? "Show Series" : "Show Film") { show(v.title) }; Divider(); Button("Remove from History") { d.remove(v) } }
                            .transition(.offset(x: -size.width)) }
                    }
                    if !d.visits.isEmpty { Button("Clear History…") { d.asking = true }.buttonStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.6)).padding(.top, 34) }
                }.padding(.leading, side + Flow.side).padding(.trailing, Flow.side).frame(maxWidth: .infinity, alignment: .leading)
            }.contentMargins(.top, max(64, size.height * 0.15 - 12), for: .scrollContent).contentMargins(.bottom, 40, for: .scrollContent)
        }.frame(width: size.width, height: size.height).clipped()
            .onChange(of: now?.id, initial: true) { a, b in f.look(now.map { [$0.title.background, Diary.scene($0)] } ?? [], px: 1600, after: a == b ? 0 : 90) }
            .confirmationDialog("Clear your whole history?", isPresented: $d.asking) { Button("Clear History", role: .destructive) { d.clear() } } message: { Text("Every film, place and time is removed from this Mac. This can't be undone.") }
    }
    static func words(_ s: Double) -> String { let m = Int((s / 60).rounded()); return m < 1 ? "less than a minute" : m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
}

/// One sitting: what, when, and the film as a line. The one in hand stands nearer than the others.
struct Sitting: View {
    let v: Visit, wide: CGFloat, on: Bool, play: () -> Void
    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) { Text(v.headline).font(.system(size: 22, weight: .bold)).lineLimit(1); Spacer(minLength: 12); Text(v.ended.formatted(date: .omitted, time: .shortened)).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.75)).fixedSize() }
                if v.episode != nil { Text(v.small).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).padding(.top, 1) }
                Line(v: v, wide: wide, bright: on).padding(.top, 11)
                HStack(spacing: 8) { if !v.done { Image(systemName: "play.fill").font(.system(size: 12)) }; Text(v.done ? "Watched" : "Continue at \(clock(v.at))"); if !v.done { Text("\(Past.words(v.long - v.at)) left").foregroundStyle(.white.opacity(0.7)) }; Spacer(minLength: 0) }.font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .frame(height: 20, alignment: .bottom).padding(.top, 8).frame(height: on ? 30 : 0, alignment: .top).clipped()   // the line in hand makes room for what you can do with it
            }.shadow(color: .black.opacity(0.45), radius: 7).padding(.vertical, 13).frame(width: wide, alignment: .leading).contentShape(Rectangle()).scaleEffect(on ? 1 : 0.9, anchor: .leading).opacity(on ? 1 : 0.72)
        }.buttonStyle(Press(deep: 0.985))
            .accessibilityLabel("\(v.headline), \(v.small.isEmpty ? "" : v.small + ", ")\(v.done ? "watched" : "stopped at \(clock(v.at))"), \(v.ended.formatted(date: .abbreviated, time: .shortened))")
    }
}
