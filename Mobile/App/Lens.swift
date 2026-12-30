import SwiftUI
import AVFoundation
import CoreImage

/// The lens of the player: the same glass as on the Mac, Apple's Cinematic lens with the distances of the scene behind it. The picture you leave goes out of focus from the distance towards you and rests on what is nearest while the film loads. Then the film opens from what is nearest into the distance.
/// While nothing changes it does nothing and holds no memory.
@MainActor final class Lens: NSObject, ObservableObject {
    @Published private(set) var on = false
    let sheet = Sheet(); private let lamp = Lamp(like: .shared); private var link: CADisplayLink?
    /// One side of the change: its picture, the film's own frames if it runs, and its shape.
    private struct Side { var view: Vista?, out: AVPlayerItemVideoOutput?, shape = CGSize(width: 16, height: 9), film = false, shown = false, cut: CGFloat = 1 }
    private var a = Side(), b = Side(), ring = Coil(), goal = Coil(), fall: Float?, lead: Float = 0, come: Float = 0, held = false, returning = false, jump = false, born = Date(), at = Date(), flying = 0, ahead = [Lookout(), Lookout()], sounds = false, began: (() -> Void)?
    /// Whether the film fills the screen, as the player shows it.
    var fill = false
    /// The part of the glass that is the screen, where the glass is larger.
    var view: CGSize?
    /// How far above white the screen went, and how this pass of the lamp differs from the last.
    private var room = Coil(), sway = SIMD4<Float>(1, 0, 0, 1), turn = 0, last: Float = 0; private(set) var most: Float = 0, ran = 0
    private static func side() -> SIMD4<Float> { SIMD4(Bool.random() ? 1 : -1, .random(in: -0.06...0.08), .random(in: -0.14...0.14), .random(in: 0.9...1.15)) }
    private var heavy: Bool { ring.x > 0.72 }

    /// The glass itself. It covers the film and never takes a touch.
    final class Sheet: UIView {
        override static var layerClass: AnyClass { CAMetalLayer.self }; var metal: CAMetalLayer { layer as! CAMetalLayer }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; isOpaque = false; backgroundColor = .clear; let m = metal; m.device = Lamp.shared.device; m.pixelFormat = .rgba16Float; m.colorspace = Lamp.space; m.isOpaque = false; m.framebufferOnly = true; m.maximumDrawableCount = 3; m.isHidden = true }
        required init?(coder: NSCoder) { nil }
    }
    /// The way a film hands out its single frames.
    static func eye(_ z: CGSize, wide: Bool, dolby: Bool) -> AVPlayerItemVideoOutput {
        var o: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: dolby ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : wide ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey as String: true]
        let w = CGFloat(Lamp.wide); if z.width > w { o[kCVPixelBufferWidthKey as String] = Int(w); o[kCVPixelBufferHeightKey as String] = Int(w * z.height / z.width / 2) * 2 }
        return AVPlayerItemVideoOutput(pixelBufferAttributes: o)
    }
    nonisolated static func look(_ i: CIImage) async -> Vista? { await Task.detached(priority: .userInitiated) { Lamp.shared.make(i, exact: true) }.value }

    /// The picture starts to leave focus, after a jump, and comes to rest on what is nearest. While a film loads for the first time it stays sharp until the film is there.
    func leave(_ v: Vista, out: AVPlayerItemVideoOutput?, shape: CGSize, film: Bool, wide w: Bool, jump j: Bool, sounds s: Bool, cut: CGFloat = 1) -> Bool {
        guard !Motion.calm, lamp.borrow() else { return false }; if on { end() } else { Lamp.weigh() }; spent = []
        a = Side(view: v, out: out, shape: shape, film: film, cut: cut); b = Side(); ahead.forEach { $0.clear() }; ring = Coil(); goal = Coil(); fall = nil; lead = 0; come = 0; held = true; returning = false; jump = j; sounds = s; born = Date(); at = born; began = nil
        sheet.metal.wantsExtendedDynamicRangeContent = true; sheet.metal.preferredDynamicRange = .high; light(w); room = Coil(); most = 0; ran = 0; turn = 0; last = 0; sway = Self.side(); let l = CADisplayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); l.add(to: .main, forMode: .common); link = l; on = true; return true
    }
    /// A film in HDR is told to the screen as one, as Apple's own player does it: what is brighter than this screen can show is rolled off and never cut off.
    private func light(_ w: Bool) { let m = sheet.metal; m.edrMetadata = w ? .hdr10(minLuminance: 0.005, maxLuminance: 1000, opticalOutputScale: 203) : nil }
    /// The next picture is there. `began` is called when it starts to show, which is when the film should run.
    func arrive(_ v: Vista, out: AVPlayerItemVideoOutput?, shape: CGSize, wide: Bool, began f: @escaping () -> Void) { guard on, b.view == nil else { return f() }; light(wide); b = Side(view: v, out: out, shape: shape, film: true); held = false; began = f }
    /// The old film stops here: its last picture stays, and the next frames belong to the new place.
    func still() { a.out = nil }
    private var spent: [Double] = []
    func end() { guard on else { return }; if spent.count > 20 { let s = spent.sorted(); Lamp.cost = s[s.count * 9 / 10]; if Bench.e["LENS"] != nil { print(String(format: "LENS rich %@ frames %d, middle %.1f ms, nine of ten under %.1f ms, longest %.1f, sheet %.0f", Lamp.rich ? "yes" : "no", s.count, s[s.count / 2] * 1000, Lamp.cost * 1000, s.last! * 1000, sheet.metal.drawableSize.width)) } }; link?.invalidate(); link = nil; sheet.metal.isHidden = true; if Bench.e["LENS"] != nil { print("LENS pictures with their own distances: " + ahead.map { $0.told }.joined(separator: ", ")) }; ahead = [Lookout(), Lookout()]; a = Side(); b = Side(); lamp.rest(); on = false; if sounds { Swell.shared.end() }; let f = began; began = nil; f?() }

    private func step(_ dt: Float) {
        let stop = a.view?.scale?.face.map { Sky.ring(min(0.965, max(0.5, $0 + 0.02))) } ?? Sky.rest, t = Float(-born.timeIntervalSinceNow)
        if b.view != nil, !held { if heavy || come > 0 { if come == 0 { let f = began; began = nil; f?() }; come = min(1, come + dt / 0.7) }; if come > 0.5 { returning = true } }
        if returning { let f = fall ?? goal.x, q = min(1, max(0, (f - 0.40) / 0.35)); fall = max(0, f - dt * (1.3 * q + (1 - q) * 1.05 * max(0.11, f))); goal.ease(fall!, 0.22, dt); ring.ease(goal.x, 0.5, dt) }   // it lands on its mark, as a focus puller does
        else if held, !jump { goal.ease(0, 0.3, dt); ring.ease(goal.x, 0.3, dt) }   // it waits in focus: the blur belongs to the change, not to the waiting
        else if held { lead = min(stop, lead + dt * (jump ? 0.55 : 0.34)); goal.ease(lead < stop ? lead : stop + 0.010 * sin(1.1 * t) + 0.005 * sin(2.3 * t), 0.22, dt); ring.ease(goal.x, 0.42, dt) }
        else { goal.ease(1, jump ? 0.55 : 0.34, dt); ring.ease(goal.x, jump ? 0.8 : 0.5, dt) }
    }
    private func place(_ s: Side, _ box: CGSize, _ k: CGFloat) -> SIMD4<Float> { let q = view ?? box, x = q.width / s.shape.width, y = q.height / s.shape.height, m = (!s.film || fill ? max(x, y) : min(x, y)) * s.cut, w = s.shape.width * m, h = s.shape.height * m; return SIMD4(Float((box.width - w) / 2 * k), Float((box.height - h) / 2 * k), Float(w * k), Float(h * k)) }
    @objc private func tick() {
        guard let first = a.view else { return end() }; let rate: Float = held && -born.timeIntervalSinceNow > 4 ? 30 : 60; if link?.preferredFrameRateRange.preferred != rate { link?.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: rate, preferred: rate) }; let now = Date(), dt = Float(min(0.05, max(0, now.timeIntervalSince(at)))); at = now; step(dt)
        if returning, come >= 1, ring.x < 0.003 { return end() }; if sounds { Swell.shared.follow(Sky.at(max(0, ring.x)) * 0.75, come) }
        let box = sheet.bounds.size, m = sheet.metal; guard box.width > 1, box.height > 1, UIApplication.shared.applicationState != .background else { return }
        let k = min(sheet.traitCollection.displayScale, (Lamp.rich ? 2560 : 1920) / max(box.width, box.height)), z = CGSize(width: (box.width * k).rounded(), height: (box.height * k).rounded()); if m.drawableSize != z { m.drawableSize = z; m.contentsScale = k }
        guard flying < 2, let d = m.nextDrawable(), let c = lamp.queue.makeCommandBuffer() else { return }
        // Every picture of the film comes with its own distances, so the blur never lies beside what moves
        for i in 0..<2 { let s = i == 0 ? a : b; guard let o = s.out, i == 1 || come < 1, let v = s.view else { continue }; let h = CACurrentMediaTime(), soon = ahead[i]; let p = soon.next(o, now: o.itemTime(forHostTime: h).seconds, at: { o.itemTime(forHostTime: h + $0) }, scale: v.scale, make: { Dolby.picture($0) }); if let d = soon.depth { v.depth = d; v.scale = soon.known ?? v.scale }
            guard let p else { continue }; let shown = lamp.film(p, i, in: c) != nil; if i == 0 { a.shown = shown; ran += 1 } else { b.shown = shown } }
        var w = Beam(); w.size = SIMD2(Float(z.width), Float(z.height)); w.frame = place(a, box, k); w.frameB = b.view == nil ? w.frame : place(b, box, k); w.aspect = w.frame.z / max(1, w.frame.w); w.time = Float(now.timeIntervalSince(born)); w.had = 1; w.here = b.view == nil ? 0 : come * come * (3 - 2 * come); w.focus = Sky.at(max(0, ring.x)); w.whole = w.here >= 1 ? 2 : 1
        let t = w.time; w.slideA = 0.6 * sin(0.83 * t + 0.4) + 0.3 * sin(1.9 * t + 1.3) + 0.1 * sin(4.1 * t); w.slideB = 0.6 * sin(0.71 * t + 2) + 0.3 * sin(2.3 * t) + 0.1 * sin(3.7 * t + 1)
        if held, !jump, t > 1.4 { let p = (t - 1.4) / 4.2; w.pass = p.truncatingRemainder(dividingBy: 1); w.glow = sin(.pi * w.pass); if Int(p) != turn { turn = Int(p); sway = Self.side() } }   // a quiet band of light goes through the scene for as long as it has to wait
        if b.view != nil, come > 0.5, !jump {   // the light opened the change and it closes it: it passes through the film while that comes into focus. Focus returns in equal parts, not in equal steps, hence the logarithm
            let k = come >= 0.85 ? min(1, max(0, log(0.5 / max(0.001, ring.x)) / log(Float(0.5 / 0.035)))) : 0; if last == 0, k > 0 { sway = Self.side() }; last = max(last, min(k, last + dt / 1.1))
            func soft(_ a: Float, _ z: Float) -> Float { let k = min(1, max(0, (last - a) / (z - a))); return k * k * (3 - 2 * k) }; if last > 0 { w.pass = 0.05 + 0.90 * last; w.glow = soft(0, 0.2) * (1 - soft(0.45, 1)) } }
        // Its light is brighter than white, as far as this screen can go just now. The screen makes that room in steps, the picture must not
        let can = Float(sheet.window?.screen.currentEDRHeadroom ?? 1) - 1; most = max(most, can); room.ease(min(2.6, max(0, can)), 0.8, dt); w.room = max(0, room.x); w.sway = sway
        lamp.draw(d.texture, w, from: first, to: b.view, live: [a.shown ? lamp.last(0) : nil, b.shown ? lamp.last(1) : nil], in: c); c.present(d); flying += 1; c.addCompletedHandler { [weak self] c in let t = c.gpuEndTime - c.gpuStartTime; DispatchQueue.main.async { self?.flying -= 1; self?.spent.append(t) } }; c.commit(); if m.isHidden { m.isHidden = false }
    }
}
struct Glass: UIViewRepresentable { let lens: Lens; func makeUIView(context: Context) -> Lens.Sheet { lens.sheet }; func updateUIView(_ v: Lens.Sheet, context: Context) {} }
