import SwiftUI

/// The plain facts of a copy, the same everywhere: how many people share it, and how big it is.
extension Version {
    var crowd: String { isTorrent ? peers.map { "\($0.formatted()) \($0 == 1 ? "peer" : "peers")" } ?? "Peers unknown" : held.map { "On \($0)" } ?? "Direct link" }
    var big: String { bytes <= 0 ? "" : bytes < 1e9 ? "\(Int(bytes / 1e6)) MB" : bytes < 1e10 ? String(format: "%.1f GB", bytes / 1e9) : "\(Int((bytes / 1e9).rounded())) GB" }
    /// Where it was made from and by whom, so that two copies of a kind can be told apart.
    var maker: String { let o = origin.replacingOccurrences(of: "From streaming", with: "Web").replacingOccurrences(of: "From ", with: ""); let l = [o, crew.uppercased()].filter { !$0.isEmpty }; return l.isEmpty ? source : l.joined(separator: "  ·  ") }
}

/// Play opens into this. The button is a drop of glass that stretches and parts into three, and flows together again when one is taken. One number, `way`, moves all of it: there is nothing that starts or stops on its own.
struct Offer: View {
    let face: String, from: CGRect, tall: Double, width: Double, under: Double, picks: [Finder.Pick], way: Double, taken: String?; var spot: String? = nil; @Binding var loads: Bool; let take: (Finder.Pick) -> Void, all: () -> Void, close: () -> Void
    /// How high all of it is with so many cards. What `under` leaves free beneath lets every card rise from the button, so none sinks.
    static func high(_ n: Int) -> Double { 40 + gap + (62 + gap) * Double(n) + 44 }
    static let part: Animation = Motion.calm ? .easeOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.88), join: Animation = Motion.calm ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.9); private static let gap = 10.0
    var body: some View {
        GlassEffectContainer(spacing: Self.gap - 1) { Deck(from: from, tall: tall, count: picks.count, gap: Self.gap, under: under, way: way) {
            HStack { NowOrReady(ready: $loads, font: .headline, gap: 20, high: 44); Spacer(); Button(action: close) { Glyph(kind: .close, size: 18).frame(width: 44, height: 40).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel("Close").padding(.trailing, -12) }.padding(.horizontal, 4).comes(way, 0.45, 0.95)
            ForEach(Array(picks.enumerated()), id: \.element.id) { i, p in card(p, i).zIndex(taken == p.id ? 10 : Double(5 - i)) }
            Button(action: all) { Text("All Versions").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).comes(way, 0.45, 0.95)
        } }.allowsHitTesting(taken == nil && way > 0.5)
    }
    private func card(_ p: Finder.Pick, _ i: Int) -> some View { let ink = i == 0 ? Color.black : .white, top = taken.map { $0 == p.id } ?? (i == 0)
        return Button { take(p) } label: { Color.clear   // what is written has its final width from the beginning: it is uncovered, never squeezed, and it can't push the glass apart
            .overlay(alignment: .leading) { row(p).foregroundStyle(ink).padding(.horizontal, 20).frame(width: width).comes(way, 0.42 + 0.14 * Double(i), 0.86 + 0.05 * Double(i)) }
            .overlay { if top { HStack(spacing: 10) { Image(systemName: "play.fill"); Text(face) }.font(.headline).foregroundStyle(.black).lineLimit(1).fixedSize().goes(way, 0, 0.42).accessibilityHidden(true) } }
            .clipShape(.rect(cornerRadius: 25, style: .continuous)).modifier(Drop(way: way, white: i == 0, turns: taken == p.id, other: taken != nil && taken != p.id)).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if Bench.e["ASK"] != nil { print(String(format: "CARD %d top %.0f bottom %.0f left %.0f right %.0f", i, $0.minY, $0.maxY, $0.minX, $0.maxX)) } }.contentShape(.rect(cornerRadius: 25)) }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint(loads ? "Gets the film ready to play" : "Starts the film")
    }
    private func row(_ p: Finder.Pick) -> some View { HStack(spacing: 12) { VStack(alignment: .leading, spacing: 2) { Text(p.id).font(.headline); Text([Later.said(p.v, spot) ?? p.v.crowd, p.v.big].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.footnote).opacity(0.66).monospacedDigit().minimumScaleFactor(0.85) }.lineLimit(1); Spacer(minLength: 6); Marks(labels: p.v.labels, all: true, fine: true).opacity(0.85) } }
}
/// The glass of a card. Only the button is white. Another one that is taken turns white on its way back, because it is the button then.
private struct Drop: ViewModifier, Animatable { var way: Double; let white: Bool, turns: Bool, other: Bool; var animatableData: Double { get { way } set { way = newValue } }
    func body(content: Content) -> some View { let there = min(1, max(0, (way - 0.45) / 0.5)), k = turns ? (white ? 1 : 1 - there) : white ? (other ? there : 1) : 0; content.background(.white.opacity(k), in: .rect(cornerRadius: 25, style: .continuous)).glassEffect(.regular.tint(.black.opacity(0.18)).interactive(), in: .rect(cornerRadius: 25, style: .continuous))
        .overlay { let g = min(1, max(0, (way - 0.35) / 0.63)); if g > 0, g < 1, !Motion.calm { GeometryReader { r in LinearGradient(colors: [.clear, .white.opacity(white ? 0 : 0.34), .clear], startPoint: .leading, endPoint: .trailing).frame(width: r.size.width * 0.5).rotationEffect(.degrees(18)).scaleEffect(y: 2.4).offset(x: r.size.width * (g * 1.7 - 0.6)).opacity(sin(g * .pi)) }.clipShape(.rect(cornerRadius: 25, style: .continuous)).blendMode(.plusLighter).allowsHitTesting(false) } } } }
/// The picture behind goes out of focus while the cards have the floor, whatever is on it.
struct Rests: ViewModifier, Animatable { var way: Double; var animatableData: Double { get { way } set { way = newValue } }
    func body(content: Content) -> some View { let k = min(1, max(0, way)); content.blur(radius: k * 26, opaque: true) } }
/// Is there only during a part of the way.
private struct Passing: ViewModifier, Animatable { var way: Double; let from: Double, to: Double, leaves: Bool; var animatableData: Double { get { way } set { way = newValue } }
    func body(content: Content) -> some View { let x = min(1, max(0, (way - from) / (to - from))), k = x * x * (3 - 2 * x), on = leaves ? 1 - k : k; content.opacity(on).blur(radius: Motion.calm ? 0 : (1 - on) * 7) } }
extension View { func comes(_ way: Double, _ a: Double, _ b: Double) -> some View { modifier(Passing(way: way, from: a, to: b, leaves: false)) }; func goes(_ way: Double, _ a: Double, _ b: Double) -> some View { modifier(Passing(way: way, from: a, to: b, leaves: true)) } }

/// Where everything stands on the way from the button to the three. The sizes are real ones at every moment, so no corner and no letter is ever stretched.
private struct Deck: Layout {
    let from: CGRect, tall: Double, count: Int, gap: Double, under: Double;   // tall: how high everything was that stood here before
    var way: Double; var animatableData: Double { get { way } set { way = newValue } }
    private func row(_ s: Subviews, _ w: Double) -> Double { 62 }
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { CGSize(width: p.width ?? 350, height: tall + (full(s, p.width ?? 350) - tall) * max(0, way)) }
    private func full(_ s: Subviews, _ w: Double) -> Double { max(tall, 40 + gap + (row(s, w) + gap) * Double(count) + 44 + under) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
        guard s.count == count + 2 else { return }; let w = b.width, h = row(s, w), top = 40 + gap; func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * way }
        s[0].place(at: CGPoint(x: b.minX, y: b.minY + mix(from.minY - top, 0)), proposal: .init(width: w, height: 40))
        // the first one leads and the others are drawn along behind it, each a little later on the same way: one strand, not three things
        for i in 0..<count { let f = way <= 0 ? way : pow(way, 1 + 0.45 * Double(i)); func go(_ a: Double, _ b: Double) -> Double { a + (b - a) * f }
            let here = from.midY   // the button's own place, measured from the top, which is rising itself
            let foot = full(s, w) - tall, still = here + foot * max(0, way)   // where the button would be now if it had stayed where it was on the screen
            s[i + 1].place(at: CGPoint(x: b.minX + go(from.midX, w / 2), y: b.minY + still + (top + h / 2 + (h + gap) * Double(i) - (here + foot)) * f), anchor: .center, proposal: .init(width: max(1, go(from.width, w)), height: max(1, go(from.height, h)))) }
        s[count + 1].place(at: CGPoint(x: b.minX, y: b.minY + mix(from.maxY, top + (h + gap) * Double(count))), proposal: .init(width: w, height: 44))
    }
}

/// Play on Home: finds the copies, asks right there, and hands the film over. One for the whole page.
@MainActor final class Choice: ObservableObject {
    @Published private(set) var offer: [Finder.Pick] = []; @Published private(set) var way = 0.0; @Published private(set) var taken: String?; @Published private(set) var waiting = false; @Published private(set) var none = false; @Published private(set) var sunk = false; @Published var loads = false; private var work: Task<Void, Never>?, id = ""
    /// Once one is taken, what stood here before doesn't come back.
    var past: Double { taken == nil ? way : 1 }; var open: Bool { !offer.isEmpty }; var busy: Bool { open || waiting || sunk }
    func ask(_ t: Title, _ f: Finder, begin: @escaping (Version, Episode?) -> Void) {
        guard !busy else { return }; f.opened(t); id = t.id; none = false; withAnimation(Motion.small) { waiting = true }
        work = Task { for _ in 0..<250 where f.best == nil && f.searching { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return } }
            for _ in 0..<4 where f.searching { try? await Task.sleep(for: .milliseconds(100)) }; guard !Task.isCancelled else { return }; withAnimation(Motion.small) { waiting = false }   // the other add-ons get a moment, so nothing moves under the finger afterwards
            guard let v = f.best else { withAnimation(Motion.small) { none = true }; try? await Task.sleep(for: .seconds(2.5)); withAnimation(Motion.small) { none = false }; return }
            let l = Array(f.answers.prefix(3)); if l.count < 2 || f.chosen != nil || t.type == "series" && f.last != nil || Diary.shared.rest(f.episode?.id ?? t.id) != nil { return start(v, f, begin) }
            loads = false; taken = nil; way = 0; offer = l; try? await Task.sleep(for: .milliseconds(16)); withAnimation(Offer.part) { way = 1 } }
    }
    func take(_ p: Finder.Pick, _ f: Finder, _ t: Title?, begin: @escaping (Version, Episode?) -> Void) { guard taken == nil else { return }; if loads, let t { Later.shared.add(p.v, t, f.episode, at: Diary.shared.place(f.episode?.id ?? t.id) ?? 0); return shut() }; taken = p.id; f.choose(p.v); withAnimation(Offer.join) { way = 0 }; Task { try? await Task.sleep(for: .milliseconds(230)); start(p.v, f, begin) } }
    func start(_ v: Version, _ f: Finder, _ begin: @escaping (Version, Episode?) -> Void) { let e = f.episode; withAnimation(.easeOut(duration: 0.2)) { sunk = true }; Task { try? await Task.sleep(for: .milliseconds(170)); begin(v, e) } }
    func shut() { guard !sunk, taken == nil else { return }; work?.cancel(); if waiting { withAnimation(Motion.small) { waiting = false } }; none = false; guard open else { return }; withAnimation(Offer.join) { way = 0 } completion: { if self.way == 0, self.taken == nil { self.offer = [] } } }
    /// The film is over: the page as it was.
    func rest() { offer = []; way = 0; taken = nil; waiting = false; withAnimation(.easeOut(duration: 0.45)) { sunk = false } }
}
