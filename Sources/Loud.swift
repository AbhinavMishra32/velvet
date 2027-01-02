import SwiftUI

/// How loud films are, for all of them. It lies beneath every fade the app makes, so a scene still goes out and comes back as it should, only quieter.
@MainActor final class Loud: ObservableObject {
    static let shared = Loud(); @Published private(set) var level: Float; @Published private(set) var mute = false; @Published private(set) var seen = false; private var gone: Task<Void, Never>?
    init() { level = Taste.store.object(forKey: "loud") as? Float ?? 1; lay() }
    var heard: Float { mute ? 0 : level }
    private func lay() { Fader.house = pow(heard, 2.6) }
    func step(_ d: Float, _ p: PlayerModel) { let n = min(1, max(0, ((mute && d > 0 ? level : level + d) * 16).rounded() / 16)); put(n, off: false, p) }
    func hush(_ p: PlayerModel) { put(level == 0 && !mute ? 0.5 : level, off: level == 0 ? false : !mute, p) }
    private func put(_ n: Float, off: Bool, _ p: PlayerModel) {
        withAnimation(Motion.small) { level = n; mute = off; seen = true }; Taste.store.set(n, forKey: "loud"); lay(); p.fader.set(p.fader.heard); Tape.shared.follow()
        gone?.cancel(); gone = Task { [weak self] in try? await Task.sleep(for: .seconds(1.1)); if !Task.isCancelled { withAnimation(Motion.sink) { self?.seen = false } } }
    }
}
/// A line of light at the top of the film. It is as long as the film is loud, and leaves again by itself.
struct LoudLine: View {
    @ObservedObject private var l = Loud.shared
    var body: some View {
        HStack(spacing: 14) { Image(systemName: l.heard == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: Double(l.heard)).font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 24, alignment: .trailing)
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.24)); Capsule().fill(.white).frame(width: max(l.heard > 0 ? 3 : 0, 168 * CGFloat(l.heard))) }.frame(width: 168, height: 3) }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.55), radius: 9).padding(.top, 30).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).offset(y: l.seen ? 0 : -90).allowsHitTesting(false).accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(l.heard * 100)) percent").accessibilityHidden(!l.seen)
    }
}
