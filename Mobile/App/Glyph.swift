import SwiftUI

/// The player's own signs, drawn as one family: the same thin line, the same round corners, on a field of 24.
struct Glyph: View { enum Kind { case close, air, float, grow, shrink, unlock, words, speed, info, episodes, next, sun, ring, play, pause }
    let kind: Kind; var size: CGFloat = 24, line: CGFloat = 1.7
    var body: some View { let k = size / 24
        ZStack { if solid { Path(Self.fill(kind)).applying(.init(scaleX: k, y: k)).fill() } else { Path(Self.path(kind)).applying(.init(scaleX: k, y: k)).stroke(style: StrokeStyle(lineWidth: line * k, lineCap: .round, lineJoin: .round)); Path(Self.fill(kind)).applying(.init(scaleX: k, y: k)).fill() } }.frame(width: size, height: size) }
    private var solid: Bool { kind == .play || kind == .pause }
    private static func path(_ k: Kind) -> CGPath { let p = CGMutablePath(); func m(_ x: Double, _ y: Double) { p.move(to: CGPoint(x: x, y: y)) }; func l(_ x: Double, _ y: Double) { p.addLine(to: CGPoint(x: x, y: y)) }; func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) { p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r) }
        func arc(_ x: Double, _ y: Double, _ r: Double, _ a: Double, _ b: Double) { p.move(to: CGPoint(x: x + r * cos(a * .pi / 180), y: y + r * sin(a * .pi / 180))); p.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: a * .pi / 180, endAngle: b * .pi / 180, clockwise: false) }
        switch k {
        case .close: m(5, 5); l(19, 19); m(19, 5); l(5, 19)
        case .air: m(7, 17); l(5, 17); p.addArc(tangent1End: CGPoint(x: 3, y: 17), tangent2End: CGPoint(x: 3, y: 15), radius: 2); l(3, 7); p.addArc(tangent1End: CGPoint(x: 3, y: 5), tangent2End: CGPoint(x: 5, y: 5), radius: 2); l(19, 5); p.addArc(tangent1End: CGPoint(x: 21, y: 5), tangent2End: CGPoint(x: 21, y: 7), radius: 2); l(21, 15); p.addArc(tangent1End: CGPoint(x: 21, y: 17), tangent2End: CGPoint(x: 19, y: 17), radius: 2); l(17, 17)
        case .float: m(10, 19); l(5, 19); p.addArc(tangent1End: CGPoint(x: 3, y: 19), tangent2End: CGPoint(x: 3, y: 17), radius: 2); l(3, 7); p.addArc(tangent1End: CGPoint(x: 3, y: 5), tangent2End: CGPoint(x: 5, y: 5), radius: 2); l(19, 5); p.addArc(tangent1End: CGPoint(x: 21, y: 5), tangent2End: CGPoint(x: 21, y: 7), radius: 2); l(21, 10); box(13, 13, 8, 6, 1.4)
        case .grow: m(14, 4); l(20, 4); l(20, 10); m(20, 4); l(14, 10); m(10, 20); l(4, 20); l(4, 14); m(4, 20); l(10, 14)
        case .shrink: m(20, 10); l(14, 10); l(14, 4); m(14, 10); l(20, 4); m(4, 14); l(10, 14); l(10, 20); m(10, 14); l(4, 20)
        case .unlock: box(5, 10.5, 14, 10, 2.2); m(8, 10.5); l(8, 7.2); arc(12, 7.2, 4, 180, 335); m(12, 14.5); l(12, 16.5)
        case .words: m(8, 21); l(8, 17.5); l(5.2, 17.5); p.addArc(tangent1End: CGPoint(x: 3, y: 17.5), tangent2End: CGPoint(x: 3, y: 15.3), radius: 2.2); l(3, 6.2); p.addArc(tangent1End: CGPoint(x: 3, y: 4), tangent2End: CGPoint(x: 5.2, y: 4), radius: 2.2); l(18.8, 4); p.addArc(tangent1End: CGPoint(x: 21, y: 4), tangent2End: CGPoint(x: 21, y: 6.2), radius: 2.2); l(21, 15.3); p.addArc(tangent1End: CGPoint(x: 21, y: 17.5), tangent2End: CGPoint(x: 18.8, y: 17.5), radius: 2.2); l(12, 17.5); l(8, 21); m(7, 9); l(12.5, 9); m(15.5, 9); l(17, 9); m(7, 12.7); l(8.5, 12.7); m(11.5, 12.7); l(17, 12.7)
        case .speed: arc(12, 13.2, 9, 145, 395); m(12, 13.2); l(15.8, 9.4)
        case .info: p.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18)); m(12, 11.2); l(12, 16.4)
        case .episodes: box(3, 8, 18, 12, 2.2); m(5.5, 4.6); l(18.5, 4.6)
        case .next: m(6, 5.5); l(15.5, 12); l(6, 18.5); p.closeSubpath(); m(19, 5.5); l(19, 18.5)
        case .sun: p.addEllipse(in: CGRect(x: 8, y: 8, width: 8, height: 8)); for i in 0..<8 { let a = Double(i) * .pi / 4; m(12 + 7.4 * cos(a), 12 + 7.4 * sin(a)); l(12 + 9.6 * cos(a), 12 + 9.6 * sin(a)) }
        case .ring: arc(12, 12.6, 9, -24, 298); m(16.6, 1.6); l(16.4, 4.7); l(13.2, 4.6)
        default: break }; return p }
    private static func fill(_ k: Kind) -> CGPath { let p = CGMutablePath()
        switch k {
        case .air: p.move(to: CGPoint(x: 12, y: 13.6)); p.addLine(to: CGPoint(x: 17, y: 20)); p.addLine(to: CGPoint(x: 7, y: 20)); p.closeSubpath()
        case .speed: p.addEllipse(in: CGRect(x: 10.4, y: 11.6, width: 3.2, height: 3.2))
        case .info: p.addEllipse(in: CGRect(x: 10.9, y: 6.7, width: 2.2, height: 2.2))
        case .pause: for x in [5.6, 14.0] { p.addRoundedRect(in: CGRect(x: x, y: 3.5, width: 4.4, height: 17), cornerWidth: 0.9, cornerHeight: 0.9) }
        case .play: p.move(to: CGPoint(x: 7.4, y: 4)); p.addArc(tangent1End: CGPoint(x: 21.4, y: 12), tangent2End: CGPoint(x: 7, y: 20.4), radius: 1.1); p.addArc(tangent1End: CGPoint(x: 6.4, y: 20.7), tangent2End: CGPoint(x: 6.4, y: 12), radius: 1.1); p.addArc(tangent1End: CGPoint(x: 6.4, y: 3.3), tangent2End: CGPoint(x: 12, y: 6.6), radius: 1.1); p.closeSubpath()
        default: break }; return p }
}
/// Ten seconds. The ring gives itself a turn, its number steps out beside it and counts on, and then it goes home again.
struct Skip: View { let ahead: Bool, hop: Int; var tap: () -> Void; @Own private var turn = 0.0
    private var mine: Bool { hop != 0 && (hop > 0) == ahead }
    var body: some View { Button(action: tap) { ZStack {
            Glyph(kind: .ring, size: 46, line: 1.35).scaleEffect(x: ahead ? 1 : -1).rotationEffect(.degrees(turn))
            Text("10").font(.system(size: 14.5, weight: .bold, design: .rounded)).offset(y: 1).opacity(mine ? 0 : 1).scaleEffect(mine ? 0.7 : 1)
            Text((ahead ? "+" : "−") + "\(max(10, abs(hop)))").font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit()).contentTransition(.numericText(value: Double(hop))).fixedSize().offset(x: mine ? (ahead ? 62 : -62) : 0).opacity(mine ? 1 : 0)
        }.shadow(color: .black.opacity(0.4), radius: 8).frame(width: 88, height: 88).contentShape(Circle()) }.buttonStyle(Touch()).accessibilityLabel(ahead ? "Forward 10 Seconds" : "Back 10 Seconds")
            .onChange(of: hop) { _, n in guard n != 0, (n > 0) == ahead, !Motion.calm else { return }; withAnimation(.easeOut(duration: 0.13)) { turn = ahead ? 48 : -48 } completion: { withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { turn = 0 } } } }
}
/// A thin ring that goes round while the film waits.
struct Round: View { let size: CGFloat, line: CGFloat; @Own private var go = false
    var body: some View { Circle().trim(from: 0, to: 0.72).stroke(.white, style: StrokeStyle(lineWidth: line, lineCap: .round)).frame(width: size, height: size).rotationEffect(.degrees(go ? 360 : 0)).onAppear { withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) { go = true } } } }
/// At the top edge while the film gathers itself: a word and a line of light that fills. There is no box around it, only a little shade that has no edge. How many people share and how fast stands there on an iPad, and on a phone once it takes long.
struct Pill: View { @ObservedObject var c: Cushion; let stage: String, pace: String, first: Bool, wide: Bool; @Own private var long = false; @Own private var run = false
    var body: some View { let on = c.on || first, part = c.full ? 1 : min(1, max(0.04, c.here / Double(max(1, c.goal)))), w: CGFloat = wide ? 150 : 120
        ZStack { if on { VStack(spacing: wide ? 10 : 8) {
                Text(c.on ? c.words : stage.isEmpty ? "Loading" : stage).font(wide ? .headline : .subheadline.weight(.semibold)).contentTransition(.opacity)
                Capsule().fill(.white.opacity(0.28)).frame(width: w, height: 3).overlay(alignment: .leading) { if c.on { Capsule().fill(.white).frame(width: w * part).animation(.linear(duration: 0.5), value: part) } else { Capsule().fill(.white).frame(width: w * 0.32).offset(x: run ? w * 0.68 : 0).onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { run = true } }.onDisappear { run = false } } }.clipShape(Capsule())
                if !pace.isEmpty, wide || long { Text(pace).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.white.opacity(0.75)).transition(.opacity) } }
            .lineLimit(1).foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 6).padding(.horizontal, 60).padding(.vertical, 26).background { Ellipse().fill(.black.opacity(0.68)).padding(.horizontal, 34).padding(.vertical, 22).blur(radius: 26) }.transition(.opacity)
            .task { if !first { try? await Task.sleep(for: .seconds(3)) }; if !Task.isCancelled { withAnimation(.easeOut(duration: 0.4)) { long = true } } }.onDisappear { long = false } } }
            .animation(.smooth(duration: 0.4), value: on).animation(.smooth(duration: 0.3), value: c.words).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, wide ? 6 : 0).allowsHitTesting(false).accessibilityElement(children: .combine).accessibilityHidden(!on) }
}
