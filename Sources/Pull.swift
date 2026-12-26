import SwiftUI
import AVFoundation

/// The trailer's own lens, on Home, on a card, on a film's page and between clips. It is the same glass as the player's: the picture leaves focus from the distance towards you, and the new one opens from what is nearest into the distance. It takes less time over it, because nobody wants to wait for a trailer.
/// Only one trailer runs at a time, so there is one of these. While nothing changes it does nothing and holds no memory.
@MainActor final class Pull: NSObject, ObservableObject {
    static let shared = Pull()
    @Published private(set) var id: String?       // the film whose picture stands behind the lens
    @Published private(set) var light = true      // whether the light at the trailer's foot belongs to what is there now
    private let metal = CAMetalLayer(), lamp = Lamp(like: .shared); private var link: CADisplayLink?, seats = NSPointerArray.weakObjects()
    private var from: Vista?, to: Vista?, feeds: [Preview.Feed?] = [nil, nil], taken = [-1, -1], shown = [false, false], film = [false, false], cutting = false, old: (CGRect, Float)?
    private var ring = Coil(), goal = Coil(), fall: Float?, lead: Float = 0, come: Float = 0, haste: Float = 1, held = false, returning = false, born = Date(), at = Date(), cost: [Double] = [], flying = 0   // flying: pictures the graphics chip still works on
    var on: Bool { id != nil }; var landed: Bool { come >= 1 }; private var heavy: Bool { ring.x > 0.72 }
    private override init() { super.init(); metal.device = lamp.device; metal.pixelFormat = .rgba16Float; metal.colorspace = Lamp.space; metal.isOpaque = false; metal.framebufferOnly = true; metal.maximumDrawableCount = 3; metal.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "contents": NSNull(), "contentsScale": NSNull()] }

    private func seat(_ id: String?) -> Seat? { let all = seats.allObjects.compactMap { $0 as? Seat }.filter { $0.id == id && $0.window != nil && $0.bounds.width > 1 }; return all.last(where: \.front) ?? all.last }
    fileprivate func add(_ s: Seat) { if !seats.allObjects.contains(where: { $0 as? Seat === s }) { seats.addPointer(Unmanaged.passUnretained(s).toOpaque()) }; seats.compact() }
    func art(_ id: String?) -> CGImage? { seat(id)?.art }
    func look(_ i: CIImage) async -> Vista? { guard lamp.borrow() else { return nil }; let l = lamp; return await Task.detached(priority: .userInitiated) { l.make(i, exact: true) }.value }
    /// A change that is still coming back into focus is finished first, a little faster
    func settle() async { guard on, returning else { return }; haste = 2.4; await Task { @MainActor in let j = Date(); while on, -j.timeIntervalSinceNow < 1.2 { try? await Task.sleep(for: .milliseconds(12)) } }.value; if on, returning { end() } }

    /// The picture starts to leave focus. `held`: it comes to rest on what is nearest, or on a face, and waits there for the next one to load.
    func lean(_ id: String, _ v: Vista, _ live: Preview.Feed?, film f: Bool, held h: Bool, haste q: Float) -> Bool {
        if on { return !returning }; guard let s = seat(id) else { live?.stop(); return false }
        from = v; to = nil; feeds = [live, nil]; taken = [-1, -1]; shown = [false, false]; film = [f, f]; old = nil; ring = Coil(); goal = Coil(); fall = nil; lead = 0; come = 0; haste = q; held = h; returning = false; born = Date(); at = born; light = f; self.id = id
        link = s.displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common); return true
    }
    /// Lets go, and answers once everything is so soft that the picture can change
    func deep() async { held = false; await Task { @MainActor in let j = Date(); while on, !heavy, -j.timeIntervalSinceNow < 2 { try? await Task.sleep(for: .milliseconds(8)) } }.value; if film[0], let s = seat(id) { old = (s.film, s.bars) } }
    func arrive(_ v: Vista, _ live: Preview.Feed?, film f: Bool) { guard on, to == nil else { live?.stop(); return }; to = v; feeds[0]?.stop(); feeds[1] = live; film[1] = f; withAnimation(.easeInOut(duration: 0.5 / Double(haste))) { light = f } }
    func land() async { await Task { @MainActor in let j = Date(); while on, !landed, -j.timeIntervalSinceNow < 1.5 { try? await Task.sleep(for: .milliseconds(8)) } }.value }
    /// Nothing new comes after all: back to where it was
    func home() { guard on, to == nil else { return }; if film[0] { end() } else { returning = true } }
    func end() { guard on else { return }; link?.invalidate(); link = nil; metal.isHidden = true; metal.removeFromSuperlayer(); feeds.forEach { $0?.stop() }; feeds = [nil, nil]; from = nil; to = nil; lamp.rest(); id = nil; light = true
        if Self.told { let t = cost.sorted(); if !t.isEmpty { print(String(format: "TRAILER LENS %d frames in %.2f s, usually %.1f ms, slowest %.1f ms", t.count, -born.timeIntervalSinceNow, t[t.count / 2], t.last!)) } }; cost = [] }
    /// For the tests: how far a change is.
    static func tell(_ s: String) { if told { print("  \(s) \(String(format: "%.2f", Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100)))") } }
    private static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil

    private func step(_ dt: Float) {
        let stop = from?.scale?.face.map { Sky.ring(min(0.965, max(0.5, $0 + 0.02))) } ?? Sky.rest
        if !returning { if to != nil, heavy || come > 0 { if come == 0 { Self.tell("new one shows") }; come = min(1, come + dt / 0.5); returning = come > 0.5 } } else if to != nil { come = min(1, come + dt / 0.5) }
        if returning { let f = fall ?? goal.x, q = min(1, max(0, (f - 0.40) / 0.35)); fall = max(0, f - dt * (1.7 * q + (1 - q) * 1.6 * max(0.12, f))); goal.ease(fall!, 0.22, dt); ring.ease(goal.x, 0.45, dt) }   // it lands on its mark
        else if held { lead = min(stop, lead + dt * 0.40); let t = Float(-born.timeIntervalSinceNow); goal.ease(lead < stop ? lead : stop + 0.010 * sin(1.1 * t), 0.22, dt); ring.ease(goal.x, 0.42, dt) }
        else { goal.ease(1, 0.55, dt); ring.ease(goal.x, 0.75, dt) }
    }
    @objc private func tick() {
        guard let s = seat(id), let a = from else { return end() }; let now = Date(), dt = Float(min(0.05, max(0, now.timeIntervalSince(at)))) * haste; at = now; step(dt)
        if returning, ring.x < 0.003, to == nil || come >= 1 { return end() }
        CATransaction.begin(); CATransaction.setDisableActions(true); if metal.superlayer !== s.layer { s.layer?.addSublayer(metal) }; metal.frame = s.bounds; let k = min(s.window?.backingScaleFactor ?? 2, CGFloat(Lamp.wide) / s.bounds.width), z = CGSize(width: max(1, s.bounds.width * k), height: max(1, s.bounds.height * k)); metal.contentsScale = k; if metal.drawableSize != z { metal.drawableSize = z }; CATransaction.commit()
        guard flying < 2, let d = metal.nextDrawable(), let c = lamp.queue.makeCommandBuffer() else { return }   // with two on their way, asking for a third would hold up the whole window
        for i in 0..<2 { guard let n = feeds[i]?.now, n.1 != taken[i], i == 1 || to == nil else { continue }; taken[i] = n.1; shown[i] = lamp.film(n.0, i, in: c) != nil
            if !cutting, let v = i == 0 ? from : to { cutting = true; var q = v.scale; let l = lamp; DispatchQueue.global(qos: .userInteractive).async { [weak self] in let d = l.depth(n.0, &q); DispatchQueue.main.async { self?.cutting = false; if let d { v.depth = d; v.scale = q } } } } }
        func place(_ x: (CGRect, Float)) -> (SIMD4<Float>, Float) { (SIMD4(Float(x.0.minX * k), Float(x.0.minY * k), Float(x.0.width * k), Float(x.0.height * k)), x.1) }
        let A = place(film[0] ? old ?? (s.film, s.bars) : (s.fill, 0)), B = place(film[1] ? (s.film, s.bars) : (s.fill, 0)); var b = Beam()
        b.size = SIMD2(Float(z.width), Float(z.height)); (b.frame, b.crop) = A; (b.frameB, b.cropB) = B; b.aspect = b.frame.z / max(1, b.frame.w); b.time = Float(now.timeIntervalSince(born)); b.had = 1; b.here = to == nil ? 0 : come * come * (3 - 2 * come); b.focus = Sky.at(max(0, ring.x)); b.whole = b.here >= 1 ? 2 : 1
        let t = b.time; b.slideA = 0.6 * sin(0.83 * t + 0.4) + 0.3 * sin(1.9 * t + 1.3) + 0.1 * sin(4.1 * t); b.slideB = 0.6 * sin(0.71 * t + 2) + 0.3 * sin(2.3 * t) + 0.1 * sin(3.7 * t + 1)
        lamp.draw(d.texture, b, from: a, to: to, live: [0, 1].map { shown[$0] ? lamp.last($0) : nil }, in: c); c.present(d); flying += 1; c.addCompletedHandler { [weak self] _ in DispatchQueue.main.async { self?.flying -= 1 } }; if Self.told { c.addCompletedHandler { b in let t = (b.gpuEndTime - b.gpuStartTime) * 1000; DispatchQueue.main.async { [weak self] in self?.cost.append(t) } } }; c.commit(); if metal.isHidden { metal.isHidden = false }
    }

    /// The place of a picture on the page, and where in it the artwork and the trailer lie
    final class Seat: NSView { var id = "", front = false, art: CGImage?, box = CGSize.zero, film = CGRect.zero, bars: Float = 0
        var fill: CGRect { guard let a = art else { return bounds }; let s = max(box.width / CGFloat(a.width), box.height / CGFloat(a.height)), w = CGFloat(a.width) * s, h = CGFloat(a.height) * s; return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h) }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { Pull.shared.add(self) } } }
}
struct Glasses: NSViewRepresentable {
    let id: String, front: Bool, art: CGImage?, box: CGSize, film: CGRect, bars: Float
    func makeNSView(context: Context) -> Pull.Seat { let v = Pull.Seat(); v.wantsLayer = true; updateNSView(v, context: context); return v }
    func updateNSView(_ v: Pull.Seat, context: Context) { v.id = id; v.front = front; v.art = art; v.box = box; v.film = film; v.bars = bars }
}
