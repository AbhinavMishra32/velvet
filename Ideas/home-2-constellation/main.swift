import SwiftUI
import AVFoundation

/// The whole app is one window. The player is a layer over the current scene, never a new window.
struct RootView: View {
    @ObservedObject var player: PlayerModel; let browser: Browser, finder: Finder
    var body: some View {
        GeometryReader { g in   // the player lies directly below the browsing scene
            let h = g.size.height
            Canvas(b: browser, f: finder, playFile: pick, play: start).offset(y: player.onStage ? -h : 0)
            if player.visible { PlayerView(model: player) { player.leave() }.frame(width: g.size.width, height: h).offset(y: player.onStage ? 0 : h).transition(.identity) }
            Dock(b: browser, f: finder, player: player)
        }.ignoresSafeArea().clipped().frame(minWidth: 900, minHeight: 600).preferredColorScheme(.dark)
    }
    /// `fallback`: when a version doesn't start, quietly move on to the next best one.
    func start(_ v: Version, _ t: Title, _ fallback: Bool) {
        let name = finder.episode.map { "\(t.name)  S\($0.season ?? 0) E\($0.index)" } ?? t.name
        var queue = fallback ? Array(finder.versions.filter { $0.blocked == nil && $0.id != v.id && ($0.peers ?? 1) > 0 }.prefix(3)) : []
        func go(_ v: Version) { if let u = v.url { player.open(u, title: name) } else if let h = v.infoHash { player.open(torrent: h, trackers: v.trackers, file: v.fileIndex, title: name) } }
        player.next = fallback ? { guard !queue.isEmpty, player.visible else { return false }; go(queue.removeFirst()); player.progress = "Trying another version…"; return true } : nil
        go(v)
    }
    func pick(_ t: Title) { let p = NSOpenPanel(); p.message = "Choose an MKV file to play"; if p.runModal() == .OK, let u = p.url { player.next = nil; player.open(u.path, title: t.name) } }
}

/// Tests draw as the active window would, while staying behind yours.
final class TestWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true } }

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    func windowWillEnterFullScreen(_ n: Notification) { window.toolbar = nil; browser.full = true }
    func windowWillExitFullScreen(_ n: Notification) { window.toolbar = NSToolbar(); browser.full = false }
    let player = PlayerModel(), browser = Browser(), finder = Finder(); var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--self-test"), CommandLine.arguments.count > i + 1 { SelfTest.run(player, CommandLine.arguments[i + 1]); return }
        window = (ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? TestWindow.self : NSWindow.self).init(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.isReleasedWhenClosed = false; window.backgroundColor = .black; window.title = "AtmosCinema"
        window.toolbar = NSToolbar(); window.toolbarStyle = .unified; window.titlebarSeparatorStyle = .none; window.delegate = self   // an empty toolbar centres the window buttons in the glass
        let host = NSHostingView(rootView: RootView(player: player, browser: browser, finder: finder)); host.safeAreaRegions = []; window.contentView = host; window.center(); if ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { window.orderBack(nil); for (n, o) in [(NSApplication.didBecomeActiveNotification, NSApp as Any), (NSWindow.didBecomeKeyNotification, window as Any), (NSWindow.didBecomeMainNotification, window as Any)] { NotificationCenter.default.post(name: n, object: o) } } else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }   // tests stay behind everything
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [player, browser, finder] e in
            if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "k", !player.visible { browser.toggleSearch(); return nil }
            if !player.visible, !e.modifierFlags.contains(.command) {
                if e.keyCode == 53, finder.quality { finder.toggleQuality(false); return nil }
                if e.keyCode == 53, finder.panel != .none { finder.show(.none); return nil }
                if finder.panel != .none { return e }   // the open list handles its own keys
                if e.window?.firstResponder is NSTextView { if e.keyCode == 53, browser.searching { browser.back(); return nil }; return e }   // typing
                if e.keyCode == 53, browser.open != nil || browser.searching || browser.zoom < 0.4 { browser.back(); return nil }
                guard !browser.searching else { return e }
                switch e.keyCode { case 123: browser.move(-1, 0); case 124: browser.move(1, 0); case 125: browser.move(0, 1); case 126: browser.move(0, -1); case 36: browser.enter(); default: return e }
                return nil }
            guard player.visible, !e.modifierFlags.contains(.command) else { return e }
            switch e.keyCode { case 49: player.toggle(); case 123: player.skip(-10); case 124: player.skip(10); case 3: NSApp.keyWindow?.toggleFullScreen(nil)
            case 53: if NSApp.keyWindow?.styleMask.contains(.fullScreen) == true { return e }; player.leave()
            default: return e }; return nil }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [player, browser, finder] e in MainActor.assumeIsolated { !player.visible && finder.panel == .none && browser.scroll(e) } ? nil : e }
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOTS"] { Task { @MainActor in await self.snapshots(dir) } }
        let menu = NSMenu(), app = NSMenuItem(), sub = NSMenu(), edit = NSMenuItem(), es = NSMenu(title: "Edit")
        sub.addItem(withTitle: "Quit AtmosCinema", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); app.submenu = sub
        es.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); es.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"); edit.submenu = es
        menu.items = [app, edit]; NSApp.mainMenu = menu
    }
    /// Development only: steps through the scenes, capturing this window at rest and in motion.
    @MainActor func snapshots(_ dir: String) async {
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func snap(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", "\(dir)/\(n).png"]; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit()
            if p.terminationStatus != 0, let v = window.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(n)-flat.png")) } }   // with the screen locked: no glass, but the layout is right
        if let h = ProcessInfo.processInfo.environment["TEST_TORRENT"] {
            player.player.volume = 0; player.open(torrent: h, trackers: [], file: nil, title: "Sintel"); for _ in 0..<250 where !player.ready && player.error == nil { await wait(100) }
            await wait(2500); player.wake(); snap("t1"); for f in [0.35, 0.8] { let q0 = Date(); player.seek(to: player.duration * f); while player.seeking { await wait(5) }; print("plain jump: \(Int(-q0.timeIntervalSinceNow * 1000)) ms"); await wait(500) }; var t = 0.0; for f in [0.2, 0.92] { t = player.duration * f; player.aim(at: t, dragging: true); await wait(900); let q0 = Date(); player.scrub(false); player.net.aim = nil; while player.seeking { await wait(5) }; print("dragged jump: \(Int(-q0.timeIntervalSinceNow * 1000)) ms"); await wait(500) }; t = player.duration * 0.62; player.aim(at: t, dragging: true); await wait(350); snap("t2"); let d0 = Date(); await wait(900); snap("t3"); print("under the lens after \(Int(-d0.timeIntervalSinceNow * 1000)) ms of dragging:", player.net.cells.map { Int($0 * 9) })
            let s0 = Date(); player.scrub(false); player.net.aim = nil; while player.seeking { await wait(5) }; print("picture after release: \(Int(-s0.timeIntervalSinceNow * 1000)) ms"); await wait(1500); player.wake(); player.net.hovering = true; await wait(600); snap("t4")
            print("track", player.net.track.filter { $0 > 0.9 }.count, "of", player.net.track.count, player.net.crowd, player.net.rate); NSApp.terminate(nil); return }
        for _ in 0..<150 where !browser.arrived { await wait(100) }
        await wait(1800); if ProcessInfo.processInfo.environment["TEST_PART"] != "film" { snap("0-home"); print("dark logos:", browser.tiles.values.filter(\.dark).map(\.title.name), "pictures:", browser.tiles.values.filter { $0.art != nil }.count, "of", browser.stars.count); browser.move(1, 0); await wait(230); snap("0-moving"); await wait(1500); snap("0-second"); browser.move(-1, -1); await wait(1700); snap("0-third"); let was = browser.mode; browser.choose("wall"); await wait(1500); snap("0-wall"); browser.choose("stars"); browser.mode = was; await wait(1500); finder.show(.settings); await wait(900); snap("0-settings"); finder.show(.none); browser.toggleSearch(); browser.query = "dune"; browser.queryChanged(); await wait(2200); snap("0-search"); browser.home(); await wait(900); let b0 = browser.focus!.name; browser.move(0, 1); await wait(1500); print("moved from", b0, "to", browser.focus!.name, "| stars", browser.stars.count, "| seats clash:", Set(browser.stars.map(\.seat)).count != browser.stars.count); NSApp.terminate(nil); return }
        let t = browser.focus!; browser.enter(); await wait(230); snap("0-flying"); for _ in 0..<60 where finder.versions.isEmpty { await wait(50) }
        await wait(1500); snap("1-title"); await wait(500); finder.toggleQuality(true); await wait(110); snap("2-split"); await wait(1200); snap("3-bubbles"); await wait(400)
        finder.toggleQuality(false); await wait(60); snap("4-merge"); await wait(900); finder.show(.versions); await wait(900); finder.pointed = finder.versions.first?.id; await wait(500); snap("5-all"); await wait(400); finder.show(.sources); await wait(500); snap("6-addons"); await wait(400); finder.show(.none); await wait(800)
        for v in finder.versions { print(v.score, v.blocked ?? "ok", v.labels, v.size, v.peers ?? -1, v.file) }
        player.player.volume = 0; if let v = finder.best, let u = v.url { print("plays:", v.file); player.open(u, title: t.name) }; for _ in 0..<80 where !player.ready && player.error == nil { await wait(100) }; await wait(1500); player.wake(); player.proof = true; await wait(900); snap("7-playing"); player.proof = false; for n in ["edge1", "edge2"] { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-l", "\(window.windowNumber)", "\(dir)/\(n).png"]; try? p.run(); p.waitUntilExit(); await wait(300) }; fflush(stdout); print("state:", player.ready, player.error ?? "no error", player.sound, String(format: "%.1f s", player.time)); await wait(500); player.seek(to: 20); player.leave(); await wait(300); print("300 ms after Back, playing:", player.player.rate != 0); if let v = finder.best, let u = v.url { player.open(u, title: t.name); player.leave() }; await wait(3000); print("left while loading, still playing:", player.player.rate != 0, "stream open:", player.engine != nil)
        NSApp.terminate(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !CommandLine.arguments.contains("--self-test") }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { player.close() }; Torrent.quit() }
}

/// Silent check used while developing: plays, jumps around, and saves the frame shown after each jump.
enum SelfTest {
    static func run(_ m: PlayerModel, _ src: String) {
        setvbuf(stdout, nil, _IOLBF, 0); m.player.volume = 0; let began = Date()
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
/// Lets hidden tests draw exactly what the front window would show.
final class TestApp: NSApplication { override var isActive: Bool { true }; override var keyWindow: NSWindow? { (delegate as? AppDelegate)?.window }; override var mainWindow: NSWindow? { keyWindow } }
// Glass bends light only at zero tint. This is set for this app alone and leaves the Mac's own setting untouched.
if UserDefaults.standard.string(forKey: "glass") == "system" { UserDefaults.standard.removeObject(forKey: "NSGlassTintAmount") } else { UserDefaults.standard.set("0", forKey: "NSGlassTintAmount"); UserDefaults.standard.setVolatileDomain(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(["NSGlassTintAmount": "0"]) { $1 }, forName: UserDefaults.argumentDomain) }
let app = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? TestApp.shared : NSApplication.shared; let delegate = AppDelegate(); app.delegate = delegate
app.setActivationPolicy(CommandLine.arguments.contains("--self-test") ? .prohibited : ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil ? .accessory : .regular); app.run()
