import SwiftUI

/// The words of a film: its name, what it is, its story and its facts. There is only one set of them. At the top of Home, on a card and on its page they are the same lines in the same order, so from one to the other they travel, and nothing is ever swapped for something that looks like it.
struct Lines: View {
    @ObservedObject private var ask = Ask.shared
    let title: Title, tile: Tile?; var label = "", name = Lines.name, lines = 3, bare = false, page = false, small = false, told = false, shut = false, news: Premiere? = nil   // news: a new episode speaks for itself. shut: on a card in its row only the name and what it is are to be seen
    @Environment(\.guide) private var guide; @Environment(\.specs) private var specs; @Environment(\.honour) private var honour; @Environment(\.age) private var age; @Environment(\.ratings) private var ratings
    static let name = CGSize(width: 430, height: 132), wide: CGFloat = 390
    /// How far the words and the buttons under them go down together when a film starts. `lift` is how high they stand, so nothing of them is ever left at the foot of the window.
    static func leave(_ lift: CGFloat) -> CGFloat { lift + 460 }
    /// From the foot of its name down to the last line.
    static func below(_ t: Title) -> CGFloat { (t.description ?? t.story ?? "").isEmpty ? 52 : 60 + Plot.high(t.description ?? t.story ?? "", 2) }
    static let first = Color.white.opacity(0.875), second = Color.white.opacity(0.79)            // the two whites of Apple's TV app, measured. Only a film's name is quite white
    private static let none = Guide()
    /// Every name is equally large to the eye: a wide one is low, an emblem is high. It takes exactly the room it needs, so the lines above it are always the same step away.
    static func fit(_ t: Title, _ logo: CGImage?, _ box: CGSize, _ font: CGFloat) -> CGSize {
        if let l = logo { let r = CGFloat(l.width) / CGFloat(max(1, l.height)), h = min(box.height, box.width / r, (box.width * box.height * 0.54 / r).squareRoot()); return CGSize(width: (h * r).rounded(), height: h.rounded()) }
        let f = NSFont.systemFont(ofSize: font, weight: .bold), line = ceil(f.ascender - f.descender), w = (t.name as NSString).size(withAttributes: [.font: f]).width; return CGSize(width: box.width, height: w > box.width - 4 ? line * 2 : line)
    }
    var body: some View {
        let fresh = page ? ratings.first { $0.of == .critics }.flatMap { Int($0.value.dropLast()) } : nil   // one score, as on Apple's TV app. All of them stand at the foot of the page
        let tag = small ? "" : page ? honour?.tag ?? "" : news?.head ?? label, what = page ? title.kind : news?.line ?? title.kind, series = title.type == "series", font: CGFloat = small ? 18 : name.width > 400 ? 46 : name.width > 200 ? 30 : 18, fit = Self.fit(title, tile?.logo, name, font), story = !(title.description ?? title.story ?? "").isEmpty || page && series
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) { Text(tag.isEmpty ? " " : tag).font(.system(size: page ? 12 : 13, weight: .semibold)).foregroundStyle(page ? .white : Self.second).lineLimit(1).fixedSize().padding(.horizontal, page ? 8 : 0).frame(height: 20).overlay { RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(.white.opacity(page ? 0.3 : 0), lineWidth: 1) }; if let news, !page, !small { Marks(n: news) } }.frame(height: tag.isEmpty ? 0 : 20, alignment: .top).clipped().modifier(Partly(way: page ? ask.past : 0, from: 0, to: 0.3, leaves: true)).padding(.bottom, tag.isEmpty ? 0 : page ? 10 : 8)   // a prize has a thin frame, as on Apple's TV app. What a row says about its film is a plain line
            Group { if let l = tile?.logo { Image(decorative: l, scale: 2).renderingMode(tile?.dark == true ? .template : .original).resizable() } else { Text(title.name).font(.system(size: font, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5) } }.foregroundStyle(.white)
                .frame(width: fit.width, height: fit.height, alignment: .leading).frame(height: bare ? 0 : fit.height, alignment: .top).clipped().offset(y: page ? -ask.way * ask.rise : 0)   // while Play asks how, the name comes to stand on the rows
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) { ZStack(alignment: .leading) { Text(what).font(.system(size: 13)).foregroundStyle(Self.first).lineLimit(1).id(what).transition(.focus) }; if page, let age { Badges.line(age).foregroundStyle(Self.first).transition(.identity) } }.frame(height: 18)
                VStack(alignment: .leading, spacing: 0) {
                Plot(title: title, g: page ? guide ?? Self.none : Self.none, page: page, lines: lines).foregroundStyle(Self.second).frame(height: small || !story ? 0 : nil, alignment: .top).clipShape(Rectangle().inset(by: small || !story ? 0 : -3000)).padding(.top, small || !story ? 0 : 8)
                HStack(spacing: 9) { ZStack(alignment: .leading) { let s = page ? fresh != nil ? title.bare : title.when : news?.when ?? title.when; Text(s).font(.system(size: 13)).monospacedDigit().lineLimit(1).id(news == nil ? "" : s).transition(.focus) }; if page { if let fresh { HStack(spacing: 5) { Tomato(fresh: fresh, high: 12); Text("\(fresh)%").font(.system(size: 13)).monospacedDigit() }.transition(.asymmetric(insertion: .focus, removal: .identity)) }; Badges(labels: specs).transition(.asymmetric(insertion: .focus, removal: .identity)) } }.foregroundStyle(Self.second).frame(height: small ? 0 : 18).clipShape(Rectangle().inset(by: small ? 0 : -3000)).padding(.top, small ? 0 : 8)
                }.offset(y: shut ? 26 : 0).blur(radius: shut ? 8 : 0).opacity(shut ? 0 : 1)
            }.blur(radius: small && news != nil ? 10 : 0).opacity(small && news != nil ? 0 : 1).fixedSize(horizontal: true, vertical: false).padding(.top, bare ? 0 : 8).frame(height: small ? (told ? 28 : 0) : nil, alignment: .top).clipShape(Rectangle().inset(by: small ? 0 : -3000)).modifier(Partly(way: page ? ask.past : 0, from: 0, to: 0.3, leaves: true)).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if page, !ask.open, $0 > 40, ask.low != $0 { ask.low = $0 } }   // inside a film nothing cuts the words
        }.shadow(color: .black.opacity(0.4), radius: 10).animation(Motion.travel, value: story)
    }
}
private struct AgeKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues { var age: String? { get { self[AgeKey.self] } set { self[AgeKey.self] = newValue } } }

/// The white button that starts a film. What it says is the same everywhere.
struct Go: View {
    var label = "Play", left: Visit?, icon = "play.fill", id: String? = nil, pick: Version? = nil, bolt: String? = nil; @ObservedObject private var later = Later.shared
    static let high: CGFloat = 36, gap: CGFloat = 18   // its height, and how far above it the words end
    var body: some View { if let j = later.waiting(id, left, pick) { PlayFill(j: j) } else { plain } }
    private var plain: some View { Group { if let left { Resume(v: left) } else { Label(label, systemImage: icon) } }.font(.system(size: 15, weight: .semibold)).padding(.horizontal, 28).frame(minWidth: 130).frame(height: Self.high).foregroundStyle(.black).background(.white, in: Capsule())
        .overlay(alignment: .trailing) { if let h = bolt { Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.7)).padding(.trailing, 11).transition(.opacity).help("Plays from \(h)").accessibilityLabel("Plays from \(h)") } }.animation(Motion.small, value: bolt) }
}
/// Where Play stands while a card becomes a page or a page a card. There is only one Play then: the page's own, which sets out from the card's place and goes back to it.
final class Baton: ObservableObject { @Published var at: CGPoint? }
struct Carried: ViewModifier {
    @ObservedObject var door = Perch.shared.door; let open: Bool, home: CGPoint, down: CGFloat
    func body(content: Content) -> some View { content.offset(x: open ? 0 : (door.at?.x ?? home.x) - home.x, y: open ? 0 : door.at.map { $0.y - home.y } ?? down) }
}
