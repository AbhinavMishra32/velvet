import SwiftUI

/// The film has run out by itself and gathers a cushion before it goes on. This knows how big that cushion has to be, how much of it is here, and how long the rest will take at the pace it really comes in.
@MainActor final class Cushion: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var goal = 4          // seconds of film it needs to go on
    @Published private(set) var here = 0.0        // and how many of them have arrived
    @Published private(set) var words = "Loading"
    @Published private(set) var full = false      // everything is here: the beads run together
    /// What comes in, twice a second, and what the film uses, both in bytes a second. Only for the closer look.
    private(set) var flow: [Double] = [], need = 0.0, peers: Int?
    func hears(_ speed: Double, need n: Double, peers p: Int?) { need = n; peers = p; flow.append(max(0, speed)); if flow.count > 40 { flow.removeFirst(flow.count - 40) }; if on { objectWillChange.send() } }   // nobody looks: nothing is drawn
    private var got = 0.0, told = Date.distantPast   // what is here, and when it was last shown: twice a second is enough, the line glides in between
    private var since: Date?, shown = Date.distantPast, past: [(Date, Double)] = [], moved = Date(), said = Date.distantPast, ran = 0.0, was = -1.0, end: Task<Void, Never>?
    /// The film runs. After a while of that, a stop has nothing to do with what you did.
    func runs(_ t: Double) { if was >= 0, t > was, t - was < 2 { ran += t - was }; was = t; if since != nil || on { done() } }
    /// You went somewhere, or paused.
    func moot() { ran = 0; was = -1; since = nil; if on, !full { end?.cancel(); on = false } }
    /// It stands still. `need`: how much film it wants, `have`: how much of that is here, both in seconds.
    func lacks(_ need: Double, _ have: Double, crowd: Bool, far: Bool = false) {
        let now = Date(); if since == nil { since = now; end?.cancel(); full = false; goal = max(1, Int(need.rounded(.up))); here = 0; got = 0; told = .distantPast; past = []; moved = now; words = "Loading" }
        if Int(need.rounded(.up)) > goal { goal = Int(need.rounded(.up)) }
        let h = min(Double(goal) * 0.97, max(0, have)); if h > got + 0.02 { got = h; moved = now }; if got != here, now.timeIntervalSince(told) > 0.45 { told = now; here = got }   // it never goes back
        past.append((now, got)); past.removeAll { now.timeIntervalSince($0.0) > 8 }
        if !on, now.timeIntervalSince(since!) > (ran > 3 && !far ? 0.6 : far ? 3.8 : 4) { on = true; shown = now }          // right after a jump you know why it loads
        guard now.timeIntervalSince(said) > 1 else { return }; said = now; let w = say(now, crowd); if w != words { words = w }
    }
    private func say(_ now: Date, _ crowd: Bool) -> String {
        if now.timeIntervalSince(moved) > 8 { return crowd ? "Waiting for peers" : "Waiting for the server" }
        guard let a = past.first, now.timeIntervalSince(a.0) > 2, got - a.1 > 0.1 else { return "Loading" }
        let s = (Double(goal) - got) / ((got - a.1) / now.timeIntervalSince(a.0)); return s < 4 ? "Almost ready" : s < 57 ? "\(max(1, Int((s / 5).rounded())) * 5) seconds" : s < 90 ? "1 minute" : s < 3000 ? "\(Int((s / 60).rounded())) minutes" : "Very slow connection"
    }
    private func done() { since = nil; ran = 0; guard on, !full else { return }; full = true; here = Double(goal); words = "Ready"
        end = Task { [weak self] in let left = max(0.6, 1.2 + (self?.shown.timeIntervalSinceNow ?? 0)); try? await Task.sleep(for: .seconds(left)); guard !Task.isCancelled else { return }; self?.on = false } }
    func reset() { flow = []; need = 0; peers = nil; end?.cancel(); since = nil; ran = 0; was = -1; on = false; full = false; here = 0; past = [] }
}

/// One piece of clear glass that forms at the top edge while the film gathers itself: a few words and one line of light. Under the pointer it opens and shows what comes in; if a better version stands ready, it opens for that. It is always the same glass. Only its shape moves, on one spring, and what is in it is laid out once at its full size and comes into focus, so nothing is ever squeezed or cut.
struct Refill: View {
    @ObservedObject var c: Cushion; @ObservedObject var b: Better; @StateObject private var near = Near()
    @MainActor final class Near: ObservableObject { @Published var on = false; init() { if ProcessInfo.processInfo.environment["TEST_HOVER"] != nil { NotificationCenter.default.addObserver(forName: .init("hover"), object: nil, queue: .main) { [weak self] n in let h = n.object as? Bool ?? false; MainActor.assumeIsolated { self?.over(h) } } } }; @Published var sizes: [Face: CGSize] = [:]; private var t: Task<Void, Never>?
        func over(_ h: Bool) { t?.cancel(); if h { if !on { on = true } } else { t = Task { [weak self] in try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { self?.on = false } } } } }   // the edge moves under the pointer: that isn't leaving
    enum Face { case small, look, offer, others }
    private var face: Face { b.shows ? (b.open ? .others : .offer) : near.on ? .look : .small }
    private var up: Bool { c.on || b.shows }
    private var part: Double { c.full ? 1 : min(1, max(0.04, c.here / Double(max(1, c.goal)))) }
    private static let morph: Animation? = Motion.calm ? nil : .spring(response: 0.5, dampingFraction: 0.78)
    var body: some View {
        let f = face, busy = f == .small || f == .look, z = f == .small ? CGSize(width: 244, height: 38) : f == .look ? CGSize(width: 308, height: 148) : near.sizes[f] ?? CGSize(width: 300, height: 42), shape = RoundedRectangle(cornerRadius: min(22, z.height / 2), style: .continuous)
        GlassEffectContainer { ZStack(alignment: .top) { if up {
            ZStack(alignment: .top) {
                if busy { VStack(spacing: 4) { status(f == .look ? 272 : 210).frame(height: 38); if f == .look { Inflow(c: c).frame(width: 272, height: 92, alignment: .top).transition(.blurReplace) } }.transition(.blurReplace) }   // the words and the line stay, and move along
                else { inside(f).fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { near.sizes[f] = $0 }.id(f).transition(.blurReplace) } }
                .frame(width: z.width, height: z.height, alignment: .top).clipShape(shape).contentShape(shape).onHover { near.over($0) }
                .glassEffect(.clear.tint(.black.opacity(f == .small || f == .offer ? 0.28 : 0.44)).interactive(), in: shape).glassEffectTransition(.materialize)
                .transition(Motion.calm ? .identity : .offset(y: -26).combined(with: .scale(scale: 0.82, anchor: .top)).combined(with: .opacity))
        } }.padding(.top, 16) }
            .animation(Self.morph, value: f).animation(Self.morph, value: z).animation(Motion.calm ? nil : .spring(response: up ? 0.55 : 0.5, dampingFraction: up ? 0.76 : 1), value: up)
            .environment(\.colorScheme, .dark).foregroundStyle(.white).allowsHitTesting(up).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: b.shows ? .contain : .ignore).accessibilityLabel("\(c.words), \(Int(c.here)) of \(c.goal) seconds ready").accessibilityHidden(!up)
    }
    @ViewBuilder private func inside(_ f: Face) -> some View { if let v = b.offer { VStack(spacing: 0) { Offered(b: b, v: v).padding(.leading, 18).padding(.trailing, 7).frame(height: 42); if f == .others { OtherOnes(b: b) } } } }
    private func status(_ w: CGFloat) -> some View { HStack(spacing: 14) { Text(c.words).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).contentTransition(.numericText()).animation(Motion.small, value: c.words).shadow(color: .black.opacity(0.35), radius: 3); Spacer(minLength: 0); Ray(part: part, wide: c.words.count > 14 ? 64 : 100, on: c.on && !c.full) }.frame(width: w) }
    /// The line. Its end is the brightest part and breathes a little, so it lives even while nothing arrives.
    private struct Ray: View { let part: Double, wide: CGFloat, on: Bool
        var body: some View { let w = max(4, wide * part)
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.2)).frame(width: wide)
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.72), .white], startPoint: .leading, endPoint: .trailing)).frame(width: w)
                Circle().fill(.white).frame(width: 9, height: 9).blur(radius: 3.5).phaseAnimator(on && !Motion.calm ? [0.8, 1.5] : [1]) { v, k in v.scaleEffect(k) } animation: { _ in .easeInOut(duration: 1.4) }.offset(x: w - 7)
            }.frame(width: wide, height: 4).animation(Motion.calm ? nil : .spring(response: 0.9, dampingFraction: 1), value: part).animation(Motion.small, value: wide) } }
}

/// The closer look: the last twenty seconds of what comes in as a living line of light, the fine line is what the film uses. Above it, it catches up.
private struct Inflow: View {
    @ObservedObject var c: Cushion
    private static func speed(_ b: Double) -> String { b >= 9.95e6 ? String(format: "%.0f MB/s", b / 1e6) : b >= 1e5 ? String(format: "%.1f MB/s", b / 1e6) : "\(Int(b / 1000)) KB/s" }
    var body: some View {
        let now = c.flow.suffix(4), speed = now.isEmpty ? 0 : now.reduce(0, +) / Double(now.count), top = max(c.need * 1.5, (c.flow.max() ?? 0) * 1.12, 1)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in let w = g.size.width, h = g.size.height, line = Curve(points: AnimatableVector(c.flow, 40, top))
                ZStack(alignment: .topLeading) {
                    line.fill(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Curve(points: line.points, closed: false).stroke(LinearGradient(colors: [.white.opacity(0.15), .white], startPoint: .leading, endPoint: .trailing), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round)).shadow(color: .white.opacity(0.55), radius: 5)
                    if c.need > 0 { Path { p in let y = h * (1 - c.need / top); p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: w, y: y)) }.stroke(.white.opacity(0.5), style: .init(lineWidth: 1, dash: [3, 4])) }
                    Circle().fill(.white).frame(width: 7, height: 7).shadow(color: .white, radius: 5).offset(x: w - 3.5, y: h * (1 - (c.flow.last ?? 0) / top) - 3.5)
                }.animation(Motion.calm ? nil : .linear(duration: 0.5), value: c.flow) }.frame(height: 46)
            HStack(alignment: .top) { figure(Self.speed(speed), "Coming in"); Spacer(); if c.need > 0 { figure(Self.speed(c.need), "Film needs"); Spacer() }; figure(c.peers.map { "\($0)" } ?? "\(Int(c.here)) of \(c.goal) s", c.peers == nil ? "Loaded" : c.peers == 1 ? "Peer" : "Peers") }
        }
    }
    private func figure(_ v: String, _ n: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(v).font(.system(size: 15, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).animation(Motion.small, value: v); Text(n).font(.system(size: 11, weight: .medium)).opacity(0.65) }.fixedSize() }
    struct AnimatableVector: VectorArithmetic { var v: [Double]; init(_ a: [Double], _ n: Int, _ top: Double) { v = Array(repeating: 0, count: max(0, n - a.count)) + a.suffix(n).map { min(1, $0 / top) } }; private init(raw: [Double]) { v = raw }
        static var zero: Self { .init(raw: []) }
        private static func mix(_ a: Self, _ b: Self, _ f: (Double, Double) -> Double) -> Self { let n = max(a.v.count, b.v.count); return .init(raw: (0..<n).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) }) }
        static func + (a: Self, b: Self) -> Self { mix(a, b, +) }; static func - (a: Self, b: Self) -> Self { mix(a, b, -) }; mutating func scale(by k: Double) { for i in v.indices { v[i] *= k } }; var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } } }
    struct Curve: Shape { var points: AnimatableVector, closed = true; var animatableData: AnimatableVector { get { points } set { points = newValue } }
        func path(in r: CGRect) -> Path { let v = points.v; guard v.count > 1 else { return Path() }; let q = v.enumerated().map { CGPoint(x: r.width * Double($0.offset) / Double(v.count - 1), y: r.height * (1 - $0.element)) }
            return Path { p in p.move(to: q[0]); for i in 1..<q.count { let m = (q[i - 1].x + q[i].x) / 2; p.addCurve(to: q[i], control1: .init(x: m, y: q[i - 1].y), control2: .init(x: m, y: q[i].y)) }; if closed { p.addLine(to: .init(x: r.width, y: r.height)); p.addLine(to: .init(x: 0, y: r.height)); p.closeSubpath() } } } }
}
