import AppKit
import CoreText
import Metal
import QuartzCore

/// The app opens out of its own icon. A spark runs through the dark and leaves light in the glass, the light parts like a curtain, and the films are behind it. The first time it also says the name.
/// It draws on a thread of its own, so it stays smooth while the app is still getting ready, and it never catches a click.
final class Opening: NSView, CAMetalDisplayLinkDelegate {
    struct Look { var size = SIMD2<Float>(), unit: Float = 1, zoom: Float = 1, head: Float = 0, open: Float = 0, word: Float = 0, name: Float = 0, time: Float = 0, left: Float = 1, breath: Float = 0, pad: Float = 0 }
    static let device = MTLCreateSystemDefaultDevice()
    private static let pipes: (MTLRenderPipelineState, MTLRenderPipelineState)? = { guard let device else { return nil }; do { let l = try device.makeLibrary(source: source, options: nil); func pipe(_ f: String, _ p: MTLPixelFormat) throws -> MTLRenderPipelineState { let d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "v"); d.fragmentFunction = l.makeFunction(name: f); d.colorAttachments[0].pixelFormat = p; return try device.makeRenderPipelineState(descriptor: d) }; return (try pipe("f", .bgra8Unorm), try pipe("cast", .rgba16Float)) } catch { print("OPENING", error); return nil } }()
    /// Seconds from the first picture to the last.
    let full: Bool; var long: Double { full ? 4.8 : 1.6 }; private var dive: Double { full ? 2.95 : 0.45 }
    private let line = device?.makeCommandQueue(); private var cast: MTLTexture?, word: MTLTexture?, wide = 0
    private var metal: CAMetalLayer?, began = 0.0, skip = 0.0, bare = false, over = false, watch: Any?; private let gate = NSLock(); private(set) var beats: [Double] = []
    /// The light has begun to part: whatever is behind may come forward now.
    var parting: () -> Void = {}, finished: () -> Void = {}; private var told = false
    static weak var now: Opening?
    init(_ f: NSRect, full: Bool) { self.full = full; super.init(frame: f); Self.now = self; wantsLayer = true; autoresizingMask = [.width, .height] }
    required init?(coder: NSCoder) { nil }
    override func makeBackingLayer() -> CALayer { let l = CAMetalLayer(); l.device = Self.device; l.pixelFormat = .bgra8Unorm; l.colorspace = CGColorSpace(name: CGColorSpace.displayP3); l.isOpaque = false; l.backgroundColor = .black; l.maximumDrawableCount = 3; metal = l; return l }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); fit() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fit() }
    private func fit() { guard let l = metal else { return }; let k = window?.backingScaleFactor ?? 2; l.contentsScale = k; l.drawableSize = CGSize(width: max(1, bounds.width * k), height: max(1, bounds.height * k)) }
    func begin() {
        guard let l = metal else { end(); return }
        let t = Thread { [self] in guard Self.pipes != nil else { DispatchQueue.main.async { self.end() }; return }
            let k = CAMetalDisplayLink(metalLayer: l); k.preferredFrameLatency = 2; k.delegate = self; k.add(to: .current, forMode: .default); while !gate.withLock({ over }) { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1)) }; k.invalidate() }
        t.qualityOfService = .userInteractive; t.name = "Opening"; t.start()
        watch = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel]) { [weak self] e in self?.hurry(); return e }   // anybody in a hurry goes straight in
        DispatchQueue.main.asyncAfter(deadline: .now() + long + 2) { [weak self] in self?.end() }                                                    // a covered window gets no pictures, and must not stay dark
    }
    private func hurry() { gate.withLock { let t = CACurrentMediaTime() - began + skip; if began > 0, t < dive { skip += dive - t } } }
    private func end() { guard !gate.withLock({ let o = over; over = true; return o }) else { return }; if let watch { NSEvent.removeMonitor(watch) }; if !told { told = true; parting() }; removeFromSuperview(); finished() }
    func metalDisplayLink(_ k: CAMetalDisplayLink, needsUpdate u: CAMetalDisplayLink.Update) {
        let now = u.targetPresentationTimestamp, t: Double? = gate.withLock { if over { return nil }; if began == 0 { began = now }; beats.append(now); return now - began + skip }; guard let t else { return }
        if t >= dive, !told { told = true; DispatchQueue.main.async { self.parting() } }
        guard let b = line?.makeCommandBuffer() else { return }; draw(u.drawable.texture, b, at: t); b.present(u.drawable); b.commit()
        if !bare, beats.count > 3 { bare = true; CATransaction.begin(); CATransaction.setDisableActions(true); metal?.backgroundColor = nil; CATransaction.commit() }
        if t >= long { DispatchQueue.main.async { self.end() } }
    }
    private static func ease(_ t: Double, _ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * x * (x * (6 * x - 15) + 10) }
    private static func out(_ t: Double, _ a: Double, _ b: Double) -> Double { 1 - pow(1 - min(1, max(0, (t - a) / (b - a))), 3) }
    /// Everything that moves, as a function of time alone.
    static func look(at t: Double, full: Bool, size: SIMD2<Float>) -> Look {
        var l = Look(); l.size = size; let w = Double(size.x), h = Double(size.y), unit = min(w * 0.300, h * 0.440); l.unit = Float(unit); l.time = Float(t); let far = max(h / 2 / (unit * 0.31), w / 2 / (unit * 0.66))
        if full { l.head = Float(-0.12 + 1.42 * ease(t, 0.15, 1.75)); let d = ease(t, 2.70, 4.55); l.zoom = Float((0.93 + 0.07 * out(t, 0, 2.75)) * pow(far, d)); l.open = Float(ease(t, 2.85, 4.60)); l.word = Float(-0.15 + 1.45 * ease(t, 1.25, 2.45)); l.name = Float(1 - ease(t, 2.70, 3.10)); l.left = Float(1 - ease(t, 4.25, 4.75)); l.breath = Float(ease(t, 1.2, 1.9) * (1 - ease(t, 1.9, 2.9))) }
        else { l.head = Float(-0.10 + 1.40 * ease(t, -0.15, 0.62)); let d = ease(t, 0.28, 1.50); l.zoom = Float((0.96 + 0.04 * out(t, 0, 0.4)) * pow(far, d)); l.open = Float(ease(t, 0.38, 1.52)); l.left = Float(1 - ease(t, 1.30, 1.58)); l.breath = Float(ease(t, 0.25, 0.5) * (1 - ease(t, 0.5, 0.9))) * 0.7 }
        return l
    }
    func draw(_ to: MTLTexture, _ b: MTLCommandBuffer, at t: Double) {
        guard let pipes = Self.pipes, let device = Self.device else { return }
        if cast == nil { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 2, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private; cast = device.makeTexture(descriptor: d); let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = cast; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; if let e = b.makeRenderCommandEncoder(descriptor: r) { e.setRenderPipelineState(pipes.1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() } }   // the light on the wall and the floor is the same in every picture
        var l = Self.look(at: t, full: full, size: SIMD2(Float(to.width), Float(to.height))); if word == nil || wide != to.width { wide = to.width; word = Self.name(device, height: full ? Int(l.unit * 0.42) : 8) }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0); r.colorAttachments[0].storeAction = .store; guard let e = b.makeRenderCommandEncoder(descriptor: r) else { return }
        e.setRenderPipelineState(pipes.0); e.setFragmentBytes(&l, length: MemoryLayout<Look>.stride, index: 0); e.setFragmentTexture(cast, index: 0); e.setFragmentTexture(word, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    }
    /// The name, in the Mac's own letters with some air between them.
    private static func name(_ d: MTLDevice, height h: Int) -> MTLTexture? {
        let h = max(8, h), size = CGFloat(h) * 0.56, a = NSAttributedString(string: "Velvet", attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .kern: size * 0.035, .foregroundColor: NSColor.white]), l = CTLineCreateWithAttributedString(a), w = Int(CTLineGetTypographicBounds(l, nil, nil, nil)) + h / 2
        var px = [UInt8](repeating: 0, count: w * h); guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }; c.textPosition = CGPoint(x: CGFloat(h) / 4 + size * 0.017, y: CGFloat(h) * 0.30); CTLineDraw(l, c)
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false); guard let x = d.makeTexture(descriptor: t) else { return nil }; x.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w); return x
    }
    /// The same glass and the same light as in the icon.
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct P { float4 at [[position]]; };
    struct Look { float2 size; float unit, zoom, head, open, word, name, time, left, breath, pad; };
    vertex P v(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }
    constant float WIDE = .735;
    static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
    static float bow(float x) { return .345 + .33 * x * x; }
    static float raw(float2 p) { float2 q = abs(p) / float2(WIDE, bow(p.x)); return pow(pow(q.x, 15.) + pow(q.y, 13.), 1. / 14.) - 1; }
    static float3 cool(float x) { float3 a = float3(1., .965, .92), b = float3(.86, .80, .98), c = float3(.40, .42, 1.), d = float3(.36, .80, 1.); return x < .38 ? mix(a, b, smoothstep(.10, .38, x)) : x < .70 ? mix(b, c, smoothstep(.38, .70, x)) : mix(c, d, smoothstep(.70, 1., x)); }
    static float3 rise(float x) { float3 a = float3(1., .93, .80), b = float3(1., .60, .24), c = float3(.90, .20, .50), d = float3(.34, .20, .86), e = float3(.045, .085, .38); return x < .10 ? mix(a, b, smoothstep(0., .10, x)) : x < .32 ? mix(b, c, smoothstep(.10, .32, x)) : x < .62 ? mix(c, d, smoothstep(.32, .62, x)) : mix(d, e, smoothstep(.62, 1., x)); }
    static float path(float x) { float u = x + .26; return -.150 + .46 * (sqrt(u * u + .13) - .36) + .10 * x; }
    static float3 film(float2 p, float a, float live) { float near = exp(-pow((p.x - .16) / .50, 2.)); float3 o = mix(float3(.010, .010, .030), float3(.020, .024, .075), smoothstep(-.4, .5, p.y));
        float y1 = .17 - .16 * p.x + .10 * sin(p.x * 2.4 + .4 + live), b = p.y - y1; o += mix(float3(.50, .16, .95), float3(.16, .40, 1.), smoothstep(-.3, .6, p.x)) * smoothstep(-.20, .16, b) * exp(-max(0., b - .10) / .22) * .30;
        if (a > 0) o += rise(clamp(a / (.12 + .46 * near), 0., 1.)) * exp(-a / (.060 + .22 * near)) * (.30 + .86 * near); else o += (rise(.18) * exp(a / (.016 + .024 * near)) * .70 + rise(.46) * exp(a / .16) * .26) * (.30 + .70 * near);
        return o + float3(1., .94, .86) * exp(-abs(a) / (.008 + .022 * near)) * (.14 + .62 * near); }
    static float3 mean(float x) { x = clamp(x, -.62, .62); float3 o = 0; for (int i = 0; i < 4; i++) { float2 p = float2(x, -.10 + .11 * i); o += film(p, p.y - path(p.x), 0); } return o / 4; }
    fragment float4 cast(P in [[stage_in]]) { float x = (in.at.x / 256 * 2 - 1) * 1.6, far = in.at.y < 1 ? .30 : .12, z = in.at.y < 1 ? .80 : .86; float3 o = 0; float n = 0; for (int i = -6; i <= 6; i++) { float g = exp(-i * i / 14.); o += g * mean(x * z + i * far * .22); n += g; } return float4(o / n, 1); }
    fragment float4 f(P in [[stage_in]], constant Look& l [[buffer(0)]], texture2d<float> light [[texture(0)]], texture2d<float> word [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge); float2 c = in.at.xy - l.size / 2; float U = l.unit * l.zoom, px = 1 / U; float2 p = float2(c.x, -c.y) / U; float hall = 1 - l.open;
        float X = -WIDE + 2 * WIDE * l.head, lit = smoothstep(X + .02, X - .34, p.x), slow = smoothstep(X + .30, X - .60, p.x);                 // the light is where the spark has been
        float2 e = float2(.002, 0); float r = raw(p); float2 g2 = float2(raw(p + e.xy) - raw(p - e.xy), raw(p + e.yx) - raw(p - e.yx)) / .004; float gl = length(g2), d = r / max(gl, .9); float2 n = g2 / max(gl, 1e-4); float t = max(0., -d), x = clamp((p.x + WIDE) / (2 * WIDE), 0., 1.);
        // the dark hall around the glass takes on its light
        float3 back = 0; float alpha = 1; float dep = -(p.y + bow(p.x)); float2 of = max(abs(p) - float2(WIDE - .06, bow(min(abs(p.x), WIDE)) - .06), 0.); float away = max(0., length(of) - .06), u = p.x / 3.2 + .5; float3 cl = light.sample(s, float2(u, .25)).rgb, cs = light.sample(s, float2(u, .75)).rgb; float P = 1 + .55 * l.breath;
        back += cl * exp(-away / .18) * .26 * slow * P; back += cs * exp(-max(0., dep) / .15) * smoothstep(-.01, .02, dep) * smoothstep(WIDE + .12, WIDE - .25, abs(p.x)) * .40 * lit * P; back *= hall;
        // the glass. From the parting on, its light lies in two halves that slide away from each other
        float o = l.open * .50; float bend = .11 * pow(1 - clamp(t / .060, 0., 1.), 2.); float3 g = 0; float clear = 0; float2 q0 = p - n * bend; float a0 = q0.y - path(q0.x);
        for (int i = 0; i < 3; i++) { float2 q = p - n * bend * (1 + .16 * (i - 1)); float a = q.y - path(q.x), m = a > 0 ? max(0., a - o) : min(0., a + o); g[i] = film(float2(q.x, q.y - (a > 0 ? min(a, o) : max(a, -o))), m, .5 * sin(l.time * .9) * l.breath)[i]; }
        float w = o - abs(a0); clear = smoothstep(0., .012 + .020 * l.open, w) * smoothstep(0., .02, l.open); float up = smoothstep(-.02, .02, a0), wake = smoothstep(.0, .10, l.open); float3 seam = mix(float3(.60, .56, 1.), float3(1., .72, .36), up); g = mix(g, seam * (.35 + .65 * exp(-pow((p.x - .16) / .50, 2.))), wake * smoothstep(-.020, .004, w));
        float vis = lit; g *= vis * (1 + .22 * l.breath);
        float2 sp = float2(X, path(X)); float ds = length((p - sp) * float2(.55, 1.)), on = smoothstep(-.10, .02, l.head) * smoothstep(1.22, 1.0, l.head); float3 spark = (float3(1., .95, .88) * exp(-ds / .012) * 1.7 + rise(.10) * exp(-ds / .045) * .60 + rise(.38) * exp(-ds / .16) * .22) * on; g += spark; back += spark * .30 * exp(-max(0., d) / .06);
        float top = max(0., n.y), low = max(0., -n.y), side = abs(n.x), el = .035 * smoothstep(0., .5, l.head + .15) + slow; float3 own = mix(cool(x), cl * 1.5 + .15, .25) * el;
        g += cool(x) * el * (exp(-x / .13) * .30 + exp(-(1 - x) / .11) * .34) * exp(-t / .22) + own * exp(-t / .050) * .10; float bevel = smoothstep(.032, .019, t); g = mix(g, g * .72 + own * (.08 + .36 * top + .10 * low + .24 * side), bevel); g += own * exp(-pow((t - .028) / .005, 2.)) * (.06 + .10 * low);
        float fine = max(.0052, px * .9); g += mix(float3(el), own, .45) * exp(-pow((t - .0055) / fine, 2.)) * (.26 + .60 * top + .24 * low + .24 * side); g += float3(.55, .62, .80) * smoothstep(.30, 1., p.y / bow(p.x) - .25 * p.x) * .040 * slow;
        // where the light has parted there is nothing any more but its last glow
        float near = exp(-pow((p.x - .16) / .50, 2.)), rest = 1 - l.open; float3 haze = (seam * exp(-max(0., w) / (.006 + .012 * near)) * .40 + mix(float3(.20, .14, .95), float3(.86, .12, .34), up) * exp(-max(0., w) / .045) * .20 + float3(.22, .14, .90) * exp(-max(0., w) / .17) * .16) * sqrt(rest) * (.40 + .60 * near);
        float in_ = smoothstep(px * .8, -px * .8, d); float3 col = mix(back, mix(g, haze, clear), in_); alpha = 1 - clear * in_;
        // the name comes out of the dark in the same light
        if (l.name > 0 && l.word > -.14) { float2 z = float2(word.get_width(), word.get_height()); float2 at = (c - float2(0, l.unit * .80)) / z + .5; if (all(at > 0) && all(at < 1)) { float W = at.x, h = smoothstep(l.word + .02, l.word - .30, W), edge = exp(-pow((W - l.word + .06) / .10, 2.)); float m = word.sample(s, at).r; col += m * (float3(.93, .94, .97) * h * .94 + (rise(.14) * .9 + .2) * edge * .8) * l.name; } }
        col += (hash(in.at.xy) - .5) / 255. * step(.02, alpha); return float4(max(col, 0.) * l.left, alpha * l.left); }
    """
}
