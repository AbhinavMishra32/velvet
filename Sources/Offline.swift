import Network
import SwiftUI

/// Whether there is an internet connection. Said once, when it goes, and what didn't load comes by itself when it is back.
@MainActor final class Offline: ObservableObject {
    static let shared = Offline(); @Published private(set) var down = false; @Published private(set) var said = false; var back: (() -> Void)?; private let eye = NWPathMonitor(); private var gone: Task<Void, Never>?
    func watch() { eye.pathUpdateHandler = { p in let d = p.status == .unsatisfied; Task { @MainActor in Offline.shared.turn(d) } }; eye.start(queue: .global(qos: .utility)) }
    private func turn(_ d: Bool) {
        gone?.cancel(); guard d else { if down { down = false; withAnimation(Motion.sink) { said = false }; back?() }; return }
        gone = Task { try? await Task.sleep(for: .seconds(2)); guard !Task.isCancelled, !down else { return }; down = true; withAnimation(Motion.rise) { said = true }; try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { withAnimation(Motion.sink) { said = false } } }   // changing from one network to another is no news
    }
}
/// One calm sentence at the foot of the page, and then it is gone.
struct OfflineLine: View {
    let off: Bool; @ObservedObject private var o = Offline.shared; @ObservedObject private var own = Own.shared
    var body: some View { let on = o.said && !off
        Text(own.titles.isEmpty ? "You\u{2019}re offline" : "You\u{2019}re offline. The films on this Mac still play.").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 22).frame(height: 44).modifier(Smoke(shape: Capsule(), still: true)).fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 32).offset(y: on ? 0 : 110).allowsHitTesting(false).accessibilityHidden(!on) }
}
