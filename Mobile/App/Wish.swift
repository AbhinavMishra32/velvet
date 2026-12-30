import SwiftUI

/// Talking with Velvet, on the phone and the tablet. The talk, the lens and the light are the same code as on the Mac; this is how it stands here, and how the chosen films look.
struct AskView: View {
    @ObservedObject private var u = Usher.shared; @EnvironmentObject private var house: House; @EnvironmentObject private var theatre: Theatre; @ObservedObject private var evening = Screening.shared; @ObservedObject private var album = Album.shared; @ObservedObject private var pass = Pass.shared
    private static let ready: Void = Splice.warm()
    @Environment(\.horizontalSizeClass) private var width; @Environment(\.scenePhase) private var phase; @Own private var here = false; @Own private var tall: [Int: CGFloat] = [:]
    private var wide: Bool { width == .regular }
    var body: some View {
        page.background(Color.black).toolbar { bar }.toolbarTitleDisplayMode(.inline).toolbarBackground(.hidden, for: .navigationBar).modifier(Felt(busy: u.busy, count: u.turns.last?.picks.count ?? 0))
            .onAppear { appear() }.onDisappear { here = false }.task { Lantern.shared.begin() }.task { await posed() }
    }
    private func appear() { here = true; let t = theatre; u.open = { (film: Title) in t.visit = film }; Wire.early(); Self.ready }
    private var page: some View { GeometryReader { g in talk(g) } }
    private func talk(_ g: GeometryProxy) -> some View {
        let k = Int(g.size.width), full: CGFloat = u.turns.isEmpty ? g.size.height : max(g.size.height, tall[k] ?? 0), lit = here && phase != .background && theatre.show == nil   // the keyboard moves the field, not the films you are reading about
        return Salon(size: CGSize(width: g.size.width, height: full), top: 8, inset: g.safeAreaInsets.top, on: lit && !evening.on && !album.on, wide: wide) { x, s in Threshold(x: x, size: s, last: x.id == u.turns.last?.id) }.onChange(of: g.size.height, initial: true) { _, h in if h > tall[k] ?? 0 { tall[k] = h } }
    }
    @ToolbarContentBuilder private var bar: some ToolbarContent {
        if pass.state == .on, !pass.greeting { ToolbarItem(placement: .principal) { Fashion() }.sharedBackgroundVisibility(.hidden) }
        if u.turns.isEmpty { ToolbarItem(placement: .topBarTrailing) { Me(size: 34) }.sharedBackgroundVisibility(.hidden) } else { ToolbarItem(placement: .topBarTrailing) { Button("New Conversation", systemImage: "square.and.pencil") { u.fresh() } } } }
    /// Only for pictures of the preview.
    private func posed() async { guard let q = Bench.e["ASK"] else { return }; try? await Task.sleep(for: .seconds(2.5)); u.call(about: nil, q); if let k = Bench.e["LEAP"].flatMap(Double.init) { while !evening.on { try? await Task.sleep(for: .milliseconds(200)) }; try? await Task.sleep(for: .seconds(3)); evening.stir(); while evening.on { try? await Task.sleep(for: .seconds(k)); evening.step(1) }; try? await Task.sleep(for: .seconds(9)); if let x = u.turns.last, x.picks.count > 1 { Foyer.shared.look(x.picks[1], in: x) } }; guard let n = Bench.e["THEN"] else { return }; while u.busy || u.turns.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1.5)); u.ask(n) }
}

/// What the hand feels: that it was heard, and that the films are here.
private struct Felt: ViewModifier { let busy: Bool, count: Int
    func body(content: Content) -> some View { content.sensoryFeedback(SensoryFeedback.impact(flexibility: .soft, intensity: 0.7), trigger: busy) { (_: Bool, on: Bool) -> Bool in on }.sensoryFeedback(SensoryFeedback.success, trigger: count) { (a: Int, b: Int) -> Bool in b > 0 && a == 0 } } }

/// The evening lies over the whole screen, the bars too. Sideways is the next film, down is back to the conversation.
struct Showtime: ViewModifier { let front: Bool, wide: Bool; @ObservedObject private var s = Screening.shared; @ObservedObject private var a = Album.shared
    func body(content: Content) -> some View { content.overlay { Curtain(front: front, wide: wide).simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { d in let x = d.translation.width, y = d.translation.height; if abs(x) > 56, abs(x) > 1.8 * abs(y) { s.step(x < 0 ? 1 : -1) } else if y > 90, y > 1.8 * abs(x) { s.end() } }) }.overlay { Folio(front: front) }
        .statusBarHidden(s.on || a.on).persistentSystemOverlays(s.on || a.on ? .hidden : .automatic).sensoryFeedback(.impact(flexibility: .soft, intensity: 0.8), trigger: s.on || a.on)
        .onChange(of: s.on || a.on) { _, on in UIApplication.shared.isIdleTimerDisabled = on; Turn.loose(on); if on { Speaker.take() } else { Speaker.calm() } } } }
/// The way from a film of the answer into a conversation about it.
struct Talk: View { let title: Title, go: () -> Void
    var body: some View { Button(action: go) { Image(systemName: "sparkles.tv").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 50, height: 50).background(.white.opacity(0.2), in: Circle()).contentShape(Circle()) }.buttonStyle(Touch()).accessibilityLabel("Ask Velvet about \(title.name)") } }

private struct LoungeKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { /// The page was opened out of a conversation.
    var lounge: Bool { get { self[LoungeKey.self] } set { self[LoungeKey.self] = newValue } } }
/// The way from a film's page into a conversation about it.
struct Discuss: View { let title: Title; @Environment(\.lounge) private var lounge; @Environment(\.dismiss) private var dismiss
    var body: some View { Button { Usher.shared.call(about: title); if lounge { dismiss() } } label: { Image(systemName: "sparkles.tv").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 50, height: 50).background(.white.opacity(0.2), in: Circle()).contentShape(Circle()) }.buttonStyle(Touch()).accessibilityLabel("Ask Velvet about \(title.name)") } }

/// Words that change go out of focus and the new ones come into it.
extension AnyTransition { static var focus: AnyTransition { Motion.calm ? .opacity : AnyTransition(.blurReplace) } }
/// Your wish in large words as you type it into the search, and the way to ask for it.
struct Said: View { let text: String, ask: () -> Void
    var body: some View { Button(action: ask) { HStack(spacing: 14) {
        Text(text.trimmingCharacters(in: .whitespaces)).font(.title2.weight(.bold)).multilineTextAlignment(.leading).lineLimit(3); Spacer(minLength: 0)
        Text("Ask Velvet").font(.subheadline.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 16).frame(height: 36).background(.white, in: .capsule).fixedSize() }.foregroundStyle(.white).contentShape(Rectangle()) }.buttonStyle(Touch()) } }
