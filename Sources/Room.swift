import AVFoundation
import OSLog
import SwiftUI

/// Brings our sound stage and a running film together. A streaming film doesn't let anybody at its channels, so its sound runs a second time beside it, to the thousandth of a second in step, and takes over from the film's own once it really runs. Whenever it can't, during a jump, a pause or a stall, the film's own sound carries on, so there is never silence.
@MainActor final class Room: ObservableObject {
    static let shared = Room()
    @Published private(set) var live = false
    @Published var place = Taste.place { didSet { guard place != oldValue else { return }; Taste.place = place; hold?.place = place; aim() } }
    @Published private(set) var fits = true      // whether this film's sound can stand on the stage
    private weak var model: PlayerModel?; private var loop: Task<Void, Never>?, parting: Task<Void, Never>?, track: Track12?, second: AVPlayer?, of: ObjectIdentifier?, refused: ObjectIdentifier?, hold: Scape.Holder?, fader: Fader?, tuned: ObjectIdentifier?
    nonisolated static let trace = ProcessInfo.processInfo.environment["TEST_ROOM"] != nil
    private static let diary = Logger(subsystem: "local.atmoscinema", category: "stage")   // only states, never what is played
    private(set) var told = "" { didSet { if told != oldValue { Self.diary.notice("\(self.told, privacy: .public)") }; if Self.trace, told != oldValue { print("ROOM is", told) } } }
    @Published private(set) var carries = false; private var later = Date.distantPast, tries = 0; private var gap = 0.0; private(set) var drift: [Double] = []   // for tests
    /// Ours runs along unheard beside Apple\u{2019}s: changing between them takes no time, and there is always something to listen to when the film is paused.
    private func wanted(_ m: PlayerModel) -> Bool { guard m.pace == 1 else { return false }; if m.tray != .audio { opened = nil } else if opened == nil { opened = Date() }; if !m.steady { calm = nil } else if calm == nil { calm = Date() }
        return Self.ours || m.sound.contains("Atmos") && (-(opened?.timeIntervalSinceNow ?? 0) > 0.7 || (second != nil || tuned != nil || -(calm?.timeIntervalSinceNow ?? 0) > 2) && !Taste.stereo && !Self.old) }   // the glass opens first
    private var calm: Date?; private static let old = ProcessInfo.processInfo.environment["TEST_OLDWAY"] != nil
    private var opened: Date?; private(set) var ears: [String] = []   // for tests: what really comes out of the one sound
    @Published private(set) var yours: Place? = Taste.store.data(forKey: "yours").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    /// Moved by hand: heard at once, whatever was chosen before, and kept.
    func mine(_ p: Place) { mover?.cancel(); if !Self.ours { choose("ours") }; place = p; yours = p; if let d = try? JSONEncoder().encode(p) { Taste.store.set(d, forKey: "yours") } }
    func choose(_ kind: String) { guard Taste.store.string(forKey: "space") != kind else { return }; if let m = model, m.visible { m.space(kind) } else { Taste.store.set(kind, forKey: "space") } }
    /// Ours is chosen, but Apple\u{2019}s is still what you hear.
    var waiting: Bool { Self.ours && model?.visible == true && !still && !carries }
    /// Whether there is something to play while the film stands still.
    var remembers: Bool { hold?.enough ?? false }
    static var ours: Bool { Taste.store.string(forKey: "space") == "ours" }
    var levels: [Float] { live ? hold?.levels ?? [] : [] }

    func follow(_ m: PlayerModel) { model = m; guard loop == nil else { return }; loop = Task { [weak self] in while !Task.isCancelled { guard let self, let m = self.model, m.visible else { break }; await self.look(m); try? await Task.sleep(for: .milliseconds(m.tray == .audio ? 40 : 120)) }; self?.end(); self?.loop = nil } }
    private func look(_ m: PlayerModel) async {
        if paused != still { still = paused; if !still { alone(nil) } }
        guard wanted(m), m.steady, let p = Optional(m.player), let i = p.currentItem else { if !wanted(m), live || second != nil || tuned != nil { await give() }; if !m.steady, live, parting == nil { part(jump: false) }; return }
        guard parting == nil else { return }
        guard let e = m.engine else { return await tune(i) }   // Apple's player reads the file itself: the stage goes right into it
        let id = ObjectIdentifier(e); guard refused != id else { return }
        if of != id { guard later.timeIntervalSinceNow < 0 else { return }; told = "looking"; cut(); track?.close(); track = nil; second = nil; let t = m.clock, long = m.duration, head = e.head, disc = e.disc; guard let d = await Task.detached(operation: { disc == nil ? e.bits(t) : Data() }).value else { told = "waiting for film"; return }
            let k = await Task.detached(operation: { if let disc { return Track12(disc, long: long) }; return Track12(d, head: head, long: long) { [weak e] t in e?.bits(t) } }).value; guard m.engine === e else { k?.close(); return }
            guard let k else { later = Date() + 0.7; if Track12.early { told = "too little here to begin"; return }; tries += 1; told = "doesn't fit, try \(tries)"; if tries > 5 { refused = id; fits = false }; return }; tries = 0
            let h = Scape.Holder(place), j = AVPlayerItem(asset: k.asset); j.allowedAudioSpatializationFormats = .monoStereoAndMultichannel; guard let t = try? await k.asset.loadTracks(withMediaType: .audio).first else { k.close(); later = Date() + 1; tries += 1; told = "no track, try \(tries)"; if tries > 5 { refused = id; fits = false }; return }
            j.audioMix = Scape.mix(t, h); j.audioTimePitchAlgorithm = .varispeed; j.preferredForwardBufferDuration = 2; let q = AVPlayer(playerItem: j); q.volume = 0; q.isMuted = p.isMuted; q.sourceClock = CMClockGetHostTimeClock(); q.automaticallyWaitsToMinimizeStalling = false; q.preventsDisplaySleepDuringVideoPlayback = false; for _ in 0..<100 where j.status == .unknown { try? await Task.sleep(for: .milliseconds(20)) }
            guard j.status == .readyToPlay, m.engine === e else { told = "not playable \(j.status.rawValue) \(j.error?.localizedDescription ?? "")"; k.close(); later = Date() + 1; tries += 1; if tries > 5 { refused = id; fits = false }; return }; of = id; track = k; second = q; hold = h; told = "ready" }
        guard let q = second, let k = track else { return }
        if live, carries != Self.ours { carries = Self.ours; told = carries ? "ours is heard" : "ours runs unheard"; await glide(carries ? 1 : 0, 0.12) }
        if live { guard let d = apart(p, q, k), let hold, q.timeControlStatus == .playing, abs(d - hold.holds) < 0.02 else { if Self.trace { print("ROOM lost its step:", (apart(p, q, k) ?? -1) * 1000) }; told = q.timeControlStatus != .playing ? "ran dry" : String(format: "lost its step by %.0f ms", ((apart(p, q, k) ?? 9) - (self.hold?.holds ?? 0)) * 1000); await glide(0, 0.06); cut(); return }
            gap += (d - gap) * 0.05; if Self.trace { drift.append(d - hold.holds) }; if abs(gap - hold.holds) > 0.0007 { hold.hold(gap, now: false) }; return }   // two clocks never run quite alike
        await join(m, p, q, k)
    }
    // MARK: One light alone, while the film is paused
    struct Solo: Equatable { let part: Int, began: Date, long: Double; let peaks: [Int: [Float]]; static func == (a: Solo, b: Solo) -> Bool { a.began == b.began } 
        func left(_ now: Date) -> Double { max(0, long - now.timeIntervalSince(began)) } }
    @Published private(set) var solo: Solo?; private var ear: AVAudioEngine?, air = AVAudioEnvironmentNode(), voices: [(AVAudioPlayerNode, Int, Double)] = [], ending: Task<Void, Never>?
    @Published private(set) var still = false   // what the stage shows: the film is paused
    var paused: Bool { model.map { !$0.playing && $0.player.timeControlStatus == .paused } ?? false }
    /// Plays what this light last sounded like, from exactly where it stands, and nothing else.
    func alone(_ part: Int?) {
        guard part != solo?.part else { return }; ending?.cancel(); let old = voices; voices = []; if !old.isEmpty { Task { for k in (0..<12).reversed() { for v in old { v.0.volume = Float(k) / 12 * v.0.volume }; try? await Task.sleep(for: .milliseconds(12)) }; for v in old { v.0.stop(); self.ear?.detach(v.0) } } }
        guard let part, paused, let hold else { if solo != nil { withAnimation(Motion.small) { solo = nil } }; if part == nil { ending = Task { [weak self] in try? await Task.sleep(for: .seconds(4)); guard !Task.isCancelled, let self, self.solo == nil else { return }; self.ear?.stop(); self.ear = nil } }; return }
        let chosen = Self.parts[part], heard = chosen.map { ($0, hold.recent($0.0)) }; guard let n = heard.map(\.1.count).min(), n > 48000 else { withAnimation(Motion.small) { solo = nil }; return }; let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        if ear == nil { let e = AVAudioEngine(); air = AVAudioEnvironmentNode(); e.attach(air); e.connect(air, to: e.mainMixerNode, format: nil); air.outputType = .auto; air.isListenerHeadTrackingEnabled = true; air.distanceAttenuationParameters.referenceDistance = 2; ear = e
            if Self.trace { let t0 = Date(); air.installTap(onBus: 0, bufferSize: 4800, format: nil) { b, _ in var m: Float = 0; if let d = b.floatChannelData { for i in stride(from: 0, to: Int(b.frameLength), by: 5) { m = max(m, abs(d[0][i])) } }; let s = String(format: "%.1f:%.3f", -t0.timeIntervalSinceNow, m / max(0.0001, Fader.quiet)); Task { @MainActor in Room.shared.ears.append(s) } } } }; guard let e = ear else { return }
        let loud = heard.map { $0.1.reduce(Float(0)) { max($0, abs($1)) } }.max() ?? 0, gain = min(16, 0.7 / max(0.02, loud)); var peaks: [Int: [Float]] = [:]   // a quiet one is lifted, so that it can be judged at all
        for ((c, side), x) in heard { let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!, d = b.floatChannelData![0], from = x.count - n; for i in 0..<n { let edge = min(1, Float(min(i, n - 1 - i)) / 1200); d[i] = x[from + i] * gain * edge }; b.frameLength = AVAudioFrameCount(n); let w = n / Self.bars; peaks[c] = (0..<Self.bars).map { k in var m: Float = 0; for i in stride(from: k * w, to: (k + 1) * w, by: 6) { m = max(m, abs(d[i])) }; return m }
            let p = AVAudioPlayerNode(); e.attach(p); e.connect(p, to: air, format: f); p.renderingAlgorithm = .auto; p.sourceMode = .pointSource; p.volume = Fader.quiet * Fader.house; voices.append((p, part, side)); p.scheduleBuffer(b) }
        let top = max(0.004, peaks.values.flatMap { $0 }.max() ?? 0); peaks = peaks.mapValues { $0.map { $0 / top * 0.95 } }   // drawn against its own loudest moment
        aim(); if !e.isRunning { guard (try? e.start()) != nil else { voices = []; return } }; let at = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.06)); for v in voices { v.0.play(at: at) }; let long = Double(n) / 48000, s = Solo(part: part, began: Date() + 0.06, long: long, peaks: peaks); withAnimation(Motion.small) { solo = s }
        ending = Task { [weak self] in try? await Task.sleep(for: .seconds(long + 0.1)); guard !Task.isCancelled else { return }; self?.alone(nil) } }
    static let parts: [[(Int, Double)]] = [[(0, -1), (1, 1)], [(4, -1), (5, 1)], [(6, -1), (7, 1)], [(8, -1), (9, 1), (10, -2), (11, 2)], [(2, 0)]], bars = 60
    private func aim() { for (p, part, side) in voices { let (az, el): (Double, Double) = switch part { case 0: (side * place.front, 0); case 1: (side * place.side, 0); case 2: (side * place.back, 0); case 3: (side.sign == .minus ? -(abs(side) > 1 ? 128 : 50) : (abs(side) > 1 ? 128 : 50), place.high); default: (0, 0) }; let a = az * .pi / 180, e = el * .pi / 180; p.position = AVAudio3DPoint(x: Float(2 * sin(a) * cos(e)), y: Float(2 * sin(e)), z: Float(-2 * cos(a) * cos(e))) } }
    /// How far the two are from each other, in seconds.
    private func apart(_ p: AVPlayer, _ q: AVPlayer, _ k: Track12) -> Double? { guard let a = p.currentItem?.timebase, let b = q.currentItem?.timebase else { return nil }; let h = CMClockGetHostTimeClock(), n = CMClockGetTime(h); return CMSyncConvertTime(n, from: h, to: b).seconds + k.phase - CMSyncConvertTime(n, from: h, to: a).seconds }
    private func join(_ m: PlayerModel, _ p: AVPlayer, _ q: AVPlayer, _ k: Track12) async {
        let mine = m.turn, to = m.clock + 0.66, from = Date(), early = 0.24; guard to < m.duration - 3, await Task.detached(operation: { k.ready(to, 4.5) }).value, m.steady, m.turn == mine else { told = "sound not here yet"; return }; let t1 = -from.timeIntervalSinceNow; if Self.trace { let r = await Task.detached(operation: { (k.reach(to), k.log.suffix(6).joined(separator: " ")) }).value; print(String(format: "ROOM from %.1f, %.1f s are here, asked:", to, r.0), r.1) }
        q.pause(); let spot = CMTime(seconds: to - k.phase, preferredTimescale: 48000); guard await q.seek(to: spot, toleranceBefore: .zero, toleranceAfter: .zero), await q.preroll(atRate: 1), m.steady, m.turn == mine, let tb = p.currentItem?.timebase else { return }
        let h = CMClockGetHostTimeClock(), now = CMClockGetTime(h), left = to - early - CMSyncConvertTime(now, from: h, to: tb).seconds; if left > 0.03 { q.setRate(1, time: spot, atHostTime: now + CMTime(seconds: left, preferredTimescale: 1_000_000)) } else { q.playImmediately(atRate: 1) }
        var hints: [String] = [], last: [Double] = [], good: Double?; let began = Date()   // planned more than half a second ahead, macOS never starts it. It starts a little early, unheard. How much exactly is different every time, but then it stays that way
        while -began.timeIntervalSinceNow < max(0, left) + 0.8 { try? await Task.sleep(for: .milliseconds(60)); guard m.steady, m.turn == mine, parting == nil else { q.pause(); return }; guard let d = apart(p, q, k) else { continue }; hints.append(String(format: "%.0f", d * 1000)); last.append(d); if last.count > 5 { last.removeFirst() }
            if last.count == 5, last.max()! - last.min()! < 0.002, last[0] > 0.004, last[0] < 0.48, -began.timeIntervalSinceNow > left + 0.2 { good = last.sorted()[2]; break } }
        if Self.trace { print("ROOM", good.map { String(format: "early by %.1f ms", $0 * 1000) } ?? "didn't settle", String(format: "film ready %.2f, all %.2f s, left %.2f:", t1, -from.timeIntervalSinceNow, left), hints.joined(separator: " ")) }
        guard let good, let hold else { told = "didn't settle"; q.pause(); return }; hold.hold(good, now: true)
        guard hold.holds > 0 else {   // macOS doesn't give out all twelve channels for every output. Then there is no stage and nothing to hold ours back with: Apple's sound stays, and another try comes later, when perhaps something else is connected
            told = "only \(hold.channels) channels here"; fits = false; q.pause(); cut(); k.close(); track = nil; second = nil; self.hold = nil; of = nil; later = Date() + 30; return }
        fits = true; gap = good; try? await Task.sleep(for: .milliseconds(120)); guard m.steady, m.turn == mine, parting == nil else { q.pause(); return }
        let f = m.fader; f.twin = q; fader = f; live = true; carries = Self.ours; told = carries ? "ours is heard" : "ours runs unheard"; await glide(carries ? 1 : 0, 0.35)
    }
    private func glide(_ x: Float, _ t: Double) async { guard let f = fader else { return }; let a = f.share, s = Date(); while true { let k = Float(min(1, -s.timeIntervalSinceNow / t)); f.share = a + (x - a) * k * k * (3 - 2 * k); if k >= 1 { return }; try? await Task.sleep(for: .milliseconds(8)); if fader !== f { return } } }
    /// The film goes somewhere else. The stage follows its fading to the end, and only then lets go.
    func part(jump: Bool = true) { if jump { alone(nil); hold?.forget() }; guard live, parting == nil, let f = fader else { return }; parting = Task { [weak self] in var was = f.heard; for _ in 0..<140 { try? await Task.sleep(for: .milliseconds(10)); guard !Task.isCancelled else { return }; if f.heard < 0.02 || f.heard > was + 0.002 || f.player.timeControlStatus == .paused { break }; was = f.heard }; self?.cut(); self?.parting = nil } }
    private func cut() { second?.pause(); second?.volume = 0; fader?.share = 0; fader?.twin = nil; fader = nil; if live { live = false }; if carries { carries = false } }
    private func give() async { if fader != nil { await glide(0, 0.3) }; if tuned != nil { model?.player.currentItem?.audioMix = nil; tuned = nil }; cut(); track?.close(); track = nil; second = nil; of = nil; refused = nil; fits = true; hold = nil }
    private func end() { alone(nil); parting?.cancel(); parting = nil; cut(); second?.replaceCurrentItem(with: nil); track?.close(); track = nil; second = nil; of = nil; refused = nil; tuned = nil; hold = nil; fits = true; tries = 0; later = .distantPast }
    private func tune(_ i: AVPlayerItem) async { let id = ObjectIdentifier(i); if tuned == id { hold?.through(!Self.ours); if carries != Self.ours { carries = Self.ours }; let on = hold?.levels.isEmpty == false; if live != on { live = on }; if fits != on, hold?.channels ?? 0 > 0 { fits = on }; return }
        guard refused != id else { return }; if of != nil { cut(); track?.close(); track = nil; second = nil; of = nil }; guard let t = try? await i.asset.loadTracks(withMediaType: .audio).first, let f = try? await t.load(.formatDescriptions).first, let d = CMAudioFormatDescriptionGetStreamBasicDescription(f), d.pointee.mFormatID == kAudioFormatEnhancedAC3, model?.player.currentItem === i else { refused = id; fits = false; return }
        let h = Scape.Holder(place); i.audioMix = Scape.mix(t, h); hold = h; tuned = id }
}

/// The stage you can take hold of. Take an arc and move it, its other half goes with it. While the film is paused, pointing at one plays what it last sounded like: the arc becomes that sound, and burns down as it plays.
struct StageView: View {
    @ObservedObject var r = Room.shared; var tall: CGFloat = 330; @StateObject private var grip = Grip()
    @MainActor final class Grip: ObservableObject { @Published var part: Int?; @Published var over: Int?; var shown = [Float](repeating: 0, count: 12), held = [Float](repeating: 0, count: 12), last = Date(); private var soon: Task<Void, Never>?
        func point(_ k: Int?) { guard over != k else { return }; withAnimation(Motion.small) { over = k }; soon?.cancel(); soon = Task { try? await Task.sleep(for: .milliseconds(k == nil ? 220 : 130)); guard !Task.isCancelled else { return }; if k == nil { Room.shared.alone(nil) } else if Room.shared.paused { Room.shared.alone(k) } } } }
    private static let names = ["Front", "Sides", "Behind you", "Above you", "Voices"]
    private struct Dot { let part: Int, channel: Int, az: Double, el: Double, tint: Float }
    private var dots: [Dot] { let p = r.place; func d(_ k: Int, _ c: Int, _ az: Double, _ el: Double, _ t: Float) -> Dot { Dot(part: k, channel: c, az: az, el: el, tint: t) }
        return [d(4, 2, 0, 0, 0), d(0, 0, -p.front, 0, 0.25), d(0, 1, p.front, 0, 0.25), d(1, 4, -p.side, 0, 0.55), d(1, 5, p.side, 0, 0.55), d(2, 6, -p.back, 0, 0.9), d(2, 7, p.back, 0, 0.9), d(3, 8, -50, p.high, 1), d(3, 9, 50, p.high, 1), d(3, 10, -128, p.high, 1), d(3, 11, 128, p.high, 1)] }
    /// What the picture shows at a moment: the levels follow the sound at once and fall slowly.
    private func arcs(_ now: Date) -> ([Halo.Arc], Float) { let dt = Float(min(0.1, max(0, now.timeIntervalSince(grip.last)))), l = r.levels, solo = r.solo, gone = solo.map { Float(min(1, max(0, now.timeIntervalSince($0.began) / $0.long))) } ?? -1; grip.last = now
        return (dots.map { d in let c = d.channel; var v: Float = 0; if let solo { if let k = solo.peaks[c] { v = min(1, k[min(k.count - 1, Int(gone * Float(k.count)))] * 1.25) } } else if l.count > c { v = min(1, max(0, (20 * log10(max(1e-5, l[c])) + 54) / 42)) }
            grip.shown[c] += (v - grip.shown[c]) * (1 - exp(-dt / (v > grip.shown[c] ? 0.05 : 0.30))); let h: Float = (grip.part ?? grip.over) == d.part ? 1 : 0; grip.held[c] += (h - grip.held[c]) * (1 - exp(-dt / 0.09))
            return Halo.Arc(az: Float(d.az * .pi / 180), el: Float(d.el * .pi / 180), level: grip.shown[c], held: r.live || solo != nil ? grip.held[c] : h, solo: solo?.part == d.part ? 1 : 0, tint: d.tint, pad: SIMD2(Float(c), 0)) }, gone) }
    var body: some View {
        GeometryReader { g in let s = g.size, k = grip.part ?? r.solo?.part ?? grip.over
            Halo(moves: r.live || r.solo != nil || k != nil, arcs: arcs, high: r.place.high * .pi / 180, room: r.place.room, peaks: r.solo.map { x in (0..<12).flatMap { x.peaks[$0] ?? .init(repeating: 0, count: Room.bars) } } ?? [], point: { p in guard grip.part == nil else { return }; grip.point(p.flatMap { near($0, s) }) })
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in if grip.part == nil { grip.part = near(v.startLocation, s) }; if let k = grip.part { move(k, v.location, s) } }.onEnded { _ in withAnimation(Motion.small) { grip.part = nil } })
            ZStack { if let k { TimelineView(.animation(minimumInterval: 0.2, paused: r.solo == nil)) { t in HStack(spacing: 6) { Text(Self.names[k]).fontWeight(.semibold); Text(said(k, t.date)).monospacedDigit().opacity(0.6).contentTransition(.numericText()) }.animation(Motion.small, value: said(k, t.date)) }.id(k).transition(.blurReplace) } else { Text(r.still ? r.remembers ? "Point at a sound to hear it alone" : "Play for a moment, then hear each sound alone" : !r.fits && Room.ours ? "This film only plays with Apple\u{2019}s sound" : r.waiting ? "Starting\u{2026} until then you hear Apple\u{2019}s" : "Drag a sound to move it").contentTransition(.opacity).opacity(r.waiting ? 0.8 : 0.5).transition(.blurReplace) } }
                .font(.system(size: 13, weight: .medium)).shadow(color: .black.opacity(0.6), radius: 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
        }.frame(height: tall).onDisappear { r.alone(nil) }.accessibilityElement().accessibilityLabel("Sound stage. Front \(Int(r.place.front)) degrees, sides \(Int(r.place.side)), behind \(Int(r.place.back)), above \(Int(r.place.high)).")
    }
    private func said(_ k: Int, _ now: Date) -> String { if grip.part == nil, let s = r.solo, s.part == k { return "\(Int(s.left(now).rounded(.up))) s" }; let p = r.place; return k == 4 ? "in front of you" : "\(Int([p.front, p.side, p.back, p.high][k].rounded()))°" }
    /// The arcs are wide, so all of one can be taken, not only its middle.
    private func near(_ p: CGPoint, _ s: CGSize) -> Int? { dots.map { d in (d.part, stride(from: -14.0, through: 14, by: 7).map { let q = Halo.spot(d.az + $0, d.el, s); return hypot(q.x - p.x, q.y - p.y) }.min()!) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 26 ? $0.0 : nil } }
    private func move(_ k: Int, _ p: CGPoint, _ s: CGSize) { func best(_ a: ClosedRange<Double>, _ at: (Double) -> [CGPoint]) -> Double { stride(from: a.lowerBound, through: a.upperBound, by: 0.5).min { x, y in func far(_ v: Double) -> Double { at(v).map { hypot($0.x - p.x, $0.y - p.y) }.min()! }; return far(x) < far(y) }! }; var q = r.place
        switch k { case 0: q.front = best(24...75) { [Halo.spot($0, 0, s), Halo.spot(-$0, 0, s)] }; case 1: q.side = best(78...128) { [Halo.spot($0, 0, s), Halo.spot(-$0, 0, s)] }; case 2: q.back = best(130...172) { [Halo.spot($0, 0, s), Halo.spot(-$0, 0, s)] }
        case 3: q.high = best(30...80) { e in [50.0, -50, 128, -128].map { Halo.spot($0, e, s) } }; default: return }; if q != r.place { r.mine(q) } }
}

/// A row of choices on one piece of clear glass. The light one flows to what you choose.
struct Choice<T: Hashable>: View { let all: [(T, String)], on: T?, pick: (T) -> Void; @Namespace private var n
    var body: some View { Group { HStack(spacing: 2) { ForEach(all, id: \.0) { v, t in Button { pick(v) } label: { Text(t).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(on == v ? 1 : 0.55)).frame(maxWidth: .infinity).frame(height: 32).contentShape(Capsule())
            .background { if on == v { Capsule().fill(.white.opacity(0.18)).matchedGeometryEffect(id: "on", in: n) } } }.buttonStyle(Press(deep: 0.97)).accessibilityAddTraits(on == v ? .isSelected : []) } }.padding(3) }.animation(Motion.calm ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: on) } }

/// The stage and one row of choices, the same in Settings and beside a film. Apple's own sound is one of them. Whoever takes hold of a sound gets a stage of their own.
struct StagePanel: View {
    @ObservedObject var r = Room.shared; var tall: CGFloat = 330; @AppStorage("space", store: Taste.store) private var space = "full"
    private var on: String? { space == "full" ? "Apple" : space == "stereo" ? nil : Place.all.first { $0.1 == r.place }?.0 ?? "Yours" }
    var body: some View { VStack(spacing: 12) { StageView(tall: tall).saturation(space == "stereo" ? 0 : 1).opacity(space == "stereo" ? 0.45 : 1).animation(Motion.small, value: space)
        Choice(all: [("Apple", "Apple")] + Place.all.map { ($0.0, $0.0) } + (r.yours != nil || on == "Yours" ? [("Yours", "Yours")] : []), on: on) { n in
            if n == "Apple" { r.choose("full") } else { r.choose("ours"); if let p = Place.all.first(where: { $0.0 == n })?.1 ?? r.yours { Self.ease(to: p) } } } }.frame(maxWidth: 560) }
    /// The lights travel to their new places, and what you hear travels with them.
    private static func ease(to p: Place) { let r = Room.shared, a = r.place; mover?.cancel(); mover = Task { @MainActor in let s = Date(); while !Task.isCancelled { let k = Motion.calm ? 1 : min(1, -s.timeIntervalSinceNow / 0.7), e = 1 - pow(1 - k, 3); func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * e }
        r.place = k >= 1 ? p : Place(front: m(a.front, p.front), side: m(a.side, p.side), back: m(a.back, p.back), high: m(a.high, p.high), room: m(a.room, p.room), near: m(a.near, p.near), voice: m(a.voice, p.voice)); if k >= 1 { return }; try? await Task.sleep(for: .milliseconds(12)) } } }
}
/// The three things about the stage that aren't places.
struct StageSliders: View {
    @ObservedObject var r = Room.shared
    var body: some View { VStack(spacing: 8) { slide("Room", \.room); slide("Closeness", \.near); slide("Clear voices", \.voice) } }
    private func slide(_ n: String, _ k: WritableKeyPath<Place, Double>) -> some View { HStack(spacing: 14) { Text(n).font(.system(size: 14, weight: .medium)).frame(width: 96, alignment: .leading); Slider(value: Binding(get: { r.place[keyPath: k] }, set: { var p = r.place; p[keyPath: k] = $0; r.mine(p) }), in: 0...1) { Text(n) }.labelsHidden() }.frame(height: 28) }
}
@MainActor private var mover: Task<Void, Never>?
