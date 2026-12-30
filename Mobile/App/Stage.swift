import SwiftUI
import AVKit

/// The line that is spoken, in the letters of the system.
struct Spoken: View { @ObservedObject var c: Captions; let lift: CGFloat
    var body: some View { Text(c.line).font(.title3.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(.white).shadow(color: .black.opacity(0.9), radius: 2, y: 1).shadow(color: .black.opacity(0.6), radius: 8).padding(.horizontal, 24).frame(maxWidth: 760, maxHeight: .infinity, alignment: .bottom).transaction { $0.animation = nil }.padding(.bottom, 30).offset(y: 30 - lift).animation(.smooth(duration: 0.35), value: lift).allowsHitTesting(false) } }
/// Where the sound goes: the system's own list of headphones and speakers.
struct Route: UIViewRepresentable { func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .clear; v.activeTintColor = .clear; return v }; func updateUIView(_ v: AVRoutePickerView, context: Context) {} }

/// The film has the screen. One tap brings the controls, two at a side go ten seconds, a pinch fills the screen, a pull down leaves, and a finger along the left edge changes the brightness.
struct PlayerView: View {
    enum Tray { case none, sound, episodes, info }
    let show: Show; @StateObject private var reel: Reel; @EnvironmentObject private var finder: Finder; @EnvironmentObject private var theatre: Theatre
    /// How far the page has turned into the player, and whether it has arrived.
    @Own private var open: CGFloat = 0; @Own private var settled = false; @Own private var leaving = false; @Own private var long = false; @Own private var side = 90.0; @Own private var shape = CGSize(width: 16, height: 9); @Own private var focus: CGFloat?
    @Own private var up = true; @Own private var fill = Bench.e["FILL"] != nil; @Own private var pull = 0.0; @Own private var hop = 0; @Own private var hide: Task<Void, Never>?; @Own private var tray = Tray.none; @Own private var locked = false; @Own private var light: Double?; @Own private var lit = 0.5; @Own private var edge = EdgeInsets(); @Own private var room = CGSize.zero; @FocusState private var keys: Bool
    init(show: Show, theatre: Theatre) { self.show = show; _reel = StateObject(wrappedValue: theatre.reclaim(show)) }
    private var now: Show { reel.show ?? show }; private var loading: Bool { !reel.ready || reel.lens.on && !reel.stage.isEmpty }
    var body: some View {
        keyed.onAppear { reel.finder = finder; reel.open(show); test(); keys = true; UIApplication.shared.isIdleTimerDisabled = true; enter() }.onDisappear { Turn.film(false); if theatre.aside !== reel { reel.close() }; UIApplication.shared.isIdleTimerDisabled = false }
            .onChange(of: fill) { _, f in reel.lens.fill = f }.onChange(of: reel.over) { _, o in if o { leave() } }.onChange(of: reel.ready) { _, r in if r { wake() } }
            .sensoryFeedback(.impact(flexibility: .soft), trigger: hop) { _, n in n != 0 }.sensoryFeedback(.selection, trigger: fill).sensoryFeedback(.impact, trigger: locked)
    }
    private var keyed: some View {
        GeometryReader { g in whole(g.size).onChange(of: g.size, initial: true) { a, b in room = b; if Bench.e["REAL"] != nil { print("SIZE", a, b, CACurrentMediaTime()) } }.onChange(of: g.safeAreaInsets, initial: true) { _, e in edge = e } }
            .statusBarHidden(!up || UIDevice.current.userInterfaceIdiom == .phone).persistentSystemOverlays(up && !locked ? .automatic : .hidden).defersSystemGestures(on: locked ? .all : []).presentationBackground(.clear).focusable().focused($keys).focusEffectDisabled()
            .onKeyPress(.space) { reel.toggle(); wake(); return .handled }.onKeyPress(.leftArrow) { jump(-10); return .handled }.onKeyPress(.rightArrow) { jump(10); return .handled }.onKeyPress(.escape) { if tray != .none { close() } else { leave() }; return .handled }
    }
    private func whole(_ z: CGSize) -> some View {
        ZStack {
            Color.black.opacity((1 - min(0.6, pull / 500)) * min(1, open * (leaving ? 1 : 2.4))).ignoresSafeArea()
            picture.opacity(leaving ? min(1, open * 1.8) : show.from == nil ? min(1, open * 2.5) : 1).offset(y: pull).scaleEffect(1 - min(0.12, pull / 2500))
            if settled { touch(z)
            if !reel.dragging, tray != .episodes, tray != .info { Spoken(c: reel.captions, lift: up && !locked ? 112 : 30).padding(.horizontal, z.width > z.height ? 150 : 0).transition(.blurReplace) }
            if hop != 0, !up { hopped(z.width > z.height) }
            if reel.problem.isEmpty { Pill(c: reel.cushion, stage: reel.stage, pace: reel.pace, first: loading && long || reel.slow, wide: min(z.width, z.height) > 600) }
            if !reel.problem.isEmpty { trouble } else if locked { if up { unlock.transition(.blurReplace) } } else { front(z) } }
        }.frame(width: z.width, height: z.height).animation(.easeInOut(duration: 0.3), value: loading).animation(Motion.panel, value: tray).animation(Motion.small, value: reel.dragging)
    }
    private var signs: [String] { Bench.e["MARKS"].map { $0.components(separatedBy: ",") } ?? reel.marks }
    /// One margin for everything: the timeline, the words under it and the icons above all begin and end on the same line. It keeps clear of the camera and is the same on both sides.
    private func side(_ z: CGSize) -> CGFloat { z.width > z.height ? max(0, 60 - edge.leading) : 22 }
    private func foot(_ z: CGSize) -> CGFloat { max(4, 24 - edge.bottom) }
    @ViewBuilder private func front(_ z: CGSize) -> some View { let flat = z.width > z.height
        controls(z, flat).foregroundStyle(.white).opacity(up || loading ? 1 - min(1, pull / 120) : 0).allowsHitTesting(up || loading)
        if flat, !loading, !reel.dragging, tray == .none || light != nil { Slide(value: light ?? lit).padding(.leading, side(z)).frame(maxWidth: .infinity, alignment: .leading).offset(y: -18).opacity(up || light != nil ? 1 : 0).allowsHitTesting(false).transition(.blurReplace) }
        if tray == .sound { sounds(z, flat) }
        if tray == .episodes { Others(reel: reel, side: side(z)) { e in close(); if e.id != now.episode?.id { reel.turn(to: e) } }.frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, foot(z)).transition(.move(edge: .bottom).combined(with: .opacity)) }
        if tray == .info { about(z).transition(.opacity.combined(with: .offset(y: 24))) }
        if let o = reel.offer, tray == .none, !reel.dragging { offered(o, z) }
    }
    private func controls(_ z: CGSize, _ flat: Bool) -> some View { ZStack {
        if !loading { shade.transition(.opacity) }; if !loading, !reel.dragging, tray == .none { transport(flat).offset(y: flat ? -18 : 0).transition(.blurReplace) }
        VStack(spacing: 0) { if !reel.dragging { head.transition(.blurReplace) }; Spacer(minLength: 0); if !loading, tray != .episodes, tray != .info { bottom(z, flat).transition(.blurReplace) } }.padding(.horizontal, side(z)).padding(.top, flat ? 20 : 6).padding(.bottom, foot(z)) } }
    private func sounds(_ z: CGSize, _ flat: Bool) -> some View { let w: CGFloat? = flat ? 340 : nil, h: CGFloat? = flat ? nil : z.height * 0.5, at: Alignment = flat ? .trailing : .bottom, edge: Edge = flat ? .trailing : .bottom
        return Sounds(reel: reel, c: reel.captions) { close() }.frame(width: w, height: h).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: at).padding(flat ? 14 : 10).transition(.move(edge: edge).combined(with: .opacity)) }
    private func offered(_ o: Reel.Offer, _ z: CGSize) -> some View { next(o).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, side(z)).padding(.bottom, up ? 108 : 28).animation(Motion.rise, value: up).transition(.move(edge: .bottom).combined(with: .opacity)) }
    private var picture: some View { Rising(open: open, from: show.from, focus: focus, over: show.trail?.shown == true ? 1 : 1.05, shape: shape, side: side, phone: Bench.phone, soft: show.soft && !leaving, still: show.trail == nil) { whole, end in ZStack {
        if !reel.ready { if let t = show.trail, t.shown { Reeled(trailer: t, here: !leaving).scaleEffect(t.cut) } else if show.url == nil || !show.art.isEmpty { Art(url: show.art, px: 1920, bare: true) } }
        Screen(player: reel.player, gravity: fill ? .resizeAspectFill : .resizeAspect, made: { reel.attach($0) }, kept: (reel.sheet, { reel.sheet = $0 })).frame(width: end.width, height: end.height).opacity(reel.ready ? 1 : 0)
        Under(lens: reel.lens).onChange(of: end, initial: true) { _, e in reel.lens.view = e } } } }
    /// The words on the page have sunk already. Now its picture grows into the screen, in one movement.
    private func enter() {
        _ = Beat("in", 1.8); if let s = Bench.e["LEAVE"].flatMap(Double.init) { Task { try? await Task.sleep(for: .seconds(s)); leave() } }
        side = Turn.way; if let t = show.trail, t.shown { let z = t.player.currentItem?.presentationSize ?? .zero; if z.width > 0 { shape = z } } else if let i = Images.shared.ready(show.art, 1920) { shape = CGSize(width: i.width, height: i.height); focus = Relief.place(show.art) ?? 0.5 }
        Task { try? await Task.sleep(for: .seconds(3)); withAnimation(.easeInOut(duration: 0.5)) { long = true } }
        if Motion.calm { Turn.film(true); withAnimation(.easeInOut(duration: 0.25)) { open = 1 } completion: { settled = true; wake() }; return }
        guard Bench.phone else { withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 0.8)) { open = 1 } completion: { settle() }; return }
        withAnimation(.timingCurve(0.4, 0, 0.75, 1, duration: 0.5)) { open = half } completion: { Task { guard !leaving else { return }; await turned(true); guard !leaving else { return }; withAnimation(.timingCurve(0.2, 0, 0.2, 1, duration: 0.55)) { open = 1 } completion: { settle() } } }
    }
    private let half: CGFloat = 0.65
    private func settle() { guard !leaving else { return }; withAnimation(.easeInOut(duration: 0.3)) { settled = true }; wake() }
    /// The system turns while there is nothing to see but light. It takes as long as it takes.
    private func turned(_ flat: Bool) async { Turn.film(flat, quiet: true); for _ in 0..<50 { if (room.width > room.height) == flat { break }; try? await Task.sleep(for: .milliseconds(16)) }; try? await Task.sleep(for: .milliseconds(40)) }
    /// And back: the film turns upright again, sinks into the page and becomes its picture.
    private func leave() { guard !leaving else { return }; theatre.going = true; _ = Beat("out", 1.4); withAnimation(.easeOut(duration: 0.18)) { settled = false; tray = .none; locked = false }; if theatre.aside !== reel { reel.hush() }; side = Turn.way
        Task { try? await Task.sleep(for: .milliseconds(100)); leaving = true; if Motion.calm || !Bench.phone { Turn.film(false); withAnimation(Motion.calm ? .easeInOut(duration: 0.25) : .timingCurve(0.5, 0, 0.2, 1, duration: 0.7)) { open = 0; pull = 0 } completion: { theatre.leave() }; return }
            withAnimation(.timingCurve(0.4, 0, 0.75, 1, duration: 0.38)) { open = half; pull = 0 } completion: { Task { await turned(false); withAnimation(.timingCurve(0.2, 0, 0.2, 1, duration: 0.6)) { open = 0 } completion: { theatre.leave() } } } } }
    /// Tells the view when the lens comes and goes.
    private struct Under: View { @ObservedObject var lens: Lens; var body: some View { Glass(lens: lens).allowsHitTesting(false).accessibilityHidden(true) } }

    // MARK: fingers
    private func touch(_ z: CGSize) -> some View {
        Color.clear.contentShape(Rectangle()).ignoresSafeArea()
            .gesture(SpatialTapGesture(count: 2).onEnded { v in guard !locked, tray == .none else { return }; let x = v.location.x / z.width; if x < 0.4 { jump(-10) } else if x > 0.6 { jump(10) } else { withAnimation(Motion.travel) { fill.toggle() } } }.exclusively(before: TapGesture().onEnded { tray == .none ? flip() : close() }))
            .simultaneousGesture(MagnifyGesture().onEnded { v in guard !locked else { return }; withAnimation(Motion.travel) { fill = v.magnification > 1 } })
            .simultaneousGesture(DragGesture(minimumDistance: 18).onChanged { v in guard !locked, tray == .none, abs(v.translation.height) > abs(v.translation.width) || light != nil || pull > 0 else { return }
                if v.startLocation.x < z.width * 0.16, z.width > z.height { if light == nil { lit = Double(screen?.brightness ?? 0.5) }; let b = min(1, max(0, lit - v.translation.height / (z.height * 0.8))); withAnimation(Motion.small) { light = b }; screen?.brightness = CGFloat(b) } else { pull = max(0, v.translation.height) } }
                .onEnded { v in if light != nil { withAnimation(Motion.sink) { light = nil } } else if pull > 120 || v.predictedEndTranslation.height > 500 && pull > 0 { leave() } else { withAnimation(Motion.rise) { pull = 0 } } })
            .accessibilityLabel("Video").accessibilityAction { flip() }
    }
    private var screen: UIScreen? { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen }
    private func flip() { withAnimation(.easeInOut(duration: 0.25)) { up.toggle() }; if up { wake() } }
    private func close() { tray = .none; wake() }
    private func wake() { if light == nil { lit = Double(screen?.brightness ?? 0.5) }; hide?.cancel(); hide = Task { @MainActor in try? await Task.sleep(for: .seconds(4)); if Bench.e["UP"] != nil { return }; while !Task.isCancelled, up { if reel.playing, reel.ready, !reel.dragging, tray == .none { withAnimation(.easeInOut(duration: 0.4)) { up = false }; return }; try? await Task.sleep(for: .milliseconds(250)) } } }   // asked again until it is so: a film that is just loading would keep them there for good
    /// The finger has left the timeline: it goes, and the new place has the screen. A film that is paused keeps it.
    private func landed() { guard reel.playing, tray == .none else { return }; hide?.cancel(); hide = Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); if !Task.isCancelled, !reel.dragging, reel.playing, tray == .none { withAnimation(.easeInOut(duration: 0.35)) { up = false } } } }
    private func jump(_ s: Int) { guard reel.ready else { return }; reel.seek(reel.time + Double(s)); let same = hop.signum() == s.signum(); withAnimation(Motion.small) { hop = same ? hop + s : s }; let now = hop; wake(); Task { @MainActor in try? await Task.sleep(for: .milliseconds(700)); if hop == now { withAnimation(Motion.sink) { hop = 0 } } } }

    // MARK: what stands on the picture
    /// Dark only where something is to be read, and gone before the middle of the picture, in a curve without an edge.
    private var shade: some View { ZStack { Color.black.opacity(reel.dragging ? 0.1 : 0.22); LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0), .init(color: .black.opacity(0.3), location: 0.13), .init(color: .clear, location: 0.32), .init(color: .clear, location: 0.52), .init(color: .black.opacity(0.36), location: 0.74), .init(color: .black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom) }.ignoresSafeArea().allowsHitTesting(false) }
    /// Two taps at a side while nothing else is on the screen: only that one ring shows itself, in the place it always has.
    private func hopped(_ flat: Bool) -> some View { HStack(spacing: 0) { Skip(ahead: false, hop: hop) {}.opacity(hop < 0 ? 1 : 0); Spacer(); Skip(ahead: true, hop: hop) {}.opacity(hop > 0 ? 1 : 0) }.foregroundStyle(.white).frame(maxWidth: flat ? 480 : 300).offset(y: flat ? -18 : 0).allowsHitTesting(false).transition(.opacity) }
    /// Above: the way out and what is on, and what concerns the screen itself.
    private var head: some View { HStack(alignment: .center, spacing: 4) { icon(.close, "Close", .leading) { leave() }
        if !loading { VStack(alignment: .leading, spacing: 3) { Text(now.name).font(.headline).lineLimit(1); if !now.small.isEmpty { Text(now.small).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.66)).lineLimit(1) } }.transition(.blurReplace) }
        Spacer(minLength: 12)
        if !loading { HStack(spacing: 6) { ZStack { Glyph(kind: .air); Route() }.frame(width: 44, height: 44).accessibilityLabel("Sound Output"); if reel.floats { icon(.float, "Picture in Picture") { reel.aside = { theatre.lay(reel); leave() }; reel.float() } }; icon(fill ? .shrink : .grow, fill ? "Fit to Screen" : "Fill Screen") { withAnimation(Motion.travel) { fill.toggle() }; wake() }; icon(.unlock, "Lock the Screen", .trailing) { withAnimation(Motion.panel) { locked = true; up = false } } }.transition(.blurReplace) } }.shadow(color: .black.opacity(0.35), radius: 10) }
    /// The three of them stand far apart, each under a thumb.
    private func transport(_ flat: Bool) -> some View { HStack(spacing: 0) { Skip(ahead: false, hop: hop) { jump(-10) }; Spacer()
        Button { reel.toggle(); wake() } label: { let wait = reel.waiting && reel.playing; ZStack { Glyph(kind: .pause, size: 50).opacity(!wait && reel.playing ? 1 : 0).scaleEffect(reel.playing ? 1 : 0.8); Glyph(kind: .play, size: 50).opacity(!wait && !reel.playing ? 1 : 0).scaleEffect(reel.playing ? 0.8 : 1); if wait { Round(size: 46, line: 3).transition(.opacity) } }.shadow(color: .black.opacity(0.4), radius: 8).frame(width: 100, height: 100).contentShape(Circle()).animation(.easeOut(duration: 0.16), value: reel.playing).animation(.easeInOut(duration: 0.2), value: wait) }.buttonStyle(Touch()).accessibilityLabel(reel.playing ? "Pause" : "Play"); Spacer()
        Skip(ahead: true, hop: hop) { jump(10) } }.frame(maxWidth: flat ? 480 : 300) }
    /// What is on: its picture, its story, and in what quality it runs. The words stand on the film itself, which goes on behind them in the dark.
    private func about(_ z: CGSize) -> some View { let t = now.title, e = now.episode, kind = (t?.genres ?? []).first, long = e?.minutes.map { "\($0) min" } ?? (reel.long > 60 ? "\(Int(reel.long / 60)) min" : nil)
        return ZStack(alignment: .bottom) { LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .black.opacity(0.62), location: 0.35), .init(color: .black.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            HStack(alignment: .center, spacing: 24) {
                Art(url: e?.thumbnail ?? e?.still ?? t?.art, px: 700).frame(width: 214, height: 120).clipShape(.rect(cornerRadius: 12, style: .continuous)).overlay { Look.hair(12) }
                VStack(alignment: .leading, spacing: 5) { Text(now.name).font(.title3.weight(.bold)).lineLimit(1); Text(e?.story ?? t?.description ?? t?.story ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.86)).lineLimit(3)
                    HStack(spacing: 10) { Text([kind, long].compactMap { $0 }.joined(separator: " · ")).font(.footnote.weight(.semibold)); Marks(labels: signs, fine: true) }.foregroundStyle(.white.opacity(0.62)).padding(.top, 4) }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 6) { Button { reel.seek(0); close() } label: { Label("From Beginning", systemImage: "play.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.black).frame(width: 176, height: 44).background(.white, in: Capsule()) }.buttonStyle(Touch())
                    Button { if show.from == nil || show.home { theatre.visit = t }; leave() } label: { Text(t?.type == "series" ? "Go to Series" : "Go to Film").font(.subheadline.weight(.semibold)).frame(width: 176, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()) }
            }.padding(.horizontal, side(z)).padding(.bottom, foot(z) + 14) }.foregroundStyle(.white) }
    private func bottom(_ z: CGSize, _ flat: Bool) -> some View { VStack(alignment: .leading, spacing: 6) {
        if !signs.isEmpty, !reel.dragging, reel.offer == nil, tray == .none { Marks(labels: signs, fine: true).foregroundStyle(.white.opacity(0.72)).shadow(color: .black.opacity(0.35), radius: 10).frame(maxWidth: .infinity, alignment: .trailing).transition(.blurReplace) }
        Line(reel: reel) { wake() }.onChange(of: reel.dragging) { _, on in if !on { landed() } }
        if !reel.dragging { HStack(spacing: flat ? 30 : 18) {
            if reel.show?.title != nil || !reel.texts.isEmpty { word(.words, flat ? "Audio & Subtitles" : "Audio & Text", flat) { tray = .sound; hide?.cancel(); reel.lookUp() } }; pace(flat); if now.title != nil { word(.info, "Info", flat) { tray = .info; hide?.cancel() } }; Spacer(minLength: 0)
            if reel.show?.episode != nil { word(.episodes, "Episodes", flat) { tray = .episodes; hide?.cancel() } }; if let e = reel.coming { word(.next, flat ? "Next Episode" : "Next", flat) { reel.turn(to: e) } }
        }.shadow(color: .black.opacity(0.35), radius: 10).transition(.blurReplace) } } }
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]; private static func say(_ s: Float) -> String { s.formatted(.number.precision(.fractionLength(0...2))) + "×" }
    private func pace(_ flat: Bool) -> some View { Menu { Picker("Speed", selection: $reel.speed) { ForEach(Self.speeds, id: \.self) { Text($0 == 1 ? "Normal" : Self.say($0)).tag($0) } } } label: { label(.speed, reel.speed == 1 ? "Speed" : "Speed \(Self.say(reel.speed))", flat) }.buttonStyle(.plain) }
    private func label(_ i: Glyph.Kind, _ s: String, _ flat: Bool) -> some View { HStack(spacing: 7) { if flat { Glyph(kind: i, size: 21) }; Text(s).font(.subheadline.weight(.semibold)).lineLimit(1)}.fixedSize().frame(height: 44).contentShape(Rectangle()) }
    private func word(_ i: Glyph.Kind, _ s: String, _ flat: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { label(i, s, flat) }.buttonStyle(Touch()) }
    @ViewBuilder private func next(_ o: Reel.Offer) -> some View { switch o {
        case .skip(let p): Button { reel.accept() } label: { HStack(spacing: 9) { Text(p.kind == .intro ? "Skip Intro" : p.kind == .recap ? "Skip Recap" : "Skip Credits"); Image(systemName: "forward.end.fill").font(.footnote.weight(.bold)) }.font(.headline).padding(.horizontal, 22).frame(height: 50).contentShape(Capsule()) }.buttonStyle(Touch()).foregroundStyle(.black).background(.white, in: Capsule()).shadow(color: .black.opacity(0.35), radius: 16, y: 5)
        case .next: if let e = reel.coming { Button { reel.accept() } label: { ZStack(alignment: .bottomLeading) { Art(url: e.thumbnail ?? e.still, px: 600); LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom); HStack(alignment: .bottom) { VStack(alignment: .leading, spacing: 1) { Text("Next Episode").font(.caption.weight(.semibold)).opacity(0.8); Text(e.label).font(.subheadline.weight(.bold)).lineLimit(1) }; Spacer(minLength: 4); Image(systemName: "play.fill") }.padding(12) }.frame(width: 216, height: 122).clipShape(.rect(cornerRadius: 18, style: .continuous)).shadow(color: .black.opacity(0.5), radius: 16, y: 6) }.buttonStyle(Touch()).accessibilityLabel("Next Episode, \(e.label)") } } }
    private var unlock: some View { Button { withAnimation(Motion.panel) { locked = false }; wake() } label: { Label("Unlock", systemImage: "lock.fill").font(.headline).padding(.horizontal, 22).frame(height: 50).contentShape(Capsule()) }.buttonStyle(Touch()).foregroundStyle(.black).background(.white, in: Capsule()).shadow(color: .black.opacity(0.35), radius: 16, y: 5).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 30) }
    private var trouble: some View { VStack(spacing: 14) { Text(now.name).font(.title2.weight(.bold)); Text(reel.problem).foregroundStyle(.white.opacity(0.8)); Button { leave() } label: { Text("Choose Another Version").font(.headline).padding(.horizontal, 24).frame(height: 50) }.buttonStyle(.plain).foregroundStyle(.black).background(.white, in: Capsule()).padding(.top, 6) }.multilineTextAlignment(.center).foregroundStyle(.white).frame(maxWidth: 400).padding() }
    private func icon(_ n: Glyph.Kind, _ say: String, _ at: Alignment = .center, _ f: @escaping () -> Void) -> some View { Button(action: f) { Glyph(kind: n).id(n).transition(.opacity).frame(width: 44, height: 44, alignment: at).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel(say) }
    private func test() { if let k = Bench.e["TRAY"] { Task { try? await Task.sleep(for: .seconds(12)); tray = k == "sound" ? .sound : k == "info" ? .info : .episodes; if k == "sound" { reel.lookUp() } } }; if Bench.e["DRAG"] != nil { Task { for _ in 0..<200 where !reel.ready { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1.5)); wake(); withAnimation { up = true }; reel.dragging = true; reel.time = 600; if Bench.e["DRAG"] == "2" { try? await Task.sleep(for: .seconds(1)); wake(); reel.seek(reel.time); withAnimation(Motion.small) { reel.dragging = false }; for _ in 0..<12 { print("LAND up", up, "slow", reel.slow, "playing", reel.playing, "ready", reel.ready, "tray", tray == .none, "time", Int(reel.time), "UP", Bench.e["UP"] != nil); try? await Task.sleep(for: .milliseconds(500)) } } } }; if Bench.e["HOP"] != nil { Task { try? await Task.sleep(for: .seconds(14)); jump(10); try? await Task.sleep(for: .milliseconds(200)); jump(10) } }; guard Bench.e["REAL"] != nil else { return }; setbuf(stdout, nil); let from = Date(); Task { @MainActor in var n = 0, began = -1.0
        while n < 400 { n += 1; try? await Task.sleep(for: .milliseconds(500)); let s = -from.timeIntervalSinceNow; if n % 2 == 0 { print(String(format: "%5.1f ", s) + reel.told); print("      " + Lean.line) }; if !reel.problem.isEmpty { exit(0) }; if began > 0, s > began + (Double(Bench.e["FOR"] ?? "") ?? 22) { exit(0) }
            if reel.ready, began < 0, !reel.waiting { began = s; print(String(format: "STARTED after %.1f s, source ", s) + reel.spot); if let m = reel.film { print("cuts", m.cuts.prefix(12).map { String(format: "%.3f", $0) }, "audio", m.audioIndex, m.videoCodec, m.audioCodec) }; Task { try? await Task.sleep(for: .seconds(4)); let n = Int(Bench.e["TEXT"] ?? "0") ?? 0; if reel.texts.indices.contains(n) { let t = reel.texts[n]; print("TEXT", t.id, t.name); reel.show(t) } } }
            if began > 0, let to = Bench.e["GOTO"].flatMap(Double.init), s > began + 6, s < began + 6.6 { print("SEEK to", to); reel.seek(to) } } } }
}
/// How bright the screen is. It stands beside the film with the other controls, and the finger can start anywhere along that edge.
private struct Slide: View { let value: Double
    var body: some View { VStack(spacing: 12) { Glyph(kind: .sun, size: 23); ZStack(alignment: .bottom) { Rectangle().fill(.white.opacity(0.28)); Rectangle().fill(.white).frame(height: 104 * value) }.frame(width: 5, height: 104).clipShape(Capsule()) }.foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 8).frame(width: 22).accessibilityHidden(true) } }

/// Sound and subtitles, beside the running film: what is in the film first, then what add-ons have.
struct Sounds: View { @ObservedObject var reel: Reel; @ObservedObject var c: Captions; let done: () -> Void
    var body: some View { VStack(spacing: 0) {
        HStack { Text("Audio & Subtitles").font(.headline); Spacer(); Button(action: done) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel("Close") }.padding(.leading, 20).padding(.trailing, 6).padding(.top, 6)
        if !reel.text.isEmpty, reel.film != nil || !reel.text.hasPrefix("own") { HStack { Text("Timing").font(.subheadline.weight(.medium)); Spacer(); step("minus", "Earlier", -0.25); Text(c.shift == 0 ? "In sync" : String(format: "%+.2f s", c.shift)).font(.subheadline.weight(.semibold).monospacedDigit()).frame(width: 68).contentTransition(.numericText()); step("plus", "Later", 0.25) }.padding(.leading, 20).padding(.trailing, 8) }
        ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
            if !reel.audios.isEmpty { part("Audio"); ForEach(reel.audios) { t in row(t.name, t.codec.isEmpty ? "" : t.format, reel.audio == t.id) { reel.hear(t) } } }
            part("Subtitles"); row("Off", "", reel.text.isEmpty) { reel.show(nil) }; ForEach(reel.texts) { t in row(t.name, t.note == t.name ? "" : t.note, reel.text == t.id) { reel.show(t) } }
            if !reel.found.isEmpty { part("From Add-ons"); ForEach(reel.found) { t in row(t.name, t.note, reel.text == t.id) { reel.show(t) } } }
            if reel.looking { Text("Looking for more…").font(.footnote).foregroundStyle(.secondary).padding(20) }; if !reel.trouble.isEmpty { Text(reel.trouble).font(.footnote).foregroundStyle(.secondary).padding(20) }
        }.padding(.bottom, 14) }.scrollBounceBehavior(.basedOnSize)
    }.foregroundStyle(.white).background { ZStack { Rectangle().fill(.ultraThinMaterial); Color.black.opacity(0.55) } }.clipShape(.rect(cornerRadius: 26, style: .continuous)).shadow(color: .black.opacity(0.5), radius: 30, y: 10) }
    private func part(_ s: String) -> some View { Text(s).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
    private func row(_ a: String, _ b: String, _ on: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { HStack { VStack(alignment: .leading, spacing: 1) { Text(a).font(.body.weight(on ? .semibold : .regular)).lineLimit(1); if !b.isEmpty { Text(b).font(.footnote).foregroundStyle(.secondary).lineLimit(1) } }; Spacer(minLength: 8); if on { Image(systemName: "checkmark").font(.subheadline.weight(.bold)).transition(.blurReplace) } }.padding(.horizontal, 20).frame(minHeight: 46).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityAddTraits(on ? .isSelected : []) }
    private func step(_ i: String, _ say: String, _ d: Double) -> some View { Button { withAnimation(Motion.small) { c.shift += d } } label: { Image(systemName: i).font(.subheadline.weight(.bold)).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel(say) }
}
/// The other episodes, along the foot of the picture. The film runs on above them.
struct Others: View { @ObservedObject var reel: Reel; let side: CGFloat, go: (Episode) -> Void; @Own private var season = -1
    private var here: Int { reel.show?.episode?.season ?? 1 }; private var all: [Int] { Array(Set(reel.episodes.compactMap(\.season))).sorted { ($0 == 0 ? 999 : $0) < ($1 == 0 ? 999 : $1) } }
    var body: some View { let s = season < 0 ? here : season; VStack(alignment: .leading, spacing: 10) {
        Menu { Picker("Season", selection: .init(get: { s }, set: { season = $0 })) { ForEach(all, id: \.self) { Text($0 == 0 ? "Specials" : "Season \($0)").tag($0) } } } label: { HStack(spacing: 6) { Text(s == 0 ? "Specials" : "Season \(s)").font(.title3.weight(.bold)); if all.count > 1 { Image(systemName: "chevron.down").font(.footnote.weight(.bold)).opacity(0.7) } }.frame(minHeight: 44) }.disabled(all.count < 2).padding(.horizontal, side)
        ScrollViewReader { r in ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { ForEach(reel.episodes.filter { ($0.season ?? 1) == s }) { e in let on = e.id == reel.show?.episode?.id; Button { go(e) } label: { VStack(alignment: .leading, spacing: 6) {
            ZStack { Art(url: reel.show?.title?.background, px: 520).overlay(Color.black.opacity(0.35)); Art(url: e.thumbnail ?? e.still, px: 520, bare: true) }.frame(width: 206, height: 116).overlay { if on { ZStack { Color.black.opacity(0.4); Image(systemName: "waveform").font(.title2.weight(.semibold)).symbolEffect(.variableColor.iterative, isActive: reel.playing) } } }.clipShape(.rect(cornerRadius: 14, style: .continuous)).overlay { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white, lineWidth: 2) } }
            Text("\(e.index). \(e.label)").font(.subheadline.weight(.semibold)).lineLimit(1); Text(on ? "Playing now" : e.minutes.map { "\($0)m" } ?? " ").font(.footnote).foregroundStyle(.white.opacity(0.65)) }.frame(width: 206, alignment: .leading) }.buttonStyle(Touch()).disabled(e.upcoming).opacity(e.upcoming ? 0.5 : 1).id(e.id) } }.scrollTargetLayout() }
            .contentMargins(.horizontal, side, for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).frame(height: 168).onAppear { if let e = reel.show?.episode { r.scrollTo(e.id, anchor: .center) } } }
    }.foregroundStyle(.white) } }
/// The timeline has no knob. It grows under the finger, which can start anywhere on it, and the picture of that moment stands above it.
struct Line: View {
    @ObservedObject var reel: Reel; let touched: () -> Void; @Own private var from: Double?; @Own private var parts: [ClosedRange<Double>] = []
    var body: some View { let p = reel.long > 0 ? min(1, reel.time / reel.long) : 0, on = reel.dragging
        HStack(spacing: 14) { Text(Self.clock(reel.time)).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85)).fixedSize()
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.24)); ForEach(Array(parts.enumerated()), id: \.offset) { _, r in Rectangle().fill(.white.opacity(0.26)).frame(width: max(2, g.size.width * (r.upperBound - r.lowerBound))).offset(x: g.size.width * r.lowerBound) }; Rectangle().fill(.white).frame(width: g.size.width * p) }.clipShape(Capsule()).frame(height: on ? 12 : 5).frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { v in if from == nil { from = reel.time; withAnimation(Motion.small) { reel.dragging = true } }; let fine = max(0.12, 1 - max(0, -v.translation.height - 40) / 220); reel.time = min(max(0, (from ?? 0) + v.translation.width / g.size.width * reel.long * fine), reel.long); touched() }.onEnded { _ in from = nil; reel.seek(reel.time); withAnimation(Motion.small) { reel.dragging = false }; touched() })
            .overlay(alignment: .bottomLeading) { if on { let w: CGFloat = min(248, g.size.width * 0.6), x = min(max(0, g.size.width * p - w / 2), g.size.width - w); VStack(spacing: 8) { if let s = reel.still { Image(decorative: s, scale: 1).resizable().frame(width: w, height: min(190, w * CGFloat(s.height) / CGFloat(max(1, s.width)))).clipShape(.rect(cornerRadius: 14, style: .continuous)).shadow(color: .black.opacity(0.6), radius: 18, y: 6).transition(.blurReplace) }; Text(Self.clock(reel.time)).font(.title3.weight(.bold).monospacedDigit()).shadow(radius: 6) }.frame(width: w).fixedSize().offset(x: x, y: -34).allowsHitTesting(false).transition(.blurReplace) } } }.frame(height: 32)
            Text("−" + Self.clock(max(0, reel.long - reel.time))).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85)).fixedSize() }
            .task { while !Task.isCancelled { let n = reel.loaded; if Bench.e["REAL"] != nil { print("PARTS", n.prefix(6).map { String(format: "%.3f-%.3f", $0.lowerBound, $0.upperBound) }) }; if n != parts { withAnimation(.easeOut(duration: 0.5)) { parts = n } }; try? await Task.sleep(for: .seconds(1)) } }.sensoryFeedback(.selection, trigger: on).accessibilityElement().accessibilityLabel("Position").accessibilityValue(Self.clock(reel.time)).accessibilityAdjustableAction { reel.seek(reel.time + ($0 == .increment ? 30 : -30)) }
    }
    static func clock(_ t: Double) -> String { let s = Int(t.isFinite ? t : 0); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}
