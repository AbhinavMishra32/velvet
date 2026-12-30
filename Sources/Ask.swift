import SwiftUI

/// Play asks how, once, in the place where Play stands. The button parts into three rows that rise out of it, and flows together again when one is taken. The white row is the one that starts: it follows the pointer and the arrow keys.
@MainActor final class Ask: ObservableObject {
    static let shared = Ask(); @Published private(set) var picks: [Finder.Pick] = []; @Published private(set) var way = 0.0; @Published private(set) var taken = false; @Published var at = 0; var low: CGFloat = 110; @Published var pill = CGSize(width: 130, height: 36); var go: ((Version, Bool) -> Void)?; @Published var load = false; private(set) var spot: String?   // load: have it ready, don't start it
    var open: Bool { !picks.isEmpty }; var past: Double { taken && !load ? 1 : way }   // once one is taken, what stood here before doesn't come back
    /// How far the name goes up, from its place above the story to its place above the rows.
    var rise: CGFloat { Asking.high(picks.count) + Asking.head + 14 - Go.high - Go.gap - low }
    private static let part: Animation = Motion.calm ? .easeOut(duration: 0.15) : .spring(response: 0.5, dampingFraction: 0.88), join: Animation = Motion.calm ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.92)
    /// Only where there is something to decide: not for a version you picked yourself, and not for a series whose kind of copy is known.
    static func asks(_ f: Finder, _ t: Title) -> Bool { !f.quality && f.chosen == nil && !(t.type == "series" && f.last != nil) && f.answers.count > 1 }
    func begin(_ l: [Finder.Pick], load: Bool = false, spot: String? = nil, _ go: @escaping (Version, Bool) -> Void) { guard !open else { return take() }; self.go = go; self.load = load; self.spot = spot; at = 0; taken = false; way = 0; picks = Array(l.prefix(3)); DispatchQueue.main.async { withAnimation(Self.part) { self.way = 1 } } }
    func take(_ i: Int? = nil) { guard open, !taken, way > 0.5 else { return }; if let i { at = i }; guard picks.indices.contains(at) else { return }; let v = picks[at].v; taken = true; withAnimation(Self.join) { way = 0 }; Task { try? await Task.sleep(for: .milliseconds(210)); go?(v, load); try? await Task.sleep(for: .milliseconds(load ? 160 : 900)); if taken { reset() } } }
    func shut() { guard open, !taken else { return }; withAnimation(Self.join) { way = 0 } completion: { if self.way == 0, !self.taken { self.reset() } } }
    func reset() { picks = []; way = 0; taken = false; go = nil }
    func step(_ y: Int) { at = min(picks.count - 1, max(0, at + y)) }
}

struct Asking: View {
    @ObservedObject var ask = Ask.shared; let face: String, from: CGSize, all: () -> Void
    static let wide = 330.0, row = 46.0, gap = 7.0, head = 34.0
    static func high(_ n: Int) -> Double { row * Double(n) + gap * Double(max(0, n - 1)) }
    var body: some View { if ask.open { let n = ask.picks.count
        Fan(from: from, way: ask.way) { ForEach(Array(ask.picks.enumerated()), id: \.element.id) { i, p in card(p, i).zIndex(ask.taken && ask.at == i ? 10 : Double(5 - i)) } }
            .frame(width: Self.wide, height: Self.high(n))
            .overlay(alignment: .top) { HStack { NowOrReady(ready: $ask.load); Spacer(minLength: 12); Button(action: all) { Text("All Versions").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7)).fixedSize().frame(height: 26).contentShape(Rectangle()) }.buttonStyle(Press()) }.shadow(color: .black.opacity(0.5), radius: 6).padding(.horizontal, 2).frame(height: 26).offset(y: -Self.head + (1 - ask.way) * 60).modifier(Partly(way: ask.way, from: 0.45, to: 0.95, leaves: false)) }
            .allowsHitTesting(!ask.taken && ask.way > 0.5).environment(\.colorScheme, .dark) } }
    private func card(_ p: Finder.Pick, _ i: Int) -> some View { let on = ask.at == i, shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { ask.take(i) } label: { Color.clear
            .overlay(alignment: .leading) { HStack(spacing: 10) { VStack(alignment: .leading, spacing: 2) { Text(p.id).font(.system(size: 13.5, weight: .semibold)); Text(facts(p)).font(.system(size: 11)).monospacedDigit().opacity(0.62) }.lineLimit(1); Spacer(minLength: 6); Specs(v: p.v).opacity(0.85) }.padding(.horizontal, 16).frame(width: Self.wide).foregroundStyle(on ? .black : .white).modifier(Partly(way: ask.way, from: 0.42 + 0.12 * Double(i), to: 0.88, leaves: false)) }
            .overlay { if on { Label(face, systemImage: ask.load && !ask.taken ? "play" : "play.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black).lineLimit(1).fixedSize().modifier(Partly(way: ask.way, from: 0, to: 0.4, leaves: true)).accessibilityHidden(true) } }
            .clipShape(shape).background(.white.opacity(on ? 1 : 0), in: shape).modifier(Smoke(shape: shape)).contentShape(shape) }
            .buttonStyle(Press(deep: 0.98)).onHover { if $0, ask.way > 0.9, !ask.taken { withAnimation(.easeOut(duration: 0.12)) { ask.at = i } } }.accessibilityLabel("\(p.id), \(p.v.labels.joined(separator: ", ")), \(facts(p))").accessibilityHint(p.why)
    }
    /// Whether it is here already, or who shares it; for the one of last time, how much of it is left.
    private func facts(_ p: Finder.Pick) -> String { let v = p.v, left = p.id == "Last Played" || p.id == "Ready Now" ? Diary.shared.rest(ask.spot).map { Resume.short($0.long - $0.at) + " left" } : nil; return [Later.said(v, ask.spot) ?? Self.who(v), left ?? "", v.size].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
    private static func who(_ v: Version) -> String { v.isTorrent ? !Debrid.peers ? "" : v.peers.map { "\($0.formatted()) \($0 == 1 ? "peer" : "peers")" } ?? "" : v.held.map { "On \($0)" } ?? "Direct link" }
}
/// Is there only during a part of the way.
struct Partly: ViewModifier, Animatable { var way: Double; let from: Double, to: Double, leaves: Bool; nonisolated var animatableData: Double { get { way } set { way = newValue } }
    func body(content: Content) -> some View { let x = min(1, max(0, (way - from) / (to - from))), k = x * x * (3 - 2 * x), on = leaves ? 1 - k : k; content.opacity(on).blur(radius: Motion.calm ? 0 : (1 - on) * 6) } }
/// All rows begin as the button, at its foot and in its size, and rise. The last one ends where the button was.
private struct Fan: Layout {
    let from: CGSize; var way: Double; var animatableData: Double { get { way } set { way = newValue } }
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { CGSize(width: Asking.wide, height: Asking.high(s.count)) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
        for i in s.indices { let f = way <= 0 ? way : pow(way, 1 + 0.4 * Double(i)); func go(_ a: Double, _ b: Double) -> Double { a + (b - a) * f }
            let w = go(from.width, Asking.wide), h = go(from.height, Asking.row), foot = go(0, Double(s.count - 1 - i) * (Asking.row + Asking.gap))
            s[i].place(at: CGPoint(x: b.minX, y: b.maxY - foot), anchor: .bottomLeading, proposal: .init(width: max(1, w), height: max(1, h))) }
    }
}
