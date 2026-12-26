import SwiftUI

/// The way from a film's page into the film. It fills the time the film needs to load and never adds any.
final class Show: ObservableObject {
    @Published var on = false
    @Published var dark = false       // the lights are going down
    @Published var opened = false     // the film is visible
    @Published var given = false      // the lens has the page's picture now, and the film comes out of it
    var picture: (() -> CGImage?)?    // the page exactly as it stands there
    var veil: (() -> (CGImage, CGSize, CGSize)?)?   // what lies over the picture, and the sizes of the window and the page
    @Published var quiet = false      // the words have said enough
    @Published var homing = false     // the film goes back into its page
    @Published var edges = false      // and the page has reached the places the film never covered
    private var run: Task<Void, Never>?, hand: Task<Void, Never>?

    @MainActor func begin(_ p: PlayerModel) {
        Tape.shared.warm(); guard !Motion.calm else { return }; run?.cancel(); hand?.cancel(); on = true; dark = false; opened = false; given = false; quiet = false; homing = false; edges = false
        run = Task { @MainActor [weak p] in
            func wait(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
            do {
                try await wait(20); withAnimation(.spring(response: 0.9, dampingFraction: 0.95)) { dark = true }; try await wait(260)
                if let p { hand = Task { @MainActor [weak self, weak p] in guard let p, await p.arrive({ self?.picture?() }, veil: { self?.veil?() }), !Task.isCancelled, let self, self.on else { return }; self.given = true } }
                while let p, !p.rolling, p.error == nil { try await wait(20) }   // the words stay for as long as there is anything to wait for
                guard let p else { return }; if !p.progress.isEmpty, p.error == nil { p.loaded = 1; try await wait(220) }; quiet = true   // they fill with light, then leave
                let late = Date(); while !given, p.error == nil, -late.timeIntervalSinceNow < 1.5 { try await wait(15) }
                if given { opened = true; Task { @MainActor in await p.emerge() } } else { hand?.cancel(); p.net.recall = false; withAnimation(.spring(response: 1.0, dampingFraction: 0.96)) { opened = true } }; p.wake()   // the lens carries one picture into the other. Without it, the page parts in the middle
                try await wait(750); end(stay: true); p.wake()   // everything is reset here, or the page would come back without its buttons
            } catch {}
        }
    }
    /// Back while the film is still opening: everything returns the way it came.
    @MainActor func reverse() { Preview.shared.release(); run?.cancel(); hand?.cancel(); given = false; withAnimation(Motion.travel) { dark = false; opened = false; quiet = false } }
    /// The page gets ready behind the running film: its picture alone, unseen, exactly where the lens will arrive.
    @MainActor func home() { run?.cancel(); hand?.cancel(); var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { homing = true; edges = false; dark = true; opened = false; quiet = true; given = true; on = true } }
    /// `stay`: the film plays now, so the page's words and buttons stay away until it comes back.
    @MainActor func end(stay: Bool = false) { run?.cancel(); hand?.cancel(); picture = nil; veil = nil; if !given { Preview.shared.finish() }; on = false; dark = stay; opened = false; given = false; quiet = false; homing = false; edges = false }
}

struct Overture: View {
    @ObservedObject var show: Show; @ObservedObject var player: PlayerModel; let tile: Tile?, title: Title, lift: CGFloat, size: CGSize, full: CGSize   // full: the page as it was, so it stands still while the window closes in around it
    var body: some View {
        ZStack {
            page.frame(width: size.width, height: size.height).opacity(show.given ? 0 : 1).transaction(value: show.given) { $0.animation = nil }   // may be larger than the window, but never pushes the button away
            if show.homing, show.given { let a = player.net.aspect, h = max(0, size.height - size.width / a) / 2, w = max(0, size.width - size.height * a) / 2; if h > 2 || w > 2 {   // on a full screen the page also comes in from the edges the film left black
                page.frame(width: size.width, height: size.height).mask { ZStack { VStack { Rectangle().frame(height: show.edges ? h : 0); Spacer(minLength: 0); Rectangle().frame(height: show.edges ? h : 0) }; HStack { Rectangle().frame(width: show.edges ? w : 0); Spacer(minLength: 0); Rectangle().frame(width: show.edges ? w : 0) } } } } }
            Glow(show: show, player: player, size: size).allowsHitTesting(false)
            Button { player.leave() } label: { Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).contentShape(Circle()) }.buttonStyle(.plain).modifier(Smoke(shape: Circle())).help("Back (Esc)")
                .padding(.leading, 92).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).offset(y: show.dark ? 0 : -80).opacity(show.opened ? 0 : 1).transaction(value: show.opened) { $0.animation = nil }
        }.frame(width: size.width, height: size.height).clipShape(Rectangle().inset(by: -240)).onChange(of: size, initial: true) { show.picture = { shot(page) }; show.veil = { shot(ZStack { Color.white; Shade(); lights }.frame(width: full.width, height: full.height)).map { ($0, size, full) } } }
    }
    /// The same page as a picture, for the lens.
    @MainActor private func shot(_ v: some View) -> CGImage? { let r = ImageRenderer(content: ZStack { Color.black; v }.frame(width: size.width, height: size.height).clipped().environment(\.colorScheme, .dark)); r.scale = min(2, 1920 / max(1, size.width)); return r.cgImage }
    private var lights: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .black.opacity(0.42), location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: full.height * 2.2).offset(y: show.dark && !show.homing ? full.height * 0.3 : -full.height * 1.7)   // the light leaves from top to bottom
    }
    /// The film's picture. It stays still while an opening grows from its middle, with the film already running behind.
    var page: some View {
        ZStack {
            Film(tile: tile, title: title, size: full, open: true, small: false, gone: show.dark, lift: lift, depth: 0).scaleEffect(show.dark ? 1.04 : 1)
            lights
        }.frame(width: full.width, height: full.height).clipped().mask { VStack(spacing: show.opened ? full.height + 2 : 0) { Rectangle().frame(height: full.height / 2 + 0.5); Rectangle().frame(height: full.height / 2 + 0.5) } }
    }
}

/// Letters that rise one after another, sharpen as they arrive, and sink away again. They fill with light from left to right as the film loads.
struct Letters: TextRenderer {
    let age: Double, gone: Double?, fill: Double   // seconds since they came, since they were asked to leave, and how much has loaded
    static let tall: CGFloat = 52
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let all = layout.flatMap { $0 }.flatMap { $0 }; guard let a = all.first?.typographicBounds.rect.minX, let b = all.last?.typographicBounds.rect.maxX, b > a else { return }
        let light = (max(0, age - 0.7) / 2.2).truncatingRemainder(dividingBy: 1) * 1.8 - 0.4, edge = fill * 1.16 - 0.08
        for (i, g) in all.enumerated() {
            let t = age - Double(i) * 0.026, rise = t <= 0 ? 1 : exp(-8.5 * t) * (cos(5 * t) + 1.7 * sin(5 * t)), u = (gone ?? 0) - Double(i) * 0.007, sink = u <= 0 ? 0 : min(1, pow(u / 0.22, 2))
            let y = CGFloat(rise + sink) * Self.tall; guard y < Self.tall else { continue }
            let at = Double((g.typographicBounds.rect.midX - a) / (b - a)), d = at - light, lit = 1 / (1 + exp((at - edge) / 0.035))
            var c = ctx; c.translateBy(x: 0, y: y); let soft = min(1, abs(y) / Self.tall) * 8; if soft > 0.3 { c.addFilter(.blur(radius: soft)) }
            c.opacity = 0.34 + 0.66 * lit + 0.26 * (1 - lit) * exp(-d * d / 0.02); c.draw(g)
        }
    }
}

/// Lets one phrase leave before the next arrives, and gives each enough time to be read.
final class Words: ObservableObject {
    @Published private(set) var now = ""; @Published private(set) var was = ""; private(set) var since = Date.distantFuture, left = Date.distantPast; private var want = "", turn: Task<Void, Never>?, fill = 0.0, last = Date.distantPast
    /// Follows the real progress smoothly, frame by frame.
    func light(_ to: Double, _ now: Date) -> Double { let dt = min(0.1, max(0, now.timeIntervalSince(last))); last = now; fill = to < fill - 0.3 ? to : fill + (to - fill) * (1 - exp(-dt * (to >= 1 ? 14 : 3))); return fill }
    @MainActor func say(_ s: String) {
        guard s != want else { return }; want = s; turn?.cancel(); let hold = s.isEmpty || now.isEmpty ? 0 : max(0, 1.4 + since.timeIntervalSinceNow)
        turn = Task { @MainActor in try? await Task.sleep(for: .seconds(hold)); guard !Task.isCancelled, s != now else { return }
            let first = now.isEmpty; if !first { was = now; left = Date() }; since = Date().addingTimeInterval(first ? 0 : 0.26); now = s }
    }
}

/// Loading, told by the words themselves.
struct Glow: View {
    @ObservedObject var show: Show; @ObservedObject var player: PlayerModel; let size: CGSize; @StateObject private var words = Words()
    var body: some View {
        let talk = show.dark && player.error == nil && !show.opened && !show.quiet, small = talk && !player.detail.isEmpty
        ZStack {
            TimelineView(.animation(paused: !show.on)) { t in let f = words.light(player.loaded, t.date); ZStack {
                phrase(words.was, Letters(age: 9, gone: t.date.timeIntervalSince(words.left), fill: f)); phrase(words.now, Letters(age: t.date.timeIntervalSince(words.since), gone: nil, fill: f))
            } }.frame(width: size.width, height: Letters.tall).mask { LinearGradient(stops: [.init(color: .white, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }.accessibilityElement().accessibilityLabel(words.now)
            Text(player.detail).font(.system(size: 13, weight: .medium)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(.white.opacity(0.6)).fixedSize().animation(Motion.small, value: player.detail)
                .frame(height: 22).offset(y: small ? 0 : -24).animation(Motion.small, value: small).clipped().offset(y: 38)
        }.frame(width: size.width, height: size.height).onChange(of: talk ? player.progress : "", initial: true) { _, s in words.say(s) }
    }
    private func phrase(_ s: String, _ l: Letters) -> some View { Text(s).font(.system(size: 34, weight: .semibold)).tracking(-0.4).foregroundStyle(.white).fixedSize().textRenderer(l).frame(height: Letters.tall).shadow(color: .black.opacity(0.45), radius: 14) }
}

/// The same words for a film that comes back without the opening. They stand in its last scene, light up with what has loaded, and sink away when it plays.
struct Murmur: View {
    @ObservedObject var player: PlayerModel; @StateObject private var words = Words()
    var body: some View {
        TimelineView(.animation) { t in let f = words.light(player.poised ? 1 : player.loaded, t.date); ZStack { phrase(words.was, Letters(age: 9, gone: t.date.timeIntervalSince(words.left), fill: f)); phrase(words.now, Letters(age: t.date.timeIntervalSince(words.since), gone: nil, fill: f)) } }
            .frame(height: Letters.tall).mask { LinearGradient(stops: [.init(color: .white, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }.accessibilityElement().accessibilityLabel(words.now)
            .onChange(of: player.poised ? "" : player.progress, initial: true) { _, s in words.say(s) }
    }
    private func phrase(_ s: String, _ l: Letters) -> some View { Text(s).font(.system(size: 34, weight: .semibold)).tracking(-0.4).foregroundStyle(.white).fixedSize().textRenderer(l).frame(maxWidth: .infinity).frame(height: Letters.tall) }
}
