import SwiftUI

/// The film has run out by itself and gathers a cushion before it goes on. This knows how big that cushion has to be, how much of it is here, and how long the rest will take at the pace it really comes in.
@MainActor final class Cushion: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var goal = 4          // seconds of film it needs to go on
    @Published private(set) var here = 0.0        // and how many of them have arrived
    @Published private(set) var words = "Loading"
    @Published private(set) var full = false      // everything is here: the beads run together
    private var since: Date?, shown = Date.distantPast, past: [(Date, Double)] = [], moved = Date(), said = Date.distantPast, ran = 0.0, was = -1.0, end: Task<Void, Never>?
    /// The film runs. After a while of that, a stop has nothing to do with what you did.
    func runs(_ t: Double) { if was >= 0, t > was, t - was < 2 { ran += t - was }; was = t; if since != nil || on { done() } }
    /// You went somewhere, or paused.
    func moot() { ran = 0; was = -1; since = nil; if on, !full { end?.cancel(); on = false } }
    /// It stands still. `need`: how much film it wants, `have`: how much of that is here, both in seconds.
    func lacks(_ need: Double, _ have: Double, crowd: Bool) {
        let now = Date(); if since == nil { since = now; end?.cancel(); full = false; goal = max(1, Int(need.rounded(.up))); here = 0; past = []; moved = now; words = "Loading" }
        if Int(need.rounded(.up)) > goal { goal = Int(need.rounded(.up)) }
        let h = min(Double(goal) * 0.97, max(0, have)); if h > here + 0.02 { here = h; moved = now }   // it never goes back
        past.append((now, here)); past.removeAll { now.timeIntervalSince($0.0) > 8 }
        if !on, now.timeIntervalSince(since!) > (ran > 3 ? 0.6 : 4) { on = true; shown = now }          // right after a jump you know why it loads
        guard now.timeIntervalSince(said) > 1 else { return }; said = now; let w = say(now, crowd); if w != words { words = w }
    }
    private func say(_ now: Date, _ crowd: Bool) -> String {
        if now.timeIntervalSince(moved) > 8 { return crowd ? "Waiting for peers" : "Waiting for the server" }
        guard let a = past.first, now.timeIntervalSince(a.0) > 2, here - a.1 > 0.1 else { return "Loading" }
        let s = (Double(goal) - here) / ((here - a.1) / now.timeIntervalSince(a.0)); return s < 4 ? "Almost ready" : s < 57 ? "\(max(1, Int((s / 5).rounded())) * 5) seconds" : s < 90 ? "1 minute" : s < 3000 ? "\(Int((s / 60).rounded())) minutes" : "Very slow connection"
    }
    private func done() { since = nil; ran = 0; guard on, !full else { return }; full = true; here = Double(goal); words = ""
        end = Task { [weak self] in let left = max(0.75, 1.3 + (self?.shown.timeIntervalSinceNow ?? 0)); try? await Task.sleep(for: .seconds(left)); guard !Task.isCancelled else { return }; self?.on = false } }
    func reset() { end?.cancel(); since = nil; ran = 0; was = -1; on = false; full = false; here = 0; past = [] }
}

/// A drop of clear glass that grows out of the top edge while the film gathers itself. A few words and one line of light, which runs on evenly and glows where it is just arriving. When the film goes on, the words slip away, the glass closes around the full line, and it goes back up into the edge. It covers nothing and takes no clicks.
struct Refill: View {
    @ObservedObject var c: Cushion
    private var part: Double { c.full ? 1 : min(1, max(0.03, c.here / Double(max(1, c.goal)))) }
    var body: some View {
        HStack(spacing: c.full ? 0 : 14) {
            Text(c.words).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize().contentTransition(.numericText()).shadow(color: .black.opacity(0.35), radius: 3).frame(width: c.full ? 0 : nil, alignment: .trailing).clipped()
            Ray(part: part, on: c.on && !c.full).frame(width: 104, height: 4)
        }.padding(.horizontal, 17).frame(height: c.full ? 20 : 36).background { Capsule().fill(.black.opacity(0.26)) }.glassEffect(.clear, in: .capsule).environment(\.colorScheme, .dark).foregroundStyle(.white)
            .animation(Motion.travel, value: c.full).animation(Motion.travel, value: c.words)
            .scaleEffect(x: c.on ? 1 : 0.34, y: c.on ? 1 : 0.2, anchor: .top).offset(y: c.on ? 16 : -44).animation(c.on ? Motion.travel : Motion.sink, value: c.on)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(c.words), \(Int(c.here)) of \(c.goal) seconds ready").accessibilityHidden(!c.on)
    }
    /// The line. Its end is the brightest part and breathes a little, so it lives even while nothing arrives.
    private struct Ray: View { let part: Double, on: Bool
        var body: some View { GeometryReader { g in let w = max(g.size.height, g.size.width * part)
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.2))
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.72), .white], startPoint: .leading, endPoint: .trailing)).frame(width: w)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || Motion.calm)) { t in let s = 0.5 + 0.5 * sin(t.date.timeIntervalSinceReferenceDate * 2.2); Circle().fill(.white).frame(width: 9, height: 9).blur(radius: 3.5).scaleEffect(0.8 + 0.7 * s) }.offset(x: w - 7)
            }.animation(Motion.calm ? nil : .linear(duration: 0.6), value: part) } } }
}
