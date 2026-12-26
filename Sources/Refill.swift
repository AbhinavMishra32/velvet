import SwiftUI

/// The film has run out by itself and gathers a cushion before it goes on. This knows how big that cushion has to be, how much of it is here, and how long the rest will take at the pace it really comes in.
@MainActor final class Cushion: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var goal = 4          // seconds of film it needs to go on
    @Published private(set) var here = 0.0        // and how many of them have arrived
    @Published private(set) var words = "Loading Ahead"
    @Published private(set) var full = false      // everything is here: the beads run together
    private var since: Date?, shown = Date.distantPast, past: [(Date, Double)] = [], moved = Date(), said = Date.distantPast, ran = 0.0, was = -1.0, end: Task<Void, Never>?
    /// The film runs. After a while of that, a stop has nothing to do with what you did.
    func runs(_ t: Double) { if was >= 0, t > was, t - was < 2 { ran += t - was }; was = t; if since != nil || on { done() } }
    /// You went somewhere, or paused.
    func moot() { ran = 0; was = -1; since = nil; if on, !full { end?.cancel(); on = false } }
    /// It stands still. `need`: how much film it wants, `have`: how much of that is here, both in seconds.
    func lacks(_ need: Double, _ have: Double, crowd: Bool) {
        let now = Date(); if since == nil { since = now; end?.cancel(); full = false; goal = max(1, Int(need.rounded(.up))); here = 0; past = []; moved = now; words = "Loading Ahead" }
        if Int(need.rounded(.up)) > goal { goal = Int(need.rounded(.up)) }
        let h = min(Double(goal) * 0.97, max(0, have)); if h > here + 0.02 { here = h; moved = now }   // it never goes back
        past.append((now, here)); past.removeAll { now.timeIntervalSince($0.0) > 8 }
        if !on, now.timeIntervalSince(since!) > (ran > 3 ? 0.6 : 4) { on = true; shown = now }          // right after a jump you know why it loads
        guard now.timeIntervalSince(said) > 1 else { return }; said = now; let w = say(now, crowd); if w != words { words = w }
    }
    private func say(_ now: Date, _ crowd: Bool) -> String {
        if now.timeIntervalSince(moved) > 8 { return crowd ? "Waiting for Peers" : "Waiting for the Server" }
        guard let a = past.first, now.timeIntervalSince(a.0) > 2, here - a.1 > 0.1 else { return "Loading Ahead" }
        let s = (Double(goal) - here) / ((here - a.1) / now.timeIntervalSince(a.0)); return s < 4 ? "Almost There" : s < 12 ? "About 10 Seconds" : s < 57 ? "About \(Int((s / 5).rounded()) * 5) Seconds" : s < 90 ? "About a Minute" : s < 3000 ? "About \(Int((s / 60).rounded())) Minutes" : "Very Slow Connection"
    }
    private func done() { since = nil; ran = 0; guard on, !full else { return }; full = true; here = Double(goal); words = "Playing"
        end = Task { [weak self] in let left = max(0.75, 1.3 + (self?.shown.timeIntervalSinceNow ?? 0)); try? await Task.sleep(for: .seconds(left)); guard !Task.isCancelled else { return }; self?.on = false } }
    func reset() { end?.cancel(); since = nil; ran = 0; was = -1; on = false; full = false; here = 0; past = [] }
}

/// A small piece of glass that comes down from the top edge. One bead for every second the film still needs. They fill from the left as the film arrives, and flow into one line when it goes on. It covers nothing and takes no clicks.
struct Refill: View {
    @ObservedObject var c: Cushion
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) { Text(c.words).contentTransition(.numericText()); Spacer(minLength: 8); Text("\(Int(c.here)) of \(c.goal) s").monospacedDigit().foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText(value: c.here)) }.font(.system(size: 13, weight: .semibold)).lineLimit(1).animation(Motion.small, value: c.words).animation(Motion.small, value: Int(c.here))
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !c.on || c.full || Motion.calm)) { t in let beat = 0.5 + 0.5 * sin(t.date.timeIntervalSinceReferenceDate * 3.2)
                HStack(spacing: c.full ? 0 : 3) { ForEach(0..<c.goal, id: \.self) { i in let part = min(1, max(0, c.here - Double(i))), next = !c.full && Int(c.here) == i
                    Rectangle().fill(.white.opacity(0.2 + (next ? 0.16 * beat : 0))).overlay(alignment: .leading) { GeometryReader { g in Rectangle().fill(.white).frame(width: g.size.width * part) } }
                        .clipShape(RoundedRectangle(cornerRadius: c.full ? 0 : 3, style: .continuous)).frame(height: next && !Motion.calm ? 6 + 2 * beat : 6) } }
                    .frame(height: 8).clipShape(Capsule()) }.animation(Motion.reach, value: c.here).animation(Motion.reach, value: c.full).animation(Motion.reach, value: c.goal)
        }.padding(.horizontal, 18).padding(.vertical, 13).frame(width: 272).modifier(Smoke(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), still: true))
            .scaleEffect(c.on ? 1 : 0.6, anchor: .top).offset(y: c.on ? 14 : -96).animation(c.on ? Motion.panel : Motion.sink, value: c.on)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(c.words), \(Int(c.here)) of \(c.goal) seconds ready").accessibilityHidden(!c.on)
    }
}
