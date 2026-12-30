import AVFoundation
import Metal
import QuartzCore
import SwiftUI
import VideoToolbox

/// The wait. The room behind the words becomes deep: pictures of the films hang in the dark, one behind the other, and one walks towards them. Each comes into focus, stands there for a moment, and passes by. When the film is ready, one simply walks on, faster and faster, until it begins.
/// Every picture is blurred only once, when it arrives. After that it costs three samples at most, however far out of focus it is.
final class Loom: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    static let shared = Loom()
    private struct Hung { let slice: Int, born: Double }
    private let gate = NSLock(), line = Reverie.device?.makeCommandQueue(), work = DispatchQueue(label: "loom", qos: .userInitiated)
    private var up = false, open = false, first: [Int] = [], shots: [Int] = [], hung: [Int: Hung] = [:], shown = (0, 0), began = 0.0, turnover = 0, large: MTLTexture?, soft: MTLTexture?, scale = 2.0
    private var shape = [Double](repeating: 16 / 9, count: lead + most), crop = [SIMD4<Float>](repeating: SIMD4(0, 0, 1, 1), count: lead + most), quiet = CGRect.zero, words = CGRect.zero, page = CGRect.zero, below = 0.0, size = CGSize(width: 1200, height: 800), fading = 0.0
    private static let lead = 4, most = 10, every = 3.9, tests = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil

    // MARK: what it is told
    /// The films are known. Their own large pictures are there within a second.
    func begin(_ l: [Title]) { let mine: Int = gate.withLock { up = true; first = []; shots = []; hung = [:]; shown = (0, 0); began = 0; turnover += 1; fading = CACurrentMediaTime(); return turnover }; wake(); guard let tex = sheet() else { return }
        for (k, t) in l.prefix(Self.lead).enumerated() { guard let u = t.view, !u.isEmpty else { continue }; Task.detached(priority: .userInitiated) { [self] in guard let i = await Images.shared.load(u, 1280, now: true), i.width > i.height else { return }
            work.async { [self] in guard gate.withLock({ turnover == mine && up }), Self.put(i, tex, k) else { return }; gate.withLock { shape[k] = min(2.6, Double(i.width) / Double(i.height)); crop[k] = SIMD4(0, 0, 1, 1) }; soften(k); gate.withLock { if turnover == mine { first.append(k) } }; wake() } } } }
    /// Every shot of the first film is known now. Ten of them, from its whole length but not from the end, hang there next.
    func hang(_ l: [Director.Shot], _ a: AVAsset, _ v: Splice.Eye) { let mine = gate.withLock { turnover }, end = (l.last?.to ?? 0) * 0.8, good = l.filter { !$0.poor && $0.long > 0.7 && $0.light > 0.06 && $0.to < end && $0.from > 4 }; guard !good.isEmpty, let tex = sheet() else { return }
        func worth(_ x: Director.Shot) -> Double { Double(min(1, x.face)) + min(3, x.long) * 0.2 + Double(min(0.5, x.light)) }; let step = max(1, end / Double(Self.most)), all = (0..<Self.most).compactMap { n in good.filter { Int($0.best / step) == n }.max { worth($0) < worth($1) } }
        Task.detached(priority: .userInitiated) { [self] in var n = 0; for part in [Array(all.prefix(3)), Array(all.dropFirst(3))] where !part.isEmpty { let pics = await Director.frames(a, part.map(\.best), 1280).compactMap { $0 }, from = n; n += pics.count
            work.async { [self] in for (j, i) in pics.enumerated() { let k = Self.lead + from + j; guard from + j < Self.most, gate.withLock({ turnover == mine && up }), Self.put(i, tex, k) else { break }
                gate.withLock { shape[k] = Double(max(1.3, min(2.6, v.shape))); crop[k] = SIMD4(Float(v.sides), Float(v.bars), Float(1 - 2 * v.sides), Float(1 - 2 * v.bars)) }; soften(k); gate.withLock { if turnover == mine { shots.append(k) } }; wake() } } } } }
    /// Somebody is looking, or not any more.
    func show(_ yes: Bool) { gate.withLock { guard open != yes else { return }; open = yes; if yes || up { fading = CACurrentMediaTime() }; if yes { hung = [:]; began = 0 } }; wake() }
    /// The evening begins, or there is none.
    func end() { gate.withLock { if up { up = false; turnover += 1; fading = CACurrentMediaTime() } }; wake() }
    /// Where the words stand, and the page they stand on. There the light stays low.
    func aim(words w: CGRect) { gate.withLock { words = w; place() }; wake() }
    func aim(page p: CGRect, below b: Double) { gate.withLock { page = p; below = b; place() }; wake() }
    private func place() { let w = words.offsetBy(dx: -page.minX, dy: -page.minY); quiet = w.width > 1 ? CGRect(x: w.minX, y: 0, width: w.width, height: max(1, w.maxY)) : .zero }

    // MARK: pictures
    private func sheet() -> MTLTexture? { gate.withLock { if let large { return large }; let d = MTLTextureDescriptor(); d.textureType = .type2DArray; d.pixelFormat = .bgra8Unorm_srgb; d.width = 1280; d.height = 720; d.arrayLength = Self.lead + Self.most; d.mipmapLevelCount = 5; d.usage = .shaderRead; large = Reverie.device?.makeTexture(descriptor: d)
        // two blurs of every picture, with room around it for its soft edge
        d.width = 320; d.height = 200; d.arrayLength *= 2; d.mipmapLevelCount = 1; d.pixelFormat = .rgba16Float; d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private; soft = Reverie.device?.makeTexture(descriptor: d); return large } }
    /// Blurs a picture with a round opening, twice, once and for all.
    private func soften(_ slice: Int) { guard let p = Self.once, let from = gate.withLock({ large }), let to = gate.withLock({ soft }), let c = line?.makeCommandBuffer() else { return }
        for k in 0..<2 { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = to; r.colorAttachments[0].slice = slice * 2 + k; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); r.colorAttachments[0].storeAction = .store; guard let e = c.makeRenderCommandEncoder(descriptor: r) else { continue }
            var v = SIMD4<Float>(k == 0 ? 0.035 : 0.10, Float(slice), 3, 0), q = gate.withLock { crop[slice] }; e.setRenderPipelineState(p); e.setFragmentBytes(&v, length: 16, index: 0); e.setFragmentBytes(&q, length: 16, index: 1); e.setFragmentTexture(from, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); e.endEncoding() }; c.commit(); c.waitUntilCompleted() }
    /// Puts a picture and all its smaller versions into its place.
    private static func put(_ i: CGImage, _ t: MTLTexture, _ slice: Int) -> Bool { guard slice < t.arrayLength else { return false }; var w = t.width, h = t.height, from = i
        for l in 0..<t.mipmapLevelCount { guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let p = c.data else { return false }; c.interpolationQuality = .high; c.draw(from, in: CGRect(x: 0, y: 0, width: w, height: h)); t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: l, slice: slice, withBytes: p, bytesPerRow: w * 4, bytesPerImage: w * h * 4); if let s = c.makeImage() { from = s }; w = max(1, w / 2); h = max(1, h / 2) }; return true }

    // MARK: one picture of it
    private struct Cell { var at: SIMD4<Float>, uv: SIMD4<Float>, soft: SIMD4<Float>, look: SIMD4<Float> }   // at: middle and half size · uv: the part of the file that is film · soft: blur, slice, shape, corner · look: only light, how much it is there, how bright
    private static func pick(_ l: [Int], _ n: inout Int) -> Int { defer { n += 1 }; return l[n % l.count] }
    /// Which picture hangs at this place. One that is only just gone is not hung again, unless there is nothing else.
    private func at(_ n: Int, _ d: Double, _ now: Double) -> Hung? { if let h = hung[n] { return h }; guard !first.isEmpty || !shots.isEmpty else { return nil }
        let near = [hung[n - 1]?.slice, hung[n - 2]?.slice]; for _ in 0..<4 { let k = shots.isEmpty ? Self.pick(first, &shown.0) : Self.pick(shots, &shown.1); if !near.contains(k) || d < 0.8 { let h = Hung(slice: k, born: now); hung[n] = h; return h } }; return nil }
    private func step(_ now: Double) -> ([Cell], Bool) {
        let W = Double(size.width), H = Double(size.height), t = now - fading, on = open && up, there = on ? Projector.ramp(0, 1.0, t) : 1 - Projector.ramp(0.15, 0.85, t); guard W > 10, on || t < 1 else { hung = [:]; if !up { large = nil; soft = nil }; return ([], false) }
        if began == 0 { guard on, !first.isEmpty || !shots.isEmpty else { return ([], on) }; began = now }
        // one walks, and slows down in front of every picture
        let calm = Motion.calm, u = (now - began) / Self.every, f = u - u.rounded(.down); var c = u.rounded(.down) + f * 0.16 + 0.84 * f * f * f * (f * (f * 6 - 15) + 10) - 0.7; if !on, !calm { c += 1.7 * pow(min(1, t / 0.85), 2.2) }
        if shots.count > 1 { for (k, h) in hung where h.slice < Self.lead && Double(k) - c > 1.3 { hung[k] = nil } }   // what is still far away makes room for the film itself
        // the room that the words leave free
        let foot = H - below - 10; var free = CGRect(x: 0, y: quiet.maxY + 26, width: W, height: foot - quiet.maxY - 26); if free.height < 230 { free = CGRect(x: 0, y: 40, width: W, height: max(200, foot - 40)) }; let wide = W > 640, vp = SIMD2(W / 2, Double(free.midY)); var out: [Cell] = [], light: [Cell] = []
        for n in stride(from: Int((c + 2.7).rounded(.up)), through: max(0, Int((c - 1.5).rounded(.down))), by: -1) where n >= 0 { let d = Double(n) - c; guard let h = at(n, d, now) else { continue }; let S = shape[h.slice], q = crop[h.slice], z = calm ? 1 : exp(d * 0.6), fresh = Projector.ramp(0, 0.9, now - h.born)
            // the room takes on the colours of the picture one stands in front of
            if d < 1, d > -1.02 { let k = max(W / S, H) * 1.12; light.append(Cell(at: SIMD4(Float(W / 2), Float(H / 2), Float(k * S / 2), Float(k / 2)), uv: q, soft: SIMD4(0.1, Float(h.slice), Float(S), 0), look: SIMD4(1, Float((d > 0 ? 1 - Projector.ramp(0.15, 0.85, d) : 1) * there), 0.26, 0))) }
            let side: [(Double, Double)] = wide ? [(0.14, 0.0), (-0.15, 0.05), (0.17, 0.07), (-0.04, -0.04), (-0.17, 0.06), (0.08, 0.08)] : [(0.0, -0.10), (-0.03, 0.12), (0.03, -0.02), (0.0, 0.16), (0.02, -0.14), (-0.02, 0.05)], o = calm ? (0, 0) : side[n % side.count]
            let high = min(free.height * (wide ? 0.86 : 0.62), W * (wide ? 0.56 : 0.86) / S) / z, x = vp.x + o.0 * W / z, y = vp.y + o.1 * free.height / z, blur = calm ? 0 : min(0.1, max(0, abs(1 - z) - 0.05) * 0.17)
            let a = calm ? max(0, 1 - 2 * abs(d)) : (1 - Projector.ramp(1.5, 2.7, d)) * (1 - Projector.ramp(0.7, 1.35, -d)), bright = calm ? 0.9 : d > 0 ? 1 - 0.72 * Projector.ramp(0, 2, d) : 1 - 0.3 * Projector.ramp(0, 1, -d); guard a > 0.004 else { continue }
            out.append(Cell(at: SIMD4(Float(x), Float(y), Float(high * S / 2), Float(high / 2)), uv: q, soft: SIMD4(Float(blur), Float(h.slice), Float(S), 0.028), look: SIMD4(0, Float(a * there * fresh), Float(bright), 0))) }
        for k in hung.keys where Double(k) < c - 3 { hung[k] = nil }
        light.reverse(); if !light.isEmpty { light[0].look.y = Float(there) }; return (light + out, true) }

    // MARK: the thread
    private var loop: CFRunLoop?, link: CAMetalDisplayLink?, layer: CAMetalLayer?, turn = 0
    func attach(_ l: CAMetalLayer) { guard Self.pipe != nil else { return }; let mine: Int = gate.withLock { turn += 1; layer = l; return turn }
        let t = Thread { [self] in let k = CAMetalDisplayLink(metalLayer: l); k.preferredFrameLatency = 2; k.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30); k.delegate = self; k.add(to: .current, forMode: .default); gate.withLock { if turn == mine { loop = CFRunLoopGetCurrent(); link = k } }
            while gate.withLock({ turn == mine }) { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25)) }; k.invalidate() }
        t.qualityOfService = .userInteractive; t.name = "Loom"; t.start() }
    func has(_ l: CAMetalLayer) -> Bool { gate.withLock { layer === l } }
    func detach(_ l: CAMetalLayer) { gate.withLock { if layer === l { turn += 1; layer = nil; loop = nil; link = nil } } }
    func fit(_ s: CGSize, _ k: Double) { gate.withLock { size = s; scale = k }; wake() }
    private func wake() { let (l, k) = gate.withLock { (loop, link) }; guard let l, let k else { return }; CFRunLoopPerformBlock(l, CFRunLoopMode.defaultMode.rawValue) { k.isPaused = false }; CFRunLoopWakeUp(l) }
    private var spent: [Double] = []   // for tests: what a picture costs the graphics chip, in milliseconds
    func bill() -> String { gate.withLock { let l = spent.sorted(); return l.isEmpty ? "-" : String(format: "%d pictures, middle %.1f ms, slowest twentieth %.1f ms, most %.1f ms", l.count, l[l.count / 2], l[l.count * 19 / 20], l[l.count - 1]) } }
    func metalDisplayLink(_ k: CAMetalDisplayLink, needsUpdate u: CAMetalDisplayLink.Update) {
        let (cells, on, sharp, soft, q, z, foot, k0): ([Cell], Bool, MTLTexture?, MTLTexture?, CGRect, CGSize, Double, Double) = gate.withLock { let (c, on) = step(u.targetPresentationTimestamp); return (c, on, large, self.soft, quiet, size, below, scale) }; guard let c = line?.makeCommandBuffer(), let p = Self.pipe else { return }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = u.drawable.texture; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); r.colorAttachments[0].storeAction = .store; guard let e = c.makeRenderCommandEncoder(descriptor: r) else { return }
        if !cells.isEmpty, let sharp, let soft { e.setRenderPipelineState(p); var v = [SIMD4<Float>(Float(z.width), Float(z.height), Float(foot), Float(k0)), SIMD4<Float>(Float(q.midX), Float(q.midY), Float(q.width / 2), Float(q.height / 2))]; e.setVertexBytes(cells, length: MemoryLayout<Cell>.stride * cells.count, index: 0); e.setVertexBytes(&v, length: 32, index: 1)
            e.setFragmentBytes(&v, length: 32, index: 1); e.setFragmentTexture(sharp, index: 0); e.setFragmentTexture(soft, index: 1); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: cells.count) }
        e.endEncoding(); c.present(u.drawable); if Self.tests { c.addCompletedHandler { [weak self] b in let t = (b.gpuEndTime - b.gpuStartTime) * 1000; self?.gate.withLock { self?.spent.append(t) } } }; c.commit(); if !on { k.isPaused = true } }

    private static let library = try? Reverie.device?.makeLibrary(source: source, options: nil)
    private static let pipe: MTLRenderPipelineState? = { guard let d = Reverie.device, let l = library else { return nil }; let p = MTLRenderPipelineDescriptor(); p.vertexFunction = l.makeFunction(name: "room"); p.fragmentFunction = l.makeFunction(name: "light"); let a = p.colorAttachments[0]!; a.pixelFormat = .bgra8Unorm_srgb; a.isBlendingEnabled = true; a.sourceRGBBlendFactor = .one; a.sourceAlphaBlendFactor = .one; a.destinationRGBBlendFactor = .oneMinusSourceAlpha; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha; return try? d.makeRenderPipelineState(descriptor: p) }()
    private static let once: MTLRenderPipelineState? = { guard let d = Reverie.device, let l = library else { return nil }; let p = MTLRenderPipelineDescriptor(); p.vertexFunction = l.makeFunction(name: "whole"); p.fragmentFunction = l.makeFunction(name: "soften"); p.colorAttachments[0].pixelFormat = .rgba16Float; return try? d.makeRenderPipelineState(descriptor: p) }()
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Cell { float4 at, uv, soft, look; };
    struct Q { float4 at [[position]]; float2 u; float2 page; float4 uv [[flat]]; float4 soft [[flat]]; float4 look [[flat]]; };
    constant float2 wider = float2(1.25, 1.3);   // how much larger a softened picture is than the picture itself
    // made once for every picture
    struct W { float4 at [[position]]; float2 uv; };
    vertex W whole(uint i [[vertex_id]]) { float2 k = float2(i & 1 ? 1 : 0, i & 2 ? 1 : 0); return { float4(k.x * 2 - 1, 1 - k.y * 2, 0, 1), k }; }
    fragment float4 soften(W in [[stage_in]], constant float4 &v [[buffer(0)]], constant float4 &crop [[buffer(1)]], texture2d_array<float> a [[texture(0)]]) {
        constexpr sampler z(filter::linear, mip_filter::linear, address::clamp_to_edge); float shape = float(a.get_width()) * crop.z / (float(a.get_height()) * crop.w); float2 p = (in.uv - .5) * wider + .5; float4 c = 0; float n = 0;
        for (int i = 0; i < 96; i++) { float q = sqrt((i + .5) / 96), t = i * 2.39996323; float2 u = p + q * v.x * float2(cos(t) / shape, sin(t)); float w = 1 + .4 * pow(q, 5.); if (all(u > 0) && all(u < 1)) { float3 s = a.sample(z, crop.xy + u * crop.zw, uint(v.y), level(v.z + (v.x > .05 ? 1. : 0.))).rgb; c += float4(s * (1 + 1.4 * smoothstep(.5, 1., dot(s, float3(.3, .6, .1)))), 1) * w; } n += w; }
        return c / n; }
    vertex Q room(uint i [[vertex_id]], uint n [[instance_id]], constant Cell *c [[buffer(0)]], constant float4 *v [[buffer(1)]]) { Cell q = c[n]; float2 k = float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1) * wider, p = q.at.xy + k * q.at.zw; return { float4(p.x / v[0].x * 2 - 1, 1 - p.y / v[0].y * 2, 0, 1), k * .5 + .5, p, q.uv, q.soft, q.look }; }
    fragment float4 light(Q in [[stage_in]], constant float4 *v [[buffer(1)]], texture2d_array<float> a [[texture(0)]], texture2d_array<float> b [[texture(1)]]) {
        constexpr sampler z(filter::linear, mip_filter::linear, address::clamp_to_edge); bool all = in.look.x > .5; uint n = uint(in.soft.y); float R = in.soft.x, far = all ? 1 : smoothstep(.0, .035, R), S = in.soft.z; float2 u = in.u, w = (u - .5) / wider + .5; float4 c = 0;
        if (all) { float4 s = b.sample(z, w, n * 2 + 1); c = float4(s.rgb / max(s.a, .05), 1); }
        else { if (far < 1) { float2 big = float2(S, 1), q = abs(u - .5) * big - big * .5 + in.soft.w; float d = length(max(q, 0.)) + min(max(q.x, q.y), 0.) - in.soft.w, px = max(fwidth(u.y), 1e-5), m = 1 - smoothstep(-.6 * px, .6 * px, d); c = float4(a.sample(z, in.uv.xy + u * in.uv.zw, n).rgb, 1) * m * (1 - far); c.rgb += .10 * m * (1 - far) * smoothstep(-2.2 * px, -.6 * px, d) * smoothstep(1., .0, u.y); }   // its upper edge catches a little light
            if (far > 0) { float4 s = b.sample(z, w, n * 2), o = b.sample(z, w, n * 2 + 1); c += mix(s, o, clamp((R - .035) / .065, 0., 1.)) * far; } }
        // where words stand, and where one writes, the light stays low
        float2 d = max(abs(in.page - v[1].xy) - v[1].zw, 0.); float k = v[1].z > 1 ? mix(all ? .30 : .16, 1., smoothstep(0., all ? 340. : 70., length(d))) : 1; k *= 1 - .6 * smoothstep(v[0].y - v[0].z - 90, v[0].y, in.page.y); k *= .7 + .3 * smoothstep(0., 130., in.page.y);
        float grain = fract(sin(dot(in.at.xy, float2(12.9898, 78.233))) * 43758.5453) - .5; return float4(max(0., c.rgb * in.look.z * k + grain * .0016 * c.a), c.a) * in.look.y; }
    """
}

/// The place on the page where the wait is drawn. It lies behind the words.
struct Weave { @MainActor fileprivate static func dress(_ l: CAMetalLayer) { l.device = Reverie.device; l.pixelFormat = .bgra8Unorm_srgb; l.colorspace = CGColorSpace(name: CGColorSpace.sRGB); l.isOpaque = false; l.framebufferOnly = true; l.maximumDrawableCount = 3 }
    @MainActor fileprivate static func fit(_ l: CAMetalLayer, _ s: CGSize, _ k: CGFloat) { guard s.width > 1, s.height > 1 else { return }; CATransaction.begin(); CATransaction.setDisableActions(true); l.contentsScale = k; let d = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded()); if l.drawableSize != d { l.drawableSize = d }; CATransaction.commit(); if Loom.shared.has(l) { Loom.shared.fit(s, k) } } }
#if canImport(UIKit)
extension Weave: UIViewRepresentable {
    final class Sheet: UIView { override static var layerClass: AnyClass { CAMetalLayer.self }; var metal: CAMetalLayer { layer as! CAMetalLayer }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear; Weave.dress(metal) }; required init?(coder: NSCoder) { nil }
        override func layoutSubviews() { super.layoutSubviews(); Weave.fit(metal, bounds.size, 2) }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { Loom.shared.attach(metal); setNeedsLayout() } else { Loom.shared.detach(metal) } } }
    func makeUIView(context: Context) -> Sheet { Sheet(frame: .zero) }
    func updateUIView(_ v: Sheet, context: Context) {}
}
#else
extension Weave: NSViewRepresentable {
    final class Sheet: NSView { private let metal = CAMetalLayer()
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; Weave.dress(metal) }; required init?(coder: NSCoder) { nil }
        override func makeBackingLayer() -> CALayer { metal }; override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); size() }; override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); size() }
        private func size() { Weave.fit(metal, bounds.size, window?.backingScaleFactor ?? 2) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { Loom.shared.attach(metal); size() } else { Loom.shared.detach(metal) } } }
    func makeNSView(context: Context) -> Sheet { Sheet(frame: .zero) }
    func updateNSView(_ v: Sheet, context: Context) {}
}
#endif

/// Lies behind the page while the first film is being made, and is gone afterwards.
struct Weaver: View { let rolling: Bool, wide: Bool; @ObservedObject private var m = Making.shared; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var here = false }
    var body: some View {
        ZStack { Color.black.opacity(rolling ? 0.42 : 0).animation(.easeInOut(duration: 1), value: rolling); if o.here { Weave().onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Loom.shared.aim(page: $0, below: wide ? 150 : 100) } } }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: rolling, initial: true) { _, yes in if yes { o.here = true }; Loom.shared.show(yes) }
            .task(id: rolling) { guard !rolling else { return }; try? await Task.sleep(for: .seconds(1.6)); if !Task.isCancelled { o.here = false } } }
}
