import SwiftUI

/// The page is being photographed for the lens. macOS can't photograph its own kind of views and puts a yellow sign with a red bar in their place, so whatever holds one leaves it out or shows what it last drew.
private struct Photo: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var photo: Bool { get { self[Photo.self] } set { self[Photo.self] = newValue } } }

/// The way from a film's page into the film. It fills the time the film needs to load and never adds any.
final class Show: ObservableObject {
    /// What the whole window depends on. Everything that changes in one step is told once: inside an animation the window would be worked out anew for every single word of it.
    struct Way: Equatable { var on = false, dark = false, opened = false }
    @Published private var way = Way()
    var on: Bool { way.on }
    var dark: Bool { get { way.dark } set { if newValue != way.dark { way.dark = newValue } } }   // the lights are going down
    var opened: Bool { way.opened }   // the film is visible
    /// What only the opening itself depends on. The pages behind it never hear of this.
    final class Near: ObservableObject { struct Now: Equatable { var given = false, quiet = false, homing = false, edges = false }; @Published fileprivate(set) var now = Now() }
    let near = Near()
    var given: Bool { get { near.now.given } set { if newValue != given { near.now.given = newValue } } }     // the lens has the page's picture now, and the film comes out of it
    var quiet: Bool { near.now.quiet }     // the words have said enough
    var homing: Bool { near.now.homing }   // the film goes back into its page
    var edges: Bool { get { near.now.edges } set { if newValue != edges { near.now.edges = newValue } } }     // and the page has reached the places the film never covered
    private func step(_ f: (inout Way, inout Near.Now) -> Void) { var w = way, n = near.now; f(&w, &n); if n != near.now { near.now = n }; if w != way { way = w } }
    var picture: (() -> CGImage?)?    // the page exactly as it stands there
    var veil: (() -> (CGImage, CGSize, CGSize)?)?   // what lies over the picture, and the sizes of the window and the page
    var barred: (() -> Bool)?         // the film leaves black edges in this window
    private var run: Task<Void, Never>?, hand: Task<Void, Never>?

    @MainActor func begin(_ p: PlayerModel) {
        Tape.shared.warm(); guard !Motion.calm else { return }; run?.cancel(); hand?.cancel(); step { w, n in w = Way(on: true); n = Near.Now() }
        run = Task { @MainActor [weak p] in
            func wait(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
            do {
                try await wait(20); withAnimation(.spring(response: 0.9, dampingFraction: 0.95)) { dark = true }; try await wait(260)
                if let p { hand = Task { @MainActor [weak self, weak p] in guard let p, await p.arrive({ self?.picture?() }, veil: { self?.veil?() }), !Task.isCancelled, let self, self.on else { return }; self.given = true } }
                while let p, !p.rolling, p.error == nil { try await wait(20) }   // the words stay for as long as there is anything to wait for
                guard let p else { return }; if !p.progress.isEmpty, p.error == nil { p.loaded = 1; try await wait(220) }; step { $1.quiet = true }   // they fill with light, then leave
                let late = Date(); while !given, p.error == nil, -late.timeIntervalSinceNow < 1.5 { try await wait(15) }
                if given { step { w, _ in w.opened = true }; Task { @MainActor in await p.emerge() } } else { hand?.cancel(); p.net.recall = false; withAnimation(.spring(response: 1.0, dampingFraction: 0.96)) { step { w, _ in w.opened = true } } }; p.wake()   // the lens carries one picture into the other. Without it, the page parts in the middle
                try await wait(750); end(stay: true); p.wake()   // everything is reset here, or the page would come back without its buttons
            } catch {}
        }
    }
    /// Back while the film is still opening: everything returns the way it came.
    @MainActor func reverse() { Preview.shared.release(); run?.cancel(); hand?.cancel(); withAnimation(Motion.travel) { step { w, n in w.dark = false; w.opened = false; n.given = false; n.quiet = false } } }
    /// The page gets ready behind the running film: its picture alone, unseen, exactly where the lens will arrive.
    @MainActor func home() { run?.cancel(); hand?.cancel(); var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { step { w, n in w = Way(on: true, dark: true); n = Near.Now(given: true, quiet: true, homing: true) } } }
    /// `stay`: the film plays now, so the page's words and buttons stay away until it comes back.
    @MainActor func end(stay: Bool = false) { run?.cancel(); hand?.cancel(); picture = nil; veil = nil; barred = nil; if !given { Preview.shared.finish() }; step { w, n in w = Way(dark: stay); n = Near.Now() } }
}

struct Overture: View {
    @ObservedObject var show: Show; @ObservedObject var near: Show.Near; @ObservedObject var player: PlayerModel; let tile: Tile?, title: Title, lift: CGFloat, size: CGSize, full: CGSize   // full: the page as it was, so it stands still while the window closes in around it
    var body: some View {
        ZStack {
            page.frame(width: size.width, height: size.height).opacity(show.given ? 0 : 1).transaction(value: show.given) { $0.animation = nil }   // may be larger than the window, but never pushes the button away
            if show.homing, show.given { let (h, w) = bars; if h > 2 || w > 2 {   // on a full screen the page also comes in from the edges the film left black
                page.frame(width: size.width, height: size.height).mask { ZStack { VStack { Rectangle().frame(height: show.edges ? h : 0); Spacer(minLength: 0); Rectangle().frame(height: show.edges ? h : 0) }; HStack { Rectangle().frame(width: show.edges ? w : 0); Spacer(minLength: 0); Rectangle().frame(width: show.edges ? w : 0) } } } } }
            House(player: player, on: show.dark && player.error == nil && !show.opened && !show.quiet)
            Glow(show: show, near: near, player: player, size: size).allowsHitTesting(false)
            Because(why: player.why, on: show.dark && player.error == nil && !show.opened && !show.quiet) { player.why.leave(player) }
            Provenance(net: player.net, detail: player.detail, on: show.dark && player.error == nil && !show.opened && !show.quiet)
            Button { player.leave() } label: { Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).contentShape(Circle()) }.buttonStyle(.plain).modifier(Smoke(shape: Circle())).help("Back (Esc)")
                .padding(.leading, 92).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).offset(y: show.dark ? 0 : -80).opacity(show.opened ? 0 : 1).transaction(value: show.opened) { $0.animation = nil }
        }.frame(width: size.width, height: size.height).clipShape(Rectangle().inset(by: -240)).onChange(of: size, initial: true) { show.barred = { bars.0 > 2 || bars.1 > 2 }; show.picture = { shot(page) }; show.veil = { shot(ZStack { Color.white; Shade(); lights }.frame(width: full.width, height: full.height)).map { ($0, size, full) } } }
    }
    private var bars: (CGFloat, CGFloat) { let a = player.net.aspect; return (max(0, size.height - size.width / a) / 2, max(0, size.width - size.height * a) / 2) }
    /// The same page as a picture, for the lens.
    @MainActor private func shot(_ v: some View) -> CGImage? { let r = ImageRenderer(content: ZStack { Color.black; v }.frame(width: size.width, height: size.height).clipped().environment(\.colorScheme, .dark).environment(\.photo, true)); r.scale = min(2, 1920 / max(1, size.width)); return r.cgImage }
    private var lights: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .black.opacity(0.42), location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: full.height * 2.2).offset(y: show.dark && !show.homing ? full.height * 0.3 : -full.height * 1.7)   // the light leaves from top to bottom
    }
    /// The film's picture. It stays still while an opening grows from its middle, with the film already running behind.
    var page: some View {
        ZStack {
            Film(tile: tile, title: title, size: full, open: true, small: false, gone: show.dark, lift: lift).scaleEffect(show.dark ? 1.04 : 1)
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
    @ObservedObject var show: Show; @ObservedObject var near: Show.Near; @ObservedObject var player: PlayerModel; let size: CGSize; @StateObject private var words = Words()
    var body: some View {
        let talk = show.dark && player.error == nil && !show.opened && !show.quiet
        ZStack {
            TimelineView(.animation(paused: !show.on || show.homing)) { t in let f = words.light(player.loaded, t.date); ZStack {
                phrase(words.was, Letters(age: 9, gone: t.date.timeIntervalSince(words.left), fill: f)); phrase(words.now, Letters(age: t.date.timeIntervalSince(words.since), gone: nil, fill: f))
            } }.frame(width: size.width, height: Letters.tall).mask { LinearGradient(stops: [.init(color: .white, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }.accessibilityElement().accessibilityLabel(words.now)
        }.frame(width: size.width, height: size.height).onChange(of: talk ? player.progress : "", initial: true) { _, s in words.say(s) }
    }
    private func phrase(_ s: String, _ l: Letters) -> some View { Text(s).font(.system(size: 34, weight: .semibold)).tracking(-0.4).foregroundStyle(.white).fixedSize().textRenderer(l).frame(height: Letters.tall).shadow(color: .black.opacity(0.45), radius: 14) }
}

/// A file's name. It breaks where its words end, and can be copied.
struct FileName: View { let name: String, size: CGFloat
    var body: some View { Text(name.replacingOccurrences(of: "([._\\-])", with: "$1\u{200B}", options: .regularExpression)).font(.system(size: size, weight: .medium)).foregroundStyle(.white.opacity(0.8)).help(name).accessibilityLabel(name)
        .contextMenu { Button("Copy File Name") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(name, forType: .string) } } }
}

/// At the foot of the opening: what you are about to see, and where it comes from. The bolt stands there only when your debrid service really has it. Which file it is waits behind the small i.
struct Provenance: View {
    @ObservedObject var net: Signal; let detail: String, on: Bool; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var told = false }
    var body: some View {
        let from = net.house.isEmpty ? detail : net.house, more = [[net.size, net.make.say].filter { !$0.isEmpty }.joined(separator: "  ·  "), net.aside.hasSuffix(".") ? String(net.aside.dropLast()) : net.aside].filter { !$0.isEmpty }, told = o.told && !net.file.isEmpty
        VStack(spacing: 12) {
            if told { VStack(spacing: 6) { FileName(name: net.file, size: 13); ForEach(more, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) } }.multilineTextAlignment(.center).lineLimit(3).frame(maxWidth: 560).padding(.bottom, 4).transition(.blurReplace) }
            HStack(spacing: 9) { Badges(labels: net.tags.filter { $0 != "Surround" }, k: 1.15, all: true); if !net.make.poor { Stamp(make: net.make, k: 1.15) } }.foregroundStyle(.white.opacity(0.85)).frame(height: net.tags.isEmpty && net.make == .plain ? 0 : 16)
            HStack(spacing: 7) {
                if !net.house.isEmpty { Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold)).transition(.blurReplace) }
                if !from.isEmpty { Text(from).monospacedDigit().contentTransition(.numericText()) }
                if !net.file.isEmpty { Button { withAnimation(Motion.panel) { o.told.toggle() } } label: { Image(systemName: o.told ? "info.circle.fill" : "info.circle").font(.system(size: 13, weight: .medium)).contentTransition(.symbolEffect(.replace)).frame(width: 28, height: 28).contentShape(Circle()) }.buttonStyle(Press()).help(o.told ? "Hide the file" : "Which file is this?").accessibilityLabel("File").accessibilityValue(net.file) }
            }.font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6)).frame(height: 28)
        }.shadow(color: .black.opacity(0.45), radius: 10).fixedSize(horizontal: false, vertical: true).animation(Motion.small, value: from).animation(Motion.small, value: net.tags)
            .padding(.bottom, 26).offset(y: on ? 0 : 24).opacity(on ? 1 : 0).blur(radius: on ? 0 : 6).animation(Motion.travel, value: on).allowsHitTesting(on).accessibilityHidden(!on)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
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
