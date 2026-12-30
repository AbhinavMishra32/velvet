import SwiftUI
import MetalKit
import Vision
#if !targetEnvironment(macCatalyst)
import CoreMotion
#endif

/// Which way the phone leans, against how it has been held these last seconds. It asks for nothing while no large picture is on the screen.
@MainActor final class Tilt {
    static let shared = Tilt(); private var users = 0, rest: SIMD2<Double>?, soft = SIMD2<Double>(), at = 0.0
    #if !targetEnvironment(macCatalyst)
    private let m = CMMotionManager()
    #endif
    private static let set = Bench.e["TILT"].map { $0.split(separator: ",").compactMap { Double($0) } }
    func begin() { users += 1; guard users == 1 else { return }; rest = nil; soft = .zero
        #if !targetEnvironment(macCatalyst)
        m.deviceMotionUpdateInterval = 1 / 60; m.startDeviceMotionUpdates()
        #endif
    }
    func end() { users = max(0, users - 1)
        #if !targetEnvironment(macCatalyst)
        if users == 0 { m.stopDeviceMotionUpdates() }
        #endif
    }
    /// Both ways from -1 to 1. Asked once per picture drawn.
    func now(_ t: Double) -> SIMD2<Double> {
        if let s = Self.set, s.count == 2 { return SIMD2(s[0], s[1]) }
        #if targetEnvironment(macCatalyst)
        return SIMD2(sin(t * 0.7), cos(t * 0.53)) * 0.8   // a Mac doesn't lean: the preview sways by itself
        #else
        guard let g = m.deviceMotion?.gravity else { return soft }; let dt = min(0.1, max(0.001, t - at)); at = t; let v = SIMD2(g.x, g.y); let r = rest ?? v; rest = r + (v - r) * min(1, dt / 5)
        let d = (v - rest!) * 3.2, to = SIMD2(tanh(d.x), tanh(d.y)); soft += (to - soft) * (1 - exp(-dt / 0.12)); return soft
        #endif
    }
}

/// A picture cut into near and far: on the graphics chip, with the app's own depth map, so what stands in front moves against what lies behind it. Made once per picture; the last few are kept.
final class Relief {
    let picture, depth: MTLTexture, shape: CGSize, focus: CGFloat   // focus: where across the picture somebody's face is, or whatever the eye goes to first
    private init(_ p: MTLTexture, _ d: MTLTexture, _ s: CGSize, _ f: CGFloat) { picture = p; depth = d; shape = s; focus = f }
    private static let cache: NSCache<NSString, Relief> = { let c = NSCache<NSString, Relief>(); c.countLimit = 4; return c }(), queue = Lamp.shared.device.makeCommandQueue()!, ci = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
    private static let lock = NSLock(); private static var places: [String: CGFloat] = [:]
    static func ready(_ u: String) -> Relief? { cache.object(forKey: u as NSString) }
    /// Where a tall window into a wide picture should stand. A film's back drop has its hero on the right as often as in the middle.
    static func place(_ url: String) -> CGFloat? { lock.withLock { places[url] } }
    static func look(_ i: CGImage, _ url: String) async -> CGFloat {
        if let p = place(url) { return p }
        return await Task.detached(priority: .userInitiated) { let h = VNImageRequestHandler(cgImage: i, options: [:]), f = VNDetectFaceRectanglesRequest(), s = VNGenerateAttentionBasedSaliencyImageRequest(); try? h.perform([f, s]); var x: CGFloat = 0.5
            let faces = (f.results ?? []).map(\.boundingBox).filter { $0.height > 0.07 }
            if !faces.isEmpty { let n = faces.reduce(0) { $0 + $1.width * $1.height }; x = faces.reduce(0) { $0 + $1.midX * $1.width * $1.height } / n; if let big = faces.max(by: { $0.width * $0.height < $1.width * $1.height }), abs(big.midX - x) > 0.14 { x = big.midX } }   // two far apart: rather one of them whole than the gap between them
            else { if let o = s.results?.first?.salientObjects, let b = o.max(by: { $0.confidence < $1.confidence }) { x = 0.25 + b.boundingBox.midX * 0.5 }
                let t = VNDetectTextRectanglesRequest(); try? h.perform([t]); let words = (t.results ?? []).map(\.boundingBox).filter { $0.height > 0.07 }   // some pictures have the name of the film painted in, and it stands there once already
                if !words.isEmpty { func over(_ c: CGFloat) -> CGFloat { words.reduce(0) { $0 + max(0, min($1.maxX, c + 0.16) - max($1.minX, c - 0.16)) * $1.height } }; let old = x; x = stride(from: CGFloat(0.16), through: 0.84, by: 0.04).min { over($0) * 12 + abs($0 - old) * 0.3 < over($1) * 12 + abs($1 - old) * 0.3 } ?? x } }
            lock.withLock { places[url] = x }; return x }.value
    }
    static func make(_ i: CGImage, _ url: String) async -> Relief? {
        if let r = ready(url) { return r }; let f = await look(i, url)
        return await Task.detached(priority: .userInitiated) { () -> Relief? in
            let d = Lamp.shared.device; for _ in 0..<40 where !Depth.shared.awake { try? await Task.sleep(for: .milliseconds(150)); if Task.isCancelled { return nil } }; var s: Depth.Scale?
            guard !Task.isCancelled, let near = Depth.shared.map(CIImage(cgImage: i), ci, d, queue, &s), let p = sheet(i, d) else { return nil }
            let r = Relief(p, near, CGSize(width: i.width, height: i.height), f); cache.setObject(r, forKey: url as NSString); return r }.value
    }
    private static func sheet(_ i: CGImage, _ d: MTLDevice) -> MTLTexture? {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: i.width, height: i.height, mipmapped: false); t.usage = [.renderTarget, .shaderRead, .shaderWrite]; t.storageMode = .private; guard let p = d.makeTexture(descriptor: t), let c = queue.makeCommandBuffer() else { return nil }
        let o = CIRenderDestination(mtlTexture: p, commandBuffer: c); o.isFlipped = true; o.colorSpace = CGColorSpace(name: CGColorSpace.sRGB); guard (try? ci.startTask(toRender: CIImage(cgImage: i), to: o)) != nil else { return nil }; c.commit(); return p }
    static func empty() { cache.removeAllObjects() }
    static let pipe: MTLRenderPipelineState? = {
        guard let l = try? Lamp.shared.device.makeLibrary(source: code, options: nil) else { return nil }; let d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "all"); d.fragmentFunction = l.makeFunction(name: "deep"); d.colorAttachments[0].pixelFormat = .bgra8Unorm; return try? Lamp.shared.device.makeRenderPipelineState(descriptor: d) }()
    /// Goes from the front to the back and stops at the first thing it meets, so what is near covers what is far and nothing tears.
    private static let code = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 at [[position]]; float2 uv; };
    vertex V all(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p }; }
    fragment float4 deep(V v [[stage_in]], constant float4& box [[buffer(0)]], constant float4& lean [[buffer(1)]], texture2d<float> pic [[texture(0)]], texture2d<float> near [[texture(1)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 uv = box.xy + v.uv * box.zw, m = lean.xy; float a = 1.0, da = near.sample(s, uv - m * (a - lean.z), level(0.6)).r, b = a, db = da; const int N = 12;
        for (int i = 1; i <= N; i++) { b = 1.0 - float(i) / N; db = near.sample(s, uv - m * (b - lean.z), level(0.6)).r; if (db >= b) break; a = b; da = db; }
        float x = (a - da), y = (db - b), k = x + y > 1e-4 ? saturate(x / (x + y)) : 1.0, d = mix(a, b, k);
        return float4(pic.sample(s, uv - m * (d - lean.z)).rgb, 1);
    }
    """
}

/// The picture of a film, large: the window stands where the face is, and it has depth. Still when Reduce Motion or Low Power Mode is on.
struct Deep: View {
    let url: String?; var px = 1920, live = true; @StateObject private var box = ImageBox(); @Own private var relief: Relief?; @Own private var focus: CGFloat?
    var body: some View {
        GeometryReader { g in ZStack {
            Color(white: 0.06)
            if let i = box.image, let f = focus { let k = max(g.size.width / CGFloat(i.width), g.size.height / CGFloat(i.height)) * Plate.over, w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
                Image(decorative: i, scale: 1).resizable().frame(width: w, height: h).position(x: w / 2 - Plate.start(w, g.size.width, f), y: g.size.height / 2).transition(.opacity)
                }   // it stands still, also when the phone is tilted: depth only moves during a change
        }.clipped() }
        .task(id: url) { guard let url, !url.isEmpty else { return }; relief = Relief.ready(url); focus = Relief.place(url); await box.load(url, px, clear: true); guard let i = box.image else { return }; if focus == nil { let f = await Relief.look(i, url); withAnimation(Motion.rise) { focus = f } } }
    }
}
private struct Plate: UIViewRepresentable {
    let relief: Relief; static let over: CGFloat = 1.05   // a little larger than its place, so there is something to move
    static func start(_ whole: CGFloat, _ room: CGFloat, _ f: CGFloat) -> CGFloat { min(max(whole * (1 - 1 / over) / 2, whole * f - room / 2), whole - room - whole * (1 - 1 / over) / 2).rounded() }
    func makeUIView(context: Context) -> Sheet { let v = Sheet(); v.relief = relief; return v }
    func updateUIView(_ v: Sheet, context: Context) { if v.relief !== relief { v.relief = relief; v.last = nil } }
    static func dismantleUIView(_ v: Sheet, coordinator: ()) { v.run(false) }
    final class Sheet: UIView {
        override static var layerClass: AnyClass { CAMetalLayer.self }; private var m: CAMetalLayer { layer as! CAMetalLayer }
        var relief: Relief?, last: SIMD2<Double>?; private var link: CADisplayLink?
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; m.device = Lamp.shared.device; m.pixelFormat = .bgra8Unorm; m.colorspace = CGColorSpace(name: CGColorSpace.sRGB); m.framebufferOnly = true; m.isOpaque = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() { run(window != nil) }
        override func layoutSubviews() { super.layoutSubviews(); last = nil }
        func run(_ on: Bool) { guard on != (link != nil) else { return }; if on { Tilt.shared.begin(); last = nil; let l = CADisplayLink(target: self, selector: #selector(tick)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30); l.add(to: .main, forMode: .common); link = l } else { link?.invalidate(); link = nil; Tilt.shared.end() } }
        /// Draws only when the phone has moved and the picture is to be seen.
        @objc private func tick(_ l: CADisplayLink) {
            guard let r = relief, let pipe = Relief.pipe, bounds.width > 1, ProcessInfo.processInfo.thermalState.rawValue < 2, let w = window, convert(bounds, to: w).intersects(w.bounds), UIApplication.shared.applicationState == .active else { return }
            let t = Tilt.shared.now(l.timestamp); if let o = last, abs(o.x - t.x) + abs(o.y - t.y) < 0.012 { return }
            let k = min(2.5, traitCollection.displayScale), z = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded()); if m.drawableSize != z { m.drawableSize = z; m.contentsScale = k }
            guard let d = m.nextDrawable(), let c = Lamp.shared.queue.makeCommandBuffer() else { return }; last = t; let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = .dontCare; p.colorAttachments[0].storeAction = .store
            let s = max(bounds.width / r.shape.width, bounds.height / r.shape.height) * Plate.over, W = r.shape.width * s, H = r.shape.height * s
            var box = SIMD4<Float>(Float(Plate.start(W, bounds.width, r.focus) / W), Float((H - bounds.height) / 2 / H), Float(bounds.width / W), Float(bounds.height / H)), lean = SIMD4<Float>(Float(t.x * 15 / W), Float(-t.y * 10 / H), 0.42, 0)   // at most 15 points one way: enough to feel, too little to see how it is done
            guard let e = c.makeRenderCommandEncoder(descriptor: p) else { return }; e.setRenderPipelineState(pipe); e.setFragmentBytes(&box, length: 16, index: 0); e.setFragmentBytes(&lean, length: 16, index: 1); e.setFragmentTexture(r.picture, index: 0); e.setFragmentTexture(r.depth, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); c.present(d); c.commit()
        }
    }
}
