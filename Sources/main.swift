import MetalKit
import Combine
import SwiftUI
import AVFoundation
import ScreenCaptureKit

/// The whole app is one window. The player is a layer over the current scene, never a new window.
struct RootView: View {
    let player: PlayerModel; @ObservedObject var stand: PlayerModel.Stand; let browser: Browser, finder: Finder; @ObservedObject private var inset = Inset.shared   // only what the window itself depends on. The film's clock alone ticks twice a second, and all of Home was built anew with it
    init(player: PlayerModel, browser: Browser, finder: Finder) { self.player = player; stand = player.stand; self.browser = browser; self.finder = finder }
    var body: some View {
        GeometryReader { g in   // the player lies directly below the browsing scene
            let h = g.size.height
            ZStack(alignment: .topLeading) {
            Canvas(b: browser, f: finder, show: player.show, d: .shared, player: player, playFile: pick, play: start, again: again, goOn: goOn).offset(y: player.onStage && !player.show.on ? -h : 0).allowsHitTesting(!player.show.opened).transaction(value: player.show.on) { $0.animation = nil }.zIndex(player.show.on ? 1 : 0)   // during the opening, the film waits behind the page
            if player.visible { PlayerView(model: player) { player.leave() }.frame(width: g.size.width, height: h).offset(y: player.onStage ? 0 : h + (player.front ? 0 : 200)).allowsHitTesting(player.front).transition(.identity).zIndex(0.5) }
            }
        }.ignoresSafeArea().clipShape(Rectangle().inset(by: -240)).frame(minWidth: 560, minHeight: 220).environment(\.colorScheme, .dark).modifier(Fresh())
    }
    /// Plays exactly this version. If it doesn't start, the page comes back, says why, and has the closest well-shared version ready under Play. Nothing starts by itself.
    func start(_ v: Version, _ t: Title) {
        let e = finder.episode, name = Self.name(t, e), at = finder.fresh ? 0 : Diary.shared.place(e?.id ?? t.id) ?? 0; finder.fresh = false; finder.guide.say(nil); player.thing = e == nil ? "film" : "episode"
        player.gaveUp = { [finder, browser, player] why, playing in finder.dead.insert(v.infoHash ?? v.url ?? "")
            let rest = finder.versions.filter { $0.blocked == nil && !finder.dead.contains($0.infoHash ?? $0.url ?? "") }, kin = rest.filter { $0.resolution == v.resolution }, shared = { (x: Version) in x.url != nil || (x.peers ?? 0) >= 5 }
            let o = kin.first(where: shared) ?? rest.first(where: shared) ?? rest.first
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(650)); guard browser.open == t else { return }; if let o { finder.choose(o) }   // the lights are back first
                finder.guide.say((playing ? "The \(player.thing) stopped" : "This version isn't available", why + (o == nil ? " Try again in a little while." : " The closest version is ready below."))) } }
        func go(_ v: Version) { if let dead = ProcessInfo.processInfo.environment["TEST_DEAD"], finder.dead.isEmpty { player.open(torrent: dead, trackers: [], file: nil, title: name) } else if let u = v.url { player.open(u, title: name, at: at) } else if let h = v.infoHash { player.open(torrent: h, trackers: v.trackers, file: v.fileIndex, title: name, at: at) } }
        let type = t.type, id = e?.id ?? t.id; player.library = { [finder] in await finder.subtitles(type, id) }
        if browser.open != nil { Preview.shared.carry(); player.show.begin(player) } else { Preview.shared.hold() }; go(v); player.net.note(v); player.last = Last(url: v.url, hash: v.infoHash, trackers: v.trackers, file: v.fileIndex, name: name, thing: player.thing, type: type, id: id, at: at, small: Self.small(t, e), kin: Kin(v)); Diary.shared.begin(t, e); follow(t, e, Kin(v))
    }
    static func name(_ t: Title, _ e: Episode?) -> String { e?.label ?? t.name }   // an episode goes by its own name
    static func small(_ t: Title, _ e: Episode?) -> String? { e.map { "\(t.name) · \($0.place)" } }
    /// Back into something from the history: the same version, at the same place. If it can't be had any more, the film's page opens and says so.
    func again(_ v: Visit, _ at: Double) {
        if v.last.hash == nil, v.last.url == nil { finder.want = v.episode?.id; let wait = browser.open != nil; browser.turn(to: .history); Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(420)) }; browser.call(v.title) }; return }   // it was begun elsewhere: its page knows the place, and finds something to play it with
        var l = v.last; l.at = at; l.tries = 0; l.name = Self.name(v.title, v.episode); l.small = Self.small(v.title, v.episode); finder.guide.say(nil); Last.adopt(Diary.scene(v.id)); run(l, v.title, v.episode)
    }
    /// Continue on a film's page: the same version at the same place, through the same opening as any other film.
    func goOn(_ v: Visit, _ t: Title) {
        var l = v.last; l.at = v.at; l.tries = 0; let e = finder.episode ?? v.episode; l.name = Self.name(t, e); l.small = Self.small(t, e); finder.guide.say(nil); rescue(l, t, e); Preview.shared.carry(); player.show.begin(player)
        if let h = l.hash { player.open(torrent: h, trackers: l.trackers, file: l.file, title: l.name, at: l.at) } else if let u = l.url { player.open(u, title: l.name, at: l.at) }; player.last = l; Diary.shared.begin(t, e); follow(t, e, l.kin)
    }
    private func run(_ l: Last, _ t: Title, _ e: Episode?) {
        Preview.shared.hold(); rescue(l, t, e)
        if let h = l.hash { player.open(torrent: h, trackers: l.trackers, file: l.file, title: l.name, at: l.at) } else if let u = l.url { player.open(u, title: l.name, at: l.at) }
        player.last = l; Diary.shared.begin(t, e); follow(t, e, l.kin)
    }
    /// What happens if this version gives up, and where its subtitles come from.
    private func rescue(_ l: Last, _ t: Title, _ e: Episode?) {
        player.thing = l.thing; player.gaveUp = { [finder, browser, player] why, playing in if let x = l.hash ?? l.url { finder.dead.insert(x) }
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(650)); if browser.open != t { finder.want = e?.id; browser.turn(to: .history); browser.call(t); try? await Task.sleep(for: .milliseconds(700)) }; guard browser.open == t else { return }
                finder.guide.say((playing ? "The \(player.thing) stopped" : "This version isn't available", why + " Another version can be chosen below.")) } }
        if let type = l.type, let id = l.id { player.library = { [finder] in await finder.subtitles(type, id) } }
    }
    /// Everything about the other episodes while one is playing is in `Onward`. It asks here for the version that carries on best from this one, and says when another episode has taken over.
    func follow(_ t: Title, _ e: Episode?, _ k: Kin?) {
        player.better.know(t, e, player, find: { [finder] in await finder.every(t.type, e?.id ?? t.id).filter { $0.resolution != "Cinema recording" && $0.peers != 0 } }) { [finder, browser] l, v in   // another version has taken over, at the same second
            rescue(l, t, e); if browser.open == t { finder.choose(v) }; Diary.shared.begin(t, e); follow(t, e, l.kin) }
        guard let e else { return player.onward.film(t, player) }; player.onward.follow(t, e, player, known: { [finder, browser] in browser.open == t ? finder.episodes : [] }, find: { [finder] n in if let v = Own.shared.version(n.id) { return v }; return await finder.closest(t.type, n.id, to: k) }) { [finder, browser] l, n in
            rescue(l, t, n); if browser.open == t { finder.guide.choose(n) }; Diary.shared.begin(t, n); follow(t, n, l.kin) }
    }
    func pick(_ t: Title) { let p = NSOpenPanel(); p.message = "Choose a film to play"; if p.runModal() == .OK, let u = p.url { finder.guide.say(nil); player.thing = finder.episode == nil ? "film" : "episode"; player.gaveUp = { [finder] why, _ in Task { @MainActor in try? await Task.sleep(for: .milliseconds(650)); finder.guide.say(("This file can't be played", why)) } }; let type = t.type, id = finder.episode?.id ?? t.id; player.library = { [finder] in await finder.subtitles(type, id) }; if browser.open != nil { Preview.shared.carry(); player.show.begin(player) } else { Preview.shared.hold() }; player.open(u.path, title: t.name); player.last = Last(url: u.path, name: t.name, thing: player.thing, type: type, id: id); Diary.shared.begin(t, finder.episode) } }
}

/// Holds everything on screen. While the window changes shape, the page already has its final size and stays centred, so it is laid out once instead of at every step.
final class Stage: NSView {
    var host: NSView?; var held: NSSize? { didSet { place() } }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); place() }
    private func place() { guard let host else { return }; let z = held ?? bounds.size, f = NSRect(x: ((bounds.width - z.width) / 2).rounded(), y: ((bounds.height - z.height) / 2).rounded(), width: z.width, height: z.height); if host.frame != f { host.frame = f } }
    override var isFlipped: Bool { true }
    /// A film held over the window. Dropped, it plays.
    var dropped: ((URL) -> Void)? { didSet { registerForDraggedTypes([.fileURL]) } }; private var landing: NSView?
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        let l = OwnFile.dragged(s); guard dropped != nil, OwnFile.may(l) else { return [] }; lift(true)
        let v = NSHostingView(rootView: Landing(name: (l.first { OwnFile.is_($0) } ?? l[0]).lastPathComponent)); v.sizingOptions = []; v.frame = bounds; v.autoresizingMask = [.width, .height]; v.alphaValue = 0; addSubview(v); landing = v
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; v.animator().alphaValue = 1 }; return .copy
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { landing == nil ? [] : .copy }
    override func draggingExited(_ s: NSDraggingInfo?) { lift(false) }
    override func draggingEnded(_ s: NSDraggingInfo) { lift(false) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { let u = OwnFile.find(OwnFile.dragged(s)); lift(false); guard let u, let dropped else { return false }; DispatchQueue.main.async { dropped(u) }; return true }
    private func lift(_ now: Bool) { guard let v = landing else { return }; landing = nil; if now { v.removeFromSuperview(); return }; NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; v.animator().alphaValue = 0 }) { v.removeFromSuperview() } }
}

/// Moves the window's edges in step with the screen.
final class Glide: NSObject {
    private var link: CADisplayLink?, from = NSRect.zero, to = NSRect.zero, began = 0.0, long = 0.7, done: (() -> Void)?; private weak var window: NSWindow?; private weak var stage: Stage?
    func go(_ w: NSWindow, _ s: Stage, to f: NSRect, in t: Double, _ done: @escaping () -> Void) {
        link?.invalidate(); link = nil; window = w; stage = s; from = w.frame; to = f; long = t; self.done = done; guard t > 0, from != f else { w.setFrame(f, display: true); s.held = nil; done(); return }
        s.held = w.contentRect(forFrameRect: f).size; began = 0; let l = s.displayLink(target: self, selector: #selector(step)); l.add(to: .main, forMode: .common); link = l
    }
    @objc private func step(_ l: CADisplayLink) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return end() }; if began == 0 { began = l.targetTimestamp - 1 / 60 }; let x = min(1, (l.targetTimestamp - began) / long), k = Self.ease(x)
        func at(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * k).rounded() }
        let a = at(from.minX, to.minX), b = at(from.minY, to.minY), c = at(from.maxX, to.maxX), d = at(from.maxY, to.maxY); window.setFrame(x >= 1 ? to : NSRect(x: a, y: b, width: c - a, height: d - b), display: false); if x >= 1 { end() }
    }
    private func end() { link?.invalidate(); link = nil; stage?.held = nil; let d = done; done = nil; d?() }
    /// Leaves quickly and settles for a long time.
    private static func ease(_ x: Double) -> CGFloat { var u = x; for _ in 0..<8 { let v = 1 - u, e = 3 * v * v * u * 0.3 + 3 * v * u * u * 0.1 + u * u * u - x; let g = 3 * v * v * 0.3 + 6 * v * u * (0.1 - 0.3) + 3 * u * u * 0.9; if abs(g) < 1e-6 { break }; u = min(1, max(0, u - e / g)) }; let v = 1 - u; return CGFloat(3 * v * u * u + u * u * u) }
}

/// Tests draw as the active window would, while staying behind yours.
final class TestWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true } }

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    func windowWillEnterFullScreen(_ n: Notification) { window.toolbar = nil; browser.full = true }
    func windowWillExitFullScreen(_ n: Notification) { window.toolbar = NSToolbar(); browser.full = false }
    func windowDidExitFullScreen(_ n: Notification) { shape(film) }
    func windowDidChangeOcclusionState(_ n: Notification) { Preview.shared.rest() }
    func applicationDidBecomeActive(_ n: Notification) { Preview.shared.rest() }
    func applicationDidResignActive(_ n: Notification) { Preview.shared.rest() }
    private var film: CGSize?, home: NSSize?; let stage = Stage(), glide = Glide()
    /// While a film plays, the window has exactly its shape, so the picture reaches every edge. Afterwards the window gets its old shape back.
    func shape(_ z: CGSize?) {
        film = z; guard let window, !window.styleMask.contains(.fullScreen) else { return }; var f = window.frame; let mid = NSPoint(x: f.midX, y: f.midY), room = (window.screen ?? NSScreen.main)?.visibleFrame ?? f
        window.contentResizeIncrements = NSSize(width: 1, height: 1)   // also releases a fixed shape
        if let z, z.width > 0, z.height > 0 { if home == nil { home = f.size }; f.size.height = (f.width * z.height / z.width).rounded(); if f.height > room.height { f.size = NSSize(width: (room.height * z.width / z.height).rounded(), height: room.height) }; window.contentMinSize = NSSize(width: 640, height: (640 * z.height / z.width).rounded()) }
        else if let h = home { home = nil; f.size.width = min(max(900, f.width), room.width); f.size.height = min(max(600, (f.width * h.height / h.width).rounded()), room.height); window.contentMinSize = NSSize(width: 900, height: 600) } else { return }
        f.origin = NSPoint(x: min(max(room.minX, mid.x - f.width / 2), room.maxX - f.width).rounded(), y: min(max(room.minY, mid.y - f.height / 2), room.maxY - f.height).rounded())
        glide.go(window, stage, to: f, in: Motion.calm ? 0 : 0.7) { [weak self] in if let z = self?.film, !window.styleMask.contains(.fullScreen) { window.contentAspectRatio = z } }
    }
    let player = PlayerModel(), browser = Browser(), finder = Finder(); var window: NSWindow!; private weak var opening: Opening?; var tested: Opening?
    func applicationDidFinishLaunching(_ n: Notification) {
        _ = Lamp.shared   // gets the light ready in the background
        Splice.prime()
        Vault.setup(); Day.shared.follow()
        MainActor.assumeIsolated { let l = Later.shared; l.busy = { [player] in player.visible && !(player.ready && player.duration > 0 && player.stream == nil && player.last?.url?.hasPrefix("/") == true) }; l.away = { !NSApp.isActive }; l.nudge = { NSApp.requestUserAttention(.informationalRequest) }; l.told = { [finder] in DispatchQueue.main.async { finder.refresh() } }; l.start() }
        #if LIVE
        Live.start(browser)
        #endif
        if let i = CommandLine.arguments.firstIndex(of: "--self-test"), CommandLine.arguments.count > i + 1 { SelfTest.run(player, CommandLine.arguments[i + 1]); return }
        window = (ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? TestWindow.self : NSWindow.self).init(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.isReleasedWhenClosed = false; window.backgroundColor = .black; window.title = "Velvet"; if ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { window.title = "Test"; window.titleVisibility = .visible; NSApp.dockTile.badgeLabel = "Test" }   // so nobody takes a test window for the real app
        window.toolbar = NSToolbar(); window.toolbarStyle = .unified; window.titlebarSeparatorStyle = .none; window.delegate = self   // an empty toolbar centres the window buttons in the glass
        let host = NSHostingView(rootView: RootView(player: player, browser: browser, finder: finder)); host.safeAreaRegions = []; host.sizingOptions = []; window.contentMinSize = NSSize(width: 900, height: 600); player.shape = { [weak self] z in self?.shape(z) }; player.home = { [browser] in browser.open != nil && browser.place != .settings }; stage.host = host; stage.addSubview(host); stage.dropped = { [weak self] u in MainActor.assumeIsolated { self?.show(u) } }; window.contentView = stage; window.center(); if ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { window.orderBack(nil); for (n, o) in [(NSApplication.didBecomeActiveNotification, NSApp as Any), (NSWindow.didBecomeKeyNotification, window as Any), (NSWindow.didBecomeMainNotification, window as Any)] { NotificationCenter.default.post(name: n, object: o) } } else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }   // tests stay behind everything
        MainActor.assumeIsolated { Later.shared.open = { [weak self] j in guard let self else { return }; NSApp.activate(ignoringOtherApps: true); self.window.makeKeyAndOrderFront(nil); guard !self.player.front, self.browser.open?.id != j.title.id else { return }; self.finder.want = j.episode?.id; let wait = self.browser.open != nil; self.browser.turn(to: .history); Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(420)) }; self.browser.call(j.title) } } }
        // Out of the icon into the films. Not on the way back into a film, and not for anybody who wants less motion
        if !Motion.calm, ProcessInfo.processInfo.environment["TEST_PART"] == "opening" || ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil && Last.saved == nil && handed == nil { let seen = UserDefaults.standard.bool(forKey: "opened"); if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil { UserDefaults.standard.set(true, forKey: "opened") }; open(full: ProcessInfo.processInfo.environment["TEST_HALF"].map { $0 == "full" } ?? !seen) }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in guard let self else { return e }; return MainActor.assumeIsolated { Hall.shared.swipe(e, self.browser) } ? nil : e }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, player, browser, finder] e in
            if let w = e.window, let own = self?.window, w !== own { return e }   // a question on top handles its own keys
            if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "k", !player.front { browser.toggleSearch(); return nil }
            if !player.front, !e.modifierFlags.contains(.command) {
                if MainActor.assumeIsolated({ Album.shared.key(e.keyCode) || Screening.shared.key(e.keyCode) }) { return nil }
                if Ask.shared.open { switch e.keyCode { case 53: Ask.shared.shut(); case 125: Ask.shared.step(1); case 126: Ask.shared.step(-1); case 123, 124: withAnimation(Motion.small) { Ask.shared.load = e.keyCode == 124 }; case 36, 49, 76: Ask.shared.take(); default: return e }; return nil }
                if e.keyCode == 53, finder.quality { finder.toggleQuality(false); return nil }
                if finder.quality, e.keyCode == 123 || e.keyCode == 124 { finder.step(e.keyCode == 123 ? -1 : 1, 0); return nil }
                if finder.quality, e.keyCode == 125 || e.keyCode == 126 { finder.step(0, e.keyCode == 125 ? 1 : -1); return nil }
                if browser.place == .history, browser.open == nil, MainActor.assumeIsolated({ Past.hand.key(e) }) { return nil }
                if browser.place == .ask, browser.open == nil, e.keyCode == 53, MainActor.assumeIsolated({ Usher.shared.busy }) { MainActor.assumeIsolated { Usher.shared.stop() }; return nil }
                if browser.place == .ask, browser.open == nil, MainActor.assumeIsolated({ !Usher.shared.busy && Usher.shared.draft.isEmpty && Foyer.shared.key(e.keyCode) }) { return nil }
                if browser.place != .home, browser.open == nil || browser.place == .settings { if e.keyCode == 53 { browser.back(); return nil }; return e }   // a page handles its own keys
                if e.window?.firstResponder is NSTextView { if e.keyCode == 53, browser.searching { browser.back(); return nil }; return e }   // typing
                if e.keyCode == 53, Preview.shared.wide { Preview.shared.watch(false); return nil }
                if e.keyCode == 53, browser.open != nil || browser.searching { browser.back(); return nil }; if e.keyCode == 53, Perch.shared.up { Perch.shared.lower(); return nil }
                if Preview.shared.wide { MainActor.assumeIsolated { switch e.keyCode { case 49: Booth.shared.toggle(); case 123: Booth.shared.skip(-10); case 124: Booth.shared.skip(10); case 3: NSApp.keyWindow?.toggleFullScreen(nil); case 36, 125: Preview.shared.watch(false); default: break } }; return nil }
                if browser.open != nil, [116, 121].contains(e.keyCode) || finder.guide.parts.count < 2 && [125, 126].contains(e.keyCode) { Ride.shared.step([121, 125].contains(e.keyCode) ? browser.room.height * 0.7 : -browser.room.height * 0.7); return nil }
                if browser.open != nil { switch e.keyCode { case 36, 49: finder.go?(); return nil; case 123: finder.guide.step(-1); return nil; case 124: finder.guide.step(1); return nil; case 125: finder.guide.turn(to: finder.guide.at + 1); return nil; case 126: finder.guide.turn(to: finder.guide.at - 1); return nil; default: return e } }
                guard !browser.searching else { return e }
                switch e.keyCode { case 123: browser.move(-1, 0); case 124: browser.move(1, 0); case 125: browser.move(0, 1); case 126: browser.move(0, -1); case 36: browser.enter(); default: return e }
                return nil }
            guard player.front, !e.modifierFlags.contains(.command) else { return e }; if MainActor.assumeIsolated({ player.onward.key(e) }) { return nil }
            switch e.keyCode { case 49: player.toggle(); case 123: player.skip(-10); case 124: player.skip(10); case 3: NSApp.keyWindow?.toggleFullScreen(nil); case 35: MainActor.assumeIsolated { Inset.shared.begin(player) }
            case 125, 126: MainActor.assumeIsolated { Loud.shared.step(e.keyCode == 126 ? 0.0625 : -0.0625, player) }; case 46: MainActor.assumeIsolated { Loud.shared.hush(player) }
            case 53 where player.tray != .none: player.show(.none)
            case 53: if NSApp.keyWindow?.styleMask.contains(.fullScreen) == true { return e }; player.leave()
            default: return e }; return nil }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [player, browser, finder] e in MainActor.assumeIsolated { player.front && player.onward.scroll(e) || !player.front && browser.place != .settings && (browser.open != nil ? !finder.quality && Ride.shared.scroll(e) { finder.guide.scroll($0) } : browser.scroll(e)) } ? nil : e }
        #if TESTS
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOTS"] { Task { @MainActor in await self.snapshots(dir) } }
        #endif
        MainActor.assumeIsolated { Awake.shared.mind(player); Remote.shared.mind(player); Own.shared.choose = { [weak self] in self?.choose(nil) }; Own.shared.look(); Own.shared.play = { [weak self] t in if let f = Own.shared.film(t.id) { self?.show(URL(fileURLWithPath: f.path)) } }; Offline.shared.back = { [browser] in if browser.problem != nil { Task { await browser.start() } } }; Offline.shared.watch()
            Herald.shared.show = { [weak self] id in guard let self, let t = Diary.shared.visits.first(where: { $0.title.id == id })?.title else { return }; NSApp.activate(ignoringOtherApps: true); self.window.makeKeyAndOrderFront(nil); guard !self.player.front, self.browser.open?.id != id else { return }; let wait = self.browser.open != nil; self.browser.turn(to: .history); Task { @MainActor in if wait { try? await Task.sleep(for: .milliseconds(420)) }; self.browser.call(t) } }
            owned = [Own.shared.$films.receive(on: DispatchQueue.main).sink { [finder] _ in MainActor.assumeIsolated { finder.mine() } }, NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { _ in MainActor.assumeIsolated { Own.shared.look() } }] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Depth.shared.wake() }   // ready before the first jump
        // Back to the film that was playing when the app closed. If it doesn't start three times in a row, it is let go
        up = true; if let u = handed { handed = nil; MainActor.assumeIsolated { show(u) } }
        else if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil || Last.test != nil, var l = Last.saved { l.tries += 1; if l.tries > 3 { Last.forget() } else { l.save(); Task { @MainActor [player, finder] in try? await Task.sleep(for: .milliseconds(250)); guard !player.visible else { return }
            player.thing = l.thing; player.gaveUp = { _, _ in }; if let t = l.type, let id = l.id { player.library = { await finder.subtitles(t, id) } }
            if let h = l.hash { player.open(torrent: h, trackers: l.trackers, file: l.file, title: l.name, at: l.at) } else if let u = l.url { player.open(u, title: l.name, at: l.at) }; player.last = l
            if let v = Diary.shared.visits.first(where: { $0.last.key == l.key }), let root = (self.stage.host as? NSHostingView<RootView>)?.rootView { Diary.shared.begin(v.title, v.episode); root.follow(v.title, v.episode, l.kin) } } } }   // only now: opening a film clears what belonged to the one before
        let menu = NSMenu(), app = NSMenuItem(), sub = NSMenu(), edit = NSMenuItem(), es = NSMenu(title: "Edit")
        sub.addItem(withTitle: "Quit Velvet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); app.submenu = sub
        let file = NSMenuItem(), fs = NSMenu(title: "File"), choose = NSMenuItem(title: "Open…", action: #selector(choose(_:)), keyEquivalent: "o"); choose.target = self; fs.addItem(choose); file.submenu = fs
        es.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); es.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"); edit.submenu = es
        // The same places as in the sidebar, with the shortcuts Mac apps use for them
        let set = NSMenuItem(title: "Settings…", action: #selector(settings), keyEquivalent: ","); sub.insertItem(set, at: 0); sub.insertItem(.separator(), at: 1)
        let view = NSMenuItem(), vs = NSMenu(title: "View"); strip.keyEquivalentModifierMask = [.control, .command]; vs.addItem(strip); vs.addItem(.separator())
        vs.addItem(withTitle: "Home", action: #selector(toHome), keyEquivalent: "1"); vs.addItem(withTitle: "Ask Velvet", action: #selector(talk), keyEquivalent: "j"); vs.addItem(withTitle: "Library", action: #selector(library), keyEquivalent: "2"); vs.addItem(withTitle: "History", action: #selector(history), keyEquivalent: "y"); view.submenu = vs
        let again = NSMenuItem(title: "Play Opening", action: #selector(replay), keyEquivalent: ""); sub.insertItem(again, at: 1); for m in [set, again] + vs.items { m.target = self }
        menu.items = [app, file, edit, view]; NSApp.mainMenu = menu
    }
    private var owned: [AnyCancellable] = []
    private var handed: URL?, up = false   // a film that opened the app itself
    func application(_ a: NSApplication, open l: [URL]) { guard let u = OwnFile.find(l.filter(\.isFileURL)) else { return }; if up { MainActor.assumeIsolated { show(u) } } else { handed = u } }
    /// Plays a file of your own, whatever is on. It belongs to no page, so if it can't be played, the player itself says why.
    @MainActor func show(_ file: URL) { let u = URL(fileURLWithPath: Own.path(file))
        opening?.end(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); finder.toggleQuality(false); Preview.shared.hold()
        let n = OwnFile.name(u), known = Own.shared.films.first { $0.path == u.path && $0.known }; player.gaveUp = nil
        if let known { return begin(known, at: Diary.shared.place(known.id) ?? 0, fresh: true) }
        player.thing = "film"; player.library = nil; player.open(u.path, title: n, at: Diary.shared.place("own/" + u.path) ?? 0); player.last = Last(url: u.path, name: n, thing: "film")
        Task { @MainActor in let f = await Own.shared.know(u); guard player.visible, player.last?.url == u.path else { return }; begin(f, at: player.time, fresh: false)   // it runs already, and only now learns its name
            if let p = Diary.shared.place(f.id), player.time < 20, p > player.time + 30 { for _ in 0..<80 where !player.ready { try? await Task.sleep(for: .milliseconds(100)) }; if player.last?.url == u.path { player.seek(to: p) } } }
    }
    /// A film of your own, as what it is.
    @MainActor private func begin(_ f: Own.Film, at: Double, fresh: Bool) {
        let t = f.title, e = f.episode, name = RootView.name(t, e), k = Own.version(f).map { Kin($0) }; player.thing = e == nil ? "film" : "episode"; if f.known { player.library = { [finder] in await finder.subtitles(t.type, f.id) } } else { player.library = nil }
        if fresh { player.open(f.path, title: name, at: at) } else if player.title != name { withAnimation(Motion.travel) { player.title = name } }
        player.last = Last(url: f.path, name: name, thing: player.thing, type: f.known ? t.type : nil, id: f.id, at: at, small: RootView.small(t, e), kin: k); Diary.shared.begin(t, e)
        if f.known, let root = (stage.host as? NSHostingView<RootView>)?.rootView { root.follow(t, e, k) }
    }
    @MainActor @objc private func choose(_ s: Any?) {
        let p = NSOpenPanel(); p.message = "Choose a film, or the folder you keep your films in"; p.canChooseDirectories = true
        p.beginSheetModal(for: window) { [weak self] r in guard r == .OK, let u = p.url else { return }; MainActor.assumeIsolated { if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { Own.shared.add(u); self?.browser.turn(to: .library) } else if let f = OwnFile.find([u]) { self?.show(f) } else { NSSound.beep() } } }
    }
    /// The films come to rest while the light parts in front of them.
    private func open(full: Bool) {
        guard opening == nil, let host = stage.host else { return }; let o = Opening(stage.bounds, full: full); stage.addSubview(o); opening = o; if ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { tested = o }
        o.parting = { [weak host] in guard let l = host?.layer else { return }; let z = l.bounds.size, a = CABasicAnimation(keyPath: "transform"), k: CGFloat = 1.07, p = l.anchorPoint; a.fromValue = CATransform3DConcat(CATransform3DMakeScale(k, k, 1), CATransform3DMakeTranslation(z.width * (p.x - 0.5) * (k - 1), z.height * (p.y - 0.5) * (k - 1), 0)); a.toValue = CATransform3DIdentity; a.duration = full ? 2.2 : 1.35; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.24, 1); l.add(a, forKey: "opening") }
        o.begin()
    }
    @MainActor @objc private func replay() { open(full: true) }
    private let strip = NSMenuItem(title: "Hide Sidebar", action: #selector(toggleStrip), keyEquivalent: "s")
    @MainActor @objc private func toggleStrip() { browser.toggleStrip() }
    @MainActor @objc private func talk() { browser.ask(about: browser.inside ? browser.open : nil) }
    @MainActor @objc private func settings() { browser.turn(to: .settings) }
    @MainActor @objc private func library() { browser.turn(to: .library) }
    @MainActor @objc private func history() { browser.turn(to: .history) }
    @MainActor @objc private func toHome() { browser.home() }
    func validateMenuItem(_ m: NSMenuItem) -> Bool { if m.action == #selector(choose(_:)) { return true }; if m === strip { m.title = browser.inside ? browser.peek ? "Hide Sidebar" : "Show Sidebar" : browser.strip ? "Sidebar at the Top" : "Sidebar on the Left" }; return !player.front }   // while a film plays, nothing moves behind it
    /// Development only: steps through the scenes, capturing this window at rest and in motion.
    static var watching: [AnyCancellable] = []
    static let quick = ProcessInfo.processInfo.environment["TEST_COUNT"] != nil
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !CommandLine.arguments.contains("--self-test") }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { player.close(quit: true) }; Torrent.quit() }
}

/// Silent check used while developing: plays, jumps around, and saves the frame shown after each jump.
enum SelfTest {
    static func run(_ m: PlayerModel, _ src: String) {
        setvbuf(stdout, nil, _IOLBF, 0); m.player.isMuted = true; let began = Date()
        Task { @MainActor in
            if src.count == 40, !src.contains("/") { m.open(torrent: src, trackers: [], file: nil, title: "Test") } else { m.open(src, title: "Test") }; while !m.ready && m.error == nil { try? await Task.sleep(for: .milliseconds(10)) }
            if let e = m.error { print("FAIL", e); exit(1) }
            print(String(format: "ready in %.2f s | %@ | %@ | %.1f s long", -began.timeIntervalSinceNow, m.picture, m.sound, m.duration))
            let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); m.player.currentItem!.add(out); try? await Task.sleep(for: .seconds(2)); print(String(format: "playing at %.2f", m.player.currentTime().seconds))
            for t in [0.5, 0.92, 0.1, 0.501].map({ $0 * m.duration }) {   // same code path as the buttons
                let t0 = Date(); m.seek(to: t); while m.seeking { try? await Task.sleep(for: .milliseconds(5)) }; let ms = -t0.timeIntervalSinceNow * 1000
                while m.player.currentTime().seconds < t + 0.05, -t0.timeIntervalSinceNow < 8 { try? await Task.sleep(for: .milliseconds(5)) }
                let moving = -t0.timeIntervalSinceNow * 1000; try? await Task.sleep(for: .seconds(1.5)); var shown = CMTime.invalid; let now = m.player.currentTime(); _ = out.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: &shown)
                print(String(format: "jump to %.2f: picture %.0f ms, moving again %.0f ms, 1.5 s later at %.2f (frame %.2f), buffer %d MB", t, ms, moving, now.seconds, shown.seconds, (m.engine?.bufferedBytes ?? 0) >> 20))
            }
            if let ev = m.player.currentItem?.errorLog()?.events, !ev.isEmpty { print("player warnings:", ev.map { "\($0.errorStatusCode) \($0.errorComment ?? "")" }) }
            m.close(); print("DONE"); Torrent.quit()
        }
    }
}
final class Beat: NSObject { let f: (Double) -> Void; init(_ f: @escaping (Double) -> Void) { self.f = f }; @objc func tick(_ l: CADisplayLink) { f(l.timestamp) } }
/// Lets hidden tests draw exactly what the front window would show.
final class TestApp: NSApplication { override var isActive: Bool { true }; override var keyWindow: NSWindow? { (delegate as? AppDelegate)?.window }; override var mainWindow: NSWindow? { keyWindow } }
// The glass is the Mac's own, as set in System Settings. Earlier versions kept their own tint; it is let go.
for k in ["glass", "NSGlassTintAmount"] { UserDefaults.standard.removeObject(forKey: k) }
let app = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? TestApp.shared : NSApplication.shared; if let l = ProcessInfo.processInfo.environment["TEST_LIGHT"] { app.appearance = NSAppearance(named: l == "1" ? .aqua : .darkAqua) }
 let delegate = AppDelegate(); app.delegate = delegate
app.setActivationPolicy(CommandLine.arguments.contains("--self-test") ? .prohibited : ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? .accessory : .regular); app.run()
