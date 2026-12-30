import AppKit
import AVFoundation
import SwiftUI

/// The trailer with the whole window to itself. It is the same running picture as behind the page, so nothing starts anew: only its controls live here, a small version of the film player's.
@MainActor final class Booth: ObservableObject {
    static let shared = Booth()
    @Published private(set) var time = 0.0; @Published private(set) var long = 0.0; @Published private(set) var here = 0.0   // here: how far it has loaded
    @Published private(set) var up = false; @Published private(set) var paused = false; @Published private(set) var aim: Double?; @Published private(set) var dragging = false   // aim: the moment under the pointer
    private var watch: Any?, rest: Task<Void, Never>?, want: Double?, going = false, n = 0, open = false
    private var player: AVPlayer { Preview.shared.player }

    func enter() { guard !open else { return }; open = true; paused = false; n = 0; look()
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }; wake() }
    func leave() { guard open else { return }; open = false; if let w = watch { player.removeTimeObserver(w) }; watch = nil; rest?.cancel(); up = false; paused = false; dragging = false; aim = nil; want = nil; lights(true) }
    private func look() { guard let i = player.currentItem else { return }; n += 1
        if n % 5 == 1 { let d = i.duration.seconds; long = d.isFinite ? d : 0; let t = player.currentTime(); here = i.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(t) }?.end.seconds ?? 0 }
        if !going, !dragging { time = player.currentTime().seconds } }

    /// The controls are there while the pointer moves, and leave by themselves.
    func wake() { guard open else { return }; if !up { up = true; lights(true) }; rest?.cancel(); rest = Task { [weak self] in try? await Task.sleep(for: .seconds(2.6)); guard !Task.isCancelled, let self, self.open, !self.paused, !self.dragging, self.aim == nil else { return }; self.up = false; self.lights(false); NSCursor.setHiddenUntilMouseMoves(true) } }
    private func lights(_ on: Bool) { for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { NSApp.windows.first { $0.styleMask.contains(.resizable) }?.standardWindowButton(k)?.isHidden = !on } }
    func toggle() { guard open else { return }; paused.toggle(); paused ? player.pause() : player.play(); wake() }
    func skip(_ d: Double) { go((want ?? time) + d); wake() }
    func point(_ t: Double?) { aim = t; if t != nil { wake() } }
    func drag(_ t: Double) { dragging = true; aim = t; go(t); wake() }
    func drop() { dragging = false; aim = nil; if let t = want ?? (going ? time : nil) { go(t) }; wake() }
    /// One jump after the other: while one is on its way only the newest wish is kept.
    private func go(_ t: Double) { guard long > 2 else { return }; let t = min(max(0, t), long - 1.5); want = t; time = t; guard !going else { return }; going = true
        Task { while let t = want, open { want = nil; let r = CMTime(seconds: dragging ? 0.25 : 0.04, preferredTimescale: 600); await player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: r, toleranceAfter: r) }; going = false } }
}

/// Play, the line, the sound and the way back. Nothing more: a trailer has no versions and no subtitles.
struct Stall: View {
    @ObservedObject private var p = Preview.shared; @ObservedObject private var b = Booth.shared; let title: String, reels: [Short]
    private var name: String { (p.reel ?? reels.first { $0.kind.rawValue < 2 && abs($0.long - p.long) < 2.5 })?.name ?? "Trailer" }   // the same as on its card
    var body: some View { let up = p.wide && b.up
        ZStack(alignment: .bottom) {
            if p.wide { Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) } }
            LinearGradient(colors: [.clear, .black.opacity(0.42), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom).frame(height: 220).offset(y: up ? 0 : 240).animation(up ? Motion.rise : Motion.sink, value: up).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) { Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.75)); Text(title).font(.system(size: 24, weight: .bold)).frame(height: 32) }.lineLimit(1).shadow(color: .black.opacity(0.4), radius: 10).modifier(Rise(on: up, order: 0, far: 130))
                HStack(spacing: 18) {
                    icon(b.paused ? "play.fill" : "pause.fill", b.paused ? "Play" : "Pause", 26) { b.toggle() }.contentTransition(.symbolEffect(.replace.offUp.byLayer, options: .speed(1.8))).animation(Motion.small, value: b.paused)
                    Text(clock(b.time)).monospacedDigit(); line; Text("-" + clock(b.long - b.time)).monospacedDigit().foregroundStyle(.secondary)
                    icon(p.loud ? "speaker.wave.2.fill" : "speaker.slash.fill", p.loud ? "Mute" : "Sound", 17) { p.sound(!p.loud) }.contentTransition(.symbolEffect(.replace))
                    icon("arrow.down.right.and.arrow.up.left", "Back to the Page", 16) { p.watch(false) }
                }.font(.system(size: 14, weight: .medium)).frame(height: 34).modifier(Rise(on: up, order: 1, far: 130))
            }.padding(.horizontal, 32).padding(.bottom, 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).foregroundStyle(.white).onContinuousHover { if case .active = $0, p.wide { b.wake() } }.allowsHitTesting(p.wide).accessibilityHidden(!p.wide)
    }
    private var line: some View { GeometryReader { g in let w = max(1, g.size.width), d = max(1, b.long), x = CGFloat((b.aim ?? 0) / d) * w
        ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.16))
            Rectangle().fill(.white.opacity(0.14)).frame(width: min(1, max(0, b.here / d)) * w)
            Rectangle().fill(.white).scaleEffect(x: max(0.0001, min(1, b.time / d)), anchor: .leading)
            if let t = b.aim, t > b.time { Rectangle().fill(.white).frame(width: 2).offset(x: min(x - 1, w - 2)) }
        }.clipShape(Capsule()).frame(height: b.aim == nil ? 5 : 9).frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { b.drag(min(1, max(0, $0.location.x / w)) * d) }.onEnded { _ in b.drop() })
            .onContinuousHover { if case .active(let q) = $0 { b.point(min(1, max(0, q.x / w)) * d) } else if !b.dragging { b.point(nil) } }
            .overlay(alignment: .topLeading) { Text(clock(b.aim ?? b.time)).font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(width: 72, height: 34).modifier(Smoke(shape: Capsule(), still: true)).scaleEffect(b.aim == nil ? 0.001 : 1, anchor: UnitPoint(x: 0.5, y: 1.25)).offset(x: min(max(x - 36, 0), max(0, w - 72)), y: -40).allowsHitTesting(false) }
            .animation(b.aim == nil ? Motion.tuck : Motion.panel, value: b.aim == nil)
        }.frame(height: 26).accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(b.time)).accessibilityAdjustableAction { b.skip($0 == .increment ? 10 : -10) } }
    private func icon(_ n: String, _ help: String, _ s: CGFloat, _ f: @escaping () -> Void) -> some View { Button { f(); b.wake() } label: { Image(systemName: n).font(.system(size: s, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.84)).help(help).accessibilityLabel(help) }
}

/// What darkens the picture so that words can be read on it. It lifts as the trailer is pulled open, and is gone once there are no words.
struct Clearing: ViewModifier { let on: Bool; @ObservedObject private var p = Preview.shared; func body(content: Content) -> some View { content.opacity(!on ? 1 : p.wide ? 0 : 1 - 0.6 * max(0, p.tug)) } }

/// Pulling the page down past its top opens the trailer, and pushing it up again brings the page back. One calm stroke is enough: the page follows less and less. A flick that only wanted to reach the top is over too soon.
@MainActor final class Tug {
    static let shared = Tug(); static let far: CGFloat = 140, back: CGFloat = 100
    private enum Way { case free, ready, over }   // over: this movement has done its work, and the rest of it belongs to nobody
    private var way = Way.free, drawn: CGFloat = 0, since = Date(), last = Date.distantPast, ease: Task<Void, Never>?; private(set) var held: [NSEvent] = []
    /// True when the page itself must not move.
    func take(_ e: NSEvent, top: Bool) -> Bool { let p = Preview.shared, wheel = e.phase.isEmpty && e.momentumPhase.isEmpty, now = Date()
        let fresh = wheel ? now.timeIntervalSince(last) > 0.4 : e.phase.contains(.began) || e.phase.contains(.mayBegin); last = now
        if fresh { drawn = 0; held = []; ease?.cancel(); way = p.wide || top && p.able ? .ready : .free }
        switch way {
        case .free: return p.wide
        case .over: return true
        case .ready:
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) { let mine = drawn > 0 || p.wide; loose(); way = mine ? .over : .free; return mine }
            if !e.momentumPhase.isEmpty { way = .free; return p.wide }
            let d = p.wide ? -e.scrollingDeltaY : e.scrollingDeltaY
            if drawn == 0 {
                if d == 0, e.scrollingDeltaX == 0 { if !wheel { held.append(e) }; return true }   // nobody knows yet where it goes
                if abs(e.scrollingDeltaX) > abs(d) || d <= 0 { way = p.wide ? .over : .free; return p.wide }; held = []; since = now }
            drawn = max(0, drawn + (e.hasPreciseScrollingDeltas ? d : d > 0 ? 40 : -40)); let x = drawn / (p.wide ? Self.back : Self.far)
            if x >= 1, now.timeIntervalSince(since) > (p.wide ? 0.08 : 0.17) { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now); way = .over; ease?.cancel(); p.watch(!p.wide, over: true); return true }
            p.tug = (p.wide ? -1 : 1) * (1 - pow(1 - min(1, x), 1.8))
            if wheel { ease?.cancel(); ease = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { self.loose(); self.drawn = 0 } } }
            return true
        } }
    func waiting() -> [NSEvent] { defer { held = [] }; return held }
    private func loose() { ease?.cancel(); if Preview.shared.tug != 0 { withAnimation(Motion.travel) { Preview.shared.tug = 0 } } }
}
