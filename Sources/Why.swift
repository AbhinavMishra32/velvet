import SwiftUI

/// What the film is waiting for, and how long it will be: one calm sentence under the words of the opening, the way somebody in a cinema would come in and tell you. It only says what is known. A time is only given once something really arrives.
@MainActor final class Why: ObservableObject {
    @Published private(set) var line = ""
    @Published private(set) var stuck = false     // nothing has come for so long that another version is the better idea
    var left: Double?                             // seconds, where the player itself knows better
    private var task: Task<Void, Never>?

    /// Everything the sentence depends on.
    struct State { var torrent = true, found = false, peers = 0, giving = 0, house = "", waited = 0.0, still = 0.0, left: Double?, slow = false, thing = "film" }   // found: it is known what is in the torrent. still: seconds since anything came
    static func say(_ s: State) -> String {
        if let l = s.left, s.still < 6 { return s.slow ? time(l) + "\nIt comes in slowly, so more is loaded first" : time(l) }
        guard s.waited > 3 else { return "" }
        guard s.torrent else { let who = s.house.isEmpty ? "the server" : s.house; return s.waited < 12 ? "Waiting for \(who)" : s.waited < 25 ? "\(s.house.isEmpty ? "The server" : s.house) is taking longer than usual" : "No answer from \(who) yet" }
        // How many they are stands at the foot and changes all the time. Here it would only make the sentence restless.
        if !s.found { return s.peers == 0 ? s.waited < 12 ? "Looking for people who share this \(s.thing)" : "Nobody who shares it has answered yet" : s.waited < 14 ? "Asking the people who share it for the \(s.thing)" : "Nobody has sent the list of files yet" }
        if s.peers == 0 { return s.still > 10 ? "Nobody is sharing it at the moment" : "Looking for people who share this \(s.thing)" }
        if s.giving > 0 || s.still < 2 { return s.still > 12 ? "You\u{2019}ve been let in, but nothing has arrived yet" : "The first pieces are on their way" }
        return s.still > 32 ? s.peers == 1 ? "The only peer hasn\u{2019}t let you in yet" : "None of the peers has let you in yet" : s.peers == 1 ? "Waiting for the only peer to let you in\nThis often takes half a minute" : "Waiting for your turn with the peers\nThis often takes half a minute"
    }
    /// Never more exact than it can be.
    static func time(_ s: Double) -> String { s < 4 ? "Begins in a moment" : s < 8 ? "Begins in a few seconds" : s < 27 ? "Begins in about \(Int((s / 5).rounded(.up)) * 5) seconds" : s < 50 ? "Begins in less than a minute" : s < 90 ? "Begins in about a minute" : s < 3000 ? "Begins in about \(Int((s / 60).rounded())) minutes" : "This will take very long" }

    func watch(_ p: PlayerModel) {
        task?.cancel(); set("", false); left = nil
        task = Task { @MainActor [weak self, weak p] in let from = Date(); var first: Int64?, got = Int64(-1), moved = Date(), flow: [(Date, Int64)] = [], said = Date.distantPast
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)); guard let self, let p, !Task.isCancelled, p.visible, p.error == nil else { break }; if p.poised { break }
                let now = Date(); var s = State(); s.thing = p.thing; s.house = p.net.house; s.waited = now.timeIntervalSince(from); s.left = self.left
                if let t = p.stream { let x = t.status; s.found = x.state == 1; s.peers = Int(x.peers); s.giving = Int(x.giving); let n = Int64(x.received); if first == nil { first = n }; if n != got { got = n; moved = now }
                    flow.append((now, n)); flow.removeAll { now.timeIntervalSince($0.0) > 6 }; if s.found, let a = flow.first, n > a.1, now.timeIntervalSince(a.0) > 3.5 { let late = flow.last { now.timeIntervalSince($0.0) > 1.8 } ?? a, speed = max(Double(n - a.1) / now.timeIntervalSince(a.0), Double(n - late.1) / max(1, now.timeIntervalSince(late.0))), rate = Double(x.size) / 7200; s.slow = speed < rate
                        if s.left == nil { s.left = max(1, (Double(4 << 20) + rate * 10 - Double(n - (first ?? n))) / speed + 2) } } }
                else { s.torrent = false; if s.left != nil || p.ready { moved = now } }
                s.still = now.timeIntervalSince(moved); let l = Self.say(s), bad = s.still > (s.torrent ? 20 : 25) && s.waited > 20
                if l != self.line || bad != self.stuck, bad != self.stuck || now.timeIntervalSince(said) > 2.2 { said = now; self.set(l, bad) }   // a sentence stays long enough to be read
            }; if !Task.isCancelled { self?.set("", false) } }
    }
    private func set(_ l: String, _ s: Bool) { guard l != line || s != stuck else { return }; withAnimation(Motion.travel) { line = l; stuck = s } }
    /// Back to the film's page, where the other versions are.
    func leave(_ p: PlayerModel) { p.fail("It was taking too long to start.") }
}

/// The sentence itself, and the way out if it comes to that.
struct Because: View { @ObservedObject var why: Why; let on: Bool, other: () -> Void
    var body: some View { VStack(spacing: 20) {
        ZStack { Text(why.line).id(why.line).transition(.blurReplace) }.font(.system(size: 15, weight: .medium)).tracking(0.1).monospacedDigit().foregroundStyle(.white.opacity(0.68)).multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: 520, minHeight: 40, alignment: .top).allowsHitTesting(false)
        if why.stuck { Button(action: other) { Text("Choose Another Version").font(.system(size: 14, weight: .semibold)).padding(.horizontal, 20).frame(height: 40).contentShape(Capsule()) }.buttonStyle(Press()).modifier(Smoke(shape: Capsule())).transition(.blurReplace) } }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 12).fixedSize(horizontal: false, vertical: true).frame(height: 120, alignment: .top).offset(y: 92).opacity(on ? 1 : 0).blur(radius: on ? 0 : 8).animation(Motion.travel, value: on).allowsHitTesting(on).accessibilityHidden(!on) }
}
/// The lights in the house. They go down as the film comes closer, from the edges inwards, and the middle of the picture stays as it is.
struct House: View { @ObservedObject var player: PlayerModel; let on: Bool
    var body: some View { GeometryReader { g in RadialGradient(stops: [.init(color: .clear, location: 0.18), .init(color: .black.opacity(0.55), location: 0.68), .init(color: .black.opacity(0.92), location: 1)], center: .center, startRadius: 0, endRadius: hypot(g.size.width, g.size.height) / 2) }.opacity(on ? 0.15 + 0.85 * min(1, player.loaded) : 0).animation(Motion.calm ? nil : .easeInOut(duration: on ? 2.4 : 0.9), value: player.loaded).animation(Motion.calm ? nil : .easeInOut(duration: 0.9), value: on).allowsHitTesting(false) }
}
