import SwiftUI
import AVFoundation
import Vision

/// Where to look in a running trailer, when only a narrow part of it can be shown. A few seconds before a moment is on the screen it has been looked at once: who is in it, or else what the eye goes to. The picture stays in the middle as long as its hero can be seen well there. Only otherwise does it drift over, slowly, and just as far as it has to: it never jumps. On an iPad nearly all of the width is seen, so there it stays as it was filmed. What was found is kept, so no trailer is ever looked at twice.
@MainActor final class Aim: ObservableObject {
    struct Spot: Codable { let t: Double, x: Double, face: Bool; let look: [UInt8]; var dark: Bool { look.reduce(0) { $0 + Int($1) } < 144 * 9 } }
    private(set) var x = 0.5; var part = 1.0, cut = 1.0; weak var view: UIView?   // part: how much of the width is to be seen
    private var spots: [Spot] = [], url: URL?, scout: Task<Void, Never>?, link: CADisplayLink?, out: AVPlayerItemVideoOutput?; private weak var player: AVQueuePlayer?, held: AVPlayerItem?
    private var last: [UInt8] = [], to = 0.5, n = 0, since = 0.0, born = 0.0; private(set) var cost = 0.0, cuts = 0
    private static var kept: [URL: [Spot]] = [:]
    private static func file(_ u: URL) -> URL { var h: UInt64 = 14695981039346656037; for b in u.absoluteString.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("aim"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d.appendingPathComponent(String(h, radix: 36) + "-5.json") }
    private static var calm: Bool { ProcessInfo.processInfo.thermalState.rawValue >= 2 || ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// In Frame: whether the picture follows its hero at all. One switch for every trailer.
    static let key = "inFrame"; static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    @Published private(set) var says = false; private var word: Task<Void, Never>?
    func say(_ long: Double = 1.6) { word?.cancel(); withAnimation(.smooth(duration: 0.35)) { says = true }; word = Task { try? await Task.sleep(for: .seconds(long)); if !Task.isCancelled { withAnimation(.smooth(duration: 0.35)) { says = false } } } }
    /// Turned off, the picture drifts back to the middle as slowly as it ever moves, and nobody looks ahead any more. Turned on, it finds its hero again.
    func turn(_ on: Bool) { moved = -10; if on { rest(false) } else { rest(true); to = 0.5 } }

    func start(_ u: URL, _ p: AVQueuePlayer) { stop(); url = u; player = p; x = 0.5; to = 0.5; speed = 0; guard Bench.phone, Bench.e["AIM"] != "0" else { return }
        spots = Self.kept[u] ?? (try? JSONDecoder().decode([Spot].self, from: Data(contentsOf: Self.file(u)))) ?? []; if Self.on, let s = spots.first { x = near(s.x); to = x }
        let l = CADisplayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30); l.add(to: .main, forMode: .common); link = l; rest(false) }
    /// The film gets the whole line: while one is being opened nobody looks ahead.
    func rest(_ on: Bool) { scout?.cancel(); scout = nil; if !on, Self.on, Bench.phone, let u = url { scout = Task { [weak self] in await self?.ahead(u) } } }
    func stop() { scout?.cancel(); scout = nil; link?.invalidate(); link = nil; if let o = out { held?.remove(o) }; out = nil; held = nil; last = []; if let u = url, spots.count > 4 { let s = spots; Self.kept[u] = s; let f = Self.file(u); Task.detached(priority: .utility) { try? JSONEncoder().encode(s).write(to: f) } }; spots = []; url = nil }

    /// A scout goes ahead: a second, silent player with the smallest copy of the trailer there is, a few seconds in front of the one you see. Two looks a second, and once all of it is known it stays at home.
    private func ahead(_ u: URL) async {
        let i = AVPlayerItem(url: u); i.preferredPeakBitRate = 500_000; i.preferredMaximumResolution = CGSize(width: 640, height: 360); i.preferredForwardBufferDuration = 4
        let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 448, kCVPixelBufferHeightKey as String: 252]); i.add(o)
        let long = (try? await i.asset.load(.duration).seconds) ?? 60, end = min(long.isFinite ? long - 0.8 : 60, 170); if let l = spots.last, l.t > end - 1.5 || Task.isCancelled { return }
        let p = AVPlayer(playerItem: i); p.isMuted = true; p.allowsExternalPlayback = false; p.preventsDisplaySleepDuringVideoPlayback = false; defer { p.pause(); p.replaceCurrentItem(with: nil) }
        if let l = spots.last { await p.seek(to: CMTime(seconds: l.t + 0.3, preferredTimescale: 600)) }; p.playImmediately(atRate: 1.6); var seen = spots.last?.t ?? -1
        while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)); let now = player?.currentTime().seconds ?? 0, t = p.currentTime().seconds; if t >= end { return }
            if Self.calm || (player?.rate ?? 0) == 0 && t > 5 || t > now + 7 { if p.rate != 0 { p.pause() }; continue }; if p.rate == 0, t < now + 5 { p.playImmediately(atRate: t < now + 2.5 ? 1.6 : 1) }
            if t < now - 0.2, now > 1 { await p.seek(to: CMTime(seconds: now + 1.5, preferredTimescale: 600)); continue }   // it fell behind: rather leave some out than come too late
            let at = p.currentTime(); guard t - seen >= 0.45, let b = o.copyPixelBuffer(forItemTime: at, itemTimeForDisplay: nil) else { continue }; seen = t; let few = Self.tiny(b)
            let (s, c) = await Task.detached(priority: .utility) { Self.read(b, t, few) }.value; guard !Task.isCancelled else { return }; cost += c; if let s { spots.append(s) } } }
    private nonisolated static func read(_ i: CVPixelBuffer, _ t: Double, _ few: [UInt8]?) -> (Spot?, Double) {
        let j = CACurrentMediaTime(), h = VNImageRequestHandler(cvPixelBuffer: i, options: [:]), f = VNDetectFaceRectanglesRequest(); try? h.perform([f]); var x = 0.5, face = false
        let faces = (f.results ?? []).map(\.boundingBox).filter { $0.height > 0.06 }.sorted { $0.height > $1.height }
        if let big = faces.first { face = true; let near = faces.filter { $0.height > big.height * 0.6 && abs($0.midX - big.midX) < 0.2 }; x = near.reduce(0) { $0 + $1.midX } / Double(near.count) }   // two people close together: both of them, otherwise the nearer one

        if !face { let s = VNGenerateAttentionBasedSaliencyImageRequest(); try? h.perform([s]); if let o = s.results?.first?.salientObjects?.max(by: { $0.confidence * Float($0.boundingBox.width) < $1.confidence * Float($1.boundingBox.width) }) { x = o.boundingBox.midX } }
        return (few.map { Spot(t: t, x: x, face: face, look: $0) }, CACurrentMediaTime() - j) }

    // MARK: what it looks like, in 16 by 9 greys
    private static func tiny(_ b: CVPixelBuffer) -> [UInt8]? { CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let a = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }; let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), kx = w / 16, ky = h / 9; var o = [UInt8](repeating: 0, count: 144)
        for y in 0..<9 { for x in 0..<16 { var s = 0; for v in 0..<ky { for u in 0..<kx { let q = (y * ky + v) * row + (x * kx + u) * 4; s += Int(a[q]) * 11 + Int(a[q + 1]) * 59 + Int(a[q + 2]) * 30 } }; o[y * 16 + x] = UInt8(min(255, s / (100 * kx * ky))) } }; return o }
    private static func far(_ a: [UInt8], _ b: [UInt8]) -> Double { guard a.count == b.count, !a.isEmpty else { return 1 }; var s = 0; for i in a.indices { s += abs(Int(a[i]) - Int(b[i])) }; return Double(s) / Double(a.count) / 255 }

    @objc private func tick(_ l: CADisplayLink) { guard let p = player, p.rate > 0, view?.window != nil else { return }; step = min(0.1, max(0.01, l.targetTimestamp - l.timestamp)); if part > 0.92 { if x != 0.5 { x = 0.5; to = 0.5; speed = 0; place() }; return }
        guard Self.on else { to = 0.5; return glide() }
        if let i = p.currentItem, i !== held { if let o = out { held?.remove(o) }; let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 32, kCVPixelBufferHeightKey as String: 18]); i.add(o); out = o; held = i }
        let t = p.currentTime(), now = t.seconds; var cut = false; n += 1
        if let o = out, o.hasNewPixelBuffer(forItemTime: t), let b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil), let k = Self.tiny(b) { cut = !last.isEmpty && Self.far(k, last) > 0.085; last = k; if cut { cuts += 1; since = now } }
        guard cut || n % 5 == 0, !last.isEmpty, !spots.isEmpty else { return glide() }
        let here = spots.filter { $0.t > now - 1.2 && $0.t < now + 1.6 }; guard let own = here.min(by: { Self.far($0.look, last) + abs($0.t - now) * 0.03 < Self.far($1.look, last) + abs($1.t - now) * 0.03 }), Self.far(own.look, last) < 0.16 else { return glide() }
        // the shot is everything around it that looks alike. Faces count before anything else in it
        let shot = here.filter { Self.far($0.look, own.look) < 0.12 && $0.t > since - 0.3 }, faces = shot.filter(\.face), l = (faces.isEmpty ? (shot.isEmpty ? [own] : shot) : faces).map(\.x).sorted(), mid = l[l.count / 2]
        let new = near(mid); if abs(new - to) > part * 0.05, now < moved || now - moved > 1.5 { to = new; moved = now }   // cut after cut, it doesn't change its mind each time
        glide() }
    private var speed = 0.0, step = 1.0 / 30, moved = -10.0
    /// Where the middle of the picture goes for somebody standing at `m`: as little as possible, so that they are within the inner half of what can be seen.
    private func near(_ m: Double) -> Double { let room = part * 0.24; return min(max(0.5, m - room), m + room) }
    /// A slow drift that begins as softly as it ends, about three seconds long.
    private func glide() { let d = to - x; guard abs(d) > 0.0005 || abs(speed) > 0.0005 else { return }; let w = 1.5; speed += (d * w * w - speed * 2 * w) * step; x += speed * step; if Bench.e["AIM"] == "say" { print(String(format: "AIM %.2f x %.4f to %.3f", player?.currentTime().seconds ?? 0, x, to)) }; place() }
    private func place() { view?.setNeedsLayout(); view?.layoutIfNeeded() }
}
/// The window a trailer is seen through.
final class Pane: UIView { weak var aim: Aim?; weak var sheet: UIView?
    override func layoutSubviews() { super.layoutSubviews(); guard let s = sheet, s.superview === self, bounds.height > 1 else { return }; let W = max(bounds.width, bounds.height * 16 / 9), H = max(bounds.height, bounds.width * 9 / 16)
        MainActor.assumeIsolated { let seen = min(bounds.width, window?.bounds.width ?? bounds.width); aim?.part = seen / W / (aim?.cut ?? 1); let x = min(max(W * (aim?.x ?? 0.5), bounds.width / 2), W - bounds.width / 2); CATransaction.begin(); CATransaction.setDisableActions(true); s.frame = CGRect(x: bounds.width / 2 - x, y: (bounds.height - H) / 2, width: W, height: H); CATransaction.commit() } } }

/// The switch for In Frame, beside the trailer's sound.
struct FrameSwitch: View { @ObservedObject var aim: Aim; var bar = false; @AppStorage(Aim.key) private var on = true
    var body: some View {
        Button { on.toggle(); aim.turn(on); aim.say() } label: {
            Image(systemName: on ? "person.fill.viewfinder" : "viewfinder").contentTransition(.symbolEffect(.replace))
                .font(bar ? .body : .subheadline.weight(.semibold)).foregroundStyle(.white).frame(minWidth: bar ? nil : 44, minHeight: bar ? nil : 44).background { if !bar { Circle().fill(.white.opacity(0.18)) } }
        }.buttonStyle(Touch()).sensoryFeedback(.selection, trigger: on).accessibilityLabel("In Frame").accessibilityValue(on ? "On" : "Off").accessibilityHint("Keeps whoever the trailer is about in the picture")
            .onAppear { if let s = Bench.e["FRAMED"] { Task { try? await Task.sleep(for: .seconds(1)); on = s == "1"; aim.turn(on); aim.say(20) } } }
    } }
/// Its name, for a moment under the buttons, so you know what you turned on or off. It takes no room from anything.
struct FrameName: View { @ObservedObject var aim: Aim; @AppStorage(Aim.key) private var on = true
    var body: some View { ZStack { if aim.says { Text(on ? "In Frame On" : "In Frame Off").font(.footnote.weight(.semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 6).lineLimit(1).fixedSize().transition(.opacity) } }.allowsHitTesting(false).accessibilityHidden(true) } }
