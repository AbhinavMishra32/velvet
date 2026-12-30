import SwiftUI
import AVFoundation
import AVKit

/// The film takes over the sound of the device while it runs. Asking for that can take a moment, so it never happens on the main thread.
enum Speaker {
    private static let q = DispatchQueue(label: "speaker", qos: .userInitiated)
    private static var film = false
    static func take() { q.async { film = true; let a = AVAudioSession.sharedInstance(); try? a.setCategory(.playback, mode: .moviePlayback); try? a.setActive(true) } }
    static func give() { q.async { film = false; try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    /// The films of an evening are over, their music goes on softly behind the conversation.
    static func calm() { q.async { film = false; let a = AVAudioSession.sharedInstance(); try? a.setCategory(.ambient); try? a.setActive(true) } }
    /// Small sounds of the app itself: they obey the silent switch and leave your music alone.
    static func soft() { q.sync { guard !film else { return }; let a = AVAudioSession.sharedInstance(); try? a.setCategory(.ambient); try? a.setActive(true) } }
}

/// On an iPhone a film lies on its side by itself, also when the phone is held upright or its rotation is locked. Everything else stands. An iPad turns as it likes.
final class Turn: NSObject, UIApplicationDelegate {
    private static var side = false, free = false
    func application(_ a: UIApplication, supportedInterfaceOrientationsFor w: UIWindow?) -> UIInterfaceOrientationMask { UIDevice.current.userInterfaceIdiom == .phone ? (Self.side ? .landscape : Self.free ? .allButUpsideDown : .portrait) : .all }
    /// While the films of an evening run, the phone may be turned, and the picture fills it. Afterwards the app stands upright again.
    @MainActor static func loose(_ on: Bool) {
        #if !targetEnvironment(macCatalyst)
        guard UIDevice.current.userInterfaceIdiom == .phone, free != on else { return }; free = on
        for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { s.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }; if !on, !side { s.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) } }
        #endif
    }
    /// Which way round the phone is held: a film stands upright for whoever holds it. A phone held upright turns to the right.
    @MainActor static var way: Double { UIDevice.current.orientation == .landscapeRight ? -90 : 90 }
    /// `quiet`: the picture has turned by itself already, so the system follows in one step.
    @MainActor static func film(_ on: Bool, quiet: Bool = false) {
        #if targetEnvironment(macCatalyst)
        guard Bench.size.width < 600, side != on else { return }; side = on; let z = Bench.size, n = on ? CGSize(width: z.height, height: z.width) : z
        for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { s.sizeRestrictions?.minimumSize = CGSize(width: 100, height: 100); s.sizeRestrictions?.maximumSize = n; s.sizeRestrictions?.minimumSize = n }
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone, side != on else { return }; let w: UIInterfaceOrientationMask = on ? (way < 0 ? .landscapeLeft : .landscapeRight) : .portrait; side = on; if quiet { UIView.setAnimationsEnabled(false) }
        for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { s.windows.forEach { w in var c = w.rootViewController; while let x = c { x.setNeedsUpdateOfSupportedInterfaceOrientations(); c = x.presentedViewController } }; s.requestGeometryUpdate(.iOS(interfaceOrientations: w)) }
        if quiet { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { UIView.setAnimationsEnabled(true) } }
        #endif
    }
}

/// What is playing, or about to.
struct Show: Identifiable { let id = UUID(); let name: String, small: String, art: String, url: URL?, title: Title?, episode: Episode?, last: Last?, at: Double, why: String; var out: AVPlayerItem? = nil, trail: Trailer? = nil, from: CGRect? = nil, soft = false, home = false }
@MainActor final class Theatre: ObservableObject {
    @Published var show: Show?; var carry: Trailer?; weak var trailer: Trailer?; @Published var visit: Title?; var going = false; @Published fileprivate(set) var aside: Reel?   // the film in the small window, while its player is closed
    var place: CGRect?   // where the page's large picture stands on the screen
    /// The player has no entrance of its own: the picture on the page is its entrance.
    private func up(_ s: Show?) { if let l = s?.last { Later.shared.promise(l.hash, l.file) }; UIView.setAnimationsEnabled(false); var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { show = s }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { UIView.setAnimationsEnabled(true) } }   // both: something else moving in the same moment would lend it its animation, and it would slide up like a sheet
    func leave() { up(nil) }
    /// The player goes and its film stays, in the small window.
    func lay(_ r: Reel) { aside?.close(); aside = r; r.gone = { [weak self, weak r] in guard let self, let r, self.aside === r else { return }; self.aside = nil; r.close() }; r.wanted = { [weak self, weak r] in guard let self, let r, self.aside === r, let s = r.show else { return }; self.up(s) } }
    /// Its own player takes it back. Any other film ends it, and its place is kept.
    func reclaim(_ s: Show) -> Reel { defer { aside = nil }; if let r = aside { if r.show?.id == s.id { r.gone = nil; r.wanted = nil; return r }; r.close() }; return Reel() }
    func watch(_ r: Short, _ t: Title) { up(Show(name: r.name, small: t.name, art: t.art, url: r.url, title: nil, episode: nil, last: nil, at: 0, why: "")) }
    func play(_ v: Version, _ t: Title, _ e: Episode?, soft: Bool = false, home: Bool = false) { var s = Self.show(v, t, e); s.soft = soft; s.home = home; s.trail = trailer?.shown == true ? trailer : nil; s.from = place; up(s) }   // a trailer that is only just coming has no picture yet: it would be a black one
    func goOn(_ v: Visit) { var l = v.last; l.at = v.done ? 0 : v.at; up(Self.show(l, v.title, v.episode)) }
    static func show(_ v: Version, _ t: Title, _ e: Episode?, at: Double? = nil) -> Show { let id = e?.id ?? t.id; return show(Last(url: v.url, hash: v.infoHash, trackers: v.trackers, file: v.fileIndex, name: e?.label ?? t.name, thing: e == nil ? "film" : "episode", type: t.type, id: id, at: at ?? Diary.shared.place(id) ?? 0, small: e.map { "\(t.name) · \($0.place)" }, kin: Kin(v)), t, e) }
    private static func show(_ l: Last, _ t: Title, _ e: Episode?) -> Show { Show(name: l.name, small: l.small ?? "", art: t.art, url: nil, title: t, episode: e, last: l, at: l.at, why: "") }
}

/// The words Apple's player finds in a film by itself. It hands them over instead of drawing them, so they look like all the others and never lie under the controls.
private final class Words: NSObject, AVPlayerItemLegibleOutputPushDelegate { let said: (String) -> Void; init(_ f: @escaping (String) -> Void) { said = f }
    func legibleOutput(_ o: AVPlayerItemLegibleOutput, didOutputAttributedStrings s: [NSAttributedString], nativeSampleBuffers: [Any], forItemTime: CMTime) { if Bench.e["TEXT"] != nil { print("WORDS", forItemTime.seconds, s.map(\.string), nativeSampleBuffers.count) }; said(s.map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")) } }

/// Hears when the small window is closed, or when the film is wanted back in the large one.
private final class Adrift: NSObject, AVPictureInPictureControllerDelegate { weak var reel: Reel?; private var back = false
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { back = false; MainActor.assumeIsolated { reel?.floated() } }
    func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler h: @escaping (Bool) -> Void) { back = true; MainActor.assumeIsolated { reel?.wanted?() }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { h(true) } }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) { if !back { MainActor.assumeIsolated { reel?.gone?() } } } }
/// One film from its link or torrent to the screen. Apple's player reads MP4 and HLS by itself, everything else goes through the engine.
@MainActor final class Reel: ObservableObject {
    enum Offer: Equatable { case skip(Part), next }
    var told: String { String(format: "t %.2f / %.0f ready %d playing %d waiting %d lens %d", time, long, ready ? 1 : 0, playing ? 1 : 0, waiting ? 1 : 0, lens.on ? 1 : 0) + String(format: " | above white %.2f | trailer frames %d", lens.most, lens.ran) + String(format: " | heard ahead %.1f s", heardAhead) + (dragging ? " | picture \(still == nil ? "none" : "here")" : "") + " | \(stage) | \(pace) | \(marks) audio \(audios.count) text \(texts.count) found \(found.count) parts \(parts.count) episodes \(episodes.count) next \(coming?.label ?? "-") line '\(captions.line.prefix(40))' \(problem) " + ((player.currentItem?.presentationSize).map { "\(Int($0.width))x\(Int($0.height))" } ?? "") }; var spot: String { media?.source ?? "direct" }; var film: Media? { media }
    let player = AVPlayer(), captions = Captions(), lens = Lens(); @Published var time = 0.0; @Published var long = 0.0; @Published var playing = false; @Published var ready = false; @Published var waiting = true; @Published var problem = ""; @Published var dragging = false { didSet { if dragging != oldValue { dragging ? aim() : unaim() } } }
    /// What is on now. Another episode takes its place in the same player.
    @Published private(set) var show: Show?
    /// What is happening while the film loads, and how fast it comes in.
    @Published private(set) var slow = false   // a jump that takes longer than three seconds
    @Published var stage = ""; @Published var pace = ""
    @Published var audios: [Track] = []; @Published var texts: [Track] = []; @Published var found: [Track] = []; @Published var looking = false; @Published var audio = ""; @Published var text = ""; @Published var marks: [String] = []; @Published var trouble = ""
    /// The picture of the moment under the finger.
    @Published private(set) var still: CGImage?
    @Published private(set) var offer: Offer?; @Published private(set) var coming: Episode?; @Published private(set) var episodes: [Episode] = []; @Published private(set) var over = false
    weak var finder: Finder?
    /// How fast the film runs. Voices keep their pitch.
    @Published var speed: Float = 1 { didSet { player.defaultRate = speed; if ready, wish, !waiting { player.rate = speed } } }
    /// The film in a small window above other apps. It also goes there by itself when you leave the app.
    private var small: AVPictureInPictureController?; var floats: Bool { small != nil }
    /// The film's sound goes with its picture.
    func hush() { let v = player.volume; Task { for i in 1...16 { try? await Task.sleep(for: .milliseconds(28)); player.volume = v * Float(1 - Double(i) / 16) } } }
    /// `gone`: the small window was closed. `wanted`: back to the large one. `aside`: the button was pressed, so the player steps away once the film is in the small window.
    var gone: (() -> Void)?, wanted: (() -> Void)?, aside: (() -> Void)?, sheet: Screen.Sheet?; private let ears = Adrift(); private(set) var begun = false; var away: Bool { small?.isPictureInPictureActive == true }
    fileprivate func floated() { let a = aside; aside = nil; a?() }
    func attach(_ l: AVPlayerLayer) { guard small == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }; small = AVPictureInPictureController(playerLayer: l); ears.reel = self; small?.delegate = ears; small?.canStartPictureInPictureAutomaticallyFromInline = true }
    func float() { guard let small else { return }; small.isPictureInPictureActive ? small.stopPictureInPicture() : small.startPictureInPicture() }
    private var parts: [Part] = [], watch: Any?, tight: Any?, ended: Any?, eyes: [NSKeyValueObservation] = [], noted = Date.distantPast, load: Task<Void, Never>?, meter: Task<Void, Never>?, pumping: Task<Void, Never>?, looks: Task<Void, Never>?, extra: Task<Void, Never>?, opening: Task<Void, Never>?
    private var trail: Trailer?, words: Words?, torrent: Torrent?, kept: Kept?, engine: Engine?, media: Media?, strip: Strip?, eye: AVPlayerItemVideoOutput?, read = 0.0, closed = false, trip = 0, wish = true, dolby = false, wide = false, shape = CGSize(width: 16, height: 9), tried = 0, fade: Task<Void, Never>?

    func open(_ s: Show) {
        guard !begun else { return }; begun = true; if Bench.e["SOON"] != nil { Soon.reel = self }
        Speaker.take(); eyes = [player.observe(\.timeControlStatus) { [weak self] p, _ in let s = p.timeControlStatus; Task { @MainActor in guard let self else { return }; self.playing = self.wish || s != .paused; self.waiting = s == .waitingToPlayAtSpecifiedRate } }]
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in MainActor.assumeIsolated { self?.tick(t.seconds) } }
        tight = NotificationCenter.default.addObserver(forName: Lean.narrow, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.torrent?.room(64); self?.strip?.stop(); self?.strip = nil } }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in let i = n.object as? AVPlayerItem; MainActor.assumeIsolated { guard let self, i === self.player.currentItem else { return }; if let e = self.coming { self.turn(to: e) } else { self.over = true } } }
        trail = s.trail
        opening = Task { [lens, weak self] in
            if let r = s.trail { for _ in 0..<24 where r.opening && !r.shown { try? await Task.sleep(for: .milliseconds(50)) }
                if !Task.isCancelled, let (o, z) = r.hand() { for _ in 0..<60 { guard !Task.isCancelled, let self, !self.closed, !self.ready else { return }
                    if let b = o.copyPixelBuffer(forItemTime: r.player.currentTime(), itemTimeForDisplay: nil) { if let v = await Lens.look(Dolby.picture(b)), !self.closed, !self.ready, !lens.on { if lens.leave(v, out: o, shape: z, film: false, wide: false, jump: false, sounds: true, cut: r.cut) { Swell.shared.begin(home: false); r.melt(); return } }; break }; try? await Task.sleep(for: .milliseconds(20)) }; r.back() } }
            guard s.url == nil || !s.art.isEmpty, let i = await Images.shared.load(s.art, 1400, now: true), !Task.isCancelled, let v = await Lens.look(CIImage(cgImage: i)), let self, !self.closed else { return }
            if !lens.on, !self.ready { _ = lens.leave(v, out: nil, shape: CGSize(width: i.width, height: i.height), film: false, wide: false, jump: false, sounds: true); if lens.on { Swell.shared.begin(home: false) } } }
        start(s); pump()
    }
    private func start(_ s: Show) {
        show = s; time = s.at; wish = true; playing = true; ready = false; waiting = true; tried += 1; let mine = tried; if torrent == nil, let h = s.last?.hash, let t = Later.shared.take(h, s.last?.file) { torrent = t; follow(t) }   // before the diary, which ends its loading
        if let t = s.title, Bench.e["REAL"] == nil { Diary.shared.begin(t, s.episode) }
        load = Task { while true { do { try await begin(s); break } catch is CancellationError { break } catch { guard !Task.isCancelled, tried == mine else { break }
            if Self.slow(error), alive { stage = "Loading"; continue }   // it was only slow, and film is still coming in
            await rescue(error.localizedDescription); break } } }
        extra = Task { await around(s) }
    }
    /// Something has come in, or somebody is connected: then it is worth waiting.
    private var alive: Bool { guard let x = torrent?.status else { return false }; return x.peers > 0 || x.speed > 0 }
    private static func slow(_ e: Error) -> Bool { let n = e as NSError; return n.code == NSURLErrorTimedOut || n.code == NSURLErrorNetworkConnectionLost || (n.userInfo[NSUnderlyingErrorKey] as? NSError).map { $0.code == NSURLErrorTimedOut || $0.code == NSURLErrorNetworkConnectionLost } ?? false }
    private func fail(_ s: String) { guard !closed else { return }; problem = s.isEmpty ? "This version can't be played." : s; stage = ""; wish = false; player.pause(); lens.end() }
    /// A version that doesn't start is not the end: the next best one takes over by itself, at the same moment. Twice, then it says so.
    private var changes = 0
    private func rescue(_ why: String) async {
        guard !closed, let s = show, let t = s.title, let finder, Bench.e["REAL"] == nil, changes < 2, !ready else { return fail(why) }; if let x = s.last?.hash ?? s.last?.url { finder.dead.insert(x) }; let dead = finder.dead
        stage = "Trying another version"; pace = ""; let all = await finder.every(t.type, s.episode?.id ?? t.id); guard !closed, !Task.isCancelled else { return }
        guard let v = all.filter({ v in v.blocked == nil && v.peers != 0 && v.resolution != "Cinema recording" && !dead.contains(v.infoHash ?? v.url ?? "") }).max(by: { $0.score < $1.score }) else { return fail(why) }
        changes += 1; let at = time; clear(); start(Theatre.show(v, t, s.episode, at: at))
    }
    private func begin(_ s: Show) async throws {
        if let u = s.url { run(AVPlayerItem(url: u), at: s.at); return }; guard let l = s.last else { throw Failure(s.why) }; var source = l.url ?? ""
        var direct: String?, aside = ""
        if let h = l.hash, torrent == nil, Debrid.on, !Later.shared.carries(h, l.file), !Later.whole(h, l.file) { stage = "Opening from \(Debrid.house?.name ?? "")"; let a = await Debrid.link(h, l.trackers, l.file); try Task.checkCancellation()   // from the debrid service, and from other people only if it hasn't got it
            if case .link(let u) = a { direct = u } else if Debrid.peers { aside = Debrid.aside(a).short } else { throw Failure(a.words) } }
        if let direct, let h = l.hash { source = direct; if let k = await Kept.open(direct, again: Debrid.again(h, l.trackers, l.file)) { try Task.checkCancellation(); Later.remember(Debrid.mark(h, l.file), k.key); kept = k; source = k.url } }
        else if let h = l.hash {
            if torrent == nil { stage = "Finding people"; let t = Warm.shared.take(h, l.file) ?? Torrent(h, l.trackers, l.file); torrent = t; follow(t) }; guard let t = torrent else { return }; var from = Date(), had: Int64 = 0
            while t.status.state == 0 { try await Task.sleep(for: .milliseconds(100)); let x = t.status; if x.received > had { had = x.received; from = Date() }; stage = !aside.isEmpty ? "\(aside), using peers" : x.peers > 0 ? "Connecting" : "Finding people"; if -from.timeIntervalSinceNow > (x.peers > 0 ? 90 : 40) { throw Failure("Nobody is sharing this version right now. Try another one.") } }
            if t.status.state == 2 { throw Failure(t.error) }; source = t.url
        } else { stage = "Opening"; if let k = await Kept.open(source) { kept = k; source = k.url } }
        try Task.checkCancellation(); guard var u = URL(string: source), !source.isEmpty else { throw Failure("This version has no working link.") }; stage = "Loading"; let end = u.pathExtension.lowercased()
        if ["mp4", "m4v", "mov", "m3u8"].contains(end) {
            let label: ((Int64) -> Void)? = torrent.map { t in { t.label($0) } } ?? kept.map { k in { k.label($0) } }
            if end != "m3u8", let label, let (at, right) = await Dolby.pure(u) { dolby = true; if !right { label(at); u = URL(string: u.absoluteString + "?dolby") ?? u } }   // films in Dolby's own colours often say they are ordinary ones
            let a = AVURLAsset(url: u); var fine = true; if end != "m3u8", let v = try? await a.loadTracks(withMediaType: .video) { for t in v where (try? await t.load(.isDecodable)) == false { fine = false }; if let z = try? await v.first?.load(.naturalSize), z.width > 0 { shape = z } }
            try Task.checkCancellation(); if fine { wide = ((try? await a.loadTracks(withMediaCharacteristic: .containsHDRVideo)) ?? []).isEmpty == false; let i = AVPlayerItem(asset: a); run(i, at: s.at); await offer(i)
                if let d = try? await a.load(.duration).seconds, d.isFinite, d > 0, !dolby { let t = torrent, size = Double(t?.status.size ?? 0); keep(.apple(t.map { URL(string: $0.url.replacingOccurrences(of: "/video.", with: "/peek/video."))! } ?? u, duration: d) { s in t.map { $0.have1(Int64(size * s / d)) } ?? true }) }; return } }
        let m = try await Media.open(source); try Task.checkCancellation(); media = m; long = m.duration; shape = CGSize(width: m.width, height: m.height); wide = m.range != "SDR" || m.dolbyVision == 5; dolby = m.dolbyVision == 5; audios = m.audios.filter(\.ok); texts = m.texts.filter(\.ok); audio = "in/\(m.audioIndex)"
        try await pack(m, at: s.at > 5 && s.at < m.duration - 30 ? s.at - 2 : 0)
        if let e = engine { let t = torrent; keep(.mkv(m, head: e.head, instant: false, delay: t == nil ? 0.09 : 0, read: t.map { t in { t.read($0, $1) } } ?? MKVCues.plain(source))) }
    }
    /// Starts the engine at a moment and gives its picture to the player.
    private func pack(_ m: Media, at t: Double) async throws {
        let e = Engine(m, limit: torrent == nil ? Lean.engine : Lean.torrent), old = engine; engine = e; e.onText = { [weak self] c, i in Task { @MainActor in guard let self, self.text == "in/\(i)" else { return }; self.captions.add(c) } }
        if text.hasPrefix("in/"), let i = texts.first(where: { $0.id == text })?.index { e.subtitles(i) }; if t > 0 { torrent?.jump(byte(t)) }
        marks = [m.width >= 3000 ? "4K" : "", m.dolbyVision > 0 ? "Dolby Vision" : m.range == "PQ" ? "HDR" : m.range == "HLG" ? "HLG" : "", m.isAtmos ? "Dolby Atmos" : ""].filter { !$0.isEmpty }
        let u = try await e.start(at: t); try Task.checkCancellation(); old?.stop(); let i = AVPlayerItem(url: u); if !Lean.old { i.preferredForwardBufferDuration = 30 }; time = t; listen(ahead: t); run(i, at: 0)   // the engine's list begins at the right moment by itself
    }
    private func run(_ i: AVPlayerItem, at t: Double) {
        guard !closed else { return }; if eyes.count > 1 { eyes.removeLast() }; i.allowedAudioSpatializationFormats = .monoStereoAndMultichannel; let o = Lens.eye(shape, wide: wide, dolby: dolby); i.add(o); eye = o; let mine = tried; if engine == nil { Swell.shared.film(i) }
        let w = AVPlayerItemLegibleOutput(); w.suppressesPlayerRendering = true; let d = Words { [weak self] s in MainActor.assumeIsolated { guard let self, self.text.hasPrefix("own/"), self.captions.line != s else { return }; self.captions.line = s } }; words = d; w.setDelegate(d, queue: .main); i.add(w); if media != nil { Task { await self.inside(i) } }
        eyes.append(i.observe(\.status) { [weak self] i, _ in let st = i.status, e = i.error; Task { @MainActor in guard let self, self.player.currentItem === i else { return }; if st == .readyToPlay { await self.reveal(i, o) } else if st == .failed { await self.broken(e, mine) } } })
        player.replaceCurrentItem(with: i); if t > 5 { player.seek(to: CMTime(seconds: t - 2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }; if !lens.on { player.play() }
    }
    /// Apple's player gives up when nothing has come for a minute. The torrent hasn't: then it simply begins again where it was.
    private func broken(_ e: Error?, _ mine: Int) async {
        guard !closed, tried == mine, let s = show else { return }; let at = time
        if let e, Self.slow(e), alive || torrent?.status.received ?? 0 > 0 { stage = "Loading"; waiting = true; load?.cancel(); load = Task { do { if let m = media { try await pack(m, at: at) } else { var n = s; n = Show(name: s.name, small: s.small, art: s.art, url: s.url, title: s.title, episode: s.episode, last: s.last, at: at, why: ""); try await begin(n) } } catch is CancellationError {} catch { await rescue(error.localizedDescription) } }; return }
        await rescue(e?.localizedDescription ?? "")
    }
    /// The first picture of the film is there: the lens opens on it, and the film runs from that moment.
    private func reveal(_ i: AVPlayerItem, _ o: AVPlayerItemVideoOutput) async {
        guard !closed, !ready || lens.on else { return }; for _ in 0..<40 where !lens.on && !ready && Lamp.shared.scene != nil && !Motion.calm { try? await Task.sleep(for: .milliseconds(10)) }
        guard lens.on else { trail?.leave(); trail = nil; ready = true; stage = ""; if wish { player.play() }; drop(o, i); return }
        var v: Vista?; let from = Date(); while v == nil, -from.timeIntervalSinceNow < 6, !closed, player.currentItem === i { if let b = o.copyPixelBuffer(forItemTime: i.currentTime(), itemTimeForDisplay: nil) { v = await Lens.look(Dolby.picture(b)) } else { try? await Task.sleep(for: .milliseconds(20)) } }
        guard !closed, player.currentItem === i else { return }; stage = ""; let z = i.presentationSize; if z.width > 0 { shape = z }
        guard let v, lens.on else { trail?.leave(); trail = nil; lens.end(); ready = true; if wish { player.play() }; drop(o, i); return }
        lens.arrive(v, out: o, shape: shape, wide: wide) { [weak self] in guard let self, !self.closed else { return }; self.trail?.leave(); self.trail = nil; self.ready = true; self.rise(); if self.wish { self.player.play() } }
        while lens.on, !closed { try? await Task.sleep(for: .milliseconds(60)) }; drop(o, i)
    }
    /// A stretch of the film's own sound, out of what is already here.
    private func taste(_ a: Double, _ b: Double) async -> ([Float], [Float], Double)? {
        guard let e = engine else { return nil }; final class Once: @unchecked Sendable { let l = NSLock(); var c: CheckedContinuation<([Float], [Float], Double)?, Never>?; func give(_ x: ([Float], [Float], Double)?) { l.withLock { c?.resume(returning: x); c = nil } } }; let o = Once()
        return await withCheckedContinuation { c in o.c = c; DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) { o.give(nil) }
            e.sound(from: a, to: b, wait: false) { d in DispatchQueue.global(qos: .userInteractive).async { guard let ear = Ear(e.head) else { return o.give(nil) }; var l: [Float] = [], r = l; for x in d { guard let (_, p) = ear.hear(x, from: a, to: b), let c = p.floatChannelData else { continue }; let n = Int(p.frameLength), wide = p.format.channelCount >= 6; for i in 0..<n { let m = wide ? c[2][i] * 0.2 : 0; l.append(c[0][i] + m + (wide ? c[4][i] * 0.7071 : 0)); r.append(c[min(1, Int(p.format.channelCount) - 1)][i] + m + (wide ? c[5][i] * 0.7071 : 0)) } }; o.give(l.isEmpty ? nil : (l, r, 48000)) } } }
    }
    /// The film is heard before it is seen: a few seconds of what surrounds that moment, as soon as enough of it is here. The change of sound opens into it.
    private func listen(ahead t: Double) { ahead?.cancel(); ahead = Task { [weak self] in var had = 0.0; for _ in 0..<120 { guard let self, !Task.isCancelled, !self.closed, self.lens.on || !self.ready, had < 7 else { return }
        if self.lens.on, let x = await self.taste(t, t + 10) { let s = Double(x.0.count) / x.2; if s > (had == 0 ? 1.3 : max(had * 2, 5)) { had = s; heardAhead = s; Swell.shared.room(x) } }; try? await Task.sleep(for: .milliseconds(had == 0 ? 90 : 400)) } } }
    private var ahead: Task<Void, Never>?, heardAhead = 0.0
    /// The sound of the film comes in with its picture.
    private func rise() { fade?.cancel(); player.volume = 0; fade = Task { [player] in for k in 1...30 { try? await Task.sleep(for: .milliseconds(28)); if Task.isCancelled { break }; player.volume = pow(Float(k) / 30, 1.6) }; player.volume = 1 } }
    /// Single frames are only taken while the lens needs them.
    private func drop(_ o: AVPlayerItemVideoOutput, _ i: AVPlayerItem) { guard !dragging, offer == nil, eye === o else { return }; i.remove(o); eye = nil }
    private func tap() { guard eye == nil, ready, let i = player.currentItem else { return }; let o = Lens.eye(shape, wide: wide, dolby: dolby); i.add(o); eye = o }

    /// Apple's player likes to wait until it believes in the whole film. A few seconds are enough to begin; when it has run dry on the way it waits for a little more each time, so it doesn't stop and go.
    /// What is already here, as parts of the whole film. Asked for once a second, and only while the timeline is to be seen.
    var loaded: [ClosedRange<Double>] { guard long > 1 else { return [] }; var o: [ClosedRange<Double>] = []
        if let s = torrent { let n = 200, z = s.status.size; guard z > 0 else { return [] }; let c = s.have((0...n).map { let b = byte(long * Double($0) / Double(n)); return $0 == n ? z : min(z, b) }); var a: Int?; for i in 0...c.count { let on = i < c.count && c[i] > 0.6; if on, a == nil { a = i } else if !on, let b = a { o.append(Double(b) / Double(n)...Double(i) / Double(n)); a = nil } }; return o }
        for r in (player.currentItem?.loadedTimeRanges ?? []).map(\.timeRangeValue) where r.duration.seconds > 0 { let a = min(1, max(0, r.start.seconds / long)), b = min(1, max(a, r.end.seconds / long)); o.append(a...b) }; return o }
    let cushion = Cushion()
    private func pump() { pumping = Task { [weak self] in var ran = false, dry = 0; while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)); guard let self, !self.closed else { return }; guard self.wish, self.trip == 0, self.ready || !self.lens.on, let i = self.player.currentItem, i.status == .readyToPlay else { continue }
        switch self.player.timeControlStatus { case .playing: ran = true; self.cushion.runs(self.player.currentTime().seconds)
        case .paused: self.cushion.moot(); if self.ready { self.player.play() }
        default: if ran { ran = false; dry += 1 }; let t = self.player.currentTime().seconds, left = max(0.5, self.long - t - 1), ahead = i.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= t + 0.3 && $0.end.seconds > t }.map { $0.end.seconds - t } ?? 0; let need = min(left, dry == 0 ? 3 : min(20, 5 + 4 * Double(dry))); if self.ready { self.cushion.lacks(need, ahead, crowd: self.torrent != nil) }; if ahead >= need { self.player.playImmediately(atRate: self.speed) } } } } }

    // MARK: pictures of the timeline
    private func keep(_ s: Strip?) { guard !closed else { s?.stop(); return }; strip?.stop(); strip = s; s?.arrived = { [weak self] in MainActor.assumeIsolated { guard let self, self.dragging else { return }; self.still = self.strip?.picture(at: self.time) } } }
    private func aim() { tap(); looks?.cancel(); looks = Task { [weak self] in while !Task.isCancelled, let self, self.dragging, let s = self.strip { let t = self.time; if let p = s.picture(at: t) { if p !== self.still { self.still = p } } else { self.still = nil }
        if s.picture(at: t, exact: true) == nil { if let m = self.media, !m.marks.isEmpty { self.torrent?.hint(Int64(m.marks[Strip.near(m.marks, s.moment(t))].1), Int64(s.size(at: t) + 32 << 10)) }; s.want(t) }; try? await Task.sleep(for: .milliseconds(120)) } } }
    private func unaim() { looks?.cancel(); looks = nil; torrent?.hint(-1); still = nil }

    // MARK: what lies around it: the parts to pass over, the other episodes, more subtitles
    private func around(_ s: Show) async {
        guard let t = s.title else { return }; while !ready { try? await Task.sleep(for: .milliseconds(200)); if Task.isCancelled { return } }; while long <= 0 { try? await Task.sleep(for: .milliseconds(200)); if Task.isCancelled { return } }
        let own = Parts.named(media?.chapters ?? [], long); parts = own; let e = s.episode
        if let e { if episodes.isEmpty { let l = await Finder.episodes(t); if Task.isCancelled { return }; episodes = l }; if let i = episodes.firstIndex(where: { $0.id == e.id }), episodes.indices.contains(i + 1), !episodes[i + 1].upcoming, (episodes[i + 1].season ?? 0) > 0 || (e.season ?? 0) == 0 { coming = episodes[i + 1] } }
        var told = Parts.judge(await Parts.ask(t.id, e?.season ?? 0, e?.index ?? 0, long), long); if e == nil { told.removeAll { $0.kind == .credits && $0.to > long - 10 } }; if Task.isCancelled { return }; parts = Parts.join(own, told)
    }
    func lookUp() { guard found.isEmpty, !looking, let t = show?.title, let finder else { return }; looking = true; let id = show?.episode?.id ?? t.id; Task { let l = await finder.subtitles(t.type, id); if show?.episode?.id ?? show?.title?.id == id { found = l }; looking = false } }
    private func propose(_ t: Double) { guard ready, long > 0, !dragging else { return }; var o: Offer?; let end = parts.first { $0.kind == .credits }
        if let x = parts.first(where: { $0.kind != .credits && t >= $0.from && t < $0.to - 2 }) { o = .skip(x) } else if coming != nil, t >= (end?.from ?? long - 40) { o = .next } else if let c = end, coming == nil, t >= c.from, t < min(c.to, long) - 4 { o = .skip(c) }
        if o != offer { withAnimation(o == nil ? Motion.sink : Motion.rise) { offer = o }; if o != nil { tap() } } }
    func accept() { switch offer { case .skip(let p): seek(p.kind == .credits ? min(p.to, long - 1) : p.to); case .next: if let e = coming { turn(to: e) }; case nil: break }; withAnimation(Motion.sink) { offer = nil } }
    /// Another episode, in the version that carries on best from this one. The running picture goes out of focus and stays there until the new one is ready.
    func turn(to e: Episode) {
        guard let s = show, let t = s.title, e.id != s.episode?.id, !e.upcoming, let finder else { return }; let kin = s.last?.kin; offer = nil; changes = 0
        Task { @MainActor in _ = await melt(jump: false); wish = false; player.pause(); ready = false; stage = "Finding \(e.label)"; let v = await finder.closest(t.type, e.id, to: kin); guard !closed else { return }
            guard let v else { return fail("No version of this episode was found.") }; clear(); coming = nil; parts = []; found = []; finder.pick(e); start(Theatre.show(v, t, e)) }
    }
    /// The picture on the screen starts to leave focus.
    private func melt(jump: Bool) async -> Bool {
        guard ready, !lens.on, !Motion.calm else { return false }; tap(); guard let o = eye, let i = player.currentItem else { return false }; var b: CVPixelBuffer?; let from = Date(); for _ in 0..<75 { let t = i.currentTime(); b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) ?? o.copyPixelBuffer(forItemTime: o.itemTime(forHostTime: CACurrentMediaTime()), itemTimeForDisplay: nil); if b != nil || closed { break }; try? await Task.sleep(for: .milliseconds(16)) }   // the film plays on meanwhile
        if Bench.e["GOTO"] != nil { print("MELT frame", b != nil, Int(-from.timeIntervalSinceNow * 1000), "ms, status", player.timeControlStatus.rawValue) }
        guard let b, let v = Lamp.shared.quick(Dolby.picture(b)) else { if Bench.e["GOTO"] != nil { print("MELT no scene") }; return false }; let on = lens.leave(v, out: o, shape: shape, film: true, wide: wide, jump: jump, sounds: true); if on { let had = Swell.shared.heard(i); Swell.shared.begin(home: false, film: had.map { [$0] } ?? [], jump: true) }; return on
    }

    /// The tracks of a film Apple's player reads by itself.
    private func offer(_ i: AVPlayerItem) async {
        for (kind, put) in [(AVMediaCharacteristic.audible, \Reel.audios), (.legible, \Reel.texts)] { guard let g = try? await i.asset.loadMediaSelectionGroup(for: kind) else { continue }
            self[keyPath: put] = g.options.enumerated().filter { !$1.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }.map { Track(id: "own/\($0)", index: $0, lang: $1.extendedLanguageTag ?? "", note: $1.displayName) }
            if let now = i.currentMediaSelection.selectedMediaOption(in: g), let n = g.options.firstIndex(of: now) { if kind == .audible { audio = "own/\(n)" } else { text = "own/\(n)" } } }
    }
    /// Closed captions that travel inside the picture of a film the engine repackages.
    private func inside(_ i: AVPlayerItem) async { guard let g = try? await i.asset.loadMediaSelectionGroup(for: .legible), i === player.currentItem else { return }; if !text.hasPrefix("own/") { i.select(nil, in: g) }
        let l = g.options.enumerated().filter { !$1.hasMediaCharacteristic(.containsOnlyForcedSubtitles) && !($1.mediaType == .closedCaption && $1.extendedLanguageTag == nil) }.map { Track(id: "own/\($0)", index: $0, lang: $1.extendedLanguageTag ?? "", note: $1.displayName) }; texts = texts.filter { !$0.id.hasPrefix("own/") } + l }
    func hear(_ t: Track) { guard t.id != audio else { return }; audio = t.id
        if t.id.hasPrefix("own") { pick(.audible, t.index); return }; guard var m = media else { return }; m.use(t); media = m; let at = time; waiting = true
        load?.cancel(); load = Task { do { try await pack(m, at: at) } catch is CancellationError {} catch { if !Task.isCancelled { fail(error.localizedDescription) } } } }
    /// A subtitle track of the film, or one an add-on has.
    func show(_ t: Track?) { text = t?.id ?? ""; trouble = ""; captions.clear(); captions.shift = 0; let given = t?.id.hasPrefix("own/") == true, own = t?.link == nil && !given ? t : nil; pick(.legible, given ? t?.index : nil); if media != nil { engine?.subtitles(own?.index); if own != nil { engine?.lines(at: time) } }
        guard let t, let link = t.link, let u = URL(string: link) else { return }
        Task { var r = URLRequest(url: u); r.timeoutInterval = 20; let d = try? await URLSession.shared.data(for: r).0; guard text == t.id else { return }
            let c = d.flatMap { $0.count < 8 << 20 ? Cue.read(String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .windowsCP1252) ?? "") : nil } ?? []; if c.isEmpty { trouble = "These subtitles couldn't be loaded"; text = "" } else { captions.add(c) } } }
    private func pick(_ k: AVMediaCharacteristic, _ n: Int?) { guard let i = player.currentItem else { return }; Task { if let g = try? await i.asset.loadMediaSelectionGroup(for: k) { i.select(n.map { g.options[$0] }, in: g) } } }
    /// Where a moment lies in the file, from the film's own index.
    private func byte(_ t: Double) -> Int64 { let size = torrent?.status.size ?? 0; guard long > 0, size > 0 else { return 0 }; if let k = media?.marks.last(where: { $0.0 <= t + 0.01 }) { return Int64(k.1) }; return Int64(t / long * Double(size)) }
    private func follow(_ s: Torrent) { meter?.cancel(); meter = Task { [weak self] in while !Task.isCancelled { guard let self else { return }; let x = s.status; let p = x.peers == 0 ? "" : (x.peers == 1 ? "1 peer" : "\(x.peers) peers") + (x.speed < 2000 ? "" : "  ·  \(ByteCountFormatter.string(fromByteCount: x.speed, countStyle: .file))/s"); if p != self.pace { self.pace = p }; try? await Task.sleep(for: .milliseconds(500)) } } }
    private func tick(_ t: Double) { guard ready else { return }; if !dragging, trip == 0 { time = t; propose(t) }; if media == nil, let d = player.currentItem?.duration.seconds, d.isFinite { long = d }
        if trip == 0, !text.isEmpty, !text.hasPrefix("own/") { captions.show(at: t); if media != nil, text.hasPrefix("in/"), abs(t - read) > 1 { read = t; engine?.lines(at: t) } }
        guard Bench.e["REAL"] == nil, var l = show?.last, playing, !waiting, -noted.timeIntervalSinceNow > 2 else { return }; noted = Date(); l.at = t; Diary.shared.mark(l, long: long, picture: strip?.picture(at: t)) }
    func toggle() { wish.toggle(); playing = wish; if ready { wish ? player.play() : player.pause() } }
    private func here(_ t: Double) -> Bool { (player.currentItem?.loadedTimeRanges ?? []).contains { let r = $0.timeRangeValue; return r.start.seconds <= t + 0.02 && r.end.seconds >= min(t + 0.5, long - 0.6) } }
    /// Whether enough of that place has come in to begin there at once.
    private func arrived(_ t: Double) -> Bool { if let e = engine { return e.has(t) && e.has(min(t + 4, max(t, long - 2))) }; guard let s = torrent else { return true }; let b = byte(t), end = max(0, s.status.size - 2); return [0, 1 << 20, 3 << 20].allSatisfy { s.have1(min(end, b + $0)) } }
    /// The film's sound goes under while the lens makes its own out of it.
    private func sink() { fade?.cancel(); let v = player.volume; fade = Task { [player] in for k in 1...24 { try? await Task.sleep(for: .milliseconds(25)); if Task.isCancelled { return }; player.volume = v * pow(cos(.pi / 2 * Float(k) / 24), 2) } } }
    /// Inside what is loaded it simply goes there. Farther away, the lens lets go of this scene and finds the new one.
    func seek(_ to: Double) { let t = min(max(0, to), max(0, long - 1)), near = here(t); time = t; trip += 1; let mine = trip; if !near { Task { @MainActor in try? await Task.sleep(for: .seconds(3)); while trip == mine, !closed { if !slow { slow = true }; try? await Task.sleep(for: .milliseconds(150)) }; if slow, trip == 0 || closed { slow = false } } }; captions.show(at: -1); if !near { listen(ahead: t) }; if engine?.has(t) != true { torrent?.jump(byte(t)) }; engine?.jump(to: t)   // the new place is made ready while the old film lives on what it has
        Task { @MainActor in let soft = near ? false : await melt(jump: true) || lens.on; guard trip == mine, !closed else { return }
            if soft { sink(); let from = Date(), fresh = lens.ran   // the film moves on behind the glass until the new place is really here, so nothing ever stands still
                while trip == mine, !closed, wish { let gone = -from.timeIntervalSinceNow; if gone > 0.7, arrived(t) || gone > 25 || player.timeControlStatus != .playing { break }; try? await Task.sleep(for: .milliseconds(30)) }
                guard trip == mine, !closed else { return }; if Bench.e["GOTO"] != nil { print(String(format: "JUMP moved on for %.1f s, %d live frames", -from.timeIntervalSinceNow, lens.ran - fresh)) } }
            let stood = Date(); lens.still(); if soft { player.pause() }; let i = player.currentItem
            let done = await player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); guard trip == mine, !closed, i === player.currentItem else { return }; if done { engine?.settle() }
            guard lens.on, let i, let o = eye else { trip = 0; fade?.cancel(); player.volume = 1; if wish { player.play() }; if let i, let o = eye { drop(o, i) }; return }
            var v: Vista?; let from = Date(); while v == nil, trip == mine, !closed, -from.timeIntervalSinceNow < 25 { if let b = o.copyPixelBuffer(forItemTime: CMTime(seconds: t, preferredTimescale: 600), itemTimeForDisplay: nil) { v = await Lens.look(Dolby.picture(b)) } else { try? await Task.sleep(for: .milliseconds(20)) } }
            guard trip == mine, !closed else { return }; guard let v else { lens.end(); trip = 0; fade?.cancel(); player.volume = 1; if wish { player.play() }; return }
            if Bench.e["GOTO"] != nil { print(String(format: "JUMP stood still for %.2f s", -stood.timeIntervalSinceNow)) }
            lens.arrive(v, out: o, shape: shape, wide: wide) { [weak self] in guard let self, !self.closed else { return }; self.trip = 0; self.rise(); if self.wish { self.player.play() } }; while lens.on, !closed, trip == 0 || trip == mine { try? await Task.sleep(for: .milliseconds(60)) }; drop(o, i) } }
    /// Lets go of one film, for the next one or for good.
    private func clear() { load?.cancel(); extra?.cancel(); meter?.cancel(); looks?.cancel(); trip = 0; player.pause(); if eyes.count > 1 { eyes.removeLast() }; player.replaceCurrentItem(with: nil); eye = nil; let e = engine; engine = nil; Task.detached { e?.stop() }; torrent?.close(); torrent = nil; kept = nil; media = nil; strip?.stop(); strip = nil; still = nil; captions.clear(); audios = []; texts = []; audio = ""; text = ""; marks = []; pace = ""; ready = false; long = 0; dolby = false; wide = false; read = 0 }
    func close() { guard !closed else { return }; closed = true; if ready, problem.isEmpty, let l = show?.last, Later.shared.back(l, torrent) { torrent = nil }; if !ready, problem.isEmpty, let s = show, s.url == nil, Soon.entrust(s, at: time, torrent) { torrent = nil }; ahead?.cancel(); trail?.back(); trail = nil; if small?.isPictureInPictureActive == true { small?.stopPictureInPicture() }; small = nil; for x in [tight, ended] { if let x { NotificationCenter.default.removeObserver(x) } }; opening?.cancel(); pumping?.cancel(); fade?.cancel(); if let watch { player.removeTimeObserver(watch) }; watch = nil; lens.end(); clear(); eyes = []; if Bench.e["REAL"] == nil { Diary.shared.end() }; Speaker.give() }
}
