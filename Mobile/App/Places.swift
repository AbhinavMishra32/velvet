import SwiftUI

/// Search opens with something to look at, and understands kinds, years and people as on the Mac.
struct SearchView: View {
    @EnvironmentObject private var house: House; @Environment(\.horizontalSizeClass) private var width
    @Own private var text = ProcessInfo.processInfo.environment["QUERY"] ?? ""; @Own private var found: [Title] = []; @Own private var asked = ""; @Own private var failed = false
    private static let kinds = ["Action", "Comedy", "Thriller", "Horror", "Sci-Fi", "Animation", "Romance", "Crime", "Documentary", "Family", "Fantasy", "Mystery"]
    private var wide: Bool { width == .regular }
    /// Search on the keyboard, on more than a name: Velvet is asked.
    private func ask() { let q = text.trimmingCharacters(in: .whitespaces); guard q.count > 1, Usher.wish(q) || found.isEmpty else { return }; Usher.shared.fresh(); Usher.shared.call(about: nil, q) }
    var body: some View {
        ScrollView {
            if Usher.wish(text) { Said(text: text, ask: ask).padding(.horizontal, Look.side(wide)).padding(.top, 8).padding(.bottom, 16).transition(.focus) }
            if text.trimmingCharacters(in: .whitespaces).count < 2 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 150 : 104), spacing: 12)], spacing: 12) { ForEach(faces, id: \.0) { k, t in Button { text = k } label: { Tile(name: k, title: t) }.buttonStyle(Touch()) } }.padding(.horizontal, Look.side(wide)).padding(.top, 8).padding(.bottom, 30)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 150 : 104), spacing: 12, alignment: .top)], spacing: 14) { ForEach(found) { t in Way(title: t, from: "search") { Art(url: t.poster2, px: 520).aspectRatio(2 / 3, contentMode: .fit).clipShape(.rect(cornerRadius: Look.round, style: .continuous)).overlay { Look.hair(Look.round) } } } }.padding(.horizontal, Look.side(wide))
            }
        }.scrollDismissesKeyboard(.immediately).background(.black).navigationTitle("Search").toolbar { ToolbarItem(placement: .topBarTrailing) { Me(size: 34) }.sharedBackgroundVisibility(.hidden) }.searchable(text: $text, prompt: "Films, People, or a Mood").onSubmit(of: .search, ask)
            .overlay { if text.count > 1, found.isEmpty, !Usher.wish(text) { if failed { ContentUnavailableView("No Connection", systemImage: "wifi.slash", description: Text("Check your internet connection.")) } else if asked == text { ContentUnavailableView.search(text: text) } else { ProgressView() } } }
            .task(id: text) { let q = text.trimmingCharacters(in: .whitespaces); guard q.count > 1 else { found = []; return }; try? await Task.sleep(for: .milliseconds(220)); guard !Task.isCancelled else { return }
                do { let r = try await Shelves.search(q); guard !Task.isCancelled else { return }; var s = Set<String>(); withAnimation(Motion.small) { found = r.filter { s.insert($0.id).inserted } }; failed = false } catch { if Task.isCancelled { return }; failed = true; found = [] }; asked = text }
    }
    /// A film for each kind, none of them twice.
    private var faces: [(String, Title?)] { let all = house.rows.flatMap(\.titles); var used = Set<String>(); return Self.kinds.map { k in let t = all.first { ($0.genres ?? []).first == k && !used.contains($0.id) } ?? all.first { ($0.genres ?? []).contains(k) && !used.contains($0.id) }; if let t { used.insert(t.id) }; return (k, t) } }
}

/// A kind of film as a small poster in two colours of its own: one for its light, one for its shadows.
private struct Tile: View { let name: String, title: Title?
    private static let inks: [String: (Color, Color)] = { func c(_ h: Int) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
        return ["Action": (c(0xFFC46B), c(0x8A1C00)), "Comedy": (c(0x7DF5E1), c(0x064A3A)), "Thriller": (c(0x9FD0FF), c(0x06214F)), "Horror": (c(0xFF9A4D), c(0x3D0500)), "Sci-Fi": (c(0xB7A2FF), c(0x1B0B63)), "Animation": (c(0xFFB3D9), c(0x7A0B58)), "Romance": (c(0xFFC2C9), c(0x7D0A2A)), "Crime": (c(0xE8D7A8), c(0x33240A)), "Documentary": (c(0xD2F06E), c(0x24420A)), "Family": (c(0xFFE08A), c(0x8A3A00)), "Fantasy": (c(0x8FF0C4), c(0x0B3A5C)), "Mystery": (c(0xC9B8F5), c(0x2A0F45))] }()
    var body: some View { let (light, dark) = Self.inks[name] ?? (.white, .black)
        ZStack(alignment: .bottomLeading) {
            Color.clear.overlay { Deep(url: title?.art, px: 700, live: false).grayscale(1).contrast(1.12).colorMultiply(light).overlay { dark.blendMode(.lighten) }.compositingGroup() }
            Look.ease(dark.opacity(0.9)).frame(maxHeight: 90)
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).minimumScaleFactor(0.8).lineLimit(1).padding(11)
        }.aspectRatio(2 / 3, contentMode: .fit).clipShape(.rect(cornerRadius: Look.card, style: .continuous)).overlay { Look.hair(Look.card) }.contentShape(Rectangle()) }
}

/// Everything you watched, evening by evening.
struct HistoryView: View {
    let search: () -> Void; @ObservedObject private var diary = Diary.shared; @EnvironmentObject private var theatre: Theatre; @Environment(\.horizontalSizeClass) private var width
    var body: some View { let wide = width == .regular
        LazyVStack(alignment: .leading, spacing: 30) { ForEach(diary.days) { d in
            VStack(alignment: .leading, spacing: 12) { Head(text: d.name, small: Page.long("\(max(1, Int(d.seen / 60)))"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 260 : 300), spacing: 16)], spacing: 18) { ForEach(d.visits) { v in Button { theatre.goOn(v) } label: { VStack(alignment: .leading, spacing: 8) { Still(visit: v).aspectRatio(16 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 16, style: .continuous)).overlay(alignment: .topTrailing) { LaterSign(id: v.last.key, visit: v, size: 20).shadow(color: .black.opacity(0.5), radius: 4).padding(12) }; Text(v.headline).font(.headline); if !v.small.isEmpty { Text(v.small).font(.subheadline).foregroundStyle(.secondary) } } }.buttonStyle(Touch()).contextMenu { LaterMenu(v: v); Button("Remove from History", systemImage: "trash", role: .destructive) { diary.remove(v) } } } } } } }
        .overlay { if diary.visits.isEmpty { ContentUnavailableView { Label("Nothing Watched Yet", systemImage: "clock") } description: { Text("Films and episodes appear here with the place you left them.") } actions: { Button(action: search) { Text("Find Something to Watch").font(.headline).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 48).background(.white, in: Capsule()) }.buttonStyle(Touch()) }.padding(.top, 420) } }
    }
}

/// The plus beside Play. It becomes a tick, and the film is in the library.
struct Plus: View {
    let title: Title; var size: CGFloat = 50; @ObservedObject private var l = Library.shared
    var body: some View { let on = l.has(title)
        Button { l.toggle(title) } label: { Image(systemName: on ? "checkmark" : "plus").font(.title3.weight(.semibold)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)).frame(width: size, height: size).background(.white.opacity(0.2), in: Circle()).contentShape(Circle()) }
            .buttonStyle(Touch()).sensoryFeedback(trigger: on) { _, n in n ? .success : .selection }.accessibilityLabel(on ? "Remove from Library" : "Add to Library")
    }
}
/// The same in a menu.
struct Keep: View { let title: Title; @ObservedObject private var l = Library.shared
    var body: some View { let on = l.has(title); Button(on ? "Remove from Library" : "Add to Library", systemImage: on ? "minus.circle" : "plus") { l.toggle(title) } } }

/// What you put aside, and what you have watched.
struct LibraryView: View {
    enum Side: String, CaseIterable { case saved = "Saved", history = "History" }
    let search: () -> Void; @ObservedObject private var l = Library.shared; @Environment(\.horizontalSizeClass) private var width
    @Own private var side = ProcessInfo.processInfo.environment["PLACE"] == "history" ? Side.history : .saved
    var body: some View { let wide = width == .regular
        ScrollView { VStack(spacing: 22) {
            Picker("Show", selection: $side) { ForEach(Side.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 420)
            if side == .history { HistoryView(search: search).transition(.opacity) }
            else if l.titles.isEmpty { ContentUnavailableView { Label("Your Library Is Empty", systemImage: "square.stack") } description: { Text("Tap the plus on a film or series to keep it here.") } actions: { Button(action: search) { Text("Find Something to Watch").font(.headline).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 48).background(.white, in: Capsule()) }.buttonStyle(Touch()) }.padding(.top, 90) }
            else { LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 150 : 104), spacing: 12)], spacing: 12) { ForEach(l.titles) { t in Way(title: t, from: "library") { Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay { Art(url: t.poster2, px: 520) }.clipShape(.rect(cornerRadius: Look.round, style: .continuous)).overlay { Look.hair(Look.round) } }.transition(.opacity) } }.transition(.opacity) }
        }.padding(.horizontal, Look.side(wide)).padding(.top, 6).padding(.bottom, 40).animation(.easeInOut(duration: 0.25), value: side) }
        .background(.black).navigationTitle("Library").toolbar { ToolbarItem(placement: .topBarTrailing) { Me(size: 34) }.sharedBackgroundVisibility(.hidden) }
    }
}
