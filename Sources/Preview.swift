import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The trailer behind a film. It belongs to one film at a time and stays the same picture from the wall into the film's page. It comes and goes with a pull of focus, and it is silent until you ask for sound.
final class Preview: ObservableObject {
    static let shared = Preview()
    @Published private(set) var id: String?         // the film it belongs to
    @Published private(set) var shown = false       // it stands in place of the artwork
    @Published private(set) var soft = false        // the lens has let go
    @Published private(set) var still: CGImage?     // the last picture, held while the film itself opens
    @Published private(set) var loud = false
    @Published private(set) var tint: CGImage?      // the colours of the trailer itself. The page takes them on while the lens lets go, so the change is never seen
    @Published var wide = false                     // everything else makes room for it
    @Published private(set) var crop: CGFloat = 1   // cuts off black bars that are part of the video
    @Published var room = CGSize(width: 1280, height: 780)
    let player = AVPlayer()
    private var work: Task<Void, Never>?, out: AVPlayerItemVideoOutput?, end = 0.0, carried = false, feed: Feed?, busy = false   // carried: a film is loading in front of it. busy: it runs, or is on its way
    static var on: Bool { !Motion.calm && UserDefaults.standard.object(forKey: "previews") as? Bool ?? true }
    init() { player.isMuted = true; player.volume = 0; player.actionAtItemEnd = .pause; player.preventsDisplaySleepDuringVideoPlayback = false }

    /// Where the trailer is, and how much of its picture is black border. Asked on a queue of its own: while a trailer starts, the player can take a third of a second to answer, and the window must never wait for that.
    private static let eye = DispatchQueue(label: "trailer", qos: .userInitiated)
    private struct Out: @unchecked Sendable { let o: AVPlayerItemVideoOutput }
    private static func now(_ o: AVPlayerItemVideoOutput) -> CMTime { let t = o.itemTime(forHostTime: CACurrentMediaTime()); return t.isNumeric ? t : .zero }
    private static func look(_ o: AVPlayerItemVideoOutput) async -> (at: Double, bars: CGFloat?, fresh: Bool) { let x = Out(o: o); return await withCheckedContinuation { c in eye.async { let t = now(x.o); if let b = x.o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { c.resume(returning: (t.seconds, bars(b), true)) } else { c.resume(returning: (t.seconds, nil, false)) } } } }

    /// The film in front of you. Nothing is fetched for films you only pass by.
    @MainActor func want(_ t: Title?, page: Bool) {
        if let t, t.id == id, busy { if !page, loud { sound(false) }; return }
        work?.cancel(); let back = t != nil && t?.id == id && still != nil, was = id != nil && shown; busy = true;   // back: from the film. Its trailer starts again behind the picture it stopped in
        if loud { sound(false) }; if wide { withAnimation(Motion.travel) { wide = false } }
        work = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }; if !back { if was { await away() }; guard !Task.isCancelled else { return }; clear() }; guard let t, Self.on, t.id.hasPrefix("tt") else { return }
            func rest(_ ms: Int) async -> Bool { try? await Task.sleep(for: .milliseconds(ms)); return !Task.isCancelled }
            guard await rest(back ? 200 : page ? 700 : 1500) else { return }; var tries = 0, at: Double?
            while tries < 10, Self.on {   // a line that drops or a dead link is no reason to stop: the next source goes on from the same place, and after that they are looked up anew
                let links = await Trailers.links(t); guard !Task.isCancelled else { return }; if let links, links.isEmpty { return }
                for u in (links ?? []).prefix(4) { let r = await run(u, t.id, at); if Task.isCancelled { return }; if r.off { return }; if let x = r.at { at = x; tries = 0 } }
                Trailers.forget(t); tries += 1; guard await rest(min(60, 3 * tries) * 1000) else { return }
            }
            if still != nil { await away() }
        }
    }
    /// Plays one source for as long as the film is in front of you, over and over. It only comes back when the source gives up (`at`: how far it was) or trailers are turned off.
    @MainActor private func run(_ u: URL, _ t: String, _ resume: Double?) async -> (off: Bool, at: Double?) {
        let it = AVPlayerItem(url: u), o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]), no = (off: false, at: Double?.none); it.add(o); it.preferredForwardBufferDuration = 40; id = t; out = o
        Swell.shared.follow(it); player.replaceCurrentItem(with: it); let began = Date(); while it.status == .unknown, -began.timeIntervalSinceNow < 7 { try? await Task.sleep(for: .milliseconds(30)); if Task.isCancelled { return no } }
        guard it.status == .readyToPlay else { player.replaceCurrentItem(with: nil); return no }
        func go(_ s: Double) async { let r = CMTime(seconds: 1.5, preferredTimescale: 600); await player.seek(to: .init(seconds: s, preferredTimescale: 600), toleranceBefore: r, toleranceAfter: r) }
        let d = it.duration.seconds, from = d > 70 ? 14.0 : d > 40 ? 6 : 0, first = resume.map { $0 < d - 14 ? $0 : from } ?? from; end = !d.isFinite ? .infinity : d > 40 ? d - 12 : d   // past the notices at the start, and round again before the credits
        if first > 0 { await go(first) }; guard !Task.isCancelled else { return no }
        player.playImmediately(atRate: 1); var black: CGFloat?, at = 0.0
        for _ in 0..<160 { try? await Task.sleep(for: .milliseconds(40)); if Task.isCancelled || it.status == .failed { return no }
            let l = await Self.look(o); at = l.at; if let k = l.bars { black = k; if at > first + 0.35 { break } } }   // the first picture with light in it says how much is black border
        guard !Task.isCancelled, at > 0.02 else { return no }; let hue = await colours(o); await pull { self.still = nil; self.crop = black ?? 1; self.shown = true; self.tint = hue }; guard !Task.isCancelled else { return no }
        var more: [CGFloat] = [], far = at, then = Date(), stuck = 0.0, pushed = false, turns: [Date] = []   // stuck: how long it has been standing still. Every second it really gets ahead takes two off, so a player that only twitches on an empty line doesn't count as running.
        // some trailers change their shape on the way. The picture only ever grows, so it never breathes, and it always reaches the top
        while true { try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return no }; if !Self.on { if wide { withAnimation(Motion.travel) { wide = false } }; if loud { sound(false) }; await away(); player.replaceCurrentItem(with: nil); out = nil; return (true, nil) }
            let l = await Self.look(o); if Task.isCancelled { return no }; at = l.at; let seen = watched; if at < far - 2 || !seen { far = at }; stuck = seen ? max(0, stuck + min(1, -then.timeIntervalSinceNow) - 2 * max(0, at - far)) : 0; then = Date(); far = max(far, at); if stuck < 1 { pushed = false }
            if wide ? player.rate == 0 && at > d - 1 : at >= end - 0.3 || player.rate == 0 && at > end - 2 {   // round again, through a short pull of focus
                if wide { withAnimation(Motion.travel) { wide = false }; sound(false) }; let show = !carried; if show { withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(180)) }
                if !Task.isCancelled { await go(from); if !Task.isCancelled, seen { player.play() }; try? await Task.sleep(for: .milliseconds(120)) }; if Task.isCancelled { return no }; if show { withAnimation(Motion.focus) { soft = false } }; far = from; then = Date(); stuck = 0; continue }
            // the line is too slow, or a film on its way needs all of it: what is already here plays once more, so the picture never stands
            if stuck > 0.6, let r = it.loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.start.seconds <= at && $0.end.seconds >= at - 0.5 }), at - r.start.seconds > 4 { let show = !carried; turns = turns.filter { -$0.timeIntervalSinceNow < 30 } + [Date()]; if turns.count < 4 || carried {
                if show { withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(180)) }; if !Task.isCancelled { let s = max(r.start.seconds + 0.2, at - 24); await player.seek(to: .init(seconds: s, preferredTimescale: 600)); far = s; if watched { player.playImmediately(atRate: 1) } }; if Task.isCancelled { return no }; if show { withAnimation(Motion.focus) { soft = false } }; then = Date(); stuck = 0; continue } else { stuck = 6 } }
            if !seen, player.rate > 0 { player.pause() }; if seen, player.rate == 0 { player.play() }; if stuck > 2, !pushed { pushed = true; player.playImmediately(atRate: 1) }
            if !carried, it.status == .failed || stuck > 5 { if let g = grab() { still = g } else { await away() }; return (false, max(from, at)) }   // the source gave up: its last picture stays until the next one runs
            if player.rate > 0, l.fresh { if let k = l.bars, k > crop + 0.002 { more.append(k) } else { more = [] }; if more.count >= 3, let k = more.min() { more = []; withAnimation(Motion.travel) { crop = k } } } }
    }
    private func grab() -> CGImage? { guard let o = out, case let t = Self.now(o), let b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? o.copyPixelBuffer(forItemTime: t - .init(value: 1, timescale: 12), itemTimeForDisplay: nil) else { return nil }; let i = CIImage(cvPixelBuffer: b); return Self.ci.createCGImage(i, from: i.extent) }
    /// The picture changes while it is nothing but light.
    @MainActor private func pull(_ change: @escaping () -> Void) async { withAnimation(.timingCurve(0.4, 0, 0.8, 1, duration: 0.42)) { soft = true }; try? await Task.sleep(for: .milliseconds(400)); change(); try? await Task.sleep(for: .milliseconds(40)); withAnimation(.spring(response: 0.95, dampingFraction: 1)) { soft = false } }
    @MainActor private func away() async { guard shown else { return }; withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(180)); shown = false; still = nil; tint = nil; withAnimation(Motion.focus) { soft = false }; player.pause() }
    private func colours(_ o: AVPlayerItemVideoOutput) async -> CGImage? { let x = Out(o: o); return await withCheckedContinuation { c in Self.eye.async { let t = Self.now(x.o); guard let b = x.o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? x.o.copyPixelBuffer(forItemTime: t - .init(value: 1, timescale: 12), itemTimeForDisplay: nil) else { return c.resume(returning: nil) }; let i = CIImage(cvPixelBuffer: b); c.resume(returning: Self.ci.createCGImage(i, from: i.extent)?.glow) } } }
    @MainActor private func clear() { Swell.shared.forget(); carried = false; feed?.stop(); feed = nil; player.pause(); player.replaceCurrentItem(with: nil); out = nil; id = nil; shown = false; still = nil; tint = nil; soft = false; crop = 1 }
    /// The film itself starts now: the trailer stops in its last picture, which the opening carries on from.
    @MainActor func hold() {
        carried = false; feed?.stop(); feed = nil; work?.cancel(); busy = false; wide = false; soft = false; loud = false; player.isMuted = true; player.pause(); defer { player.replaceCurrentItem(with: nil); out = nil }
        guard shown, still == nil else { return }; still = grab(); if still == nil { shown = false }
    }
    /// A film is on its way: the trailer goes on behind the words until the lens has carried it into the film.
    @MainActor func carry() { guard shown, still == nil, out != nil, player.currentItem != nil else { return hold() }; carried = true; if wide { withAnimation(Motion.travel) { wide = false } } }
    var moving: Bool { carried && shown && still == nil }
    /// Back before the film began: the trailer is simply still there.
    @MainActor func release() { feed?.stop(); feed = nil; carried = false }
    /// The film runs. The trailer's last picture stays on the page for later.
    @MainActor func finish() { guard carried else { return }; carried = false; feed?.stop(); feed = nil; hold() }
    /// The running trailer exactly as it stands on the page, for the lens. `veil` is what lies over it, `size` the window, `full` the page, `aspect` the film's shape.
    @MainActor func scene(_ veil: CGImage, _ size: CGSize, _ full: CGSize, _ aspect: Double) -> Feed? {
        guard moving, let o = out else { return nil }; let k = Double(veil.width) / size.width, W = size.width * k, H = size.height * k, zoom = crop * full.width / max(1, room.width) * 1.04 * k, w = min(W, H * aspect), h = min(H, W / aspect), room = room, over = CIImage(cgImage: veil)
        feed?.stop(); let f = Feed { let t = Self.now(o); guard o.hasNewPixelBuffer(forItemTime: t), let b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return nil }
            let i = CIImage(cvPixelBuffer: b), e = i.extent, s = max(room.width / e.width, room.height / e.height) * zoom
            return i.transformed(by: .init(translationX: -e.midX, y: -e.midY).concatenating(.init(scaleX: s, y: s)).concatenating(.init(translationX: W / 2, y: H / 2))).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: over]).cropped(to: CGRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h).integral).transformed(by: .init(translationX: -((W - w) / 2).rounded(.down), y: -((H - h) / 2).rounded(.down))) }
        feed = f; return f
    }
    /// Asks for new pictures away from the window, and keeps only the newest.
    final class Feed: @unchecked Sendable {
        private let lock = NSLock(), timer: DispatchSourceTimer; private var last: CIImage?, count = 0
        init(_ next: @escaping () -> CIImage?) { timer = DispatchSource.makeTimerSource(queue: Preview.eye); timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2)); timer.setEventHandler { [weak self] in guard let self, let i = next() else { return }; self.lock.withLock { self.last = i; self.count += 1 } }; timer.resume() }
        var now: (CIImage, Int)? { lock.withLock { last.map { ($0, count) } } }
        func stop() { timer.cancel() }
    }
    private static let ci = CIContext(options: [.cacheIntermediates: false])
    @MainActor func sound(_ on: Bool) {
        withAnimation(Motion.small) { loud = on }; if on { player.isMuted = false }
        Task { @MainActor in for k in 1...16 { guard loud == on else { return }; player.volume = on ? pow(Float(k) / 16, 2) * Fader.quiet : player.volume * 0.72; try? await Task.sleep(for: .milliseconds(28)) }; if !loud { player.isMuted = true; player.volume = 0 } }
    }
    /// Watch it properly: from the start, with sound, and nothing in front of it.
    /// Into a film: the trailer is as loud as ever until the sound of the change has risen out of it, and only then melts away beneath it, voices and all, as they are. There is never a hole between the two.
    @MainActor func melt() { guard loud else { return }; Task { @MainActor in let j = Date(); while !Swell.shared.sounding, -j.timeIntervalSinceNow < 1.2 { try? await Task.sleep(for: .milliseconds(10)) }; try? await Task.sleep(for: .milliseconds(380)); let v = player.volume
        for k in 1...50 { guard loud else { return }; player.volume = v * Float(pow(cos(.pi / 2 * Double(k) / 50), 1.4)); try? await Task.sleep(for: .milliseconds(26)) }; withAnimation(Motion.small) { loud = false }; player.isMuted = true; player.volume = 0 } }
    @MainActor func watch(_ on: Bool) { guard shown || !on else { return }; withAnimation(Motion.travel) { wide = on }; if on { player.seek(to: .zero); player.play(); sound(true) } }
    /// Nobody watches a covered window, or one behind another app's work. Only on the way into a film the trailer goes on, because the lens carries it over.
    @MainActor private var watched: Bool { NSApp.occlusionState.contains(.visible) && (NSApp.isActive || carried) }
    @MainActor func rest() { guard shown, still == nil else { return }; watched ? player.play() : player.pause() }

    /// How much the picture has to grow to push its black bars out. Nil when the scene is too dark to tell.
    static func bars(_ b: CVPixelBuffer) -> CGFloat? {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        func lit(_ y: Int) -> Bool { var n = 0; for x in stride(from: w / 12, to: w * 11 / 12, by: max(1, w / 160)) where p[y * row + x] > 30 { n += 1 }; return n > 4 }
        var top = 0, low = 0; while top < h / 3, !lit(top) { top += 2 }; while low < h / 3, !lit(h - 1 - low) { low += 2 }; guard top < h / 3, low < h / 3 else { return nil }
        let bar = max(top, low), thin = bar <= h / 25; guard bar > 0 else { return 1 }; guard thin || abs(top - low) < h / 25 else { return nil }   // a thin line always goes, a wide one only when both sides agree: otherwise it is just a dark scene
        return min(1.6, CGFloat(h) / CGFloat(h - 2 * bar) + 0.008)
    }
}

/// Where trailers come from. Trailerio is an add-on for Stremio that knows the plain video files of public trailers by a film's number. The quickest one to start goes first.
enum Trailers {
    private struct Page: Decodable { struct Meta: Decodable { let links: [Link]? }; struct Link: Decodable { let trailers: String?, provider: String? }; let meta: Meta? }
    private static var known: [String: [URL]] = [:]
    static func forget(_ t: Title) { known[t.id] = nil }   // links can run out
    /// Nil when the question itself didn't get through
    @MainActor static func links(_ t: Title) async -> [URL]? {
        if let x = ProcessInfo.processInfo.environment["TEST_TRAILER"] { return x.split(separator: ",").compactMap { URL(string: String($0)) } }
        if let k = known[t.id] { return k }; guard let u = URL(string: "https://trailerio.plaio.cc/meta/\(t.type)/\(t.id).json"), let (d, _) = try? await URLSession.shared.data(from: u), let p = try? JSONDecoder().decode(Page.self, from: d) else { return nil }
        func rank(_ s: String) -> Int { s.contains("media-imdb.com") ? 0 : s.contains("fandango.com") ? s.contains("mezzanine") ? 2 : 1 : s.contains("mubicdn") ? 3 : s.contains("internetvideoarchive") ? 4 : 9 }
        let all = (p.meta?.links ?? []).compactMap(\.trailers).filter { $0.hasPrefix("https://") && rank($0) < 9 }.sorted { rank($0) < rank($1) }.compactMap(URL.init); known[t.id] = all; return all
    }
}

/// A film's picture, with its trailer in the same place.
struct Pane<V: View>: View {
    @ObservedObject var p = Preview.shared; let id: String, size: CGSize; @ViewBuilder let art: V
    var body: some View {
        let mine = p.id == id, k = size.width / max(1, p.room.width)
        ZStack { art
            if mine, p.shown { Group { if let s = p.still { Image(decorative: s, scale: 1).resizable().scaledToFill() } else { Clip(player: p.player) } }.frame(width: p.room.width, height: p.room.height).scaleEffect(p.crop * k).frame(width: size.width, height: size.height).clipped().transition(.identity) }
        }.frame(width: size.width, height: size.height).blur(radius: mine && p.soft ? 34 : 0, opaque: true).clipped()
    }
}
struct Clip: NSViewRepresentable {
    final class Plate: NSView { let film = AVPlayerLayer()
        init(_ p: AVPlayer) { super.init(frame: .zero); wantsLayer = true; film.player = p; film.videoGravity = .resizeAspectFill; film.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]; layer?.addSublayer(film) }; required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); film.frame = bounds; CATransaction.commit() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    let player: AVPlayer
    func makeNSView(context: Context) -> Plate { Plate(player) }
    func updateNSView(_ v: Plate, context: Context) {}
}

/// Sound, and more room, at the top right while a trailer runs on a film's page.
struct Dials: View {
    @ObservedObject var p = Preview.shared; let on: Bool
    var body: some View { let up = on && p.shown && p.still == nil
        HStack(spacing: 0) {
            Button { p.sound(!p.loud) } label: { Image(systemName: p.loud ? "speaker.wave.2.fill" : "speaker.slash.fill").contentTransition(.symbolEffect(.replace)).frame(width: 40, height: 36).contentShape(Rectangle()) }.help(p.loud ? "Mute" : "Sound On").accessibilityLabel(p.loud ? "Mute the trailer" : "Trailer sound on")
            Button { p.watch(!p.wide) } label: { Image(systemName: p.wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").contentTransition(.symbolEffect(.replace)).frame(width: 40, height: 36).contentShape(Rectangle()) }.help(p.wide ? "Back to the Page" : "Watch the Trailer").accessibilityLabel(p.wide ? "Back to the page" : "Watch the trailer")
        }.buttonStyle(Press()).font(.system(size: 14, weight: .medium)).modifier(Smoke(shape: Capsule())).padding(.trailing, 8).padding(.top, 8).frame(maxWidth: .infinity, alignment: .topTrailing).offset(y: up ? 0 : -60).animation(up ? Motion.rise : Motion.sink, value: up).allowsHitTesting(up).accessibilityHidden(!up)
    }
}
