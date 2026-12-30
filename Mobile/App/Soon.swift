import SwiftUI
import AVKit
#if !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif

/// Films that get ready on the phone while you look around. The work is the Mac's own (`Later`); this gives it the phone's manners.
@MainActor enum Soon {
    private static weak var theatre: Theatre?
    static func begin(_ t: Theatre, _ f: Finder) {
        guard theatre == nil else { return }; theatre = t; let l = Later.shared; l.light = true; l.busy = { [weak t] in t.map { $0.show != nil && $0.show?.url == nil || $0.aside != nil } ?? false }; l.away = { UIApplication.shared.applicationState != .active }
        l.told = { [weak f] in DispatchQueue.main.async { f?.refresh(); Errand.shared.look() } }; l.open = { [weak t] j in t?.visit = j.title }
        Task { try? await Task.sleep(for: .seconds(1.5)); l.start(); Errand.shared.look() }
    }
    /// The film goes on loading when its player is closed before the first picture.
    static func entrust(_ s: Show, at t: Double, _ torrent: Torrent?) -> Bool { guard let x = s.title, var l = s.last, l.hash != nil || l.url?.hasPrefix("http") == true else { return false }; l.at = t
        Later.shared.add(l, x, s.episode, labels: l.kin.map { [$0.resolution, $0.look, $0.sound].filter { !$0.isEmpty } } ?? [], bytes: l.kin?.bytes ?? 0, torrent: torrent); return true }
}

/// Lets the loading go on when you leave the app. iOS shows it by itself, in the Dynamic Island and on the lock screen, with a button to stop it. It may also end it; then Velvet goes on as soon as you are back.
@MainActor final class Errand {
    static let shared = Errand()
    #if targetEnvironment(macCatalyst)
    func look() {}
    #else
    private var task: BGContinuedProcessingTask?, asked = "", work: Task<Void, Never>?
    private static let stem = (Bundle.main.bundleIdentifier ?? "local.velvet.mobile") + ".load."
    /// Called whenever the list changes. iOS only takes this from an app that is in front.
    func look() {
        guard let j = Later.shared.jobs.first(where: { $0.step == .waiting }) else { return }; guard task == nil, asked.isEmpty, UIApplication.shared.applicationState == .active else { return }
        let id = Self.stem + UUID().uuidString; asked = id
        guard BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main, launchHandler: { t in MainActor.assumeIsolated { guard let t = t as? BGContinuedProcessingTask else { return t.setTaskCompleted(success: false) }; self.run(t) } }) else { asked = ""; return }
        let r = BGContinuedProcessingTaskRequest(identifier: id, title: j.full, subtitle: "Getting ready"); r.strategy = .queue
        do { try BGTaskScheduler.shared.submit(r) } catch { asked = ""; if Bench.e["REAL"] != nil { print("ERRAND", error) } }
    }
    private func run(_ t: BGContinuedProcessingTask) {
        task = t; t.progress.totalUnitCount = 1000; t.expirationHandler = { DispatchQueue.main.async { MainActor.assumeIsolated { self.end(false) } } }
        work = Task { var said = "", crept: Int64 = 0; while !Task.isCancelled { let l = Later.shared
            guard let j = l.jobs.first(where: { $0.id == l.live.id && $0.step == .waiting }) ?? l.jobs.first(where: { $0.step == .waiting }) else { t.progress.completedUnitCount = 1000; return end(true) }
            let w = l.live.id == j.id ? l.live.words : "Getting ready", s = j.full + w; if s != said { said = s; t.updateTitle(j.full, subtitle: w) }
            // it has to move, or iOS takes it for stuck; while people are still being found a thousandth now and then is all there is to say
            let p = Int64((l.live.id == j.id ? l.live.part : 0) * 980); crept = min(990, max(crept + (Int(Date().timeIntervalSince1970) % 5 == 0 ? 1 : 0), p)); t.progress.completedUnitCount = crept
            try? await Task.sleep(for: .seconds(1)) } }
    }
    private func end(_ good: Bool) { work?.cancel(); work = nil; task?.setTaskCompleted(success: good); task = nil; asked = "" }
    #endif
}

/// The film that is getting ready, in the glass above the tabs, where iOS keeps what goes on by itself. A tap shows all of them.
struct Shelfed: ViewModifier {
    @ObservedObject private var later = Later.shared; @Own private var all = false; let play: (Job) -> Void
    func body(content: Content) -> some View {
        content.tabViewBottomAccessory(isEnabled: !later.jobs.isEmpty && !later.quiet) { if let j = later.job(later.fresh) ?? later.job(later.live.id) ?? later.jobs.first { Button { all = true } label: { Waiting(j: j, more: later.jobs.count - 1, play: play) }.buttonStyle(.plain) } }
            .sheet(isPresented: $all) { Pantry(play: { j in all = false; Task { try? await Task.sleep(for: .milliseconds(420)); play(j) } }) }.onChange(of: later.jobs.isEmpty) { _, e in if e { all = false } }
            .sensoryFeedback(trigger: later.jobs.filter { $0.step == .ready }.count) { a, b in b > a ? .success : nil }
    }
}
private struct Waiting: View { let j: Job, more: Int, play: (Job) -> Void; @ObservedObject private var live = Later.shared.live; @Environment(\.tabViewBottomAccessoryPlacement) private var spot; @Environment(\.horizontalSizeClass) private var width
    var body: some View { HStack(spacing: 11) {
        if spot != .inline || width == .regular { Color(white: 0.16).frame(width: 52, height: 30).overlay { Art(url: j.episode?.thumbnail ?? j.title.art, px: 200) }.clipShape(.rect(cornerRadius: 7, style: .continuous)) }   // beside the small dock there is only room for the words
        VStack(alignment: .leading, spacing: 1) { Text(j.full).font(.footnote.weight(.semibold)).lineLimit(1); Text(said).font(.caption2).foregroundStyle(.white.opacity(0.65)).monospacedDigit().contentTransition(.numericText()).lineLimit(1) }
        Spacer(minLength: 6)
        if j.step == .ready { Button { play(j) } label: { Image(systemName: "play.fill").font(.body).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel("Play \(j.full)") } else { LaterRing(part: live.id == j.id ? live.part : 0, ready: false, size: 21).padding(.trailing, 11) }
    }.foregroundStyle(.white).padding(.leading, 12).padding(.trailing, 4).contentShape(Rectangle()).animation(Motion.small, value: live.words) }
    private var said: String { let w = j.step == .ready ? j.ends(Date()).map { "Ready  ·  Ends at " + $0.formatted(date: .omitted, time: .shortened) } ?? "Ready" : j.step == .failed ? "Not available" : live.id == j.id ? live.words : "Next"; return more > 0 && j.step != .ready ? "\(w)  ·  \(more) more" : w }
}
/// All films that are getting ready or wait for you.
private struct Pantry: View { let play: (Job) -> Void; @ObservedObject private var later = Later.shared; @ObservedObject private var live = Later.shared.live; @Environment(\.dismiss) private var dismiss
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 0) {
        HStack { Text("Getting Ready").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader); Spacer(); Button { dismiss() } label: { Glyph(kind: .close, size: 20).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel("Close").padding(.trailing, -12) }.padding(.top, 14).padding(.bottom, 10)
        ForEach(later.jobs) { j in HStack(spacing: 14) {
            Color(white: 0.16).frame(width: 104, height: 59).overlay { Art(url: j.episode?.thumbnail ?? j.title.art, px: 320) }.clipShape(.rect(cornerRadius: 10, style: .continuous)).overlay(alignment: .bottom) { if j.step == .waiting { Capsule().fill(.white.opacity(0.3)).frame(height: 3).overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: max(3, g.size.width * (live.id == j.id ? live.part : 0))) } }.padding(7) } }
            VStack(alignment: .leading, spacing: 4) { Text(j.full).font(.subheadline.weight(.semibold)).lineLimit(1); Text(facts(j)).font(.footnote).foregroundStyle(.white.opacity(0.6)).monospacedDigit().lineLimit(2);  }
            Spacer(minLength: 0)
            if j.step == .ready { Button { play(j) } label: { Image(systemName: "play.fill").foregroundStyle(.black).frame(width: 44, height: 44).background(.white, in: Circle()) }.buttonStyle(Touch()).accessibilityLabel("Play") }
            else if j.step == .failed { round("arrow.clockwise", "Try Again") { later.again(j.id) } } else { round("xmark", "Stop") { later.drop(j.id) } }
        }.padding(.vertical, 12).contextMenu { Button(j.step == .waiting ? "Stop Getting Ready" : "Remove from Ready", systemImage: "xmark") { later.drop(j.id) } }.transition(.opacity) }
    }.padding(.horizontal, 22).padding(.bottom, 30) }.scrollIndicators(.hidden).foregroundStyle(.white).presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color(white: 0.06)).environment(\.colorScheme, .dark) }
    private func round(_ i: String, _ name: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: i).font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).background(.white.opacity(0.14), in: Circle()) }.buttonStyle(Touch()).accessibilityLabel(name) }
    private func facts(_ j: Job) -> String { let on = live.id == j.id; if j.step == .failed { return j.why.isEmpty ? "Not available" : j.why }; if j.step == .ready { return ["Ready", j.ends(Date()).map { "Ends at " + $0.formatted(date: .omitted, time: .shortened) } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
        return [on ? live.words : "Next", on ? live.peers.map { "\($0) \($0 == 1 ? "peer" : "peers")" } ?? "" : "", on && live.speed > 1000 ? Int64(live.speed).formatted(.byteCount(style: .file)) + "/s" : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
}

/// SOON=/folder: the whole way through on the test stand, with a picture of every step.
extension Soon {
    static func test(_ theatre: Theatre, _ f: Finder) async {
        #if targetEnvironment(macCatalyst)
        guard let to = Bench.e["SOON"], let w = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first else { return }; let j = Date(), l = Later.shared
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }; func say(_ s: String) { print(String(format: "%6.1f  ", -j.timeIntervalSinceNow) + s); fflush(stdout) }
        func tallest(_ v: UIView) -> UIScrollView? { var l: [UIScrollView] = []; func walk(_ v: UIView) { if let s = v as? UIScrollView, s.window != nil, s.contentSize.height > s.bounds.height + 900 { l.append(s) }; v.subviews.forEach(walk) }; walk(v); return l.max { $0.contentSize.height < $1.contentSize.height } }
        func until(_ s: Double, _ g: () -> Bool) async -> Bool { let b = Date(); while !g(), -b.timeIntervalSinceNow < s { await wait(0.05) }; return g() }
        func snap(_ n: String) { let v = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).last { $0.rootViewController?.presentedViewController != nil } ?? w; let i = UIGraphicsImageRenderer(bounds: v.bounds).image { _ in v.drawHierarchy(in: v.bounds, afterScreenUpdates: false) }; try? i.pngData()?.write(to: URL(fileURLWithPath: to + "/" + n + ".png")) }
        await wait(3.5); var t = Title(id: "tt1160419", type: "movie", name: "Dune"); t = await Catalog.details(t); theatre.visit = t; say("page \(await until(20) { f.best != nil && !f.searching }) \(f.answers.map(\.id))"); await wait(2); snap("1-page")
        way?(); await wait(1.2); snap("2-choice"); turn?(); await wait(0.4); snap("2b-ready"); taking?(); await wait(1.6); snap("3-loading"); theatre.visit = nil; await wait(1.5); snap("3b-home"); if let s = tallest(w) { s.setContentOffset(CGPoint(x: 0, y: s.contentOffset.y + 700), animated: true); await wait(1.4); snap("3c-down"); s.setContentOffset(CGPoint(x: 0, y: s.contentOffset.y - 300), animated: true); await wait(1.4); snap("3d-up") }; say("\(l.jobs.map { $0.full + " " + $0.step.rawValue }) \(l.live.words)"); say("ready \(await until(35) { l.jobs.first?.step == .ready })"); await wait(1); snap("4-ready"); say("offers \(f.answers.map(\.id))")
        if Bench.e["SOLO"] != nil { await solo(theatre, l, say, wait, until, snap); exit(0) }
        guard let x = l.jobs.first else { exit(1) }; let p = Date(); theatre.goOn(x.visit); let ok = await until(20) { reel?.ready == true }; say(String(format: "plays %@ after %.1f s, jobs %d", ok ? "yes" : "NO", -p.timeIntervalSinceNow, l.jobs.count)); reel?.player.volume = 0; await wait(1.5); snap("5-playing"); say(reel?.told ?? "")
        if let r = reel, r.floats { r.aside = { theatre.lay(r); theatre.leave() }; r.float(); let on = await until(6) { theatre.aside != nil && theatre.show == nil }; let a = r.time; await wait(3); say(String(format: "small window %@, page free %@, ran on %.1f s", r.away ? "yes" : "NO", on ? "yes" : "NO", r.time - a)); snap("5b-aside"); if on { r.wanted?(); await wait(2.5); say("large again \(theatre.show != nil) same film \(reel === r) at \(Int(r.time)) aside \(theatre.aside != nil)"); snap("5c-back") } } else { say("no small window here") }
        theatre.leave(); await wait(2)
        if let v = f.versions.first(where: { $0.crew == "bbb" }) { try? "60".write(toFile: Bench.e["TEST_RATE"] ?? "/dev/null", atomically: true, encoding: .utf8); await wait(1); theatre.play(v, t, nil); await wait(Double(Bench.e["EARLY"] ?? "") ?? 0.7); say("ready \(reel?.ready ?? false) stage \(reel?.stage ?? "-")"); theatre.leave(); await wait(1.4); snap("6-handed"); say("\(l.jobs.map { $0.last.hash!.prefix(4) + " " + $0.step.rawValue }) \(l.live.words)") }; exit(0)
        #endif
    }
    /// Ready has to mean ready: nobody shares the film any more, and it still begins, as often as you like.
    private static func solo(_ theatre: Theatre, _ l: Later, _ say: (String) -> Void, _ wait: (Double) async -> Void, _ until: (Double, () -> Bool) async -> Bool, _ snap: (String) -> Void) async {
        #if targetEnvironment(macCatalyst)
        guard let x = l.jobs.first else { return say("NO JOB") }; try? "1".write(toFile: (Bench.e["TEST_RATE"] ?? "") + ".kill", atomically: true, encoding: .utf8); await wait(3)
        func now() -> String { l.jobs.map { $0.step.rawValue }.joined(separator: ",") + " '" + l.live.words + "' part " + String(format: "%.2f", l.live.part) + " holds \(l.holding)" }; say("alone: \(now())")
        func play(_ n: String, _ s: Double, stay: Double) async { let p = Date(); theatre.goOn(x.visit); var seen: [String] = []; let ok = await until(s) { if let w = reel?.stage, !w.isEmpty, seen.last != w { seen.append(w) }; return reel?.ready == true }; say(String(format: "%@: %@ after %.1f s, said %@", n, ok ? "plays" : "DOES NOT PLAY", -p.timeIntervalSinceNow, "\(seen)")); reel?.player.volume = 0; await wait(stay); if ok { say("  at \(Int(reel?.time ?? 0)) s") }; theatre.leave(); await wait(2); say("  back: \(now())") }
        await play("gone back at once", 0.3, stay: 0); snap("s1-back"); await play("play", 12, stay: 3); snap("s2-back"); l.asleep(); await play("only the disk", 12, stay: 2); snap("s3-back")
        #endif
    }
    static var way: (() -> Void)?, turn: (() -> Void)?, taking: (() -> Void)?; static weak var reel: Reel?
}
