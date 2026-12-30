import SwiftUI
import AVKit

/// What is getting ready, as one piece of clear glass in the corner: a ring, a name and when it will be ready. Under the pointer it opens and shows everything that waits, with Play and a way to stop. It is there only while there is something to say.
struct Pocket: View {
    @ObservedObject private var later = Later.shared; @ObservedObject private var live = Later.shared.live; @StateObject private var near = Refill.Near()
    let on: Bool, low: Bool, play: (Job) -> Void, page: (Job) -> Void
    private static let morph: Animation? = Motion.calm ? nil : .spring(response: 0.5, dampingFraction: 0.8); static let wide: CGFloat = 340, row: CGFloat = 66
    private var front: Job? { later.job(later.fresh) ?? later.job(live.id) ?? later.jobs.first { $0.step == .ready } ?? later.jobs.first }
    var body: some View {
        let up = on && !later.jobs.isEmpty && !later.quiet, open = near.on || later.fresh != nil, n = later.jobs.count, tall = min(CGFloat(n), 4.5) * Self.row + 12, w = open ? Self.wide : near.sizes[.small]?.width ?? 200, h = open ? tall : 36, shape = RoundedRectangle(cornerRadius: open ? 22 : 18, style: .continuous)
        ZStack(alignment: .topTrailing) { if up {
            ZStack(alignment: .topTrailing) {
                if open { ScrollView { VStack(spacing: 0) { ForEach(sorted) { j in Line(j: j, live: live, play: { near.on = false; play(j) }, page: { near.on = false; page(j) }).frame(height: Self.row) } }.padding(.vertical, 6) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(width: Self.wide, height: tall).transition(.blurReplace) }
                else if let j = front { small(j).fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { near.sizes[.small] = $0 }.transition(.blurReplace) }
            }.frame(width: w, height: h, alignment: .topTrailing).clipShape(shape).contentShape(shape).onHover { near.over($0) }.modifier(Smoke(shape: shape, still: true))
                .transition(Motion.calm ? .identity : .offset(y: -60))
        } }.animation(Self.morph, value: open).animation(Self.morph, value: w).animation(Self.morph, value: h).animation(up ? Motion.rise : Motion.sink, value: up)
            .padding(.top, low ? 54 : 8).padding(.trailing, 58).animation(Motion.travel, value: low).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).allowsHitTesting(up).accessibilityElement(children: .contain).accessibilityLabel("Getting ready").accessibilityHidden(!up)
    }
    private var sorted: [Job] { later.jobs.sorted { a, b in rank(a) < rank(b) } }
    private func rank(_ j: Job) -> Int { j.step == .ready && live.id != j.id ? 0 : live.id == j.id ? 1 : j.step == .waiting ? 2 : 3 }
    private func small(_ j: Job) -> some View { let mine = live.id == j.id
        return HStack(spacing: 9) { LaterRing(part: mine ? live.part : 0, ready: j.step == .ready, size: 18); Text(j.full).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(maxWidth: 230).fixedSize(); Text(Line.words(j, live)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.65)).contentTransition(.numericText()).fixedSize() }.padding(.leading, 9).padding(.trailing, 15).frame(height: 36).animation(Motion.small, value: live.words) }
    /// One film: its picture, its version, and how it is getting on.
    private struct Line: View {
        let j: Job; @ObservedObject var live: Later.Live; let play: () -> Void, page: () -> Void; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
        @MainActor static func words(_ j: Job, _ l: Later.Live) -> String { j.step == .ready ? "Ready" : j.step == .failed ? "Couldn’t get ready" : l.id == j.id ? l.words : "Next" }
        /// When it will be ready, or when it would be over. What kind of copy it is only shows under the pointer.
        private func said(_ now: Date) -> String { j.step == .ready ? ["Ready", j.ends(now).map { "Ends at " + $0.formatted(date: .omitted, time: .shortened) } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ") : Self.words(j, live) }
        private var kind: String { let mine = live.id == j.id && j.step == .waiting && !live.paused; return [j.labels.prefix(2).joined(separator: " "), mine ? live.peers.map { $0 == 1 ? "1 peer" : "\($0) peers" } ?? "" : "", mine && live.speed > 2000 ? ByteCountFormatter.string(fromByteCount: Int64(live.speed), countStyle: .file) + "/s" : j.bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(j.bytes), countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
        var body: some View {
            HStack(spacing: 12) {
                Button(action: page) { HStack(spacing: 12) {
                    ZStack(alignment: .bottomLeading) { Color(white: 0.16); if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: 80, height: 46).clipped() }
                        if j.step == .waiting { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom); ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.35)); Capsule().fill(.white).frame(width: max(3, 68 * (live.id == j.id ? live.part : 0))) }.frame(width: 68, height: 3).padding(6).animation(.linear(duration: 0.5), value: live.part) } }.frame(width: 80, height: 46).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) { Text(j.full).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        TimelineView(.everyMinute) { c in ZStack(alignment: .leading) { Text(said(c.date)).contentTransition(.numericText()).opacity(hand.on && !kind.isEmpty ? 0 : 1); Text(kind).opacity(hand.on ? 1 : 0) } }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.85).animation(Motion.small, value: live.words).animation(Motion.reach, value: hand.on) }.frame(width: 178, alignment: .leading)
                }.contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.98)).help(j.why)
                Spacer(minLength: 0)
                if j.step == .failed { round("arrow.clockwise", "Try again") { Later.shared.again(j.id) } } else if j.step == .ready { Button(action: play) { Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.black).frame(width: 30, height: 30).background(.white, in: Circle()).contentShape(Circle()) }.buttonStyle(Press()).help("Play").accessibilityLabel("Play \(j.full)") } else { round("xmark", "Stop") { Later.shared.drop(j.id) } }
            }.padding(.leading, 12).padding(.trailing, 14).onHover { hand.on = $0 }.background(.white.opacity(hand.on ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous).inset(by: 3))
                .contextMenu { Button("Play Now", action: play); Button("Go to \(j.title.type == "series" ? "Show" : "Film")", action: page); Divider(); Button(j.step == .waiting ? "Stop Getting Ready" : "Remove") { Later.shared.drop(j.id) } }.task(id: j.id) { await box.load(j.episode?.thumbnail ?? j.title.background, 240, clear: false); if box.image == nil { await box.load(j.title.background, 240, clear: false) } }
        }
        private func round(_ i: String, _ say: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: i).font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.85)).frame(width: 30, height: 30).background(.white.opacity(0.14), in: Circle()).contentShape(Circle()) }.buttonStyle(Press()).help(say).accessibilityLabel(say) }
    }
}

/// The film in a small window of its own, above everything else on the Mac, while you look around. macOS draws that window; the big one brings it back.
@MainActor final class Inset: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    static let shared = Inset(); static var able: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    @Published private(set) var on = false; private var c: AVPictureInPictureController?, back = false; private weak var model: PlayerModel?, layer: AVPlayerLayer?
    private static func say(_ s: String) { if ProcessInfo.processInfo.environment["TRACE"] != nil || ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { print("INSET", s) } }
    func begin(_ m: PlayerModel) { guard Self.able, !on, m.ready, let l = m.net.film else { return }; model = m; layer = l; let k = AVPictureInPictureController(contentSource: .init(playerLayer: l)); k.delegate = self; k.requiresLinearPlayback = true   // play and pause; jumping is done in the big window
        c = k; Task { @MainActor in for _ in 0..<40 where !k.isPictureInPicturePossible { try? await Task.sleep(for: .milliseconds(50)) }; if k.isPictureInPicturePossible { k.startPictureInPicture() } else { self.c = nil } } }
    /// The film changes its layer when it jumps far: the small window follows.
    func follow(_ l: AVPlayerLayer) { guard let c, l !== layer else { return }; layer = l; c.contentSource = .init(playerLayer: l) }
    /// Back into the big window.
    func restore() { guard on else { return }; back = true; model?.enlarge(); c?.stopPictureInPicture() }
    func end() { guard c != nil else { return }; back = true; let k = c; c = nil; on = false; k?.delegate = nil; k?.stopPictureInPicture() }
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ p: AVPictureInPictureController) { MainActor.assumeIsolated { Self.say("will start"); back = false; on = true; model?.shrink() } }
    nonisolated func pictureInPictureController(_ p: AVPictureInPictureController, failedToStartPictureInPictureWithError e: Error) { MainActor.assumeIsolated { on = false; c = nil } }
    nonisolated func pictureInPictureController(_ p: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler h: @escaping (Bool) -> Void) { MainActor.assumeIsolated { Self.say("asks for the window"); back = true; model?.enlarge(); NSApp.activate(ignoringOtherApps: true) }; h(true) }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ p: AVPictureInPictureController) { MainActor.assumeIsolated { Self.say("stopped, back \(back)"); let m = model, home = back; c = nil; on = false; back = false; if !home { m?.close() } } }   // closed there: the film is over for now, and its place is kept
}
