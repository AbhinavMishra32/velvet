import SwiftUI

/// How long it takes until the first film runs. The times are those this device needed the last times. What exactly happens is nobody's business but its own.
@MainActor final class Making: ObservableObject {
    static let shared = Making(); enum Step: Int { case fetch, watch, plan, cut, check }
    private(set) var step: Step?; private(set) var since = Date()
    private var pace: [Double] = { let l = UserDefaults.standard.array(forKey: "evening.pace") as? [Double] ?? []; return l.count == 5 ? l : [5, 9, 18, 3, 14] }()
    /// It only ever goes forward: a second cut doesn't make the wait begin again. `ran`: the film begins.
    func go(_ s: Step?, ran: Bool = false) { if let o = step, let s, s.rawValue <= o.rawValue, s != .fetch { return }
        if let o = step, ran || s?.rawValue == o.rawValue + 1 { pace[o.rawValue] = min(60, max(0.5, pace[o.rawValue] * 0.5 + -since.timeIntervalSinceNow * 0.5)); UserDefaults.standard.set(pace, forKey: "evening.pace") }; since = Date(); step = s }
    /// Seconds until the film begins, as far as one can know.
    func left(_ now: Date) -> Double { guard let s = step else { return 0 }; return max(0, pace[s.rawValue] - now.timeIntervalSince(since)) + pace[(s.rawValue + 1)...].reduce(0, +) }
    func time(_ now: Date) -> String { let l = left(now); return l < 4 ? "The first film starts any moment now" : "The first film starts in about \(Int((l / 5).rounded(.up)) * 5) seconds" }
}
/// What one reads while the first film gets ready: where it is reading about it right now, by the signs of the places themselves. What it found there is not said, because the film is going to say it.
struct Cutting: View {
    @ObservedObject private var web = Hearsay.shared
    var body: some View { let signs = web.pages.filter { $0.icon != nil }.prefix(7)
        VStack(alignment: .leading, spacing: 14) {
            if !signs.isEmpty { HStack(spacing: 10) { ForEach(signs) { p in if let i = p.icon { Image(decorative: i, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 7.5, style: .continuous)).help(p.host).transition(.focus) } } }.transition(.focus)
                Text("Reading what people say about it").font(Fit.body.weight(.semibold)).foregroundStyle(.white.opacity(0.9)).transition(.focus) }
            TimelineView(.periodic(from: .now, by: 1)) { t in let s = Making.shared.time(t.date); Text(s).font(Fit.note.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).contentTransition(.numericText(countsDown: true)).animation(Motion.small, value: s) }
        }.shadow(color: .black.opacity(0.35), radius: 12).accessibilityElement(children: .combine) }
}
