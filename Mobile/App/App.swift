import SwiftUI

@main struct VelvetMobile: App {
    @UIApplicationDelegateAdaptor(Turn.self) private var turn
    @StateObject private var house = House(); @StateObject private var finder = Finder(); @StateObject private var theatre = Theatre()
    @Environment(\.scenePhase) private var phase
    init() { Load.watch(); Lean.setup(); _ = Lamp.shared; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Depth.shared.wake() } }
    var body: some Scene {
        WindowGroup {
            first.environmentObject(house).environmentObject(finder).environmentObject(theatre)
                .preferredColorScheme(.dark).tint(.white).task { Soon.begin(theatre, finder); Task { await Soon.test(theatre, finder) }; await house.start() }.onChange(of: phase) { _, p in if p == .active { Errand.shared.look() }; if p == .background { Task.detached { vault_flush() } } }
        }
    }
}

private extension VelvetMobile {
    @ViewBuilder var first: some View {
        #if targetEnvironment(macCatalyst)
        if Bench.e["RANGE"] != nil { RangeTest() } else { Bed() }
        #else
        if Bench.e["RANGE"] != nil { RangeTest() } else if Bench.e["FILM"] != nil { Bed() } else { Root() }
        #endif
    }
}

/// The three places of the app; account and settings are behind the button at the top right. The system draws the bar: at the bottom on iPhone, at the top on iPad, where it opens into a sidebar.
struct Root: View {
    enum Place: String { case home, ask, library, search, account, settings }
    @EnvironmentObject private var theatre: Theatre; @EnvironmentObject private var house: House; @ObservedObject private var usher = Usher.shared
    @Environment(\.horizontalSizeClass) private var width; @Environment(\.scenePhase) private var phase
    @Own private var place = Place(rawValue: (ProcessInfo.processInfo.environment["PLACE"] ?? "").replacingOccurrences(of: "history", with: "library")) ?? .home
    var body: some View {
        Group { if width == .regular {
            #if targetEnvironment(macCatalyst)
            still
            #else
            // The iPad's own: a sidebar that folds up into the bar at the top and comes back, as in Apple's TV app
            TabView(selection: $place) {
                Tab("Search", systemImage: "magnifyingglass", value: Place.search) { Floor { SearchView() }.modifier(Beside()) }
                Tab("Home", systemImage: "house", value: Place.home) { Floor { HomeView() }.modifier(Beside()) }
                Tab("Ask Velvet", systemImage: "sparkles.tv", value: Place.ask) { Floor { AskView() }.modifier(Beside()).environment(\.lounge, true) }
                Tab("Library", systemImage: "square.stack", value: Place.library) { Floor { LibraryView(search: { place = .search }) }.modifier(Beside()) }
            }.tabViewStyle(.sidebarAdaptable).defaultAdaptableTabBarPlacement(Bench.e["SEE"].map { $0 == "side" ? .sidebar : .tabBar } ?? .automatic).tabViewSidebarBottomBar { You { w in place = .home; house.way = w } }.tint(Shade.sign)
            #endif
        } else { TabView(selection: $place) {
            Tab("Home", systemImage: "house.fill", value: Place.home) { Floor { HomeView() } }
            Tab("Ask", systemImage: "sparkles.tv.fill", value: Place.ask) { Floor { AskView() }.environment(\.lounge, true) }
            Tab("Library", systemImage: "square.stack.fill", value: Place.library) { Floor { LibraryView(search: { place = .search }) } }
            Tab(value: Place.search, role: .search) { Floor { SearchView() } }
        }.tint(Shade.sign) } }
        .onChange(of: usher.called) { place = .ask }.modifier(Showtime(front: place == .ask && phase != .background && theatre.show == nil && theatre.visit == nil, wide: width == .regular))
        .tabBarMinimizeBehavior(.onScrollDown)   // scrolling down leaves the picture the room, scrolling up brings the dock back
        .modifier(Shelfed { j in theatre.goOn(j.visit) }).fullScreenCover(item: $theatre.show) { PlayerView(show: $0, theatre: theatre) }
    }
    /// The preview on the Mac has no such sidebar, so there it is drawn.
    private var still: some View { HStack(spacing: 0) { Sidebar(place: $place)
            TabView(selection: $place) {
                Tab(value: Place.home) { Floor { HomeView() }.toolbarVisibility(.hidden, for: .tabBar) }
                Tab(value: Place.ask) { Floor { AskView() }.environment(\.lounge, true).toolbarVisibility(.hidden, for: .tabBar) }
                Tab(value: Place.library) { Floor { LibraryView(search: { place = .search }) }.toolbarVisibility(.hidden, for: .tabBar) }
                Tab(value: Place.search) { Floor { SearchView() }.toolbarVisibility(.hidden, for: .tabBar) }
                Tab(value: Place.account) { Floor { AccountView() }.toolbarVisibility(.hidden, for: .tabBar) }
                Tab(value: Place.settings) { Floor { SettingsView() }.toolbarVisibility(.hidden, for: .tabBar) }
            }.tabViewStyle(.tabBarOnly) }.background(.black).environment(\.beside, true) }
}
/// Tells a page whether the sidebar is open beside it. Folded up, the account is on the page itself.
private struct Beside: ViewModifier { @Environment(\.tabBarPlacement) private var spot; func body(content: Content) -> some View { content.environment(\.beside, spot == .sidebar) } }
/// You, at the foot of the sidebar.
private struct You: View { var on = false; let go: (Me.Way) -> Void; @AppStorage("name") private var name = ""
    var body: some View { Menu { Button("Account", systemImage: "person.crop.circle") { go(.account) }; Button("Settings", systemImage: "gearshape") { go(.settings) } } label: {
        HStack(spacing: 11) { Image(uiImage: Me.drawn(name, 34)).renderingMode(.original); VStack(alignment: .leading, spacing: 1) { Text(name.isEmpty ? "Account" : name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1); Text("Account and Settings").font(.caption).foregroundStyle(.white.opacity(0.45)) }; Spacer(minLength: 0) }.padding(.horizontal, 12).frame(height: 54).background(.white.opacity(on ? 0.12 : 0), in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain) } }
private struct BesideKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { /// The sidebar stands beside the page, with the account in it.
    var beside: Bool { get { self[BesideKey.self] } set { self[BesideKey.self] = newValue } } }

/// The places at the left of an iPad, in the measures of Apple's TV app: one tall surface from edge to edge that takes on a little of the light of the film beside it.
private struct Sidebar: View {
    @Binding var place: Root.Place; @EnvironmentObject private var house: House; @StateObject private var glow = ImageBox()
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Search", "magnifyingglass", .search); row("Home", "house", .home); row("Ask Velvet", "sparkles.tv", .ask); row("Library", "square.stack", .library)
            Spacer(minLength: 20)
            You(on: place == .account || place == .settings) { place = $0 == .account ? .account : .settings }
        }.padding(.horizontal, 20).padding(.top, 62).padding(.bottom, 14).frame(width: 272).frame(maxHeight: .infinity)
            .background { ZStack { Color(red: 0.105, green: 0.118, blue: 0.130)
                if let i = glow.image { Image(decorative: i, scale: 1).resizable().blur(radius: 60, opaque: true).saturation(1.3).opacity(place == .home ? 0.34 : 0).mask { LinearGradient(colors: [.black.opacity(0.15), .black], startPoint: .leading, endPoint: .trailing) }.transition(.opacity) } }
                .clipped().animation(.easeInOut(duration: 0.8), value: house.tone).animation(.easeInOut(duration: 0.4), value: place).ignoresSafeArea().accessibilityHidden(true) }
            .task(id: house.tone) { await glow.load(house.tone, 96, clear: false) }.sensoryFeedback(.selection, trigger: place)
    }
    private func row(_ t: String, _ icon: String, _ p: Root.Place) -> some View { Button { place = p } label: {
        HStack(spacing: 13) { Image(systemName: icon).font(.system(size: 20, weight: .regular)).foregroundStyle(Shade.sign).frame(width: 30); Text(t).font(.body).foregroundStyle(.white); Spacer(minLength: 0) }.padding(.horizontal, 14).frame(height: 44).background(.white.opacity(place == p ? 0.12 : 0), in: Capsule()).contentShape(Capsule()) }.buttonStyle(Touch()).accessibilityAddTraits(place == p ? .isSelected : []) }
}

/// Which film was opened, and out of which picture, so that it can grow out of it and go back into it.
struct Door: Hashable { let title: Title, from: String; var play = false }
private struct SpaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues { var space: Namespace.ID? { get { self[SpaceKey.self] } set { self[SpaceKey.self] = newValue } } }

/// A place with films in it: every one of them opens its page.
struct Floor<Content: View>: View {
    @Namespace private var space; @ViewBuilder let content: Content; @EnvironmentObject private var theatre: Theatre; @Own private var guest: Guest?; @Own private var here = false
    /// A film asked for out of the player.
    struct Guest: Hashable { let title: Title }
    var body: some View {
        NavigationStack {
            content.navigationDestination(for: Door.self) { d in TitleView(title: d.title, play: d.play).navigationTransition(.zoom(sourceID: d.from, in: space)).environment(\.space, space) }
                .navigationDestination(item: $guest) { TitleView(title: $0.title).environment(\.space, space) }.onAppear { here = true }.onDisappear { here = false }.onChange(of: theatre.visit) { _, t in if here, let t { guest = Guest(title: t); theatre.visit = nil } }
        }.environment(\.space, space).tint(.white)
    }
}
/// A picture that opens its film.
struct Way<Label: View>: View {
    let title: Title, from: String; var round: CGFloat = Look.round, play = false; @ViewBuilder let label: Label; @Environment(\.space) private var space
    var body: some View {
        let id = from + "/" + title.id
        NavigationLink(value: Door(title: title, from: id, play: play)) { if let space, !play { label.matchedTransitionSource(id: id, in: space) { $0.clipShape(RoundedRectangle(cornerRadius: round, style: .continuous)) } } else { label } }
            .buttonStyle(Touch()).accessibilityLabel(play ? "Play \(title.name)" : title.name).contextMenu { Keep(title: title) }
    }
}

/// What Home shows. The choice of films is made by the same code as on the Mac.
@MainActor final class House: ObservableObject {
    @Published private(set) var rows: [Row] = []; @Published private(set) var lead: [Title] = []; @Published private(set) var problem = false; @Published var way: Me.Way?; @Published var tone: String?   // the picture whose light falls on the sidebar
    func start() async {
        guard rows.isEmpty else { return }; problem = false; let r = await Shelves.rows(Diary.shared.visits)
        guard !r.rows.isEmpty else { problem = true; return }; withAnimation(Motion.travel) { rows = r.rows; lead = r.lead }
    }
}

enum Page { static func long(_ s: String) -> String { guard let m = Int(s.prefix { $0.isNumber }), m > 0, !s.contains("h") else { return s }; return m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" } }
