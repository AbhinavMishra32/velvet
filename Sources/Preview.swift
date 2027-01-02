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
    @Published private(set) var loud = false; var quiet = Date.distantPast   // until then a page is opening or closing, and a trailer waits before it comes in
    @Published private(set) var hearing = UserDefaults.standard.bool(forKey: "trailerSound")   // whether trailers have sound: one answer for all of them, and it is kept
    /// The sound button. It counts for every trailer from now on, at the top of Home, on a card and on a page.
    @MainActor func hear(_ on: Bool) { withAnimation(Motion.small) { hearing = on }; if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil { UserDefaults.standard.set(on, forKey: "trailerSound") }; if shown, still == nil { sound(on) } }
    @Published private(set) var tint: CGImage?      // the colours of the trailer itself. The page takes them on while the lens lets go, so the change is never seen
    @Published var wide = false { didSet { if wide != oldValue { MainActor.assumeIsolated { tug = 0; wide ? Booth.shared.enter() : Booth.shared.leave() } } } }   // everything else makes room for it
    @Published var tug: CGFloat = 0                 // how far the page is pulled towards that, or with a minus, back from it
    var able: Bool { shown && still == nil && !carried && !soft }
    @Published private(set) var crop: CGFloat = 1   // cuts off black bars that are part of the video
    @Published private(set) var shape: CGFloat = 16 / 9; @Published private(set) var long = 0.0; @Published private(set) var reel: Short?   // of the running video, and which one you picked
    @Published var room = CGSize(width: 1280, height: 780)
    /// How large the picture stands in a place of this size. A film is often much wider than the window, and to fill it a third of the picture was cut away. Now nearly all of its width is there: its foot lies a little above the window's, and from there its own light goes on, mirrored. In the whole window all of it is there.
    struct Fit: Equatable { var scale: CGFloat, shift: CGFloat, foot: CGFloat, whole: CGFloat }   // scale: against `room`. shift: up from the middle. foot: where the picture ends. whole: how high the video is with its black bars
    /// The whole video over the window. Laid out in full, so that nothing is missing at its sides when it shrinks to fit.
    var video: CGSize { let H = max(room.height, room.width / shape); return CGSize(width: H * shape, height: H) }
    func fit(_ z: CGSize) -> Fit {
        let H = video.height, W = video.width, full = crop * max(z.width / max(1, room.width), z.height / max(1, room.height)), k = wide ? (full * W * 0.92 <= z.width ? full : z.width / W) : min(full, max(z.width / (W * 0.86), 0.82 * z.height * crop / H)), high = H * k / crop
        return Fit(scale: k, shift: wide ? 0 : min(0, (high - z.height) / 2), foot: wide ? z.height : min(z.height, high), whole: H * k)
    }
    let player = AVPlayer()
    private var work: Task<Void, Never>?, out: AVPlayerItemVideoOutput?, end = 0.0, carried = false, feed: Feed?, busy = false   // carried: a film is loading in front of it. busy: it runs, or is on its way
    static var on: Bool { !Motion.calm && UserDefaults.standard.object(forKey: "previews") as? Bool ?? true }
    init() { player.isMuted = true; player.volume = 0; player.actionAtItemEnd = .pause; player.preventsDisplaySleepDuringVideoPlayback = false }

    /// Where the trailer is, and how much of its picture is black border. Asked on a queue of its own: while a trailer starts, the player can take a third of a second to answer, and the window must never wait for that.
    private static let eye = DispatchQueue(label: "trailer", qos: .userInitiated)
    private struct Out: @unchecked Sendable { let o: AVPlayerItemVideoOutput }
    private static func now(_ o: AVPlayerItemVideoOutput) -> CMTime { let t = o.itemTime(forHostTime: CACurrentMediaTime()); return t.isNumeric ? t : .zero }
    /// The newest picture anybody has seen. A trailer that stands still gives each one out only once, so without this there would be none left for the lens.
    private static let safe = NSLock(); nonisolated(unsafe) private static var kept: (of: ObjectIdentifier, b: CVPixelBuffer)?
    private static func keep(_ b: CVPixelBuffer?, _ o: AVPlayerItemVideoOutput?) { safe.withLock { kept = b.flatMap { b in o.map { (ObjectIdentifier($0), b) } } } }
    private static func seen(_ o: AVPlayerItemVideoOutput) -> CVPixelBuffer? { safe.withLock { kept.flatMap { $0.of == ObjectIdentifier(o) ? $0.b : nil } } }
    private static func look(_ o: AVPlayerItemVideoOutput) async -> (at: Double, bars: CGFloat?, fresh: Bool, light: Embers?) { let x = Out(o: o); return await withCheckedContinuation { c in eye.async { let t = now(x.o); if let b = x.o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { keep(b, x.o); c.resume(returning: (t.seconds, bars(b), true, Embers(b))) } else { c.resume(returning: (t.seconds, nil, false, nil)) } } } }

    /// The film in front of you. Nothing is fetched for films you only pass by.
    @MainActor func want(_ t: Title?, page: Bool, soon: Bool = false) {
        if let t, t.id == id, busy { return }
        work?.cancel(); let back = t != nil && t?.id == id && still != nil, was = id != nil && shown; busy = true;   // back: from the film. Its trailer starts again behind the picture it stopped in
        if loud { sound(false) }; if wide { withAnimation(Motion.travel) { wide = false } }
        work = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }; if !back { if was { await away() }; guard !Task.isCancelled else { return }; clear() }; guard let t, Self.on || reel != nil, t.id.hasPrefix("tt") else { return }
            func rest(_ ms: Int) async -> Bool { try? await Task.sleep(for: .milliseconds(ms)); return !Task.isCancelled }
            guard await rest(back ? 200 : soon ? 120 : page ? 700 : 1500) else { return }; await play(t)
        }
    }
    /// One of the film's other videos takes the place of the running one. That one goes on until the new one is ready, and they change while the picture is out of focus. A click on the one that runs opens it.
    @MainActor func pick(_ r: Short, _ t: Title, now: Bool) {
        if now { watch(true); return }; guard !carried else { return }; withAnimation(Motion.reach) { reel = r }; work?.cancel(); busy = true; let w = warm(r)
        work = Task { @MainActor in defer { if !Task.isCancelled { busy = false } }; Pull.tell("click"); let lens = shown ? await leave(held: true) : false; Pull.tell("lens out"); await w.link.value; Pull.tell("link"); guard !Task.isCancelled else { return }; warmed = nil; ready = w.asset
            if shown { if loud { sound(false) }; if !lens { withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(240)) }; guard !Task.isCancelled else { return }; if still == nil { still = grab() } }; await play(t) }
    }
    private var ready: AVURLAsset?, warmed: Warm?
    private struct Warm { let asset: AVURLAsset, link: Task<Void, Never>, born = Date() }
    /// The pointer rests on a clip: its link is looked up already, which is most of the wait after the click. Nothing of the video itself is fetched.
    @MainActor func near(_ r: Short) { if !carried, reel != r { _ = warm(r) } }
    @discardableResult @MainActor private func warm(_ r: Short) -> Warm { if let w = warmed, w.asset.url == r.url, -w.born.timeIntervalSinceNow < 240 { return w }; let a = AVURLAsset(url: r.url), w = Warm(asset: a, link: Task { _ = try? await a.load(.isPlayable, .duration, .tracks) }); warmed = w; return w }
    private static var trims: [URL: CGFloat] = [:]   // the black bars of a video that was seen before are known at once
    @MainActor private func play(_ t: Title) async {
        var tries = 0, at: Double?
        while tries < 10, Self.on || reel != nil {   // a line that drops or a dead link is no reason to stop: the next source goes on from the same place, and after that they are looked up anew
            let links: [URL]?; if let r = reel { links = [r.url] } else { links = await Trailers.links(t) }; guard !Task.isCancelled else { return }; if let links, links.isEmpty { return }
            for u in (links ?? []).prefix(4) { let r = await run(u, t.id, at); if Task.isCancelled { return }; if r.off { return }; if let x = r.at { at = x; tries = 0 } }
            if reel == nil { Trailers.forget(t) } else if tries > 0 { reel = nil; at = nil }; tries += 1; try? await Task.sleep(for: .seconds(min(60, 3 * tries))); if Task.isCancelled { return }
        }
        if still != nil { await away() }
    }
    /// Plays one source for as long as the film is in front of you, over and over. It only comes back when the source gives up (`at`: how far it was) or trailers are turned off.
    @MainActor private func run(_ u: URL, _ t: String, _ resume: Double?) async -> (off: Bool, at: Double?) {
        let own = reel, it = ready?.url == u ? AVPlayerItem(asset: ready!) : AVPlayerItem(url: u), o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]), no = (off: false, at: Double?.none); it.add(o); let shine = Shine(it); defer { shine.stop() }; it.preferredForwardBufferDuration = 40; ready = nil; id = t; out = o
        let early = own.map { resume == nil && $0.kind != .clip && $0.kind != .look && $0.long > 70 } ?? false
        if early { let r = CMTime(seconds: 1.5, preferredTimescale: 600); it.seek(to: .init(seconds: 5, preferredTimescale: 600), toleranceBefore: r, toleranceAfter: r, completionHandler: nil) }   // said before it loads anything, or it would load its start for nothing
        Swell.shared.follow(it); player.replaceCurrentItem(with: it); let began = Date(); while it.status == .unknown, -began.timeIntervalSinceNow < 7 { try? await Task.sleep(for: .milliseconds(30)); if Task.isCancelled { return no } }
        guard it.status == .readyToPlay else { player.replaceCurrentItem(with: nil); return no }
        func go(_ s: Double) async { let r = CMTime(seconds: 1.5, preferredTimescale: 600); await player.seek(to: .init(seconds: s, preferredTimescale: 600), toleranceBefore: r, toleranceAfter: r) }
        let d = it.duration.seconds, scene = own.map { $0.kind == .clip || $0.kind == .look } ?? false, from = scene ? 0 : d > 70 ? 14.0 : d > 40 ? 6 : 0, first = resume.map { $0 < d - 14 ? $0 : from } ?? (own == nil ? from : !scene && d > 70 ? 5 : 0); end = !d.isFinite ? .infinity : d > 40 && !scene ? d - 12 : d   // past the notices at the start, and round again before the credits
        if first > 0, !early { await go(first) }; Pull.tell("ready"); guard !Task.isCancelled else { return no }
        player.playImmediately(atRate: 1); var black: CGFloat?, at = 0.0, lit: Embers?, base = Double.infinity   // base: where it really began, which is seldom the very second it was asked for
        for k in 0..<160 { try? await Task.sleep(for: .milliseconds(40)); if own != nil, k > 45, at > base + 0.35 { break }   // one you picked comes even if it begins in the dark
           ; if Task.isCancelled || it.status == .failed { return no }
            let l = await Self.look(o); at = l.at; if l.fresh, base == .infinity { base = at }; lit = l.light ?? lit; if let k = l.bars { black = k; if at > base + 0.35 { break } } }   // the first picture with light in it says how much is black border
        guard !Task.isCancelled, at > 0.02 else { return no }; Pull.tell("runs"); let hue = await colours(o); while Date() < quiet { try? await Task.sleep(for: .milliseconds(30)); if Task.isCancelled { return no } }; let z = it.presentationSize; await pull { self.still = nil; self.shape = z.width > 1 && z.height > 1 ? z.width / z.height : 16 / 9; self.long = d; self.crop = max(black ?? 1, Self.trims[u] ?? 1); self.shown = true; self.tint = hue; if let lit { Spills.shared.burn(t, lit) } }; guard !Task.isCancelled else { return no }; shine.go(shape) { [weak self] e in guard let self, self.out === o, self.shown, self.still == nil else { return }; Spills.shared.burn(t, e) }; if hearing, !loud { sound(true) }
        var more: [CGFloat] = [], far = at, then = Date(), stuck = 0.0, pushed = false, turns: [Date] = []   // stuck: how long it has been standing still. Every second it really gets ahead takes two off, so a player that only twitches on an empty line doesn't count as running.
        // some trailers change their shape on the way. The picture only ever grows, so it never breathes, and it always reaches the top
        while true { try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return no }; if !Self.on, reel == nil { if wide { withAnimation(Motion.travel) { wide = false } }; if loud { sound(false) }; await away(); player.replaceCurrentItem(with: nil); out = nil; return (true, nil) }
            let l = await Self.look(o); if Task.isCancelled { return no }; if shown, still == nil, !shine.runs, let e = l.light { Spills.shared.burn(t, e) }; at = l.at; let seen = watched; if at < far - 2 || !seen { far = at }; stuck = seen ? max(0, stuck + min(1, -then.timeIntervalSinceNow) - 2 * max(0, at - far)) : 0; then = Date(); far = max(far, at); if stuck < 1 { pushed = false }
            if wide ? player.rate == 0 && at > d - 1 : at >= end - 0.3 || player.rate == 0 && at > end - 2 {   // round again, through a short pull of focus
                if wide { withAnimation(Motion.travel) { wide = false }; if !hearing { sound(false) } }; let show = !carried; if show { await dim() }
                if !Task.isCancelled { await go(from); if !Task.isCancelled, seen { player.play() }; try? await Task.sleep(for: .milliseconds(120)) }; if Task.isCancelled { return no }; if show { await clearUp(o) }; far = from; then = Date(); stuck = 0; continue }
            // the line is too slow, or a film on its way needs all of it: what is already here plays once more, so the picture never stands
            if stuck > 0.6, !wide, let r = it.loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.start.seconds <= at && $0.end.seconds >= at - 0.5 }), at - r.start.seconds > 4 { let show = !carried; turns = turns.filter { -$0.timeIntervalSinceNow < 30 } + [Date()]; if turns.count < 4 || carried {
                if show { await dim() }; if !Task.isCancelled { let s = max(r.start.seconds + 0.2, at - 24); await player.seek(to: .init(seconds: s, preferredTimescale: 600)); far = s; if watched { player.playImmediately(atRate: 1) } }; if Task.isCancelled { return no }; if show { await clearUp(o) }; then = Date(); stuck = 0; continue } else { stuck = 6 } }
            if !seen, player.rate > 0 { player.pause() }; if seen, player.rate == 0 { player.play() }; if stuck > 2, !pushed { pushed = true; player.playImmediately(atRate: 1) }
            if !carried, it.status == .failed || stuck > 5 { if let g = grab() { still = g } else { await away() }; return (false, max(from, at)) }   // the source gave up: its last picture stays until the next one runs
            if player.rate > 0, l.fresh { if let k = l.bars, k > crop + 0.002 { more.append(k) } else { more = [] }; if more.count >= 3, let k = more.min() { more = []; Self.trims[u] = k; withAnimation(Motion.travel) { crop = k } } } }
    }
    private func grab() -> CGImage? { guard let o = out, case let t = Self.now(o), let b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? o.copyPixelBuffer(forItemTime: t - .init(value: 1, timescale: 12), itemTimeForDisplay: nil) ?? Self.seen(o) else { return nil }; let i = CIImage(cvPixelBuffer: b); return Self.ci.createCGImage(i, from: i.extent) }
    /// The picture changes while it is nothing but light.
    @MainActor private func pull(_ change: @escaping () -> Void) async {
        if let o = out, await leave() { guard !Task.isCancelled else { return }; async let down: Void = Pull.shared.deep(); if let i = await frame(o), let v = await Pull.shared.look(i) { Pull.tell("depth known"); guard !Task.isCancelled else { return }; await down; Pull.tell("out of focus"); guard !Task.isCancelled else { return }; change(); soft = false; try? await Task.sleep(for: .milliseconds(40)); Pull.shared.arrive(v, eyes(o), film: true); return }; Pull.shared.end() }
        withAnimation(.timingCurve(0.4, 0, 0.8, 1, duration: 0.42)) { soft = true }; try? await Task.sleep(for: .milliseconds(400)); change(); try? await Task.sleep(for: .milliseconds(40)); withAnimation(.spring(response: 0.95, dampingFraction: 1)) { soft = false } }
    @MainActor private func away() async { guard shown else { return }
        if let id, await leave(haste: 1.7) { if let a = Pull.shared.art(id), let v = await Pull.shared.look(CIImage(cgImage: a)) { await Pull.shared.deep(); Pull.shared.arrive(v, nil, film: false); await Pull.shared.land(); guard self.id == id else { return }; shown = false; still = nil; tint = nil; soft = false; Spills.shared.burn(nil, nil); player.pause(); return }; Pull.shared.end() }
        withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(180)); shown = false; still = nil; tint = nil; Spills.shared.burn(nil, nil); withAnimation(Motion.focus) { soft = false }; player.pause() }
    private func colours(_ o: AVPlayerItemVideoOutput) async -> CGImage? { let x = Out(o: o); return await withCheckedContinuation { c in Self.eye.async { let t = Self.now(x.o); guard let b = x.o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? x.o.copyPixelBuffer(forItemTime: t - .init(value: 1, timescale: 12), itemTimeForDisplay: nil) else { return c.resume(returning: nil) }; let i = CIImage(cvPixelBuffer: b); c.resume(returning: Self.ci.createCGImage(i, from: i.extent)?.glow) } } }
    /// The lens lets go of whatever stands there now: the artwork, the running trailer or its last picture. False when there is no lens, and then a plain blur does it.
    @MainActor private func leave(held: Bool = false, haste: Float = 1) async -> Bool {
        guard let id, !carried else { return false }; await Pull.shared.settle(); if Pull.shared.on { return Pull.shared.id == id }
        if shown, still == nil { guard let o = out else { return false }; let f = eyes(o); guard let i = await frame(o), let v = await Pull.shared.look(i), self.id == id, !carried else { f.stop(); return false }; return Pull.shared.lean(id, v, f, film: true, held: held, haste: haste) }
        guard let a = still ?? Pull.shared.art(id), let v = await Pull.shared.look(CIImage(cgImage: a)), self.id == id, !carried else { return false }; return Pull.shared.lean(id, v, nil, film: shown, held: held, haste: haste)
    }
    @MainActor private func dim() async { if await leave(haste: 1.5) { await Pull.shared.deep() } else { withAnimation(Motion.blur) { soft = true }; try? await Task.sleep(for: .milliseconds(180)) } }
    @MainActor private func clearUp(_ o: AVPlayerItemVideoOutput) async { if Pull.shared.on { if let i = await frame(o), let v = await Pull.shared.look(i) { Pull.shared.arrive(v, eyes(o), film: true) } else { Pull.shared.end() } } else { withAnimation(Motion.focus) { soft = false } } }
    private func eyes(_ o: AVPlayerItemVideoOutput) -> Feed { let x = Out(o: o); return Feed(x.o) { CIImage(cvPixelBuffer: $0) } }
    private func frame(_ o: AVPlayerItemVideoOutput) async -> CIImage? { let x = Out(o: o); for _ in 0..<12 { let i: CIImage? = await withCheckedContinuation { c in Self.eye.async { let t = Self.now(x.o); c.resume(returning: (x.o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? x.o.copyPixelBuffer(forItemTime: t - .init(value: 1, timescale: 12), itemTimeForDisplay: nil)).map { CIImage(cvPixelBuffer: $0) }) } }; if let i { return i }; do { try await Task.sleep(for: .milliseconds(25)) } catch { return nil } }; return nil }
    @MainActor private func clear() { Pull.shared.home(); Swell.shared.forget(); carried = false; feed?.stop(); feed = nil; player.pause(); player.replaceCurrentItem(with: nil); out = nil; Self.keep(nil, nil); id = nil; Spills.shared.burn(nil, nil); shown = false; still = nil; tint = nil; soft = false; crop = 1; reel = nil; ready = nil }
    /// The film itself starts now: the trailer stops in its last picture, which the opening carries on from.
    @MainActor func hold() { Pull.shared.end()
        carried = false; feed?.stop(); feed = nil; work?.cancel(); busy = false; wide = false; soft = false; loud = false; player.isMuted = true; player.pause(); defer { player.replaceCurrentItem(with: nil); out = nil; Self.keep(nil, nil) }
        guard shown, still == nil else { return }; still = grab(); if still == nil { shown = false }
    }
    /// A film is on its way: the trailer goes on behind the words until the lens has carried it into the film.
    @MainActor func carry() { Pull.shared.end(); guard shown, still == nil, out != nil, player.currentItem != nil else { return hold() }; carried = true; if wide { withAnimation(Motion.travel) { wide = false } } }
    var moving: Bool { carried && shown && still == nil }
    /// Back before the film began: the trailer is simply still there.
    @MainActor func release() { feed?.stop(); feed = nil; carried = false }
    @MainActor var told: String { "rate \(player.rate), at \(player.currentTime().seconds), way out \(out.map { "\(Self.now($0).seconds) new \($0.hasNewPixelBuffer(forItemTime: Self.now($0)))" } ?? "none"), in front \(NSApp.isActive), carried \(carried), still \(still != nil)" }
    /// The page is about to be photographed: the trailer stands still in its last picture, if it runs at all. False when there is none.
    @MainActor func freeze() -> Bool { guard shown, still == nil else { return true }; still = grab(); return still != nil }
    /// The film runs. The trailer's last picture stays on the page for later.
    @MainActor func finish() { guard carried else { return }; carried = false; feed?.stop(); feed = nil; hold() }
    /// The running trailer exactly as it stands on the page, for the lens. `veil` is what lies over it, `size` the window, `full` the page, `aspect` the film's shape.
    @MainActor func scene(_ veil: CGImage, _ size: CGSize, _ full: CGSize, _ aspect: Double) -> Feed? {
        guard moving, let o = out else { return nil }; let k = Double(veil.width) / size.width, W = size.width * k, H = size.height * k, stand = fit(full), zoom = stand.scale * 1.04 * k, up = -stand.shift * 1.04 * k, w = min(W, H * aspect), h = min(H, W / aspect), room = room, over = CIImage(cgImage: veil)
        feed?.stop(); let f = Feed(o) { b in
            let i = CIImage(cvPixelBuffer: b), e = i.extent, s = max(room.width / e.width, room.height / e.height) * zoom
            return i.transformed(by: .init(translationX: -e.midX, y: -e.midY).concatenating(.init(scaleX: s, y: s)).concatenating(.init(translationX: W / 2, y: H / 2 + up))).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: over]).cropped(to: CGRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h).integral).transformed(by: .init(translationX: -((W - w) / 2).rounded(.down), y: -((H - h) / 2).rounded(.down))) }
        feed = f; return f
    }
    /// The light of every single picture while it runs. The player hands them out as small as a stamp, which costs next to nothing, and if the window has something else to do, only the newest counts.
    private final class Shine: @unchecked Sendable {
        private static let q = DispatchQueue(label: "shine", qos: .userInitiated)
        private let tap = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey as String: 192, kCVPixelBufferHeightKey as String: 108]), lock = NSLock(); private var timer: DispatchSourceTimer?, next: Embers?, at = 0.0
        init(_ i: AVPlayerItem) { i.add(tap) }
        /// Whether it gives anything. Where it doesn't, the light comes from the large pictures, a few times a second.
        var runs: Bool { lock.withLock { CACurrentMediaTime() - at < 0.5 } }
        @MainActor func go(_ shape: CGFloat, _ give: @escaping @MainActor (Embers) -> Void) {
            let t = DispatchSource.makeTimerSource(queue: Self.q); timer = t; t.schedule(deadline: .now(), repeating: .milliseconds(12), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in guard let self else { return }; let i = self.tap.itemTime(forHostTime: CACurrentMediaTime() + 0.016); guard i.isNumeric, self.tap.hasNewPixelBuffer(forItemTime: i), let b = self.tap.copyPixelBuffer(forItemTime: i, itemTimeForDisplay: nil), let e = Embers(b, shape: shape) else { return }   // a moment ahead: that is how long it takes to be drawn
                let first = self.lock.withLock { let f = self.next == nil; self.next = e; self.at = CACurrentMediaTime(); return f }; if first { DispatchQueue.main.async { MainActor.assumeIsolated { if let e = self.lock.withLock({ let e = self.next; self.next = nil; return e }), self.timer != nil { give(e) } } } } }
            t.resume() }
        @MainActor func stop() { timer?.cancel(); timer = nil }
    }
    /// Asks for new pictures away from the window, a moment before they are due, and keeps the one that is on now, with its own distances.
    final class Feed: @unchecked Sendable {
        private let lock = NSLock(), timer: DispatchSourceTimer; private var last: CIImage?, count = 0; private let soon = Lookout(), out: Out, make: (CVPixelBuffer) -> CIImage
        init(_ o: AVPlayerItemVideoOutput, _ make: @escaping (CVPixelBuffer) -> CIImage) { let x = Out(o: o); out = x; self.make = make; timer = DispatchSource.makeTimerSource(queue: Preview.eye); timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2)); timer.setEventHandler { [weak self] in guard let self else { return }; let t = Preview.now(x.o); guard let i = self.soon.next(x.o, now: t.seconds, at: { CMTimeAdd(t, CMTime(seconds: $0, preferredTimescale: 60000)) }, make: make) else { return }; self.lock.withLock { self.last = i; self.count += 1 } }; timer.resume() }
        /// It stands still and has nothing new to give: then the last picture that was seen.
        func stand() { lock.withLock { if last == nil, let b = Preview.seen(out.o) { last = make(b); count += 1 } } }
        var now: (CIImage, Int)? { lock.withLock { last.map { ($0, count) } } }
        /// How near everything is in the picture that is on now.
        var depth: (MTLTexture, Depth.Scale?)? { soon.depth.map { ($0, soon.known) } }
        func stop() { timer.cancel() }
    }
    private static let ci = CIContext(options: [.cacheIntermediates: false])
    @MainActor func sound(_ on: Bool) {
        withAnimation(Motion.small) { loud = on }; let from = player.isMuted ? 0 : sqrt(min(1, player.volume / max(0.0001, Fader.quiet))); if on { if from == 0 { player.volume = 0 }; player.isMuted = false; if from > 0.98 { return } }   // it goes on from as loud as it is: what already sounds is never faded in a second time
        Task { @MainActor in for k in 1...16 { guard loud == on else { return }; player.volume = on ? pow(from + (1 - from) * Float(k) / 16, 2) * Fader.quiet : player.volume * 0.72; try? await Task.sleep(for: .milliseconds(28)) }; if !loud { player.isMuted = true; player.volume = 0 } }
    }
    /// Watch it properly: from the start, with sound, and nothing in front of it.
    /// Into a film: the trailer is as loud as ever until our own sound, made out of it, has risen from it. Then it melts into that sound completely, and by the time the film can be heard nothing of the trailer itself is left. Only what was made of it goes across.
    @MainActor func melt() { guard loud, let it = player.currentItem else { return }; Task { @MainActor in let j = Date(); while !Swell.shared.sounding, -j.timeIntervalSinceNow < 1.2 { try? await Task.sleep(for: .milliseconds(10)) }; try? await Task.sleep(for: .milliseconds(420)); let v = player.volume, from = Date(); var t = 0.0
        while t < 1 { guard loud, player.currentItem === it else { return }; t = min(1, -from.timeIntervalSinceNow / 1.5); player.volume = v * Float(pow(cos(.pi / 2 * t), 2)); try? await Task.sleep(for: .milliseconds(16)) }
        withAnimation(Motion.small) { loud = false }; player.isMuted = true; player.volume = 0 } }
    /// `over`: pulled open. Then it goes on from exactly where it is.
    @MainActor func watch(_ on: Bool, over: Bool = false) { guard shown || !on else { return }; withAnimation(Motion.travel) { wide = on }; if !on { rest() }; if on { if !over { player.seek(to: .zero) }; player.play(); sound(true) } else if !hearing { sound(false) } }
    /// Nobody watches a covered window, or one behind another app's work. Only on the way into a film the trailer goes on, because the lens carries it over.
    @MainActor private var watched: Bool { (NSApp.occlusionState.contains(.visible) && (NSApp.isActive || carried) || Self.stage) && !Booth.shared.paused }
    private static let stage = ProcessInfo.processInfo.environment["TEST_SEEN"] != nil   // a test's window may lie behind others
    @MainActor func rest() { guard shown, still == nil else { return }; watched ? player.play() : player.pause() }

    /// How much the picture has to grow to push its black bars out. Nil when the scene is too dark to tell.
    static func bars(_ b: CVPixelBuffer) -> CGFloat? {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        func lit(_ y: Int) -> Bool { var n = 0; for x in stride(from: w / 12, to: w * 11 / 12, by: max(1, w / 160)) where p[y * row + x] > 30 { n += 1 }; return n > 4 }
        var top = 0, low = 0; while top < h / 3, !lit(top) { top += 2 }; while low < h / 3, !lit(h - 1 - low) { low += 2 }; guard top < h / 3, low < h / 3 else { return nil }
        let bar = max(top, low), thin = bar <= h / 25; guard bar > 0 else { return 1 }; guard thin || abs(top - low) < h / 25 else { let m = min(top, low), wide = CGFloat(w) / CGFloat(max(1, h - 2 * m)); return m > h / 25 && [1.85, 2, 2.2, 2.35, 2.39, 2.55, 2.76].contains { abs(wide / $0 - 1) < 0.012 } ? min(1.6, CGFloat(h) / CGFloat(h - 2 * m) + 0.008) : nil }   // a thin line always goes, a wide one when both sides agree, or when the brighter side alone gives a shape films are made in: otherwise it is just a dark scene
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
    @ObservedObject var p = Preview.shared; @ObservedObject private var lens = Pull.shared; @Environment(\.photo) private var photo; let id: String, size: CGSize; var front = false, seen: CGSize? = nil, pic: CGImage? = nil, box: CGSize? = nil; @ViewBuilder let art: V   // front: a film's page, which lies over Home. seen: how much of it is to be seen while it opens. pic, box: the artwork and the place it fills, for the lens
    var body: some View {
        let mine = p.id == id, z = seen ?? size, f = p.fit(z)
        ZStack { art
            if mine, p.shown, !photo || p.still != nil { ZStack { Color.black
                Group { if let s = p.still { Image(decorative: s, scale: 1).resizable().scaledToFill() } else { Clip(player: p.player, front: front) } }.frame(width: p.video.width, height: p.video.height).scaleEffect(f.scale).offset(y: f.shift) }.frame(width: size.width, height: size.height).clipped().transition(.identity) }
            if mine || lens.id == id, !photo { let w = f.whole * p.shape; Glasses(id: id, front: front, art: pic, box: box ?? size, film: CGRect(x: (size.width - w) / 2, y: (size.height - f.whole) / 2 + f.shift, width: w, height: f.whole), bars: Float((1 - 1 / max(1, p.crop)) / 2)).frame(width: size.width, height: size.height) }
            if mine, p.shown, !photo || p.still != nil { ZStack {
                Foot(id: id, art: nil, pane: CGSize(width: size.width, height: z.height), foot: f.foot, light: false, kind: .under, fit: f).frame(width: size.width, height: Spill.all).offset(y: (size.height - z.height) / 2 + f.foot - Spill.rise).frame(width: size.width, height: size.height, alignment: .top).opacity(f.foot < z.height - 1 && !p.wide && (lens.id != id || lens.light) ? 1 : 0)
            }.frame(width: size.width, height: size.height).clipped().transition(.identity) }
        }.frame(width: size.width, height: size.height).blur(radius: mine && p.soft ? 34 : 0, opaque: true).clipped()
    }
}
/// The trailer has one picture, and whichever place shows the film last holds it. From a card into a page it is handed on, so nothing starts anew.
struct Clip: NSViewRepresentable {
    final class Plate: NSView {
        private static let film: AVPlayerLayer = { let f = AVPlayerLayer(); f.videoGravity = .resizeAspectFill; f.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "sublayers": NSNull()]; return f }(); private static let places = NSPointerArray.weakObjects()
        let front: Bool; init(_ p: AVPlayer, _ front: Bool) { self.front = front; super.init(frame: .zero); wantsLayer = true; if Self.film.player !== p { Self.film.player = p } }; required init?(coder: NSCoder) { nil }
        private func still(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
        private func take() { still { layer?.addSublayer(Self.film); Self.film.frame = bounds } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); let all = Self.places.allObjects.compactMap { $0 as? Plate }.filter { $0 !== self } + (window == nil ? [] : [self]); while Self.places.count > 0 { Self.places.removePointer(at: 0) }; for v in all { Self.places.addPointer(Unmanaged.passUnretained(v).toOpaque()) }
            let best = all.last(where: \.front) ?? all.last; if window != nil || Self.film.superlayer === layer, let best, Self.film.superlayer !== best.layer { best.take() } }
        override func layout() { super.layout(); if Self.film.superlayer === layer { still { Self.film.frame = bounds } } }
        override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    let player: AVPlayer, front: Bool
    func makeNSView(context: Context) -> Plate { Plate(player, front) }
    func updateNSView(_ v: Plate, context: Context) {}
}

/// Sound at the top right.
struct Dials: View {
    @ObservedObject var p = Preview.shared; let on: Bool, lobby: Bool   // lobby: Home is in front, and the button for the sound is always there
    var body: some View { let film = on && p.shown && p.still == nil && !p.wide, up = film || lobby   // with the whole window it has controls of its own, see `Stall`
        HStack(spacing: 0) {
            Button { p.hear(!p.hearing) } label: { Image(systemName: p.hearing ? "speaker.wave.2.fill" : "speaker.slash.fill").contentTransition(.symbolEffect(.replace)).frame(width: 40, height: 36).contentShape(Rectangle()) }.help(p.hearing ? "Mute Trailers" : "Trailer Sound").accessibilityLabel(p.hearing ? "Mute trailers" : "Trailer sound on")
        }.buttonStyle(Press()).font(.system(size: 14, weight: .medium)).modifier(Smoke(shape: Capsule())).padding(.trailing, 8).padding(.top, 8).frame(maxWidth: .infinity, alignment: .topTrailing).offset(y: up ? 0 : -60).animation(up ? Motion.rise : Motion.sink, value: up).allowsHitTesting(up).accessibilityHidden(!up)
    }
}
