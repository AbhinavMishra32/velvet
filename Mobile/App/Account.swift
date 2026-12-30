import SwiftUI

/// You, at the top right of every main page: a small menu that leads to your account and to the settings.
struct Me: View {
    enum Way: String, Identifiable { case account = "Account", settings = "Settings"; var id: String { rawValue } }
    var size: CGFloat = 44; @AppStorage("name") private var name = ""; @Own private var way: Way?; @Environment(\.beside) private var beside
    @EnvironmentObject private var house: House
    /// Beside an open sidebar only the way to the pages stays here; the button itself is in the sidebar.
    var body: some View { ZStack { if beside { Color.clear.frame(width: 0, height: 0) } else { button } }.navigationDestination(item: $way) { w in switch w { case .account: AccountView(); case .settings: SettingsView() } }.onChange(of: house.way) { _, w in if let w { way = w; house.way = nil } } }
    private var button: some View {
        Menu { Button("Account", systemImage: "person.crop.circle") { way = .account }; Button("Settings", systemImage: "gearshape") { way = .settings } } label: { Image(uiImage: Self.drawn(name, size)).renderingMode(.original) }
            .buttonStyle(.plain).accessibilityLabel("Account")
            .onAppear { if let p = Bench.e["PLACE"], let w = Way(rawValue: p.capitalized), !Self.gone { Self.gone = true; way = w } }
    }
    private static var gone = false
    /// As a picture, because a toolbar would repaint it in one colour.
    static func drawn(_ n: String, _ s: CGFloat) -> UIImage { let r = ImageRenderer(content: Face(name: n, size: s)); r.scale = 3; return (r.uiImage ?? UIImage()).withRenderingMode(.alwaysOriginal) }
}
/// The first letters of your name, or a figure while there is none.
struct Face: View { let name: String, size: CGFloat
    private var short: String { name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined().uppercased() }
    var body: some View { ZStack { Circle().fill(LinearGradient(colors: [Color(red: 0.62, green: 0.09, blue: 0.13), Color(red: 0.24, green: 0.02, blue: 0.06)], startPoint: .top, endPoint: .bottom)); if short.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.42)) } else { Text(short).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)) } }.foregroundStyle(.white).frame(width: size, height: size).overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.8) }.contentShape(Circle()) }
}
/// Your name and what you have watched. All of it stays on this device.
struct AccountView: View {
    @AppStorage("name") private var name = ""; @ObservedObject private var diary = Diary.shared; @ObservedObject private var library = Library.shared; @Environment(\.horizontalSizeClass) private var width; @FocusState private var typing: Bool
    var body: some View { let wide = width == .regular, hours = diary.visits.reduce(0) { $0 + $1.seen } / 3600
        ScrollView { VStack(spacing: 34) {
            VStack(spacing: 16) { Face(name: name, size: 104)
                TextField("", text: $name, prompt: Text("Your Name").foregroundStyle(.white.opacity(0.5))).font(.title.weight(.bold)).multilineTextAlignment(.center).textContentType(.name).submitLabel(.done).focused($typing).frame(minHeight: 44) }
            HStack(alignment: .top, spacing: 0) { fact(Set(diary.visits.map(\.title.id)).count.formatted(), "Watched"); fact(hours < 10 ? hours.formatted(.number.precision(.fractionLength(1))) : Int(hours).formatted(), "Hours"); fact(library.titles.count.formatted(), "In Library") }
            Text("Your name, history and library are kept on this device only.").font(.footnote).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
        }.frame(maxWidth: 480).padding(.horizontal, Look.side(wide)).padding(.top, 30).frame(maxWidth: .infinity) }
            .scrollDismissesKeyboard(.interactively).background(.black).navigationTitle("Account").navigationBarTitleDisplayMode(.inline)
    }
    private func fact(_ n: String, _ s: String) -> some View { VStack(spacing: 3) { Text(n).font(.title.weight(.bold).monospacedDigit()); Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.6)) }.frame(maxWidth: .infinity).accessibilityElement(children: .combine) }
}
