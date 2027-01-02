import SwiftUI
import AVFoundation

final class PlayerModel: ObservableObject {
    /// Says when the film comes, goes or moves, and nothing else.
    final class Stand: ObservableObject { fileprivate func tell() { objectWillChange.send() } }; let stand = Stand()
    @Published var visible = false { willSet { if newValue != visible { stand.tell() } } }
    @Published var onStage = false { willSet { if newValue != onStage { stand.tell() } } }   // the view has travelled down to the player
    @Published var ready = false
    @Published var playing = false
    @Published var time = 0.0
    @Published var duration = 0.0
    @Published var error: String?
    @Published var sound = ""
    @Published var picture = ""
    @Published var title = ""
    @Published var small = ""        // above the title: the series, the season and the episode
    @Published var controls = true   // view state lives here: @State needs Xcode's macro plug-in
    private var hide: Task<Void, Never>?
    @Published var progress = ""
    @Published var loaded = 0.0      // how close the film is to starting, 0 to 1
    @Published private(set) var holding = false     // the film could begin, but its first seconds are still gathering. The page or the trailer stays until they are here
    var poised: Bool { ready && !holding }
    @Published private(set) var reopening = false   // a film comes back without the opening
    @Published var detail = ""       // the small line: peers and speed
    /// Says what a starting torrent is doing, and only ever moves forward. The amount needed is estimated from the size: both ends of the file and the first seconds.
    @MainActor private func tell(_ s: StreamStatus) {
        let need = Double(4 << 20) + Double(s.size) / 7200 * 10, part = s.state == 0 ? min(0.06, Double(s.peers) * 0.01) : 0.08 + 0.9 * (1 - exp(-1.5 * Double(s.received) / max(need, 1))); if part > loaded { loaded = part }
        let words = loaded > 0.74 ? "Almost ready" : s.state != 0 || progress.hasPrefix("Loading") ? "Loading your \(thing)" : "Connecting"   // where it comes from is said at the foot, see `Provenance`
        let small = s.peers == 0 ? "" : (s.peers == 1 ? "1 peer" : "\(s.peers) peers") + (s.speed < 2000 ? "" : "  ·  \(ByteCountFormatter.string(fromByteCount: s.speed, countStyle: .file))/s")
        if words != progress { progress = words }; if small != detail { detail = small }
    }
    @Published var objects = 0       // Atmos elements, read from the sound track itself
    /// How fast the film runs. Every jump and every change is made at its natural speed, and this takes over again once the picture stands.
    @Published var pace: Float = 1 { didSet { if pace == 1, player.rate > 1 { player.rate = 1 } } }
    @MainActor private func hurry() { guard steady, playing, player.rate > 0, pace != 1, player.rate != pace else { return }; player.currentItem?.audioTimePitchAlgorithm = .timeDomain; player.rate = pace }
    // MARK: sound and subtitles
    enum Tray { case none, audio, text, net, episodes }
    @Published var tray = Tray.none { didSet { if (tray == .episodes) != (oldValue == .episodes) { let on = tray == .episodes; MainActor.assumeIsolated { onward.reach.turn(on) } } } }; private(set) var trayFace = Tray.text
    @Published var audios: [Track] = []
    @Published var texts: [Track] = []
    @Published var found: [Track] = []       // subtitles add-ons have for this film
    @Published var audio: String?
    @Published var text: String?
    @Published var looking = false
    @Published var problem = ""
    @Published var direct = false            // Apple's player reads this file by itself
    let captions = Captions(), show = Show()
    /// Set by Play: asks add-ons for subtitles, only when the list is opened.
    var library: (() async -> [Track])?
    private var asked = false, swapping = false, fetch: Task<Void, Never>?, ticker: Any?, groups: [AVMediaCharacteristic: AVMediaSelectionGroup] = [:]
    @MainActor func show(_ t: Tray) {
        if t != .none, t != .episodes { trayFace = t }; withAnimation(t == .none || tray == t ? Motion.tuck : Motion.panel) { tray = tray == t ? .none : t }; wake()
        if tray == .text, !asked, let library { asked = true; looking = true; Task { @MainActor in let f = await library(); withAnimation(Motion.travel) { found = f; looking = false } } }
    }
    /// Switches the sound. The current one keeps playing until the new one is ready at the same moment.
    @MainActor func hear(_ t: Track) {
        guard t.ok, audio != t.id, ready, !swapping else { return }
        if direct { if let g = groups[.audible], t.index < g.options.count { player.currentItem?.select(g.options[t.index], in: g); audio = t.id; sound = t.format }; return }
        guard let old = engine else { return }; let before = audio; audio = t.id; swapping = true
        load = Task { @MainActor in
            var m = old.media; m.use(t); let e = Engine(m, limit: stream == nil ? 160 << 20 : 48 << 20); defer { swapping = false }
            do {
                let url = try await e.start(at: time + 0.8); try Task.checkCancellation(); guard engine === old else { e.stop(); return }
                let at = player.currentTime().seconds, on = player.timeControlStatus != .paused; engine = e; listen(e); if let x = text, x.hasPrefix("in/") { e.subtitles(texts.first { $0.id == x }?.index) }
                let item = AVPlayerItem(url: url); item.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; item.preferredForwardBufferDuration = ahead(e); watch = nil; player.pause(); player.replaceCurrentItem(with: item); old.stop()
                while item.status == .unknown { try await Task.sleep(for: .milliseconds(10)) }
                guard item.status == .readyToPlay else { throw Failure(item.error?.localizedDescription ?? "This sound track couldn't be played.") }
                await item.seek(to: CMTime(seconds: target ?? at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); if on, !leaving { player.playImmediately(atRate: 1) }
                objects = e.atmosObjects; sound = e.atmosObjects > 0 ? "Dolby Atmos" : t.atmos ? "5.1 Surround" : t.format; if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil { UserDefaults.standard.set(t.lang, forKey: "audioLanguage") }
            } catch is CancellationError { e.stop() } catch { if engine === old { e.stop(); audio = before } else { fail(error.localizedDescription) } }
        }
    }
    /// Whether this film has more than stereo, and more than standard brightness, to switch off.
    /// TrueHD or DTS, when the track you hear is one.
    var pack: String { Seal.of(audios.first { $0.id == audio }?.codec ?? "") }
    var roomy: Bool { direct ? sound != "Stereo" && sound != "Mono" : (audios.first { $0.id == audio }.map { $0.atmos || $0.channels > 2 } ?? false) }
    var bright: Bool { picture.contains("HDR") || picture.contains("HLG") || picture.contains("Dolby Vision") }
    /// Atmos or stereo, for the film that is playing. macOS changes over within a fifth of a second while the picture keeps running.
    @MainActor func space(_ kind: String) { let stereo = kind == "stereo"; Taste.store.set(kind, forKey: "space"); Room.shared.follow(self); player.currentItem?.allowedAudioSpatializationFormats = stereo ? [] : .monoStereoAndMultichannel }
    @MainActor func read(_ t: Track?, remember: Bool = true) {
        fetch?.cancel(); captions.clear(); captions.shift = 0; problem = ""; text = t?.id; if remember { UserDefaults.standard.set(t?.lang ?? "", forKey: "textLanguage") }
        if direct, let g = groups[.legible] { player.currentItem?.select(t.flatMap { $0.link == nil && $0.index < g.options.count ? g.options[$0.index] : nil }, in: g) }
        engine?.subtitles(t?.link == nil ? t?.index : nil); guard let t, let link = t.link, let u = URL(string: link) else { return }
        fetch = Task { @MainActor in
            var r = URLRequest(url: u); r.timeoutInterval = 20
            let d = try? await URLSession.shared.data(for: r).0; guard !Task.isCancelled else { return }
            let c = d.flatMap { $0.count < 8 << 20 ? Cue.read(String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .windowsCP1252) ?? "") : nil } ?? []; if c.isEmpty { problem = "These subtitles couldn't be loaded. Try another one."; text = nil } else { captions.add(c) }
        }
    }
    @MainActor private func listen(_ e: Engine) { e.onText = { [weak self, weak e] c, i in DispatchQueue.main.async { guard let self, let e, self.engine === e, let x = self.text, self.texts.first(where: { $0.id == x })?.index == i else { return }; self.captions.add(c) } } }
    @MainActor private func offer(_ m: Media) {
        audios = m.audios; texts = m.texts; audio = "in/\(m.audioIndex)"; let l = UserDefaults.standard.string(forKey: "textLanguage") ?? ""
        if let t = texts.first(where: { $0.ok && Track.same($0.lang, l) && !$0.note.lowercased().contains("forced") }) { read(t, remember: false) }
        else if let t = texts.first(where: { $0.ok && $0.note.lowercased().contains("forced") && Track.same($0.lang, m.audios.first { $0.index == m.audioIndex }?.lang ?? "") }) { read(t, remember: false) }   // only the lines in a foreign language
    }
    /// How many seconds are kept ready ahead. The smaller the film, the more: so several presses of an arrow in a row still end inside what is here. A torrent keeps to what its small memory holds.
    private func ahead(_ e: Engine) -> Double { guard stream == nil, let l = e.media.marks.last, l.0 > 60, l.1 > 0 else { return 20 }; return min(45, max(20, Double(110 << 20) / (Double(l.1) / l.0))) }
    /// Tracks of files that Apple's player reads by itself.
    @MainActor private func offer(_ item: AVPlayerItem) async {
        for k in [AVMediaCharacteristic.audible, .legible] { guard let g = try? await item.asset.loadMediaSelectionGroup(for: k), player.currentItem === item else { continue }; groups[k] = g
            nonisolated(unsafe) let i = item, h = g; let on = await Task.detached(priority: .userInitiated) { i.currentMediaSelection.selectedMediaOption(in: h).flatMap { o in h.options.firstIndex { $0 == o } } }.value; guard player.currentItem === item else { return }   // while it loads, the player answers this slowly. Nothing on screen waits for it
            let l = g.options.enumerated().map { Track(id: "in/\(k.rawValue)/\($0)", index: $0, channels: 2, lang: $1.extendedLanguageTag ?? "", note: $1.displayName) }
            if k == .audible { audios = l; audio = on.map { l[$0].id } } else { texts = l; text = on.map { l[$0].id } } }
    }
    let net = MainActor.assumeIsolated { Signal() }
    let onward = MainActor.assumeIsolated { Onward() }; @Published var series = false; fileprivate(set) var crossing: Ahead?   // the other episodes, whether there are any, and the one the picture is turning into just now
    /// What is playing, noted every two seconds.
    var last: Last? { didSet { if last == nil, oldValue != nil { MainActor.assumeIsolated { onward.clear() } }; if oldValue?.name != last?.name { noted = Date() }; if let last, small != last.small ?? "" { small = last.small ?? "" } } }; private var noted = Date.distantPast, begin = 0.0; private static let quiet = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil && Last.test == nil
    private func note() { guard !Self.quiet, ready, !leaving, last != nil, -noted.timeIntervalSinceNow > 2 else { return }; noted = Date(); last?.at = time; last?.tries = 0; let l = last, i = MainActor.assumeIsolated { net.reel?.picture(at: time) }, new = i !== kept; kept = i; MainActor.assumeIsolated { if let l { Diary.shared.mark(l, long: duration, picture: i) } }; DispatchQueue.global(qos: .utility).async { l?.save(); if new { Last.keep(i) } } }
    private weak var kept: CGImage?
    // MARK: the next episode. It is looked up while this one runs out, and comes on by itself when it is over.
    struct Next { let name: String, go: () -> Void }
    @Published var next: Next?
    var soon: (() -> Void)?   // called once, when the end is near
    var closing: Bool { next != nil && ready && duration > 0 && duration - time < 40 }   // time to offer it
    private var over: Any?
    private(set) var player = AVPlayer(); private var partner: AVPlayer?, warm = false; private(set) var engine: Engine?, stream: Torrent?; private var meter: Task<Void, Never>?
    private(set) var observer: Any?, watch: NSKeyValueObservation?, rate: NSKeyValueObservation?, load: Task<Void, Never>?, target: Double?, resume = false, scrubbing = false
    private(set) var seeking = false
    /// The window takes the shape of the film, and its own again with nil.
    var shape: ((CGSize?) -> Void)?
    @Published var crop = 0.0   // black bars recorded into the film, as a share of its height on each side
    private func detach() { if let o = observer { player.removeTimeObserver(o) }; if let o = ticker { player.removeTimeObserver(o) }; observer = nil; ticker = nil; rate = nil }
    private var bag: Any?, far = false   // far: streamed from a server
    init() {
        over = NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: DispatchQueue.main).sink { [weak self] n in guard let self, !self.leaving, !self.seeking, self.ready, (n.object as? AVPlayerItem) === self.player.currentItem, let next = self.next else { return }; next.go() }
        bag = show.objectWillChange.sink { [weak self] _ in self?.stand.tell(); self?.objectWillChange.send() }   // page and window learn of each step together
        attach()
    }
    /// Everything that listens to the player. It moves along when another one takes over.
    private func attach() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] t in guard let self, !self.seeking, !self.scrubbing, !self.swapping, !self.homing, t.isNumeric else { return }; self.time = t.seconds; self.note(); MainActor.assumeIsolated { self.onward.tick(t.seconds, self.duration) }; if self.far, let i = self.player.currentItem { MainActor.assumeIsolated { self.net.buffered(i.loadedTimeRanges.map(\.timeRangeValue)) } } }
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in guard let self, t.isNumeric else { return }; if self.text != nil { self.captions.show(at: t.seconds) }; if !self.seeking, !self.swapping { self.engine?.lines(at: t.seconds) }; if self.pace != 1 { MainActor.assumeIsolated { self.hurry() } } }
        rate = player.observe(\.timeControlStatus) { [weak self] p, _ in let on = p.timeControlStatus != .paused; DispatchQueue.main.async { guard let self, on ? self.resting == nil : !self.resume && !self.holding else { return }; self.playing = on } }   // on its way to another place the film is still playing, as far as you are concerned
    }
    /// Called when the film can't go on: why, and whether it had been playing.
    var thing = "film"   // or "episode"
    var gaveUp: ((String, Bool) -> Void)?
    private var leaving = false   // once you go back, nothing may start or restart the sound
    func fail(_ s: String) { guard !leaving else { return }; if let g = gaveUp { gaveUp = nil; let was = ready; MainActor.assumeIsolated { leave(plain: true) }; g(s, was); return }   // no error screen: back to the film's page, which says why
        load?.cancel(); meter?.cancel(); if !ready { engine?.stop(); engine = nil; stream?.close(); stream = nil; cellar = nil }; error = s; controls = true }
    @MainActor private func stage(_ t: String) { let keep = onStage; close(); pace = 1; visible = true; title = t; leaving = false; why.watch(self); if keep || show.on { onStage = true; return }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(30)); withAnimation(Motion.travel) { onStage = true } } }
    @MainActor func open(_ source: String, title: String, autoplay: Bool = true, at: Double = 0) {
        stage(title); begin = at; if !show.on { recall() }; loaded = 0.12; let began = Date(); Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(1)); if let self, !self.ready, self.error == nil, self.stream == nil, self.visible, self.progress.isEmpty, -began.timeIntervalSinceNow < 2 { self.progress = "Loading your \(self.thing)" } }   // words only when it takes a moment
        heed()
        load = Task { @MainActor in do { try await feed(source, autoplay) } catch is CancellationError {} catch { if !Task.isCancelled { fail(error.localizedDescription) } } }
    }
    /// A film behind an address, through what is kept of it here. `name`: what else it is known by, where the address changes every time.
    @MainActor private func feed(_ source: String, _ autoplay: Bool, as name: String? = nil, again: (@Sendable () async -> String?)? = nil) async throws { let k = await Kept.open(source, again: again); try Task.checkCancellation(); cellar = k; net.note(name: Signal.name(source)); if let k { Later.remember(name ?? source, k.key) }; try await prepare(k?.url ?? source, autoplay) }
    /// A film from a server tells nothing about people, only whether it waits.
    @MainActor private func heed() { meter = Task { @MainActor [weak self] in while !Task.isCancelled { guard let self else { return }; self.net.stall(self.ready && (self.seeking && !self.nipping || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)); self.gather(0); self.net.served(self.cellar); try? await Task.sleep(for: .milliseconds(self.net.waiting ? 200 : 400)) } } }
    /// The film really moves, or waits because you paused it.
    @MainActor var rolling: Bool { ready && !holding && (clock > (begin > 5 ? begin - 2 : 0) + 0.03 && player.timeControlStatus == .playing || player.timeControlStatus == .paused && !playing) }
    /// A film starts out of its page. The trailer or the artwork stands there clear, and the trailer goes on, until the film runs. Only then the lens takes over, so it never waits out of focus. True once the page itself can go.
    @MainActor func arrive(_ page: () -> CGImage?, veil: () -> (CGImage, CGSize, CGSize)?) async -> Bool {
        guard !Motion.calm else { return false }; let name = title, from = Date(); func here() -> Bool { visible && !leaving && title == name && error == nil && !Task.isCancelled }
        while here(), !rolling { try? await Task.sleep(for: .milliseconds(15)) }
        let t = Date(); while here(), let v = NSApp.windows.first(where: { $0.contentView is Stage })?.contentView?.bounds, -t.timeIntervalSinceNow < 0.8, abs(v.width / max(1, v.height) / net.aspect - 1) > 0.01 { try? await Task.sleep(for: .milliseconds(20)) }   // the window takes the film's shape first
        guard here(), !seeking else { return false }; let a = net.aspect; var old: Vista?
        if Self.trace { print("START trailer moving", Preview.shared.moving, "veil", veil() != nil, Preview.shared.told) }
        if Preview.shared.moving, let (v, size, full) = veil(), let f = Preview.shared.scene(v, size, full, a) {
            let w = Date(); while here(), f.now == nil, -w.timeIntervalSinceNow < 0.3 { try? await Task.sleep(for: .milliseconds(5)) }; if f.now == nil { f.stand() }
            if let i = f.now?.0 { old = await Task.detached(priority: .userInitiated) { Lamp.shared.make(i, exact: false) }.value; if old != nil { net.old = f } }
            if Self.trace { print("START trailer picture", f.now != nil, "ready", old != nil, String(format: "after %.2f s", -w.timeIntervalSinceNow)) }
        }
        // A running video can't be photographed, macOS puts a yellow sign in its place. So the trailer stands still for it
        if old == nil, Preview.shared.freeze(), var i = page() { let w = Double(i.width), h = Double(i.height)
            if abs(w / h / a - 1) > 0.005 { let cw = min(w, h * a), ch = min(h, w / a); i = i.cropping(to: CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)) ?? i }   // only what the film will cover
            let c = i; old = await Task.detached(priority: .userInitiated) { Lamp.shared.make(CIImage(cgImage: c), exact: false) }.value }
        let own = Preview.shared.moving ? [] : await taste(clock, clock + 4)
        guard let old, here(), !seeking else { net.old = nil; return false }
        if !player.isMuted || Tape.test { Swell.shared.begin(home: false, film: own) }; Preview.shared.melt()
        net.start = true; net.met = true; net.turned = 0; net.hop = false; net.ahead = nil; net.left = old; net.recall = true; let l = Date(); while !net.lit, here(), -l.timeIntervalSinceNow < 0.6 { try? await Task.sleep(for: .milliseconds(4)) }
        guard here(), net.lit else { net.recall = false; net.start = false; net.old = nil; Swell.shared.end(); return false }
        if Self.trace { print(String(format: "START lens after %.2f s, trailer runs %@", -from.timeIntervalSinceNow, net.old == nil ? "no" : "yes")) }; return true
    }
    /// And when it runs, the picture comes into focus and moves.
    @MainActor func emerge() async {
        guard net.start, let item = player.currentItem else { return }; let mine = turn; func here() -> Bool { turn == mine && visible && !leaving && player.currentItem === item && error == nil && !Task.isCancelled }
        var v: Vista?; let runs = Date(); while here() { v = await see(); if let v, v.mean > 0.004 { break }; if -runs.timeIntervalSinceNow > 2.5 { break }; try? await Task.sleep(for: .milliseconds(80)) }
        if turn == mine { net.ahead = v ?? net.ahead; try? await Task.sleep(for: .milliseconds(40)) }; if turn == mine { net.recall = false }
        let w = Date(); while net.lit, visible, !leaving, -w.timeIntervalSinceNow < 12 { try? await Task.sleep(for: .milliseconds(100)) }; if leaving || !visible { Preview.shared.release() } else { Preview.shared.finish() }
    }
    /// The film comes back where it was: its last scene is there at once, out of focus, the light crosses it while the film loads, and then the film itself comes out of it.
    @MainActor private func recall() { reopening = true; Task { @MainActor [weak self] in guard let self, !Self.quiet, self.begin > 0, let i = await Task.detached(operation: { Last.scene }).value, self.reopening, !self.ready else { return }; self.net.aspect = i.extent.width / i.extent.height; self.fit(CGSize(width: self.net.aspect * 1000, height: 1000))
        Lamp.shared.prepare(i, exact: false) { v in MainActor.assumeIsolated { guard self.reopening, !self.ready, self.visible, !self.leaving else { return }; self.net.left = v; self.net.recall = true } } } }
    @MainActor private func recalled() { guard reopening else { return }; let mine = turn, at = clock; Task { @MainActor [weak self] in let from = Date(); while let self, self.turn == mine, self.visible, self.clock < at + 0.03, -from.timeIntervalSinceNow < 20 { try? await Task.sleep(for: .milliseconds(15)) }
        guard let self, self.turn == mine, self.visible else { return }; if self.net.recall { let v = await self.see(); if self.turn == mine { self.net.ahead = v } }; self.net.recall = false; try? await Task.sleep(for: .milliseconds(700)); self.reopening = false } }
    /// The film's link, read through what is kept on this Mac.
    private var cellar: Kept?
    /// Streams a torrent. What has arrived stays on this Mac, see `Vault`.
    @MainActor func open(torrent hash: String, trackers: [String], file: Int?, title: String, autoplay: Bool = true, at: Double = 0) {
        stage(title); begin = at; if !show.on { recall() }; guard Debrid.on, !Later.shared.carries(hash, file), !Later.whole(hash, file) else { return swarm(hash, trackers, file, autoplay) }
        progress = "Connecting"; loaded = 0.12; heed()   // from the debrid service, and from other people only if it hasn't got it
        load = Task { @MainActor in let a = await Debrid.link(hash, trackers, file); guard !Task.isCancelled else { return }; if Self.trace { print("debrid:", a == .absent ? "not there" : a.words.isEmpty ? "" : { if case .link = a { return "a link" }; return a.words }()) }
            if case .link(let u) = a { net.house = Debrid.house?.name ?? ""; net.note(name: Signal.name(u)); progress = "Loading your \(thing)"; do { try await feed(u, autoplay, as: Debrid.mark(hash, file), again: Debrid.again(hash, trackers, file)); return } catch is CancellationError { return } catch { guard !Task.isCancelled else { return }; Debrid.spoil(hash, file); if ready || !Debrid.peers { return fail(error.localizedDescription) }; engine?.stop(); engine = nil; cellar = nil; net.house = "" } }
            guard Debrid.peers else { return fail(a.words) }; meter?.cancel(); net.aside = Debrid.aside(a).long; swarm(hash, trackers, file, autoplay) }
    }
    /// From the people who share it.
    @MainActor private func swarm(_ hash: String, _ trackers: [String], _ file: Int?, _ autoplay: Bool) {
        let s = Later.shared.take(hash, file) ?? Warm.shared.take(hash, file) ?? Torrent(hash, trackers, file); stream = s; progress = s.status.state == 1 ? "Loading your \(thing)" : "Connecting"   // here already: nobody has to be found first
        load = Task { @MainActor in
            do {
                let began = Date(); var st = s.status
                while st.state == 0 { try await Task.sleep(for: .milliseconds(100)); st = s.status; tell(st)
                    if -began.timeIntervalSinceNow > (st.peers > 0 ? 60 : 30) { throw Failure(st.peers > 0 ? "The people sharing it aren\u{2019}t sending anything." : "Nobody is sharing it right now.") } }
                if st.state == 2 { throw Failure(s.error) }; net.note(name: s.name, sure: true)
                // Whoever is new often waits half a minute for a turn, so one missed turn is no reason to give up
                net.stream = s; meter = Task { @MainActor [weak self] in var got = Int64(-1), first = Int64(-1), moved = Date(); while !Task.isCancelled { guard let self else { return }
                    let x = s.status; if !self.poised { if !self.ready { self.tell(x) } else { let d = x.peers == 0 ? "" : (x.peers == 1 ? "1 peer" : "\(x.peers) peers") + (x.speed < 2000 ? "" : "  ·  \(ByteCountFormatter.string(fromByteCount: x.speed, countStyle: .file))/s"); if d != self.detail { self.detail = d } }; if Int64(x.received) != got { got = Int64(x.received); if first < 0 { first = got }; moved = Date() }; let still = -moved.timeIntervalSinceNow; if still > (x.peers > 0 ? 75 : 30) { self.fail(x.peers == 0 ? "Nobody is sharing it right now." : got > first ? "The people sharing it stopped sending." : "The people sharing it aren\u{2019}t sending anything."); return } }; self.net.duration = self.duration
                    self.net.tick(x, busy: self.ready && (self.seeking && !self.nipping || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)); self.gather(x.size); self.net.look(at: self.net.aim ?? self.time); self.glance(s, x.size); try? await Task.sleep(for: .milliseconds(self.net.aim != nil || self.net.waiting ? 200 : 500)) } }
                try await prepare(s.url, autoplay)
            } catch is CancellationError {} catch { if !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }
    /// How close the film is to going on: the next seconds in memory, and what the player already has of them.
    @MainActor private func gather(_ size: Int64) {
        gauge(size)
        guard net.waiting || net.travelling, !net.pinned else { return }; let t = target ?? time; var ahead = 0.0, f = 0.0
        for v in (partner ?? player).currentItem?.loadedTimeRanges ?? [] { let r = v.timeRangeValue, a = r.start.seconds, b = r.end.seconds; if a <= t + 0.5, b > t { ahead = max(ahead, min(1, (b - t) / 4)) } }
        if size > 0, let s = stream { let a = net.byte(t, size), b = max(a + 1, net.byte(t + 8, size)), here = Double(s.have([a, b]).first ?? 0); f = here * 0.7 + ahead * 0.3 } else { f = ahead }
        f = min(0.94, f); if f > net.fill { net.fill = f }
    }
    /// Apple's player accepts some films it can't draw, and then plays their sound over a black picture. Those go through the engine, which labels them the way it wants.
    /// Films in Dolby's own colours often say they are ordinary ones, and would be shown green and purple. `label` puts that right on the way to the player. The second value says whether the picture is in those colours.
    static func readable(_ u: URL, _ label: ((Int64) -> Void)? = nil) async -> (AVURLAsset, Bool)? {
        var u = u, dolby = false; if let label, u.pathExtension.lowercased() != "m3u8", let (at, right) = await Dolby.pure(u) { dolby = true; if !right { label(at); u = URL(string: u.absoluteString + "?dolby") ?? u } }
        let a = AVURLAsset(url: u); guard u.pathExtension.lowercased() != "m3u8", let v = try? await a.loadTracks(withMediaType: .video) else { return (a, dolby) }
        for t in v { if (try? await t.load(.isDecodable)) == false { return nil } }; return (a, dolby)
    }
    /// A file on this Mac, if Apple's player can show its picture and play its sound.
    private static func own(_ path: String) async -> AVURLAsset? {
        let a = AVURLAsset(url: URL(fileURLWithPath: path)); guard (try? await a.load(.isPlayable)) == true, let v = try? await a.loadTracks(withMediaType: .video), let s = try? await a.loadTracks(withMediaType: .audio), !v.isEmpty || !s.isEmpty else { return nil }
        for t in v { if (try? await t.load(.isDecodable)) != true { return nil } }
        var heard = s.isEmpty; for t in s where !heard { heard = (try? await t.load(.isDecodable)) == true }; return heard ? a : nil
    }
    /// Corrects the film's label where it passes through this app, a torrent or a link that is kept.
    private var labeller: ((Int64) -> Void)? { if let s = stream { return { s.label($0) } }; if let k = cellar { return { k.label($0) } }; return nil }
    /// The picture is in Dolby's own colours.
    private(set) var pure = false
    @MainActor private func prepare(_ source: String, _ autoplay: Bool) async throws {
        try Task.checkCancellation(); pure = false; far = source.hasPrefix("http") && stream == nil
        Tape.shared.warm()   // the Mac's sound output is awake before the player needs it, otherwise the player holds up the whole app while it wakes
        if source.hasPrefix("http"), let u = URL(string: source), ["mp4", "m4v", "mov", "m3u8"].contains(u.pathExtension.lowercased()), let (asset, raw) = await Self.readable(u, labeller) {   // Apple's player reads these directly
            try Task.checkCancellation(); let item = AVPlayerItem(asset: asset); item.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; direct = true; pure = raw; Swell.shared.film(item); Task { @MainActor in await offer(item) }
            watch = item.observe(\.status) { [weak self] i, _ in DispatchQueue.main.async { if i.status == .readyToPlay { self?.ready = true; self?.duration = i.duration.isNumeric ? i.duration.seconds : 0; self?.measure(i, asset.url) }; if i.status == .failed { self?.fail(i.error?.localizedDescription ?? "Playback failed.") } } }
            player.replaceCurrentItem(with: item); if begin > 5 { time = begin; await item.seek(to: CMTime(seconds: begin - 2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }; if autoplay { gatherFirst(item) }; pump(); return
        }
        if source.hasPrefix("/"), !Media.matroska(source), let a = await Self.own(source) {   // a file of your own that the Mac reads by itself
            try Task.checkCancellation(); let item = AVPlayerItem(asset: a); item.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; direct = true; Swell.shared.film(item); Task { @MainActor in await offer(item) }
            watch = item.observe(\.status) { [weak self] i, _ in DispatchQueue.main.async { if i.status == .readyToPlay { self?.ready = true; self?.duration = i.duration.isNumeric ? i.duration.seconds : 0; self?.measure(i, a.url) }; if i.status == .failed { self?.fail(i.error?.localizedDescription ?? "Playback failed.") } } }
            player.replaceCurrentItem(with: item); if begin > 5 { time = begin; await item.seek(to: CMTime(seconds: begin - 2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }; if autoplay { gatherFirst(item) }; pump(); return
        }
        let m = try await Media.open(source); let e = Engine(m, limit: stream == nil ? 160 << 20 : 48 << 20); try Task.checkCancellation(); engine = e; pure = m.dolbyVision == 5; listen(e); offer(m)
        let at = begin > 5 && begin < m.duration - 30 ? begin - 2 : 0; if at > 0 { time = at; if let s = stream { net.marks = m.marks; net.duration = m.duration; s.jump(net.byte(at, s.status.size)) } }
        let url = try await e.start(at: at); try Task.checkCancellation()
        if stream == nil { loaded = max(loaded, 0.7) }; duration = m.duration; net.marks = m.marks; net.duration = m.duration; reel(m, e, source); fit(CGSize(width: m.width, height: m.height))
        label(m, e)
        Tape.shared.warm(); let item = AVPlayerItem(url: url); item.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; item.preferredForwardBufferDuration = 4   // `pump` asks for more as soon as it runs
        watch = item.observe(\.status) { [weak self] i, _ in DispatchQueue.main.async { if i.status == .readyToPlay { self?.ready = true }; if i.status == .failed { self?.fail(i.error?.localizedDescription ?? "Playback failed.") } } }
        player.replaceCurrentItem(with: item); if autoplay { gatherFirst(item) }; pump()
    }
    /// How many seconds of the film are here without a gap, counted from now: in the player, and for a torrent also in memory and on the disk.
    @MainActor private func stock(_ most: Double) -> Double {
        let t = clock, got = reserve(t); guard let s = stream, got < most else { return got }; let size = s.status.size, n = Int((most - got).rounded(.up)); guard size > 0, n > 0 else { return got }
        let b = (0...n).map { net.byte(min(duration, t + got + Double($0)), size) }; var edge = b; for i in 1..<edge.count where edge[i] <= edge[i - 1] { edge[i] = edge[i - 1] + 1 }
        return got + Double(s.have(edge).prefix { $0 > 0.995 }.count)
    }
    /// The film begins when its next ten seconds are here, never with less. When it arrives more slowly than it plays, it gathers as much more as the line is too slow, up to half a minute.
    @MainActor private func gatherFirst(_ item: AVPlayerItem) {
        holding = true; playing = true; item.preferredForwardBufferDuration = stream == nil ? 12 : 6; let mine = turn, from = Date(); var first: (Date, Double)?
        Task { @MainActor [weak self] in
            func here() -> Bool { guard let self else { return false }; return self.turn == mine && self.visible && !self.leaving && self.error == nil && self.player.currentItem === item && self.playing && self.player.timeControlStatus == .paused }
            while here(), let self { try? await Task.sleep(for: .milliseconds(40)); guard here() else { break }; guard self.ready, item.status == .readyToPlay, self.duration > 0 else { continue }
                let left = max(0.5, self.duration - self.clock - 1), have = self.stock(min(left, 32)); if first == nil { first = (Date(), have) }; let s = -first!.0.timeIntervalSinceNow, pace = s > 1.5 ? (have - first!.1) / s : 1.2   // seconds of film for every second of waiting
                let need = min(left, pace >= 1.15 || have >= 31 ? 10 : min(30, 10 + 40 * (1.15 - max(0, pace)))), swift = self.reserve(self.clock)
                if have >= need - 0.05 || have >= min(left, 10) && -from.timeIntervalSinceNow > 40, swift >= min(left, 2) { if Self.trace { print(String(format: "HOLD goes after %.2f s with %.1f s here (%.1f in the player), pace %.2f", -from.timeIntervalSinceNow, have, swift, pace)) }; break }
                if s > 0.8 { self.loaded = max(self.loaded, 0.6 + 0.38 * min(1, have / need)); let wait = pace > 0.05 && s > 3 ? (need - have) / pace : -1, w = have > need * 0.7 ? "Almost ready" : "Loading your \(self.thing)"; self.why.left = wait >= 0 ? wait : nil; if self.progress != w, s > 2 || self.progress.isEmpty { self.progress = w } }
            }
            guard let self, self.turn == mine, self.player.currentItem === item, !self.leaving else { return }; let go = here(); self.holding = false; if go { self.enter(); self.player.playImmediately(atRate: 1) }
        }
    }
    /// What the small glass at the top shows when the film stops by itself: the seconds it wants before it goes on, and how many of them are here, also those that are only on their way through the engine.
    @MainActor let better = Better(), room = Cardroom(), why = Why(); private(set) var left0 = 0.0   // left0: where the film stood when another version took over
    @MainActor let cushion = Cushion(); private var needs = 4.0
    private var fetchedAt: (Date, Int64)?, journey = -1
    /// Where the film is, or is on its way to.
    var place: Double { target ?? clock }
    /// How fast the film comes in, for the glass under the pointer.
    @MainActor private func overhear(_ size: Int64) { let now = Date(); if let f = fetchedAt, now.timeIntervalSince(f.0) < 0.45 { return }; var speed = 0.0
        if let s = stream { speed = Double(s.status.speed); fetchedAt = (now, 0) } else if let k = cellar { let x = k.stats.fetched; if let f = fetchedAt, x >= f.1 { speed = Double(x - f.1) / now.timeIntervalSince(f.0) }; fetchedAt = (now, x) } else { return }
        let whole = size > 0 ? Double(size) : last?.kin?.bytes ?? 0; cushion.hears(speed, need: duration > 60 ? whole / duration : 0, peers: stream.map { Int($0.status.peers) }) }
    @MainActor private func gauge(_ size: Int64) {
        overhear(size)
        // On the way to a place that still has to load: a short journey explains itself, a long one says what it waits for
        if ready, !leaving, !homing, error == nil, !nipping, !scrubbing, !swapping, !reopening, !show.on, seeking && resume || crossing != nil { if journey != turn { journey = turn; cushion.moot() }
            let a = crossing, s = a == nil ? stream : a?.stream, t = a?.at ?? target ?? clock, need = max(1, min(4, duration - t - 1)); var have = 0.0
            if let s, a == nil { let z = s.status.size; if z > 0 { let f = net.byte(t, z); have = need * Double(s.have([f, max(f + 1, net.byte(t + need, z))]).first ?? 0) } }
            else if let s, let l = a?.long, l > 0 { let z = Double(s.status.size), f = Int64(t / l * z); have = need * Double(s.have([f, max(f + 1, Int64((t + need) / l * z))]).first ?? 0) }
            else { have = ((partner ?? player).currentItem?.loadedTimeRanges ?? []).map(\.timeRangeValue).first { $0.start.seconds <= t + 0.5 && $0.end.seconds > t }.map { min(need, $0.end.seconds - t) } ?? 0 }
            return cushion.lacks(need, have, crowd: s != nil, far: true) }
        guard ready, !leaving, !homing, error == nil, !seeking, !nipping, !scrubbing, !swapping, !reopening, !show.on, crossing == nil, resting == nil else { return cushion.moot() }
        switch player.timeControlStatus { case .playing: cushion.runs(clock); case .paused: cushion.moot()
        default: let t = clock, need = max(1, min(needs, duration - t - 1)), got = min(need, reserve(t)); var have = got
            if size > 0, let s = stream, got < need { let a = net.byte(t + got, size), b = max(a + 1, net.byte(t + need, size)); have += (need - got) * Double(s.have([a, b]).first ?? 0) }
            cushion.lacks(need, have, crowd: stream != nil) }
    }
    private var pumping: Task<Void, Never>?
    /// On a line that is a little too slow, Apple's player would wait until it believes it can get through the whole film, which may be never. A few seconds are enough to begin. When it has run dry on the way, it waits for a bigger cushion each time, so it doesn't stop and go.
    @MainActor private func pump() { pumping?.cancel(); let name = title; pumping = Task { @MainActor [weak self] in var ran = false, dry = 0, first = true, shove = Date(); while true { try? await Task.sleep(for: .milliseconds(200)); guard let self, !Task.isCancelled, self.visible, !self.leaving, self.title == name else { return }; guard let i = self.player.currentItem, !self.seeking, !self.nipping else { continue }
        switch self.player.timeControlStatus { case .playing: ran = true; if first, self.player.currentTime().seconds > 0.2 { first = false; if let e = self.engine { i.preferredForwardBufferDuration = self.ahead(e) } }; case .waitingToPlayAtSpecifiedRate: if ran { ran = false; dry += 1 }; let t = self.player.currentTime().seconds, left = max(0.5, self.duration - t - 1), ahead = i.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= t + 0.3 && $0.end.seconds > t }.map { $0.end.seconds - t } ?? 0
            self.needs = min(left, dry == 0 ? 4 : min(20, 5 + 4 * Double(dry))); if Self.trace, first, -shove.timeIntervalSinceNow > 3 { print(String(format: "PUMP waits: status %d, %.1f s here, why %@", i.status.rawValue, ahead, self.player.reasonForWaitingToPlay?.rawValue ?? "-")) }; if i.status == .unknown, first, self.engine.map({ $0.has(self.begin > 5 ? self.begin - 2 : 0) }) ?? (-shove.timeIntervalSinceNow > 4) { shove = Date(); self.player.playImmediately(atRate: 1) }
            if i.status == .readyToPlay, ahead >= self.needs { if Self.trace { print(String(format: "PUMP starts with %.1f s here, dry %d times", ahead, dry)) }; self.player.playImmediately(atRate: 1) }
        default: break } } } }
    /// What it is made of, in words.
    private func label(_ m: Media, _ e: Engine) {
        objects = e.atmosObjects
        sound = e.atmosObjects > 0 ? "Dolby Atmos" : m.channels > 2 ? "\(m.channels == 8 ? "7.1" : "5.1") Surround" : "Stereo"
        picture = [m.width > 2600 ? "4K" : m.width > 1500 ? "HD" : "", m.dolbyVision == 5 ? "Dolby Vision" : m.range == "PQ" ? "HDR10" : m.range == "HLG" ? "HLG" : ""].filter { !$0.isEmpty }.joined(separator: "|")
    }
    private func measure(_ i: AVPlayerItem, _ u: URL, fits: Bool = true) { MainActor.assumeIsolated { let z = i.presentationSize; guard z.width > 0, z.height > 0, !leaving else { return }; net.aspect = z.width / z.height; net.duration = duration; let length = duration
            if pure { keep(nil) } else if let s = stream { let size = Double(s.status.size); keep(Reel.apple(URL(string: s.url.replacingOccurrences(of: "/video.", with: "/peek/video."))!, duration: length) { [spare] t in spare.on || s.have1(Int64(size * t / length)) }) } else { keep(Reel.apple(u, duration: length)) }; if fits { fit(z) }; describe(i, z) } }
    /// The window takes the film's shape once the words are gone, so nothing on screen is stretched.
    @MainActor private func fit(_ z: CGSize) { let item = title, wait = show.on && !progress.isEmpty && !show.opened; Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(360)) }; if visible, !leaving, title == item { shape?(z) } } }
    /// Formats of a file that Apple's player reads by itself.
    @MainActor private func describe(_ i: AVPlayerItem, _ z: CGSize) { Task { @MainActor in
            let hdr = ((try? await i.asset.loadTracks(withMediaCharacteristic: .containsHDRVideo)) ?? []).isEmpty == false; var n = 0
            if let t = try? await i.asset.loadTracks(withMediaType: .audio).first, let f = try? await t.load(.formatDescriptions).first { n = Int(CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee.mChannelsPerFrame ?? 0) }
            guard player.currentItem === i, !leaving else { return }; picture = [z.width > 2600 ? "4K" : z.width > 1500 ? "HD" : "", pure ? "Dolby Vision" : hdr ? "HDR" : ""].filter { !$0.isEmpty }.joined(separator: "|"); if n > 0 { sound = n > 6 ? "7.1 Surround" : n > 2 ? "5.1 Surround" : n == 1 ? "Mono" : "Stereo" } } }
    /// Pictures for the timeline. For torrents they come only from what is in memory, or is fetched while the film has plenty in reserve.
    @MainActor private func reel(_ m: Media, _ e: Engine, _ source: String) {
        net.aspect = Double(max(m.width, 1)) / Double(max(m.height, 1)); let far = source.hasPrefix("http")
        if !Media.matroska(source) { keep(nil) } else if let s = stream { keep(.mkv(m, head: e.head, instant: false, delay: 0) { s.read($0, $1) }) } else { keep(.mkv(m, head: e.head, instant: !far, delay: far ? 0.09 : 0, read: MKVCues.plain(source))) }
    }
    @MainActor private func keep(_ r: Reel?) { net.reel?.stop(); net.reel = r; net.clock = { [weak self] in self?.clock ?? 0 }; net.stalled = { [weak self] in MainActor.assumeIsolated { self?.dry() } }; let full = net.aspect; r?.bars = { [weak self] v in MainActor.assumeIsolated { guard let self, self.net.reel === r, !self.leaving else { return }; self.crop = v; self.net.aspect = full / (1 - 2 * v); self.shape?(CGSize(width: full, height: 1 - 2 * v)) } }; if guess > 0 { r?.presume(guess) }; if stream == nil { r?.survey() }; r?.arrived = { [weak self] in MainActor.assumeIsolated { guard let self else { return }; self.net.look(at: self.net.aim ?? self.time) } } }
    private var guess = 0.0   // the next episode most likely has the same black bars
    private var turns = 0; private let spare = Switch()
    private final class Switch { private let l = NSLock(); private var v = false; var on: Bool { get { l.withLock { v } } set { l.withLock { v = newValue } } } }   // the film can spare some bandwidth right now
    /// Runs with the download meter: saves passing pictures, and fetches the one under a resting pointer if that can't disturb the film.
    @MainActor private func glance(_ s: Torrent, _ size: Int64) {
        guard ready, let r = net.reel else { return }; turns += 1
        let mkv = net.marks.count > 1
        if turns % 16 == 4, mkv { let marks = net.marks, step = r.step; r.gather { t in s.have1(Int64(marks[Reel.near(marks, (t / step).rounded() * step)].1)) } }
        guard let t = net.aim, !scrubbing, r.picture(at: t, exact: true) == nil else { spare.on = false; return }; spare.on = calm; if !mkv { r.want(t) }
    }
    private var glimpse: Task<Void, Never>?, glimpsing = -1.0
    /// The film has enough in reserve to share the connection for a moment.
    @MainActor private var calm: Bool { let now = CMTime(seconds: clock, preferredTimescale: 600), ahead = player.currentItem?.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(now) }.map { $0.end.seconds - now.seconds } ?? 0; return !seeking && !net.waiting && (scrubbing || ahead > (playing ? 8 : 4)) }
    /// Fetches the picture under the pointer the same way a jump does: exactly its bytes, before anything else, and shown the moment the last one is here. Then its neighbours, because the pointer usually goes there next.
    @MainActor private func glimpse(_ t: Double, going way: Double) {
        guard let s = stream, let r = net.reel, net.marks.count > 1 else { return }; let at = r.moment(t); guard at != glimpsing else { return }; glimpse?.cancel(); glimpsing = at
        glimpse = Task { @MainActor [weak self] in
            defer { if !Task.isCancelled { s.hint(-1); self?.glimpsing = -1 } }; try? await Task.sleep(for: .milliseconds(50))
            for (k, place) in [at, at + way * r.step, at + 2 * way * r.step, at - way * r.step].enumerated() where place >= 0 {
                let from = Date(); while let self, !Task.isCancelled, self.net.aim != nil, r.picture(at: place, exact: true) == nil, -from.timeIntervalSinceNow < (k == 0 ? 8 : 2) {
                    if self.calm { s.hint(Int64(self.net.marks[Reel.near(self.net.marks, place)].1), Int64(r.size(at: place) + 32 << 10)) } else { s.hint(-1) }
                    if Self.trace { let m = self.net.marks[Reel.near(self.net.marks, place)].1; print(String(format: "glimpse %d at %.0f: %.0f ms, calm %@, needs %d KB, here %d KB, %@", k, place, -from.timeIntervalSinceNow * 1000, self.calm ? "yes" : "no", r.size(at: place) >> 10, (s.read(m, r.size(at: place))?.count ?? 0) >> 10, self.net.rate)) }
                    r.want(place); try? await Task.sleep(for: .milliseconds(30)) }
                guard let self, !Task.isCancelled, self.net.aim != nil, !self.scrubbing else { return } }
        }
    }
    @MainActor func close(quit: Bool = false) {
        Inset.shared.end(); better.clear(); drop(); Swell.shared.end(); load?.cancel(); meter?.cancel(); player.pause(); player.replaceCurrentItem(with: nil); watch = nil; engine?.stop(wait: quit); engine = nil; stream?.close(); stream = nil; cellar = nil
        unnip(); glimpse?.cancel(); glimpsing = -1; voice?.cancel(); voice = nil; resting?.cancel(); resting = nil; base = nil;  Tape.shared.free(0.15); reopening = false; Tape.shared.drop(wind); wind = nil; gone?.finish(); gone = nil; MainActor.assumeIsolated { Diary.shared.end() }; last = nil; next = nil; soon = nil; small = ""; begin = 0; fader.reset(); turn += 1; net.reset(); MainActor.assumeIsolated { cushion.reset() }; visible = false; onStage = false; ready = false; holding = false; error = nil; time = 0; duration = 0; sound = ""; picture = ""; objects = 0; tray = .none; audios = []; texts = []; found = []; audio = nil; text = nil; looking = false; problem = ""; direct = false; asked = false; swapping = false; groups = [:]; fetch?.cancel(); captions.clear(); captions.shift = 0; progress = ""; detail = ""; loaded = 0; past = nil; left = nil; forget?.cancel(); crop = 0; target = nil; seeking = false; resume = false; player.automaticallyWaitsToMinimizeStalling = true
    }
    @MainActor func explain(_ s: String, title: String) { close(); visible = true; self.title = title; error = s; Task { @MainActor in try? await Task.sleep(for: .milliseconds(30)); withAnimation(Motion.travel) { onStage = true } } }
    /// Travels back up first, then releases the video.
    /// The film is in front, not in the small window.
    var front: Bool { visible && MainActor.assumeIsolated { !Inset.shared.on } }
    /// Into the small window: what you were looking at before comes back, and the film runs on.
    @MainActor func shrink() { tray = .none; controls = false; show.end(); shape?(nil); withAnimation(Motion.travel) { onStage = false }; objectWillChange.send() }
    @MainActor func enlarge() { guard visible else { return }; show.dark = home?() == true; withAnimation(Motion.travel) { onStage = true }; if net.aspect > 0 { fit(CGSize(width: net.aspect * 1000, height: 1000)) }; wake() }
    /// Back before the film has begun: it goes on loading, and the glass at the top has it from now on.
    @MainActor private func entrust() { if !leaving, poised, error == nil, let l = last, Later.shared.back(l, stream) { stream = nil; return }; guard !leaving, !poised, error == nil, let l = last, let w = Diary.shared.who, l.hash != nil || l.url?.hasPrefix("http") == true else { return }; let s = stream; stream = nil; Later.shared.add(l, w.title, w.episode, labels: l.kin.map { [$0.resolution, $0.look, $0.sound].filter { !$0.isEmpty } } ?? [], bytes: l.kin?.bytes ?? 0, torrent: s) }
    @MainActor func leave(plain: Bool = false) { guard !homing else { return }; if !plain { entrust() }; let way = !plain && !leaving && homeward(); if !Self.quiet, last != nil { Last.forget() }; Diary.shared.end(); last = nil; soon = nil; leaving = true; Tape.shared.free(0.3); gaveUp = nil; resume = false; load?.cancel(); resting?.cancel(); resting = nil; if way { return }; upward() }
    /// The page comes back as one with the camera.
    @MainActor private func upward() { shape?(nil); hush(0.16); Task { @MainActor in try? await Task.sleep(for: .milliseconds(170)); if leaving { player.pause() } }
        if show.on { show.reverse(); Task { @MainActor in try? await Task.sleep(for: .milliseconds(700)); guard leaving else { return }; onStage = false; show.end(); close() }; return }
        show.dark = false; withAnimation(Motion.travel) { onStage = false }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(750)); if !onStage { close() } } }
    var home: (() -> Bool)?   // there is a page to go back to
    private(set) var homing = false
    /// The way back, a moment of its own. The film goes on running while it falls out of focus and its sound sinks. Deep in the blur the page takes its place, a light comes out of the distance towards you, and the page stands there sharp. Only then its words and buttons come up. False where there is nothing to go back to like this.
    @MainActor private func homeward() -> Bool {
        guard !Motion.calm, ready, error == nil, visible, onStage, !seeking, !net.lit, !reopening, !show.on, Lamp.shared.scene != nil, player.currentItem != nil, home?() == true else { return false }
        homing = true; controls = false; tray = .none; voice?.cancel(); voice = nil; fader.sink(over: 1.2); let mine = turn, from = Date(), t = clock; func here() -> Bool { turn == mine && visible }
        Task { @MainActor in defer { homing = false }; async let heard = taste(max(0, t - 5), t); _ = Preview.shared.freeze(); show.home(); let old = await see(); while show.picture == nil, -from.timeIntervalSinceNow < 0.5 { try? await Task.sleep(for: .milliseconds(5)) }
            var new: Vista?; if here(), old != nil, let i = show.picture?() { let c = Self.fitted(i, net.aspect); new = await Task.detached(priority: .userInitiated) { Lamp.shared.make(CIImage(cgImage: c), exact: true) }.value }; let own = await heard
            guard here() else { return }; var lit = false; if let old, let new { net.back = true; net.met = true; net.landed = false; net.start = false; net.hop = false; net.turned = 0; net.focus = 0; net.left = old; net.ahead = new; if !player.isMuted || Tape.test { Swell.shared.begin(home: true, film: own) }; net.recall = true
                let l = Date(); while !net.lit, here(), -l.timeIntervalSinceNow < 0.4 { try? await Task.sleep(for: .milliseconds(4)) }; lit = net.lit }
            guard here() else { return }; guard lit else { Swell.shared.end(); net.recall = false; show.end(); return upward() }
            if Self.trace { print(String(format: "HOME lens after %.2f s", -from.timeIntervalSinceNow)) }; try? await Task.sleep(for: .milliseconds(50)); net.recall = false; let w = Date(), barred = show.barred?() ?? true
            while here(), net.turned < 0.999 || net.focus > 0.02, -w.timeIntervalSinceNow < 10 { if net.turned > 0.5, !show.edges, barred { withAnimation(Motion.travel) { show.edges = true } }; if net.turned > 0.98, player.rate > 0 { player.pause() }; try? await Task.sleep(for: .milliseconds(8)) }
            guard here() else { return }; if Self.trace { print(String(format: "HOME page stands after %.2f s", -from.timeIntervalSinceNow)) }; Swell.shared.end(); player.pause(); show.given = false; try? await Task.sleep(for: .milliseconds(34)); net.landed = true; net.untap(); shape?(nil); show.reverse()
            try? await Task.sleep(for: .milliseconds(700)); guard here(), leaving else { return }; onStage = false; show.end(); close() }
        return true
    }
    private static func fitted(_ i: CGImage, _ a: Double) -> CGImage { let w = Double(i.width), h = Double(i.height); guard abs(w / h / a - 1) > 0.005 else { return i }; let cw = min(w, h * a), ch = min(h, w / a); return i.cropping(to: CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)) ?? i }   // only what the film covers
    /// A few seconds of the film's own sound, out of memory. Empty when it isn't there: nothing waits for it.
    private func taste(_ a: Double, _ b: Double, of other: Engine? = nil) async -> [([Float], [Float], Double)] {
        guard let e = other ?? engine else { return [] }; final class Once { let l = NSLock(); var c: CheckedContinuation<[([Float], [Float], Double)], Never>?; func give(_ x: [([Float], [Float], Double)]) { l.withLock { c?.resume(returning: x); c = nil } } }; let o = Once()
        return await withCheckedContinuation { c in o.c = c; DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) { o.give([]) }
            e.sound(from: a, to: b, wait: false) { d in DispatchQueue.global(qos: .userInteractive).async { guard let ear = Ear(e.ears) else { return o.give([]) }; var l: [Float] = [], r = l; for x in d { guard let (_, p) = ear.hear(x, from: a, to: b), let c = p.floatChannelData else { continue }; let n = Int(p.frameLength), wide = p.format.channelCount >= 6; for i in 0..<n { let m = wide ? (c[2][i] * 0.2) : 0; l.append(c[0][i] + m + (wide ? c[4][i] * 0.7071 : 0)); r.append(c[min(1, Int(p.format.channelCount) - 1)][i] + m + (wide ? c[5][i] * 0.7071 : 0)) } }; o.give(l.isEmpty ? [] : [(l, r, 48000)]) } } }
    }
    /// Shows the controls, then hides them once the mouse rests.
    func wake() {
        if !controls { controls = true }; hide?.cancel(); MainActor.assumeIsolated { if ready, !leaving, let i = player.currentItem, i.presentationSize.width > 0 { if engine != nil { Tape.shared.warm() }; net.near = true; net.tap(i, wide: wide, dolby: pure) } }
        hide = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5)); guard let self, !Task.isCancelled, self.visible, !self.scrubbing, self.tray == .none, self.net.aim == nil, self.past == nil else { return }   // never hide what is in use
            self.controls = false; self.net.near = false; if !self.seeking, !self.net.waiting, !self.net.lit { self.net.ease() }; if self.playing { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }
    private var peek: Task<Void, Never>?
    /// Pointing shows the lens. Dragging also starts fetching that spot before the button is released.
    @MainActor func aim(at t: Double, dragging: Bool) {
        guard ready else { return }; let t = min(max(0, t), max(0, duration - 1)); let way = t >= (net.aim ?? 0) ? 1.0 : -1; net.aim = t; spare.on = calm; if let i = player.currentItem { Self.timed("tap") { net.tap(i, wide: wide, dolby: pure) } }; if !controls { controls = true }; net.reel?.want(t); net.look(at: t); if net.reel?.picture(at: t, exact: true) == nil { glimpse(t, going: way) }; guard dragging else { return }
        if !scrubbing { left = target ?? time }; scrubbing = true; time = t; peek?.cancel(); peek = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(140)); while let self, !Task.isCancelled, self.net.aim != nil, self.glimpsing >= 0, self.net.reel?.picture(at: t, exact: true) == nil { try? await Task.sleep(for: .milliseconds(30)) }; guard let self, !Task.isCancelled, let s = self.stream else { return }; s.hint(self.net.byte(t, s.status.size)) }
    }
    @MainActor func aimEnded() { if !scrubbing { net.aim = nil; glimpse?.cancel(); glimpsing = -1; if !seeking { stream?.hint(-1) }; if !seeking, !net.waiting { net.ease() }; wake() } }
    @Published private(set) var backs = 0; @Published private(set) var ons = 0   // the arrows turn once for every jump, from the keyboard too
    func skip(_ s: Double) { guard crossing == nil else { return }; if s < 0 { backs += 1 } else { ons += 1 }; let t = (target ?? (ready && !scrubbing ? clock : time)) + s; let held = -pressed.timeIntervalSinceNow < 0.09; if MainActor.assumeIsolated({ Self.timed("nip") { nip(to: t) } }) { return }
        later?.cancel(); pressed = Date(); guard held, seeking else { return seek(to: t) }; let n = min(max(0, t), max(0, duration - 1)); time = n; target = n; later = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(110)); if !Task.isCancelled { self?.seek(to: n) } } }   // a held key adds up, and only the last place is fetched
    func scrub(_ on: Bool) { scrubbing = on; if !on { glimpse?.cancel(); glimpsing = -1; peek?.cancel(); if let l = left, abs(l - time) > 5 { remember(l) }; left = nil; seek(to: near(time)) } }
    /// On the timeline one point is several seconds. Within those, this picks the moment that can start soonest.
    private func near(_ t: Double) -> Double {
        guard let e = engine, let s = stream, !direct, !e.has(t) else { return t }; return Self.timed("near") { MainActor.assumeIsolated { let size = s.status.size, speed = Double(max(net.speed, 1 << 20)); return e.landing(t) { Double(s.lead(net.byte($0, size))) / speed }.map { $0 + 0.01 } ?? t } }
    }
    private var left: Double?, forget: Task<Void, Never>?
    /// Where you were before clicking elsewhere in the timeline. Offered for a few seconds.
    @Published var past: Double?; private(set) var pastFace = 0.0
    private func remember(_ t: Double) {
        pastFace = t; withAnimation(Motion.small) { past = t }; forget?.cancel()
        forget = Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(8)); guard !Task.isCancelled, let self else { return }; withAnimation(Motion.small) { self.past = nil }; self.wake() }
    }
    func goBack() { guard let t = past else { return }; forget?.cancel(); withAnimation(Motion.small) { past = nil }; seek(to: t); wake() }
    /// Tests ask which moment of the film is really decoded and up for display.
    private var probe: (AVPlayerItem, AVPlayerItemVideoOutput)?, probed = -1.0
    var shownAt: Double { guard let i = player.currentItem else { return -1 }; if probe?.0 !== i { let o = AVPlayerItemVideoOutput(pixelBufferAttributes: nil); i.add(o); probe = (i, o) }; var at = CMTime.invalid; if let o = probe?.1, o.copyPixelBuffer(forItemTime: CMTime(seconds: clock, preferredTimescale: 60000), itemTimeForDisplay: &at) != nil, at.isNumeric { probed = at.seconds }; return probed }
    private(set) var turn = 0; private var aimedAt: Double?, base: (AVPlayerItem, CMTimebase)?
    /// The film's clock, read without waiting. Asking the player itself can take up to half a second while it changes speed or place, and the screen would stand still for as long.
    var clock: Double { if let i = player.currentItem { if base?.0 !== i { base = i.timebase.map { (i, $0) } }; if let b = base { return CMTimebaseGetTime(b.1).seconds } }; return player.currentTime().seconds }
    var wide: Bool { picture.contains("HDR") || picture.contains("Dolby Vision") || picture.contains("HLG") }
    /// The pictures for the light: the very frame on screen now, then any small one from nearby, then the real frame ahead the moment it can be decoded.
    @MainActor private func travel(to t: Double, _ mine: Int, here: Bool, hop: Bool) {
        net.met = false; net.hop = hop; net.was = nil; net.will = nil; if !net.travelling { net.left = nil }; net.ahead = nil
        Task { @MainActor [weak self] in
            if here { try? await Task.sleep(for: .milliseconds(320)) }; guard let self, self.turn == mine, self.seeking else { return }   // what is already here needs no journey
            let lamp = Lamp.shared, reel = self.net.reel; if !self.net.travelling { self.net.left = await self.see() }; guard self.turn == mine, self.seeking else { if self.turn == mine, !self.net.waiting { self.net.ease() }; return }; self.net.travelling = true
            if let i = reel?.picture(at: t), !(self.wide && self.direct) { lamp.prepare(CIImage(cgImage: i), exact: false) { [weak self] v in if let self, self.turn == mine, self.net.ahead == nil { self.net.ahead = v } } }
            guard let full = reel?.full else { return }
            while self.turn == mine, self.seeking || self.net.waiting { let v = await Task.detached(priority: .userInitiated) { full(t).flatMap { lamp.make($0.0, exact: $0.1) } }.value; if let v { if self.turn == mine { self.net.ahead = v }; return }; try? await Task.sleep(for: .milliseconds(40)) } }
    }
    /// Takes the frame that is on screen, in the film's own range.
    private static let trace = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil
    @MainActor func see() async -> Vista? {
        if let i = carried { carried = nil; return await Task.detached(priority: .userInitiated) { Lamp.shared.make(i, exact: true) }.value }   // a short skip was still running out of memory
        guard let item = player.currentItem else { return nil }; let o = net.tap(item, wide: wide, dolby: pure)
        let began = Date(); while -began.timeIntervalSinceNow < (stream == nil ? 0.5 : 0.2) { if let b = o.copyPixelBuffer(forItemTime: CMTime(seconds: clock, preferredTimescale: 60000), itemTimeForDisplay: nil) { if Self.trace { print(String(format: "live frame after %.0f ms", -began.timeIntervalSinceNow * 1000)) }; return await Task.detached(priority: .userInitiated) { Lamp.shared.make(Dolby.picture( b), exact: true) }.value }; try? await Task.sleep(for: .milliseconds(8)) }
        let now = clock; guard let full = net.reel?.full else { return nil }; return await Task.detached(priority: .userInitiated) { full(now).flatMap { Lamp.shared.make($0.0, exact: true) } }.value
    }
    /// The film ran dry while playing: its own frame waits in the light.
    @MainActor private func dry() { guard !seeking else { return }; let mine = turn; net.left = nil; net.ahead = nil; net.hop = false; hush(0); swell(mine, soft: true, over: 0.5); Task { @MainActor [weak self] in let v = await self?.see(); if let self, self.turn == mine, self.net.waiting { self.net.left = v; if self.net.dry { if v != nil, !Motion.calm { self.net.lamp = true } } else { self.net.ahead = v } } } }

    // MARK: speed and sound that move with the picture
    private var handed = false   // the new scene is entirely the second player's job by now
    private var wind: Tape.Deck?   // the new scene's sound, waiting for its picture
    /// The film simply runs: nothing is on its way anywhere.
    @MainActor var steady: Bool { ready && !leaving && !homing && error == nil && !seeking && !nipping && !swapping && !reopening && crossing == nil && resting == nil && !show.on && player.timeControlStatus == .playing && player.rate == 1 }
    private(set) lazy var fader = Fader(player); private var gone: Fader?, voice: Task<Void, Never>?, resting: Task<Void, Never>?
    /// Only the volume moves, the film's sound itself is never touched.
    @MainActor var heard: Float { fader.heard }
    @MainActor private func hush(_ t: Double) { ramp(to: 0, t) }
    @MainActor private func ramp(to x: Float, _ t: Double) { voice?.cancel(); voice = nil; fader.glide(to: x, over: t) }
    /// The new scene wakes up: its sound comes from far away while the blur melts, and is all there once the picture is clear. With `soft` off it only rises.
    @MainActor private func swell(_ mine: Int, soft: Bool, over t: Double) {
        voice?.cancel(); voice = Task { @MainActor [weak self] in
            var was = self?.clock ?? 0, steps = 0; for _ in 0..<50000 { guard let self, !Task.isCancelled, self.turn == mine else { return }; let c = self.clock, d = c - was; was = c; if d > 0, d < 0.4 { steps += 1 }; if steps >= 2 || self.player.timeControlStatus == .paused && !self.playing { break };   // a film that only got its place in time isn't running yet: a slow one can load for half a minute
                if self.player.timeControlStatus == .paused { self.player.automaticallyWaitsToMinimizeStalling = true; self.player.play() }; try? await Task.sleep(for: .milliseconds(12)) }
            guard let start = self else { return }; if !soft || start.wind.map({ $0.reserve(start.clock) <= 0.75 }) ?? true { Tape.shared.free(Tape.mix) }; guard soft else {
                let s = Date(); while start.show.on, !start.leaving, start.net.turned < 0.4, -s.timeIntervalSinceNow < 7 { try? await Task.sleep(for: .milliseconds(12)); guard !Task.isCancelled, start.turn == mine else { return } }   // out of its page, the film is heard as soon as it is there to see
                start.ramp(to: 1, t); return start.assure(mine, after: t) }
            let f = start.fader; f.hold()
            if let k = start.wind, k.reserve(start.clock) > 0.75 { start.wind = nil; Tape.shared.play(k); let j = Date(); if Self.trace { print(String(format: "tape: new scene, %.1f s of sound", k.reserve(start.clock))) }   // its own sound comes into focus with the picture, and then the film's sound takes over without a seam
                while let self, !Task.isCancelled, self.turn == mine, -j.timeIntervalSinceNow < Tape.up + 0.02, -j.timeIntervalSinceNow < 0.1 || k.running { try? await Task.sleep(for: .milliseconds(8)) }
                guard let self, !Task.isCancelled, self.turn == mine else { return Tape.shared.drop(k) }; let c = Date(); while !Task.isCancelled, self.turn == mine { let x = Float(min(1, -c.timeIntervalSinceNow / Tape.over)); f.set(pow(x, 1 / 2.6)); if x >= 1 { break }; try? await Task.sleep(for: .milliseconds(8)) }
                guard !Task.isCancelled, self.turn == mine else { return }; f.set(1); self.voice = nil; return }
            let began = Date(), v0 = f.heard; var clear: Date?
            while true { guard let self, !Task.isCancelled, self.turn == mine else { return }; if self.player.timeControlStatus == .paused {   // it ran dry and macOS stopped it. It goes on by itself as soon as there is film again
                    self.player.automaticallyWaitsToMinimizeStalling = true; self.player.play(); self.net.hold(); try? await Task.sleep(for: .milliseconds(200)); for _ in 0..<3000 { guard !Task.isCancelled, self.turn == mine else { return }; if self.player.timeControlStatus == .playing { break }; try? await Task.sleep(for: .milliseconds(20)) }; clear = nil; continue }
                if clear == nil, !self.net.lit || -began.timeIntervalSinceNow > 1.5 { clear = Date() }
                let s = Float(-began.timeIntervalSinceNow), k = Float(min(1, -(clear ?? Date()).timeIntervalSinceNow / t)), e = k * k * (3 - 2 * k)
                let a = min(1, s / 1.1); f.set(max(v0, min(1, 0.62 * a * a * (3 - 2 * a) + 0.38 * e))); if k >= 1 { break }; try? await Task.sleep(for: .milliseconds(20)) }
            guard let self, !Task.isCancelled, self.turn == mine else { return }; f.set(1); self.voice = nil }
    }
    /// macOS can build its sound path anew while a film loads. So once the film runs, the volume is said again, by a difference nobody hears.
    @MainActor private func assure(_ mine: Int, after t: Double) { Task { @MainActor [weak self] in for k in 0..<3 { try? await Task.sleep(for: .seconds(k == 0 ? t + 0.3 : 1.5)); guard let self, self.turn == mine, !self.leaving, !self.nipping, self.resting == nil, self.voice == nil else { return }; self.fader.again() } } }
    /// The first sound of a film rises too.
    @MainActor private func enter() { recalled(); Room.shared.follow(self); Task.detached(priority: .utility) { _ = Halo.pipe }; if engine != nil { Tape.shared.warm() }; fader.set(0); swell(turn, soft: false, over: 1.4) }
    @MainActor func toggle() { guard !leaving else { return }
        if nipping { resume.toggle(); playing = resume; if resume { start(at: target ?? time, on: true) } else { relay?.freeze(); target = relay?.now(); player.pause(); Tape.shared.hand(deck, over: 0.12) }; return }
        if seeking { resume.toggle(); playing = resume; if !resume { player.pause(); Tape.shared.free(0.25) }; return }
        if let r = resting { r.cancel(); resting = nil; playing = true; return ramp(to: 1, 0.15) }
        if player.timeControlStatus == .paused { fader.set(0); player.play(); ramp(to: 1, 0.4) }
        else { hush(0.24); playing = false; resting = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(250)); guard let self, !Task.isCancelled else { return }; self.resting = nil; self.player.pause() } } }
    /// How many seconds of film are here from this moment on.
    private func reserve(_ t: Double) -> Double { (partner ?? player).currentItem?.loadedTimeRanges.map(\.timeRangeValue).first { $0.start.seconds <= t + 0.05 && $0.end.seconds > t }.map { $0.end.seconds - t } ?? 0 }
    /// Enough to start: little when the film arrives faster than it plays, more when it doesn't.
    private func enough(_ t: Double) -> Bool { let r = reserve(t); return r >= min(stream == nil ? 1.2 : swift ? 0.4 : 3, max(0, duration - t - 0.6)) && r > 0 }
    private func loaded(_ t: Double) -> Bool { (player.currentItem?.loadedTimeRanges ?? []).contains { let r = $0.timeRangeValue; return r.start.seconds <= t + 0.02 && r.end.seconds >= min(t + 0.5, duration - 0.6) } }
    /// The film arrives faster than it plays, so there is no reason to wait for a reserve.
    private var swift: Bool { MainActor.assumeIsolated { guard let s = stream, duration > 0 else { return true }; return Double(net.speed) > Double(s.status.size) / duration * 1.1 } }
    // MARK: a few seconds left or right, at once
    private(set) var nipping = false; private var relay: Relay?, deck: Tape.Deck?, carried: CIImage?, pressed = Date.distantPast, began = Date.distantPast, later: Task<Void, Never>?, glass: (AVAsset, AVAssetImageGenerator)?
    /// Ten seconds inside what is in memory never wait for macOS, which needs a third of a second and more to get anywhere. Picture and sound run on out of memory from the key press, in the film's own time, and the film itself joins them underneath, exactly in step. False: not all of it is here, so it becomes a jump.
    @MainActor private func nip(to want: Double, sure: Bool = false) -> Bool {
        let want = max(0, want); guard ready, error == nil, visible, !leaving, !swapping, !scrubbing, partner == nil, nipping || !seeking, !net.waiting, !net.recall, want < duration - 4 else { return false }
        guard sure || engine.map({ !direct && $0.has(want) && $0.has(want + 3) }) ?? false || loaded(want) && loaded(want + 2) else { return false }
        if past != nil { forget?.cancel(); withAnimation(Motion.small) { past = nil } }
        let now = Date(), quick = now.timeIntervalSince(pressed) < 0.09; pressed = now; let on = nipping ? resume : resting == nil && player.timeControlStatus != .paused; seeking = true; target = want; time = want; if on { resume = true; playing = true }
        later?.cancel(); if !quick || now.timeIntervalSince(began) > 0.18 { start(at: want, on: on) } else { later = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(90)); guard let self, !Task.isCancelled, self.nipping else { return }; self.start(at: want, on: self.resume) } }   // while the key is held the pictures follow a little slower than the numbers
        return true
    }
    /// If the place lies far behind the last whole picture in the file, everything before it would have to be decoded first. Then it goes to the nearest whole one, never more than a second away.
    private func handy(_ t: Double) -> Double { guard let m = engine?.media.marks, m.count > 1 else { return t }; let k = m[Reel.near(m, t)].0; guard let b = m.last(where: { $0.0 <= t + 0.01 })?.0, t - b > 0.6, abs(k - t) <= 1 else { return t }; return k }
    @MainActor private func start(at want: Double, on: Bool) {
        guard let item = player.currentItem else { return }; let t = handy(want), again = nipping, j = Date(); began = j; turn += 1; let mine = turn; aimedAt = t; target = want
        if !again { MainActor.assumeIsolated { Room.shared.part() }; resting?.cancel(); resting = nil; voice?.cancel(); voice = nil; Tape.shared.drop(wind); wind = nil; gone?.glide(to: 0, over: 0.05); if on { fader.glide(to: 0, over: 0.03) }; if reopening { reopening = false } }
        let face = Self.timed("face") { relay?.frame() ?? net.at(item)?.copyPixelBuffer(forItemTime: CMTime(seconds: clock, preferredTimescale: 60000), itemTimeForDisplay: nil).map { Dolby.picture($0) } }, here = clock
        relay?.stop(); Tape.shared.hand(deck, over: 0.04); let r = Relay(t, runs: on); relay = r; net.relay = r; net.joined = false; net.hop = true; net.ahead = nil; nipping = true; captions.show(at: t)
        if let face { net.left = Self.timed("quick") { Lamp.shared.quick(face) } } else if !again { net.left = nil; once(here, item) { [weak self] i in if let self, self.turn == mine, self.net.ahead == nil { self.net.left = Lamp.shared.quick(i) } } }   // no picture at hand because nobody looked at the controls: it comes out of memory too
        net.blink = true; r.first = { i in let v = Lamp.shared.quick(i); DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { guard let self, self.turn == mine, self.nipping else { return }; self.net.ahead = v; if Self.trace { print(String(format: "skip: new picture ready after %.0f ms", -j.timeIntervalSinceNow * 1000)) } } } }; Self.timed("feed") { feed(r, item) }
        deck = nil; if on, let e = engine, e.has(t) { deck = Self.timed("carry") { Tape.shared.carry(e, at: t) { r.now() } } }
        Task { @MainActor [weak self] in
            if !again { if on { try? await Task.sleep(for: .milliseconds(30)) }; Self.timed("pause") { self?.player.pause() } } else { try? await Task.sleep(for: .milliseconds(110)) }   // several presses in a row: macOS only has to go to the last place
            if let self, self.direct { let w = Date(); while self.turn == mine, self.net.ahead == nil, -w.timeIntervalSinceNow < 0.12 { try? await Task.sleep(for: .milliseconds(3)) } }   // the picture and the player read from the same place, and get in each other's way
            guard let self, self.turn == mine, self.nipping, self.player.currentItem === item else { return }; let quickly = self.loaded(t) && self.loaded(t + 1.5), lead = !on ? 0 : CACurrentMediaTime() - r.host + (self.direct ? 0.26 : quickly ? again ? 0.62 : 0.5 : 1.15)
            self.player.automaticallyWaitsToMinimizeStalling = false; if Self.trace { print(String(format: "skip: film sent to %.2f after %.0f ms, loaded %@", t + lead, -j.timeIntervalSinceNow * 1000, quickly ? "yes" : "no")) }
            Self.timed("seek") { item.seek(to: CMTime(seconds: t + lead, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.join(r, t + lead, mine, item, on: on, j) } } } }
        }
    }
    /// The film is where it has to be, and waits. It is started for one exact moment of the clock that has been running since the key press.
    @MainActor private func join(_ r: Relay, _ t: Double, _ mine: Int, _ item: AVPlayerItem, on: Bool, _ j: Date) {
        guard turn == mine, nipping, visible, !leaving, player.currentItem === item else { return }
        guard on, resume, r.runs else { if on { r.freeze(); item.seek(to: CMTime(seconds: r.now(), preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.turn == mine { self?.joined(r, mine, j) } } } } } else { joined(r, mine, j) }; return }
        let due = max(r.host + (t - r.at), CACurrentMediaTime() + (r.now() > t - 0.04 ? 0.12 : 0)), at = r.now(due); if Self.trace { print(String(format: "skip: film there after %.0f ms, starts at %.0f", -j.timeIntervalSinceNow * 1000, (due - r.host) * 1000)) }
        Self.timed("setRate") { player.setRate(1, time: CMTime(seconds: at, preferredTimescale: 60000), atHostTime: CMTime(seconds: due, preferredTimescale: 1_000_000_000)) }
        Task { @MainActor [weak self] in while let self, self.turn == mine, self.nipping, self.resume, self.clock < at + 0.02 || !(self.clock < 1e9), CACurrentMediaTime() < due + 1.5 { try? await Task.sleep(for: .milliseconds(4)) }
            guard let self, self.turn == mine, self.nipping, !self.leaving else { return }; if !self.resume { return self.join(r, t, mine, item, on: true, j) }; self.joined(r, mine, j) }
    }
    @MainActor private func joined(_ r: Relay, _ mine: Int, _ j: Date) {
        if Self.trace { print(String(format: "skip: film joins after %.0f ms, %.0f ms beside the clock", -j.timeIntervalSinceNow * 1000, (clock - r.now()) * 1000)) }
        let on = resume; nipping = false; seeking = false; target = nil; resume = false; time = clock; engine?.settle(); stream?.hint(-1); net.joined = true; net.blink = false; if let i = player.currentItem { net.fondly(i, wide: wide) }; Tape.shared.hand(deck, over: 0.08); deck = nil; relay = nil; if on { ramp(to: 1, 0.08) } else { ramp(to: 1, 0.05) }
        if on, player.timeControlStatus == .paused { player.automaticallyWaitsToMinimizeStalling = true; player.play() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { r.stop() }; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in guard let self, self.turn == mine else { return }; self.player.automaticallyWaitsToMinimizeStalling = true; if on, self.playing, self.resting == nil, !self.seeking, self.player.timeControlStatus == .paused { self.player.play() } }
    }
    /// Another kind of jump, or the end, takes over in the middle of it.
    @MainActor private func unnip(keep: Bool = false) { later?.cancel(); later = nil; guard nipping else { carried = nil; if !keep { glass = nil }; return }; carried = keep ? relay?.frame() : nil; if !keep { glass = nil }; nipping = false; seeking = false; relay?.stop(); relay = nil; net.blink = false; Tape.shared.hand(deck, over: 0.1); deck = nil }
    /// Pictures out of memory: from the engine's pieces, or for a file that Apple's player reads itself, from what that player has.
    @MainActor private func feed(_ r: Relay, _ item: AVPlayerItem) {
        if let e = engine, !direct { if let q = net.reel?.quick, e.has(r.at) { q.play(r, for: 3) { e.around($0) } }; return }
        guard !pure else { return }   // single pictures of these come out in Dolby's raw colours
        if glass?.0 !== item.asset { let g = AVAssetImageGenerator(asset: item.asset); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1920, height: 1920); g.dynamicRangePolicy = .matchSource; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; glass = (item.asset, g) }; guard let g = glass?.1 else { return }
        r.thin = true; Task.detached(priority: .userInitiated) { if !r.over, let i = try? await g.image(at: CMTime(seconds: r.at, preferredTimescale: 60000)) { r.add(r.at, CIImage(cgImage: i.image)) } }   // only the first one: more of them would keep the player itself from getting there
    }
    /// One picture of a moment that is in memory.
    @MainActor private func once(_ t: Double, _ item: AVPlayerItem, _ f: @escaping @MainActor (CIImage) -> Void) { let r = Relay(t, runs: false); r.first = { i in DispatchQueue.main.async { MainActor.assumeIsolated { r.stop(); f(i) } } }; feed(r, item) }
    /// Rapid presses collapse into one jump to the latest position.
    static func timed<T>(_ n: String, _ f: () -> T) -> T { guard trace else { return f() }; let d = Date(), v = f(), ms = -d.timeIntervalSinceNow * 1000; if ms > 6 { print(String(format: "main thread held %.0f ms by %@", ms, n)) }; return v }
    /// What is loaded is simply there, like on Apple TV: a cut, without blur, light or sound of its own. Only a place that still has to be fetched is a journey.
    func seek(to t: Double) {
        guard crossing == nil else { return }; if let f = fetching { f.cancel(); fetching = nil; seeking = false; target = nil }; if MainActor.assumeIsolated({ Self.timed("nip") { nip(to: min(t, max(0, duration - 1))) } }) { return }
        if MainActor.assumeIsolated({ near(t) }) { return }; travel(to: t)
    }
    private var fetching: Task<Void, Never>?
    /// The torrent already has the place, only the player doesn't: that takes a moment, in which the film simply runs on. If it takes longer, it becomes a journey after all.
    @MainActor private func near(_ t: Double) -> Bool {
        let t = min(max(0, t), max(0, duration - 1)); guard ready, error == nil, visible, !leaving, !swapping, partner == nil, !seeking, !net.waiting, !net.recall, t < duration - 4, let s = stream else { return false }
        let size = s.status.size, a = net.byte(max(0, t - 2), size); guard size > 0, (s.have([a, max(a + 1, net.byte(t + 6, size))]).first ?? 0) > 0.995 else { return false }
        if direct { return nip(to: t, sure: true) }; guard let e = engine else { return false }; let mine = turn; s.jump(net.byte(t, size)); e.jump(to: t); time = t; target = t; seeking = true
        fetching = Task { @MainActor [weak self] in let from = Date(); while -from.timeIntervalSinceNow < 1.2, !Task.isCancelled, !(e.has(t) && e.has(t + 3)) { try? await Task.sleep(for: .milliseconds(12)) }
            guard let self, !Task.isCancelled, self.turn == mine, self.visible, !self.leaving, self.target == t else { return }; self.fetching = nil; self.seeking = false; self.target = nil; if Self.trace { print(String(format: "NEAR after %.0f ms", -from.timeIntervalSinceNow * 1000)) }; if !self.nip(to: t) { self.travel(to: t) } }
        return true
    }
    private func travel(to t: Double) {
        guard crossing == nil else { return }; fetching?.cancel(); fetching = nil; let t = min(max(0, t), max(0, duration - 1)); if let o = target, abs(o - t) > 3 { MainActor.assumeIsolated { net.fill = 0 } }; time = t; let far = nipping || seeking && abs((aimedAt ?? t) - t) > 3; target = t; guard !seeking || far else { return }   // small steps collapse, a new place replaces the old one at once
        let was = nipping ? relay?.now() : nil, now = was ?? clock, here = Self.timed("loaded") { loaded(t) }, hop = abs(t - now) <= 20, busy = seeking || nipping; MainActor.assumeIsolated { unnip(keep: true) }; aimedAt = t; turn += 1; let mine = turn; Swell.shared.end()
        if !direct, !here { if let s = stream { MainActor.assumeIsolated { Self.timed("jump") { s.jump(net.byte(t, s.status.size)) } } }; engine?.jump(to: t) }   // what is loaded stays loaded, and nothing on its way is thrown out
        handed = false; seeking = true; MainActor.assumeIsolated { if net.recall { net.recall = false }; if reopening { reopening = false } }; if player.timeControlStatus != .paused { resume = true }
        MainActor.assumeIsolated { Room.shared.part(); resting?.cancel(); resting = nil; drop(); if !busy { net.running = true; net.way = t < now ? -1 : 1 }; let other = here ? nil : twin(near: now), drift = resume && net.running && (other != nil || !hop), gap = busy && fader.silent || !resume ? 0 : here ? 0.09 : 0.12
            travel(to: t, mine, here: here && hop, hop: hop); gone?.glide(to: 0, over: 0.15); if drift { voice?.cancel(); voice = nil; if hop { fader.glide(to: 0, over: 0.5) } else { fader.sink(over: other == nil ? 0.6 : 1.25); if !busy, let e = engine, let tb = player.currentItem?.timebase { let f = fader; Tape.shared.leave(e, at: now, { CMTimebaseGetTime(tb).seconds }) { f.glide(to: 0, over: 0.07) } } } } else if !busy || net.running { hush(gap) }
            Tape.shared.drop(wind); wind = nil; if !hop, resume, let e = engine, let i = other ?? player.currentItem { wind = Tape.shared.arrive(e, at: t) { i.timebase.map { CMTimebaseGetTime($0).seconds } ?? t } }; if let other { send(other, to: t, mine, hop: hop) }; if !hop, resume { sing(mine, from: now, to: t, back: t < now) }
            // Fetching has already begun. Meanwhile the old scene comes to rest on a frame, instead of being cut off. From there the parallax carries the movement on
            Task { @MainActor [weak self] in let from = Date(); if gap > 0, !drift { try? await Task.sleep(for: .seconds(gap)) }
                while drift, let self, mine == self.turn, self.visible, !self.leaving, self.net.running, -from.timeIntervalSinceNow < (other == nil ? 0.6 : 0.45) { try? await Task.sleep(for: .milliseconds(15)) }
                if let self, mine == self.turn, self.partner != nil { self.engine?.release() }   // the old scene only shows what it already has, until the blur has closed over it. So you never see it stop
                guard let self, mine == self.turn, self.visible, !self.leaving, self.seeking else { return }; if self.partner != nil { self.handed = true; return }   // the old scene plays on under the blur until the new one takes over
                self.net.running = false; self.go(to: t, mine, hop: hop) } }
    }
    /// The new place is heard before it is seen: up to ten seconds of what surrounds it, best from just before the moment you go to, otherwise from there on, as soon as enough of it has arrived.
    @MainActor private func listen(ahead t: Double, _ on: @escaping () -> Bool) { Task { @MainActor [weak self] in var had = 0.0, tries = 0; while on(), had < 7, tries < 80 { guard let self else { return }; tries += 1
        if had == 0, let x = await self.taste(max(0, t - 10), t).first, Double(x.0.count) > 4 * x.2 { had = 10; if on() { Swell.shared.room(x) }; return }
        if let x = await self.taste(t, t + 10).first { let s = Double(x.0.count) / x.2; if s > (had == 0 ? 1.3 : max(had * 2, 5)) { had = s; if on() { Swell.shared.room(x) } } }; try? await Task.sleep(for: .milliseconds(had == 0 ? 90 : 400)) } } }
    /// The sound of a far jump: what was just heard turns into what is heard next, in step with the lens.
    @MainActor private func sing(_ mine: Int, from was: Double, to t: Double, back: Bool) {
        guard direct || engine != nil, !Motion.calm, !player.isMuted || Tape.test else { return }; let next = wind, old = direct ? player.currentItem : nil
        Task { @MainActor [weak self] in guard let own = old != nil ? Swell.shared.heard(old).map({ [$0] }) : await self?.taste(max(0, was - 10), was), !own.isEmpty else { return }; let from = Date(); while let self, self.turn == mine, self.visible, !self.net.lit, self.net.travelling || self.seeking, -from.timeIntervalSinceNow < 1.5 { try? await Task.sleep(for: .milliseconds(8)) }
            guard let self, self.turn == mine, self.visible, !self.leaving, self.net.lit else { return }; Swell.shared.begin(home: false, film: own, jump: true, back: back); var met = false; self.listen(ahead: t) { [weak self] in self.map { $0.turn == mine && $0.visible && !$0.leaving && ($0.net.travelling || $0.net.lit) && $0.net.turned < 0.5 } ?? false }
            while self.turn == mine, self.visible, !self.leaving, self.net.travelling || self.net.lit { Swell.shared.follow(self.net.focus * 0.75, self.net.turned); if !met, self.net.turned < 0.6, let a = next?.all() { met = true; Swell.shared.meet(a.0, a.1) }; try? await Task.sleep(for: .milliseconds(16)) }
            if self.turn == mine { Swell.shared.end() } } }   // a new jump takes the sound over by itself
    /// The way there with the same player, for what is already loaded, and for files it reads by itself.
    @MainActor private func go(to t: Double, _ mine: Int, hop: Bool) {
        player.automaticallyWaitsToMinimizeStalling = false   // show the new frame as soon as it exists
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in DispatchQueue.main.async { MainActor.assumeIsolated { if Self.trace { print(String(format: "  seek to %.1f %@, clock %.1f", t, ok ? "done" : "CALLED OFF", self?.player.currentTime().seconds ?? -1)) }; self?.landed(t, mine, hop: hop) } } }
        if Self.trace { let j = Date(), i = player.currentItem; print(String(format: "  seek to %.1f from %.1f begins, rate %.2f", t, player.currentTime().seconds, player.rate)); Task { @MainActor in for _ in 0..<14 { try? await Task.sleep(for: .milliseconds(400)); let q = self.player; guard q.currentItem === i, self.turn == mine else { return }
            print(String(format: "  %.1f s: clock %.2f, status %d, rate %.2f, reason %@, here %@, buffer empty %@", -j.timeIntervalSinceNow, q.currentTime().seconds, q.timeControlStatus.rawValue, q.rate, q.reasonForWaitingToPlay?.rawValue ?? "-", (i?.loadedTimeRanges ?? []).map { String(format: "%.1f-%.1f", $0.timeRangeValue.start.seconds, $0.timeRangeValue.end.seconds) }.joined(separator: " "), i?.isPlaybackBufferEmpty == true ? "yes" : "no")) } } }
    }
    /// The same film once more, for the second player.
    @MainActor private func twin(near t: Double) -> AVPlayerItem? {
        let i: AVPlayerItem; if direct { guard let a = player.currentItem?.asset else { return nil }; i = AVPlayerItem(asset: a) } else { guard let u = engine?.fork(near: t) else { return nil }; i = AVPlayerItem(url: u) }; i.preferredForwardBufferDuration = direct ? 0 : engine.map(ahead) ?? 20   // what is known about the file is shared, so nothing has to be read twice
        i.allowedAudioSpatializationFormats = Taste.stereo ? [] : .monoStereoAndMultichannel; if direct { Swell.shared.film(i) }; return i
    }
    /// The way there with a second player. A player needs a whole second to leave a place, however fast the film arrives. So another one gets the new scene ready out of sight, while this one still comes to rest.
    @MainActor private func send(_ i: AVPlayerItem, to t: Double, _ mine: Int, hop: Bool) {
        let q = AVPlayer(), eye = net.eye(player.currentItem?.presentationSize ?? .zero, wide, dolby: pure), from = Date(); i.add(eye)
        q.isMuted = player.isMuted; q.volume = 0; q.automaticallyWaitsToMinimizeStalling = false; net.stage?(q); q.replaceCurrentItem(with: i); partner = q; warm = false
        Task { @MainActor [weak self] in
            while i.status == .unknown, self?.turn == mine, -from.timeIntervalSinceNow < 6 { try? await Task.sleep(for: .milliseconds(6)) }
            guard let self, self.turn == mine, self.partner === q else { return }
            guard i.status == .readyToPlay else { self.drop(); self.engine?.settle(); if self.handed { self.net.running = false; self.go(to: t, mine, hop: hop) }; return }
            if Self.trace { print(String(format: "partner ready after %.0f ms", -from.timeIntervalSinceNow * 1000)) }
            i.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated {
                if self?.partner === q, q.status == .readyToPlay, q.rate == 0 { q.preroll(atRate: 1) { [weak self] ok in DispatchQueue.main.async { if self?.partner === q { self?.warm = true } }; if Self.trace { print(String(format: "partner warm after %.0f ms", -from.timeIntervalSinceNow * 1000), ok) } } }   // picture and sound are decoded ahead, so it starts without a pause
                self?.meet(q, i, eye, t, mine, hop: hop, from) } } }
        }
    }
    /// The new scene is ready. Behind the light, the second player becomes the player.
    @MainActor private func meet(_ q: AVPlayer, _ i: AVPlayerItem, _ eye: AVPlayerItemVideoOutput, _ t: Double, _ mine: Int, hop: Bool, _ from: Date) {
        Task { @MainActor [weak self] in
            if Self.trace { print(String(format: "partner there after %.0f ms", -from.timeIntervalSinceNow * 1000)) }
            // Behind the light it collects just enough to run on without a stop. Left to itself, macOS would wait up to a second longer
            self?.net.met = true; let there = Date(); while let self, self.turn == mine, self.partner === q, !self.net.lit && -from.timeIntervalSinceNow < 0.5 || !hop && self.net.lit && !self.net.heavy && -there.timeIntervalSinceNow < 4.8 || self.swift && (!self.enough(t) && -there.timeIntervalSinceNow < 1.2 || !self.warm && -there.timeIntervalSinceNow < 0.7) { try? await Task.sleep(for: .milliseconds(5)) }
            guard let self, self.turn == mine, self.partner === q, self.visible, !self.leaving else { return }
            let last = self.fader; self.net.running = false; self.detach(); self.partner = nil; self.player = q; self.base = nil; self.attach(); self.fader = Fader(q, 0); self.net.adopt(i, eye); self.engine?.settle()
            self.watch = i.observe(\.status) { [weak self] i, _ in DispatchQueue.main.async { if i.status == .failed { self?.fail(i.error?.localizedDescription ?? "Playback failed.") } } }
            self.objectWillChange.send(); self.gone = last; last.after { last.finish() };   // like in a film, the old scene's sound isn't cut: it fades on beneath the new one
             self.landed(t, mine, hop: hop)
        }
    }
    @MainActor private func drop() { guard let q = partner else { return }; net.stage?(nil); q.replaceCurrentItem(with: nil); partner = nil }
    @MainActor private func landed(_ t: Double, _ mine: Int, hop: Bool) {
        guard visible, !leaving, mine == turn else { return }; seeking = false; engine?.settle(); if let n = target, n != t { return seek(to: n) }
        let seen = net.travelling; target = nil; stream?.hint(-1); let ready = enough(t), go = resume; if go, !ready { net.hold() }; if seen, net.ahead?.exact != true { Task { @MainActor [weak self] in let v = await self?.see(); if let self, let v, self.turn == mine, self.net.ahead?.exact != true { self.net.ahead = v } } }; net.travelling = false
        if go { Task { @MainActor [weak self] in for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(1200)); guard let self, self.turn == mine, self.visible, !self.leaving else { return }; if self.playing, self.resting == nil, !self.seeking, self.player.timeControlStatus == .paused { if Self.trace { print("stood still after a jump, goes on") }; self.player.automaticallyWaitsToMinimizeStalling = true; self.player.play() } } } }   // on a busy Mac macOS can stop a film that ran dry for a moment
        if ready { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.turn == mine { self.player.automaticallyWaitsToMinimizeStalling = true; if self.playing, self.resting == nil, !self.seeking, self.player.timeControlStatus == .paused { self.player.play() } } } } else { player.automaticallyWaitsToMinimizeStalling = true }
        guard go else { return ramp(to: 1, 0.05) }; resume = false
        ready ? player.playImmediately(atRate: 1) : player.play(); if Self.trace { let j = Date(), c = clock; print("lands, ready \(ready), \(String(format: "%.2f", reserve(t))) s there"); Task { @MainActor in while self.clock < c + 0.01, -j.timeIntervalSinceNow < 5 { try? await Task.sleep(for: .milliseconds(4)) }; print(String(format: "runs %.0f ms after landing", -j.timeIntervalSinceNow * 1000)) } }; swell(mine, soft: !hop, over: !hop ? 0.7 : seen ? 0.5 : 0.35)
    }
}

// MARK: from one episode straight into another
/// The running picture melts into the next episode exactly as it melts into another place of the same film. The old one stays until the new one stands there, so it can always come back.
extension PlayerModel {
    /// This film has all it needs for a while, so the line is free for something else. `short`: it needs the line itself.
    @MainActor var plenty: Bool {
        guard ready, playing, !seeking, !net.waiting, resting == nil, duration > 0 else { return false }; let t = clock, left = duration - t
        if let s = stream { let size = s.status.size, a = net.byte(t, size); return s.have([a, max(a + 1, size)]).first ?? 0 > 0.995 || left > 130 && s.have([a, max(a + 1, net.byte(t + 120, size))]).first ?? 0 > 0.995 }; return reserve(t) >= min(16, left - 0.8)
    }
    /// The next episode gives the line back long before this one could run dry: a slow line needs that time to catch up.
    @MainActor var short: Bool {
        if net.waiting { return true }; guard !seeking, playing else { return false }; let t = clock, left = duration - t
        if let s = stream { let size = s.status.size, a = net.byte(t, size), b = left > 46 ? net.byte(t + 45, size) : size; return s.have([a, max(a + 1, b)]).first ?? 0 < 0.995 }; return reserve(t) < min(8, left - 1)
    }
    /// `meet`: the film runs on under the blur until exactly this second, and the other one goes on from there. `taken`: from here on it is the other episode. `back`: it stays with this one, and why; nil if it was called off.
    @MainActor func cross(_ a: Ahead, meet: Double? = nil, taken: @escaping () -> Void, back: @escaping (String?) -> Void) {
        guard crossing == nil, visible, !leaving, !homing, ready, error == nil, !show.on, !swapping, !reopening else { return }
        if nipping { unnip() }; let was = min(target ?? clock, duration - 0.5), from = Date(), on = playing; resting?.cancel(); resting = nil; later?.cancel(); drop(); turn += 1; let mine = turn
        var meet = meet; let lag = meet.map { a.at - $0 } ?? 0; crossing = a; seeking = true; resume = true; playing = true; target = nil; aimedAt = nil; forget?.cancel(); past = nil; left = nil; net.aim = nil; glimpse?.cancel(); glimpsing = -1; stream?.hint(-1); hide?.cancel(); controls = false; if tray != .none { withAnimation(Motion.tuck) { tray = .none } }
        net.recall = false; net.met = false; net.start = false; net.hop = false; net.way = 1; net.left = nil; net.ahead = nil; net.running = on; net.stage?(a.q)
        voice?.cancel(); voice = nil; Tape.shared.drop(wind); wind = nil; fader.sink(over: 1.25); if on, let e = engine, let tb = player.currentItem?.timebase { let f = fader; Tape.shared.leave(e, at: was, { CMTimebaseGetTime(tb).seconds }) { f.glide(to: 0, over: 0.07) } }
        func here() -> Bool { turn == mine && visible && !leaving && crossing === a }
        Task { @MainActor in
            async let heard = taste(max(0, was - 10), was); net.left = await see(); guard here() else { return crossed(a) }; net.travelling = true; let first = net.left; if Self.trace || Ahead.trace { print(String(format: "cross: lens after %.0f ms, next one ready: ", -from.timeIntervalSinceNow * 1000) + (a.ready ? "yes" : "no")) }
            let own = await heard; if here(), !own.isEmpty, !Motion.calm, !player.isMuted || Tape.test { Swell.shared.begin(home: false, film: own, jump: true); Task { @MainActor in var next: Tape.Deck?, met = false   // the same sound as between two places of one film: out of this episode's own, into that of the next
                while turn == mine, visible, !leaving, net.travelling || net.lit { Swell.shared.follow(net.focus * 0.75, net.turned); if next == nil { next = wind }; if !met, net.turned < 0.6, let s = next?.all() { met = true; Swell.shared.meet(s.0, s.1) }; try? await Task.sleep(for: .milliseconds(16)) }; if turn == mine || !visible || leaving { Swell.shared.end() } } }
            while here(), !a.ready, a.failed == nil, -from.timeIntervalSinceNow < 45 { if net.heavy, player.rate > 0 { net.running = false; player.pause() }; try? await Task.sleep(for: .milliseconds(8)) }   // under the full blur the old one rests, and leaves the line to the new one
            guard here() else { return crossed(a) }
            @MainActor func wait(_ early: Double) async { guard let meet else { return }; var was = clock, moved = Date(); while here(), !a.off, clock < meet - early, -moved.timeIntervalSinceNow < 1 { try? await Task.sleep(for: .milliseconds(3)); if clock > was { was = clock; moved = Date() } } }   // should the film stop by itself, this doesn't wait for ever
            await wait(0.3); guard here() else { return crossed(a) }
            guard a.ready, !a.off, let i = a.item, let o = a.eye else { self.back(to: was, mine, first, on: on); return back(a.off ? nil : a.failed ?? "This episode takes too long to load.") }
            if let e = a.engine { wind = Tape.shared.arrive(e, at: a.at) { i.timebase.map { CMTimebaseGetTime($0).seconds } ?? a.at } }; let z0 = size(player.currentItem, engine), z1 = size(i, a.engine); net.was = (net.aspect, crop); net.will = z0 == z1 || z1.height <= 0 ? (net.aspect, crop) : (z1.width / z1.height, 0); net.ahead = a.view; net.met = true; let there = Date(); if let e = a.engine, let x = await taste(a.at, a.at + 10, of: e).first, here() { Swell.shared.room(x) }
            while here(), !a.off, !net.lit && -there.timeIntervalSinceNow < 0.5 || net.lit && !net.heavy && -there.timeIntervalSinceNow < 8 { try? await Task.sleep(for: .milliseconds(5)) }
            // A busy Mac can need longer for the blur, and then the film is already past the place they meet. Nothing may be seen twice, so behind the blur the new one goes a little ahead again, until the film really comes to it.
            if let m = meet { Turnover.took(-from.timeIntervalSinceNow); if Turnover.trace { print(String(format: "cross: blurred after %.2f s, film at %.3f, meets at %.3f", -from.timeIntervalSinceNow, clock, m)) } }
            var tries = 0, need = 0.6 + max(0, -from.timeIntervalSinceNow - 1.5) * 1.2; while let m = meet, here(), !a.off, tries < 4, clock > m - 0.03 { let to = clock + need; tries += 1; guard to + lag < a.long - 2, to < duration - 1 else { break }; meet = to; a.move(to: to + lag); let since = Date()
                while here(), !a.off, !a.ready, a.failed == nil, -since.timeIntervalSinceNow < 6 { try? await Task.sleep(for: .milliseconds(4)) }; need = -since.timeIntervalSinceNow * 1.4 + 0.3; if Turnover.trace { print(String(format: "cross: late, meets at %.3f instead, there after %.2f s", to, -since.timeIntervalSinceNow)) } }
            if tries > 0, here(), !a.off { if let v = a.view { net.ahead = v }; if let e = a.engine { Tape.shared.drop(wind); wind = Tape.shared.arrive(e, at: a.at) { i.timebase.map { CMTimebaseGetTime($0).seconds } ?? a.at } } }
            // It is told to start at the very moment the film gets there, so the picture never stands still in between
            if let m = meet, here(), !a.off, a.ready, clock < m - 0.03, player.rate > 0 { let h = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: (m - clock) / Double(player.rate), preferredTimescale: 90000)); a.q.setRate(1, time: CMTime(seconds: a.at, preferredTimescale: 90000), atHostTime: h) }
            await wait(0.02); guard here() else { return crossed(a) }; if a.off { self.back(to: was, mine, first, on: on); return back(nil) }; left0 = clock; take(a, i, o, mine, taken); if Self.trace || Ahead.trace { print(String(format: "cross: the next one takes over after %.2f s, from %.2f", -from.timeIntervalSinceNow, a.at)); let c = a.at; Task { @MainActor in while turn == mine, clock < c + 0.02, -from.timeIntervalSinceNow < 12 { try? await Task.sleep(for: .milliseconds(4)) }; let run = -from.timeIntervalSinceNow; while turn == mine, net.lit, -from.timeIntervalSinceNow < 15 { try? await Task.sleep(for: .milliseconds(8)) }; print(String(format: "cross: moves after %.2f s, sharp after %.2f s", run, -from.timeIntervalSinceNow)) } }
        }
    }
    /// Esc on the way: back out of the blur, to where it was.
    @MainActor func callOff() { crossing?.callOff() }
    @MainActor private func crossed(_ a: Ahead) { if crossing === a { crossing = nil; net.was = nil; net.will = nil }; if partner == nil { net.stage?(nil) }; a.drop() }
    @MainActor private func back(to t: Double, _ mine: Int, _ v: Vista?, on: Bool) {
        crossing = nil; net.was = nil; net.will = nil; net.stage?(nil); net.running = false; net.ahead = v; let over = t > duration - 1.5; resume = on && !over; playing = resume; target = t; if !direct, let e = engine, !e.has(t) { e.jump(to: t) }; go(to: t, mine, hop: false)
    }
    @MainActor private func size(_ i: AVPlayerItem?, _ e: Engine?) -> CGSize { e.map { CGSize(width: $0.media.width, height: $0.media.height) } ?? i?.presentationSize ?? .zero }
    /// Behind the blur the new episode becomes the film. Everything that belonged to the old one goes with it.
    @MainActor private func take(_ a: Ahead, _ i: AVPlayerItem, _ o: AVPlayerItemVideoOutput, _ mine: Int, _ taken: () -> Void) {
        Room.shared.part(); let old = fader, e0 = engine, s0 = stream, same = size(player.currentItem, engine) == size(i, a.engine), crop0 = crop, aspect0 = net.aspect
        a.take(); net.running = false; detach(); load?.cancel(); meter?.cancel(); fetch?.cancel(); captions.clear(); captions.shift = 0; next = nil; soon = nil; Diary.shared.end()
        audios = []; texts = []; found = []; audio = nil; text = nil; looking = false; problem = ""; asked = false; groups = [:]; glass = nil; objects = 0; loaded = 1; progress = ""; detail = ""
        a.q.isMuted = player.isMuted; player = a.q; base = nil; engine = a.engine; stream = a.stream; cellar = a.kept; direct = a.engine == nil; pure = a.pure; far = a.stream == nil && (a.kept != nil || a.last?.url?.hasPrefix("http") ?? false); net.forget(); if let c = a.copy { net.note(c) }; if let s = a.stream { net.note(name: s.name, sure: true) }; net.house = a.house; net.aside = a.aside; net.saved = 0; duration = a.long; time = a.at; begin = a.at; net.track = []; net.cells = []; net.next = []; net.seen = []; net.still = nil; net.stream = stream; net.marks = a.media?.marks ?? []; net.duration = duration
        attach(); fader = Fader(a.q, 0); net.adopt(i, o); if let e = engine { i.preferredForwardBufferDuration = ahead(e); listen(e) } else { i.preferredForwardBufferDuration = 0 }
        watch = i.observe(\.status) { [weak self] i, _ in DispatchQueue.main.async { if i.status == .failed { self?.fail(i.error?.localizedDescription ?? "Playback failed.") } } }
        title = a.last?.name ?? ""; last = a.last; thing = "episode"
        guess = same ? crop0 : 0; crop = guess   // the window changes its shape once, together with the picture, or not at all
        if let m = a.media, let e = engine { offer(m); label(m, e); reel(m, e, m.source); if !same { fit(CGSize(width: m.width, height: m.height)) } } else if let u = a.link { Task { @MainActor in await offer(i) }; measure(i, u, fits: !same) }
        guess = 0; if same { net.aspect = aspect0 }; net.will = nil
        pulse(); objectWillChange.send(); gone = old; old.after { old.finish() }; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { old.player.replaceCurrentItem(with: nil); e0?.stop(); s0?.close() }
        crossing = nil; target = a.at; landed(a.at, mine, hop: false); taken()
    }
    /// What the engine tells while a film runs.
    @MainActor private func pulse() { meter = Task { @MainActor [weak self] in while !Task.isCancelled { guard let self else { return }; let busy = self.ready && (self.seeking && !self.nipping || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        if let s = self.stream { let x = s.status; self.net.duration = self.duration; self.net.tick(x, busy: busy); self.gather(x.size); self.net.served(self.cellar); self.net.look(at: self.net.aim ?? self.time); self.glance(s, x.size) } else { self.net.stall(busy); self.gather(0) }; try? await Task.sleep(for: .milliseconds(self.net.aim != nil || self.net.waiting ? 200 : 450)) } } }
}

struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer; let crop, aspect: Double; let hdr: Bool; let net: Signal
    final class Surface: NSView { private(set) var video = AVPlayerLayer(); private var waiting: AVPlayerLayer?; let clip = CALayer(); var crop = 0.0, aspect = 16.0 / 9; weak var net: Signal?; private var eye: NSKeyValueObservation?, looking = false; static let trace = ProcessInfo.processInfo.environment["TEST_PULSE"] != nil
        /// A player that is already running when it gets its layer often shows nothing. So the next one has its own from the start, underneath the picture, and has long been drawing when it takes over.
        func prepare(_ q: AVPlayer?) { CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }; if let w = waiting { waiting = nil; w.removeFromSuperlayer(); w.player = nil }; guard let q else { return }; let w = AVPlayerLayer(); w.videoGravity = video.videoGravity; w.preferredDynamicRange = video.preferredDynamicRange; w.frame = video.frame; w.player = q; clip.insertSublayer(w, below: video); waiting = w }
        func take(_ p: AVPlayer) { guard video.player !== p else { return }; guard let w = waiting, w.player === p else { video.player = p; return watch() }; let old = video; waiting = nil; video = w; CATransaction.begin(); CATransaction.setDisableActions(true); w.frame = old.frame; old.removeFromSuperlayer(); CATransaction.commit(); old.player = nil; if Self.trace { print("LAYER takes over, picture there:", w.isReadyForDisplay) }; watch() }
        /// Now and then macOS gives a layer that changes to another player no picture, and it stays black however long the film runs. A new layer gets one.
        func watch() { net?.film = video; MainActor.assumeIsolated { Inset.shared.follow(video) }; eye = video.observe(\.isReadyForDisplay) { [weak self] _, _ in DispatchQueue.main.async { self?.look() } }; look() }
        private func look() { guard !looking, !video.isReadyForDisplay, MainActor.assumeIsolated({ !Inset.shared.on }), video.player?.currentItem != nil else { return }; looking = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in guard let self else { return }; self.looking = false; if !self.video.isReadyForDisplay, self.video.player?.timeControlStatus == .playing, MainActor.assumeIsolated({ !Inset.shared.on }) { self.renew() } else { self.look() } } }
        private func renew() { if Self.trace { print("BLACK layer, a new one takes its place") }; let old = video, v = AVPlayerLayer(); v.videoGravity = old.videoGravity; v.preferredDynamicRange = old.preferredDynamicRange; let p = old.player; old.player = nil; v.player = p; CATransaction.begin(); CATransaction.setDisableActions(true); v.frame = old.frame; clip.addSublayer(v); old.removeFromSuperlayer(); CATransaction.commit(); video = v; watch() }
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; clip.masksToBounds = true; video.videoGravity = .resizeAspectFill; clip.addSublayer(video); layer?.addSublayer(clip) }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); let full = window?.styleMask.contains(.fullScreen) == true, line = full ? 0 : 1 / (window?.backingScaleFactor ?? 2)
            clip.frame = bounds.insetBy(dx: line, dy: line); let a = clip.bounds   // one pixel is left to the line macOS draws around windows; video moving under it glints
            guard a.width > 0, a.height > 0, aspect > 0 else { return CATransaction.commit() }
            let hug = !full && abs(a.width / a.height / aspect - 1) < 0.005, w = hug ? max(a.width, a.height * aspect) : min(a.width, a.height * aspect), tall = w / aspect / (1 - 2 * crop)   // in a window of the film's shape, the picture reaches every edge
            video.frame = CGRect(x: a.midX - w / 2, y: a.midY - tall / 2, width: w, height: tall); waiting?.frame = video.frame; CATransaction.commit() } }
    func makeNSView(context: Context) -> Surface { let v = Surface(); v.net = net; v.video.player = player; v.watch(); net.stage = { [weak v] q in v?.prepare(q) }; return v }
    func updateNSView(_ v: Surface, context: Context) { let r: CALayer.DynamicRange = hdr ? .high : .standard; v.take(player); if v.video.preferredDynamicRange != r { v.video.preferredDynamicRange = r }; if v.crop != crop || v.aspect != aspect { v.crop = crop; v.aspect = aspect; v.needsLayout = true } }
}

/// The controls come up one after another and leave together, never as one slab.
struct Rise: ViewModifier { let on: Bool, order: Int, far: CGFloat; func body(content: Content) -> some View { content.offset(y: on ? 0 : far).animation(Motion.rise(on, order), value: on) } }

struct PlayerView: View {
    @ObservedObject var model: PlayerModel; let back: () -> Void; @AppStorage("range", store: Taste.store) private var range = "hdr"
    var body: some View {
        ZStack {
            Color.black
            VideoSurface(player: model.player, crop: model.crop, aspect: model.net.aspect, hdr: range != "standard", net: model.net).onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) }
            Dawn(net: model.net, crop: model.crop, hdr: range != "standard" && model.wide, high: range != "standard")
            if model.reopening, model.error == nil { Murmur(player: model).frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false); Because(why: model.why, on: !model.poised) { model.why.leave(model) }; Provenance(net: model.net, detail: model.detail, on: !model.progress.isEmpty && !model.poised).padding(.bottom, shown ? 118 : 0).animation(shown ? Motion.rise : Motion.sink, value: shown) }
            if let e = model.error { VStack(spacing: 14) { Text("Can't play this video").font(.system(size: 28, weight: .semibold)); Text(e).font(.system(size: 15)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 520); Button("Go Back", action: back).controlSize(.large).padding(.top, 6) } }
            GeometryReader { g in CaptionView(c: model.captions, height: g.size.height).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, g.size.height * 0.06).offset(y: model.tray == .episodes ? 30 - Episodes.tall(g.size.height) : shown ? -104 : 0).animation(shown ? Motion.rise : Motion.sink, value: shown) }.allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120).frame(maxHeight: .infinity, alignment: .top).offset(y: shown ? 0 : -130).animation(shown ? Motion.rise : Motion.sink, value: shown).allowsHitTesting(false)
            LinearGradient(colors: [.clear, .black.opacity(0.42), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom).frame(height: 260).frame(maxHeight: .infinity, alignment: .bottom).offset(y: shown ? 0 : 280).animation(shown ? Motion.rise : Motion.sink, value: shown).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 12) {   // no bar: the title and controls stand on the picture itself, and only small pieces are glass
                Spacer()
                HStack(alignment: .bottom, spacing: 20) {   // left: what is playing, and how. Right: what you can change
                    VStack(alignment: .leading, spacing: 0) { if !model.small.isEmpty { Text(model.small).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }; Text(model.title).font(.system(size: 30, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6).frame(height: 40) }.shadow(color: .black.opacity(0.4), radius: 10).modifier(Rise(on: up, order: 0, far: 134)); Spacer(minLength: 20)
                    if model.ready { HStack(spacing: 14) {
                        let facts = model.picture.split(separator: "|").map(String.init), light = facts.first { Formats.light.contains($0) }
                        Group { if facts.contains("4K") { Formats(labels: ["4K"], height: 20) }; if let light { Bright(name: light) }
                            if model.roomy { Button { model.show(.audio) } label: { Group { if model.sound.contains("Atmos"), !Taste.stereo { HStack(spacing: 9) { Formats(labels: [model.sound], height: 20); if !model.pack.isEmpty { Seal(name: model.pack, k: 1.35, plain: true) } } } else if !model.pack.isEmpty { Seal(name: model.pack, k: 1.35) } else { Image(systemName: "hifispeaker.2.fill").font(.system(size: 17, weight: .semibold)) } }.frame(minWidth: 34).frame(height: 34).contentShape(Rectangle()) }.buttonStyle(Press()).help("Sound").accessibilityLabel("Sound") } }
                            .opacity(model.show.on ? 0 : model.tray == .none || model.tray == .audio ? 1 : 0.45).padding(.trailing, 4)   // what you get is also where you change it
                        if Inset.able { Button { Inset.shared.begin(model) } label: { Image(systemName: "pip.enter").font(.system(size: 19, weight: .semibold)).opacity(model.tray == .none ? 1 : 0.45).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press()).help("Picture in Picture (P)").accessibilityLabel("Picture in Picture") }
                        FilmSign(hand: model.better.hand, open: model.tray == .none || model.tray == .net) { model.show(.net) }; choice("captions.bubble", "Audio and Subtitles", .text); if model.series { Color.clear.frame(width: 34, height: 34) }   // the episodes' button stands here, see `Door`
                    }.shadow(color: .black.opacity(0.4), radius: 8).overlay(alignment: .leading) { let on = model.past != nil   // the way back always has the same place, whatever the title
                        Button { model.goBack() } label: { HStack(spacing: 7) { Image(systemName: "arrow.uturn.backward").font(.system(size: 12, weight: .bold)); Text(clock(model.pastFace)).font(.system(size: 14, weight: .semibold)).monospacedDigit() }.padding(.horizontal, 16).frame(height: 34).contentShape(Capsule()) }
                            .buttonStyle(Press()).modifier(Smoke(shape: Capsule())).fixedSize().scaleEffect(on ? 1 : 0.001, anchor: UnitPoint(x: 0.5, y: 1.4)).alignmentGuide(.leading) { $0.width + 18 }.allowsHitTesting(on).help("Back to where you were").accessibilityHidden(!on) }.modifier(Rise(on: up, order: 1, far: 134)) }
                }
                HStack(spacing: 18) {
                    icon("gobackward.10", "Back 10 seconds") { model.skip(-10) }.symbolEffect(.rotate.counterClockwise.byLayer, options: .speed(2.2), value: model.backs)
                    icon(model.playing ? "pause.fill" : "play.fill", "Play or pause", 28) { model.toggle() }.contentTransition(.symbolEffect(.replace.offUp.byLayer, options: .speed(1.8))).animation(Motion.small, value: model.playing)
                    icon("goforward.10", "Forward 10 seconds") { model.skip(10) }.symbolEffect(.rotate.clockwise.byLayer, options: .speed(2.2), value: model.ons)
                    Text(clock(model.time)).font(.system(size: 14, weight: .medium)).monospacedDigit().contentTransition(.numericText(value: model.time)).animation(model.seeking && !model.scrubbing ? Motion.small : nil, value: model.time)
                    Timeline(model: model, net: model.net)
                    Text("-" + clock(model.duration - model.time)).font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                }.frame(height: 34).modifier(Rise(on: up, order: 1, far: 134)).zIndex(1)
            }.padding(.horizontal, 32).padding(.bottom, 26)
            Refill(c: model.cushion, b: model.better)
            LoudLine()
            Offers(o: model.onward, free: model.tray == .none, up: shown) { model.onward.accept() }
            if model.tray != .none { Color.clear.contentShape(Rectangle()).onTapGesture { model.show(.none) } }   // click anywhere else to close
            GeometryReader { g in let big = model.sound.contains("Atmos") && model.trayFace == .audio && model.roomy, stage = min(340, max(210, g.size.height - 176 - 130)), rows = model.audios.count + model.texts.count + model.found.count + 2, tall = min(g.size.height - (big ? 176 : 220), 480, model.trayFace == .audio ? big ? stage + 130 : 122 : 74 + 64 + 54 + CGFloat(rows) * 58)
                Popout(open: model.tray == .audio || model.tray == .text, right: 360 * (1 - ((model.trayFace == .audio ? 0.53 : 0.953) - (model.series ? 0.133 : 0)))) { TrackList(model: model, c: model.captions, kind: model.trayFace, stage: stage) }.frame(width: big ? 460 : 360, height: tall).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 32).padding(.bottom, 126)
                FilmGlass(model: model, room: model.room, right: 360 * (0.18 + (model.series ? 0.133 : 0)), tall: g.size.height - 176).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 32).padding(.bottom, 126) }
            Episodes(model); if model.series, model.ready { Door(model: model, shown: shown) }
            Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).shadow(color: .black.opacity(0.35), radius: 4).frame(width: 40, height: 40).contentShape(Circle()) }.buttonStyle(.plain).modifier(Smoke(shape: Circle())).help("Back (Esc)")
                .padding(.leading, 92).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).offset(y: shown ? 0 : -80).animation(Motion.rise(shown, 1), value: shown)
                .onChange(of: shown) { _, on in lights(on) }.onDisappear { lights(true) }
        }
        .foregroundStyle(.white).ignoresSafeArea().onContinuousHover { if case .active = $0 { model.wake() } }.onAppear { model.wake() }
    }
    func lights(_ on: Bool) { for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { NSApp.windows.first { $0.styleMask.contains(.resizable) }?.standardWindowButton(k)?.isHidden = !on } }
    var up: Bool { shown && model.error == nil && model.tray != .episodes }
    var shown: Bool { !model.homing && (model.controls || !model.playing || model.tray != .none) }
    /// Plain icons, the same kind as play and skip. The open one stays bright while the others step back.
    func choice(_ i: String, _ help: String, _ t: PlayerModel.Tray) -> some View { Button { model.show(t) } label: { Image(systemName: i).font(.system(size: 20, weight: .semibold)).opacity(model.tray == .none || model.tray == t ? 1 : 0.45).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press()).help(help).accessibilityLabel(help) }
    func icon(_ n: String, _ help: String, _ s: CGFloat = 20, _ f: @escaping () -> Void) -> some View { Button { f(); model.wake() } label: { Image(systemName: n).font(.system(size: s, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.84)).help(help) }
}

/// Swift side of the torrent engine.
final class Torrent: @unchecked Sendable {
    private var handle: UnsafeMutableRawPointer?
    private static var usual: Int64 { let mb = UserDefaults.standard.integer(forKey: "memory"); return Int64(mb == 0 ? 256 : min(max(mb, 64), 1024)) << 20 }
    /// `mb`: how much of it may be held; nil for as much as the film that is being watched gets.
    func room(_ mb: Int?) { if let handle { stream_room(handle, mb.map { Int64($0) << 20 } ?? Self.usual) } }
    static var memory: Int64 { usual }
    /// How much lies ready in a row from this place on, and how far to load while nobody watches.
    func run(_ p: Int64) -> Int64 { handle.map { stream_run($0, p) } ?? 0 }
    func kept(_ p: Int64) -> Int64 { handle.map { stream_kept($0, p) } ?? 0 }
    var opens: Bool { handle.map { stream_opens($0) != 0 } ?? false }
    func want(_ p: Int64, _ n: Int64) { if let handle { stream_want(handle, p, n) } }
    var key: String { guard let handle else { return "" }; var b = [CChar](repeating: 0, count: 128); stream_key(handle, &b, 128); return String(cString: b) }
    init(_ hash: String, _ trackers: [String], _ file: Int?, room: Int? = nil) {
        let capacity = room.map { Int64($0) << 20 } ?? Self.usual
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        handle = stream_open(hash, trackers.joined(separator: "\n"), Int32(file ?? -1), capacity, dir.appendingPathComponent("network.dat").path)
    }
    var status: StreamStatus { handle.map { stream_status($0) } ?? StreamStatus() }
    var name: String { var s = status; return withUnsafeBytes(of: &s.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
    var error: String { var s = status; return withUnsafeBytes(of: &s.error) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
    var url: String { "http://127.0.0.1:\(handle.map { stream_port($0) } ?? 0)/video.\((name as NSString).pathExtension.lowercased())" }
    func have(_ b: [Int64]) -> [Float] { guard let h = handle else { return [] }; var o = [Float](repeating: 0, count: b.count - 1); stream_have(h, b, Int32(o.count), &o); return o }
    func next(_ b: [Int64]) -> [Float] { guard let h = handle else { return [] }; var o = [Float](repeating: 0, count: b.count - 1); stream_next(h, b, Int32(o.count), &o); return o }
    func label(_ at: Int64) { if let handle { stream_label(handle, at, "dvh1") } }
    func jump(_ p: Int64) { if let handle { stream_jump(handle, p) } }
    func lead(_ p: Int64) -> Int64 { handle.map { stream_lead($0, p) } ?? 0 }
    func hint(_ p: Int64, _ n: Int64 = 0) { if let h = handle { stream_hint(h, p, n) } }
    private let gate = NSLock()   // pictures are read from another thread
    func read(_ at: Int, _ n: Int) -> Data? { gate.withLock { guard let h = handle else { return nil }; var d = Data(count: n); let k = d.withUnsafeMutableBytes { stream_read(h, Int64(at), Int64(n), $0.bindMemory(to: CChar.self).baseAddress!) }; return k > 0 ? d.prefix(Int(k)) : nil } }
    func have1(_ at: Int64) -> Bool { gate.withLock { guard let h = handle else { return false }; var o: Float = 0; stream_have(h, [at, at + 1], 1, &o); return o > 0.99 } }
    private static let closing = DispatchGroup()
    func close() { gate.lock(); let old = handle; handle = nil; gate.unlock(); guard let h = old else { return }; DispatchQueue.global(qos: .userInitiated).async(group: Self.closing) { stream_close(h) } }
    /// Ends the app without waiting for slow peers to say goodbye.
    static func quit() -> Never { fflush(stdout); DispatchQueue.global(qos: .userInitiated).async(group: closing) { vault_flush() }; _ = closing.wait(timeout: .now() + 0.4); _exit(0) }
    deinit { close() }
}

/// What you chose in Settings about picture and sound.
enum Taste {
    static let store = ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil ? UserDefaults.standard : UserDefaults(suiteName: "local.atmoscinema.test")!   // tests never touch your settings
    static var hdr: Bool { store.string(forKey: "range") != "standard" }
    static var stereo: Bool { store.string(forKey: "space") == "stereo" }
    static var place: Place { get { store.data(forKey: "stage").flatMap { try? JSONDecoder().decode(Place.self, from: $0) } ?? .cinema } set { store.set(try? JSONEncoder().encode(newValue), forKey: "stage") } }
}

/// Dolby's symbol, drawn so it stays sharp at any size.
struct DoubleD: Shape {
    func path(in r: CGRect) -> Path {
        let h = r.height, a = h * 0.15; var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + a, y: r.minY)); p.addArc(center: CGPoint(x: r.minX + a, y: r.midY), radius: h / 2, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        let x = r.minX + h * 1.444; p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x - a, y: r.minY)); p.addArc(center: CGPoint(x: x - a, y: r.midY), radius: h / 2, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true); p.addLine(to: CGPoint(x: x, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// How a disc packs its sound: Dolby TrueHD or one of the DTS family. Drawn here, the Mac has no pictures of them.
struct Seal: View {
    let name: String; var k: CGFloat = 1, plain = false   // plain: Dolby's symbol stands beside it already
    static let all = ["TrueHD", "DTS:X", "DTS-HD", "DTS"]
    static func of(_ codec: String) -> String { codec == "truehd" ? "TrueHD" : codec == "dts" ? "DTS" : "" }
    var body: some View {
        Group {
            if name == "TrueHD" { if plain { Badges.line(name, k) } else { HStack(spacing: 3 * k) { DoubleD().frame(width: 13 * k, height: 9 * k); Text(name).font(.system(size: 10.5 * k, weight: .semibold)) } } }
            else { HStack(spacing: 2 * k) { Text("dts").font(.system(size: 13 * k, weight: .black)).italic().tracking(-0.4 * k); if name != "DTS" { Text(name == "DTS:X" ? "X" : "HD").font(.system(size: 9 * k, weight: .bold)) } } }
        }.lineLimit(1).fixedSize().frame(height: 13 * k).accessibilityElement(children: .ignore).accessibilityLabel(name == "TrueHD" ? "Dolby TrueHD" : name)
    }
}

/// The formats in the line of facts, drawn like Apple's TV app does.
/// The signs for 4K, HDR and Dolby are Apple's own pictures, the ones its TV app shows. They are part of every Mac and are read from there; where they are missing, the word stands in a frame.
struct Badges: View {
    let labels: [String]; var k: CGFloat = 1, all = false   // all: also what is nothing special, like 1080p and surround
    private static let shelf = Bundle(path: "/System/Library/PrivateFrameworks/VideosUI.framework"); private static var known: [String: NSImage?] = [:]
    @MainActor private static func sign(_ n: String) -> NSImage? { if let i = known[n] { return i }; let i = shelf?.image(forResource: n); i?.isTemplate = true; known[n] = i; return i }
    var body: some View { let l = Formats.proud(labels)
        HStack(spacing: 8 * k) {
            if let r = labels.first, let m = Make.named(r) { Stamp(make: m, k: k) }   // the one thing to know before you press Play, so it is never left out
            else if l.contains("4K") { mark("4k_mask", "4K") } else if all, labels.first == "1080p" { mark("hd_mask", "HD") } else if all, let r = labels.first, !r.isEmpty { Self.line(r, k) }
            ForEach(l.filter { $0.hasPrefix("H") }, id: \.self) { mark($0 == "HDR10+" ? "hdr10+_mask" : $0.hasPrefix("HDR") ? "hdr_mask" : "", $0) }
            if l.contains("Dolby Vision") { mark("dolbyvision_mask", "Dolby Vision", 13) }; if l.contains(where: { $0.contains("Atmos") }) { mark("dolbyatmos_mask", "Dolby Atmos", 13) } else if all, labels.contains("Surround") { Self.line("Surround", k) }
            if let s = Seal.all.first(where: labels.contains) { Seal(name: s, k: k, plain: l.contains { $0.contains("Atmos") }) }
        }.fixedSize()
    }
    @ViewBuilder private func mark(_ n: String, _ word: String, _ high: CGFloat = 12) -> some View { if let i = Self.sign(n) { Image(nsImage: i).renderingMode(.template).resizable().scaledToFit().frame(height: high * k).accessibilityLabel(word) } else { Self.line(word, k) } }
    static func line(_ t: String, _ k: CGFloat = 1) -> some View { Text(t).font(.system(size: 9 * k, weight: .bold)).lineLimit(1).fixedSize().padding(.horizontal, 4 * k).frame(height: 12 * k).overlay { RoundedRectangle(cornerRadius: 2.6 * k, style: .continuous).strokeBorder(lineWidth: 1.1 * k) } }
}
/// What a copy was made from, in the same letters and the same frame as the formats beside it. A cinema recording is filled in, so nobody starts one by accident.
struct Stamp: View {
    let make: Make; var k: CGFloat = 1
    var body: some View { if make != .plain { let shape = RoundedRectangle(cornerRadius: 2.6 * k, style: .continuous), words = HStack(spacing: 2.5 * k) { Image(systemName: make.icon).font(.system(size: 7.5 * k, weight: .bold)); Text(make.label).font(.system(size: 9 * k, weight: .bold)) }.lineLimit(1).fixedSize().padding(.horizontal, 4 * k).frame(height: 12 * k)
        Group { if make.poor { words.hidden().overlay { shape.fill() }.overlay { words.blendMode(.destinationOut) }.compositingGroup() } else { words.overlay { shape.strokeBorder(lineWidth: 1.1 * k) } } }.help(make.say).accessibilityElement(children: .ignore).accessibilityLabel(make.origin) } }
}
private struct SpecsKey: EnvironmentKey { static let defaultValue: [String] = [] }
private struct SceneKey: EnvironmentKey { static let defaultValue: CGImage? = nil }
extension EnvironmentValues { var specs: [String] { get { self[SpecsKey.self] } set { self[SpecsKey.self] = newValue } }; var scene: CGImage? { get { self[SceneKey.self] } set { self[SceneKey.self] = newValue } } }

/// HDR where you read it: a click turns it off, another one on again.
struct Bright: View { let name: String; @AppStorage("range", store: Taste.store) private var range = "hdr"; @StateObject private var h = Hover(); final class Hover: ObservableObject { @Published var on = false }
    var body: some View { let on = range != "standard"; Button { range = on ? "standard" : "hdr" } label: { Formats(labels: [name], height: 20, all: true).opacity(on ? 1 : 0.4).padding(.horizontal, 9).frame(height: 30).background(.white.opacity(h.on ? 0.16 : 0), in: .capsule).contentShape(Capsule()) }.buttonStyle(Press()).padding(.horizontal, -9).onHover { h.on = $0 }.animation(Motion.small, value: on).animation(Motion.small, value: h.on)
        .help(on ? "Turn \(name) off" : "Turn \(name) on").accessibilityLabel(name).accessibilityValue(on ? "On" : "Off") } }

/// One line of formats, all in the same letters at the same height. Shows only what you will really see and hear.
struct Formats: View {
    let labels: [String]; var height: CGFloat = 24, all = false; static let light = ["HDR", "HDR10", "HDR10+", "HLG", "Dolby Vision"]
    /// Only names worth showing off. Stereo, surround and HD are plain facts, told inside the panels.
    static let badges: Set = ["4K", "HDR", "HDR10", "HDR10+", "HLG", "Dolby Vision", "Atmos", "Dolby Atmos"]
    static func proud(_ l: [String]) -> [String] { l.filter { badges.contains($0) && (Taste.hdr || !["HDR", "HDR10", "HDR10+", "HLG", "Dolby Vision"].contains($0)) && (!Taste.stereo || !$0.contains("Atmos")) } }
    @AppStorage("range", store: Taste.store) private var range = "hdr"; @AppStorage("space", store: Taste.store) private var space = "full"
    var body: some View {
        let light = ["HDR", "HDR10", "HDR10+", "HLG", "Dolby Vision"], full = ["Atmos", "Dolby Atmos"], size = height * 0.78
        let all = labels.filter { all || Self.badges.contains($0) && (range != "standard" || !light.contains($0)) && (space != "stereo" || !full.contains($0)) }
        let dolby = all.filter { full.contains($0) || $0 == "Dolby Vision" }, plain = all.filter { !dolby.contains($0) }
        HStack(spacing: size * 0.85) {
            ForEach(plain, id: \.self) { Text($0) }
            if !dolby.isEmpty { HStack(spacing: size * 0.42) { DoubleD().frame(width: size * 0.705 * 1.444, height: size * 0.705); ForEach(dolby, id: \.self) { Text($0 == "Dolby Vision" ? "Vision" : "Atmos") } }.accessibilityElement(children: .ignore).accessibilityLabel(dolby.map { $0.hasPrefix("Dolby") ? $0 : "Dolby " + $0 }.joined(separator: ", ")) }
        }.font(.system(size: size, weight: .semibold)).lineLimit(1).fixedSize().frame(height: height)
    }
}

/// The loudness of one player. Ears hear in ratios, so it moves in even steps of what you hear and not of the number behind it. Every player has its own, so one scene can still fade away while the next one rises.
final class Fader {
    let player: AVPlayer; private(set) var heard: Float; private var want: Float, move: Task<Void, Never>? = nil, check: Task<Void, Never>? = nil
    static var quiet: Float = 1   // tests play almost silently
    static var house: Float = 1   // how loud you have it, see `Loud`
    /// The sound stage plays the same beside the film. `share`: how much of what you hear comes from there.
    weak var twin: AVPlayer?; @MainActor var share: Float = 0 { didSet { lay() } }
    @MainActor private func lay() { player.volume = want * (1 - share); twin?.volume = want * share }
    init(_ p: AVPlayer, _ h: Float = 1) { player = p; heard = h; want = pow(h, 2.6) * Self.quiet * Self.house; if want < 1 { p.volume = want } }
    var silent: Bool { heard < 0.15 }
    /// The level lives here and is never read back as truth: a player can answer with an old one for a while. It checks until the player agrees.
    @MainActor func set(_ h: Float) {
        heard = max(0, min(1, h)); want = pow(heard, 2.6) * Self.quiet * Self.house; lay(); guard check == nil else { return }
        check = Task { @MainActor [weak self] in var same = 0
            while same < 10 { try? await Task.sleep(for: .milliseconds(50)); guard let self, !Task.isCancelled else { return }; if abs(self.player.volume - self.want * (1 - self.share)) > 0.004 { self.lay(); same = 0 } else { same += 1 } }
            self?.check = nil }
    }
    @MainActor func glide(to x: Float, over t: Double) {
        move?.cancel(); let from = heard, began = Date()
        move = Task { @MainActor in while !Task.isCancelled { let k = Float(min(1, -began.timeIntervalSinceNow / max(0.01, t))), e = k * k * (3 - 2 * k); self.set(from + (x - from) * e); if k >= 1 { return self.arrive() }; try? await Task.sleep(for: .milliseconds(12)) } }
    }
    /// Stays present at first and only then fades. The film itself keeps its speed.
    @MainActor func sink(over t: Double) {
        move?.cancel(); let from = heard, began = Date()
        move = Task { @MainActor in while !Task.isCancelled { let s = -began.timeIntervalSinceNow, k = Float(min(1, s / t)); self.set(from * (1 - pow(k, 1.9))); if k >= 1 { return self.arrive() }; try? await Task.sleep(for: .milliseconds(15)) } }
    }
    private var ending: (@MainActor () -> Void)? = nil
    /// What happens once it is silent.
    @MainActor func after(_ f: @escaping @MainActor () -> Void) { ending = f; if heard < 0.01 { arrive() } else if move == nil { glide(to: 0, over: 0.3) } }
    @MainActor private func arrive() { move = nil; if heard < 0.01, let f = ending { ending = nil; f() } }
    @MainActor func again() { guard move == nil, heard > 0.99, share == 0 else { return }; player.volume = want * 0.985; Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(40)); guard let self, self.move == nil, self.heard > 0.99 else { return }; self.player.volume = self.want } }
    @MainActor func hold() { move?.cancel(); move = nil }
    @MainActor func reset() { hold(); check?.cancel(); check = nil; heard = 1; want = Self.quiet * Self.house; player.volume = want }
    @MainActor func finish() { hold(); check?.cancel(); check = nil; player.pause(); player.replaceCurrentItem(with: nil) }
}

/// What was playing, so the app comes back to it after a restart. It stays on this Mac and only you can read it.
struct Last: Codable {
    var url: String? = nil
    var hash: String? = nil
    var trackers: [String] = []
    var file: Int? = nil
    var name: String
    var thing: String
    var type: String? = nil
    var id: String? = nil
    var at: Double = 0
    var tries: Int = 0
    var small: String? = nil   // the series and the place of the episode
    var kin: Kin? = nil   // what this version was like, for the next episode
    static let test = ProcessInfo.processInfo.environment["TEST_LAST"]
    private static let place = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/last.json"), still = place.deletingPathExtension().appendingPathExtension("jpg")
    /// A small picture of the scene you were at, so the film comes back out of it and not out of the dark. It goes when the film is left.
    static func keep(_ i: CGImage?) { guard let i, saved != nil else { return }; let d = NSMutableData(); guard let o = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) else { return }; CGImageDestinationAddImage(o, i, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary); guard CGImageDestinationFinalize(o) else { return }; try? (d as Data).write(to: still, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: still.path) }
    /// Going back to something from the history starts from the scene kept there.
    static func adopt(_ u: URL) { try? FileManager.default.removeItem(at: still); try? FileManager.default.createDirectory(at: still.deletingLastPathComponent(), withIntermediateDirectories: true); try? FileManager.default.copyItem(at: u, to: still) }
    static var scene: CIImage? { CIImage(contentsOf: still) }
    static var saved: Last? { (try? Data(contentsOf: place)).flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
    func save() { guard let d = try? JSONEncoder().encode(self) else { return }; try? FileManager.default.createDirectory(at: Self.place.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: Self.place, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.place.path) }
    static func forget() { try? FileManager.default.removeItem(at: place); try? FileManager.default.removeItem(at: still) }
}
