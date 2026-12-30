import Metal
import QuartzCore
import SwiftUI

/// The room you talk in. One frame of one film fills it, seen through a lens that is focused on something else: you feel that a film is there, and nothing in it asks for your attention.
/// While Velvet looks for something the lens goes from film to film. When it has chosen, the picture melts into pure light, and that light belongs to the film it chose.
/// It draws on a thread of its own, so nothing that happens on the page can make it stumble, and every movement can turn into another one at any moment.
final class Reverie: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    static let shared = Reverie(); static let device = MTLCreateSystemDefaultDevice()
    typealias RGB = SIMD3<Float>
    static let cols = 5, rows = 4
    /// One film: a frame of it, its twenty colours where they stand in it, the one colour it throws into the room, and whether it belongs to the opening.
    final class Slide: @unchecked Sendable { let id: String, cells: [RGB], tone: RGB, note: Float, dark: Float, own: Bool, bright: Float, view: MTLTexture
        init(_ id: String, _ cells: [RGB], _ tone: RGB, _ note: Float, _ dark: Float, _ own: Bool, _ bright: Float, _ view: MTLTexture) { self.id = id; self.cells = cells; self.tone = tone; self.note = note; self.dark = dark; self.own = own; self.bright = bright; self.view = view } }
    enum Mode { case idle, flying, landed }
    /// Follows its goal without ever jumping, whatever it was doing before.
    struct Glide { var x: Double, v = 0.0, goal: Double; init(_ a: Double) { x = a; goal = a }
        mutating func go(_ dt: Double, _ long: Double) { let w = 2 * Double.pi / long, d = x - goal, k = (v + w * d) * dt, e = exp(-w * dt); x = goal + (d + k) * e; v = (v - w * k) * e }
        var still: Bool { abs(x - goal) < 0.0015 && abs(v) < 0.002 } }
    /// A frame while it is seen, and the way it drifts.
    private struct Shown { let slide: Slide; var age = 0.0; let way: Double }

    private let gate = NSLock(), line = device?.makeCommandQueue()
    private var stock: [Slide] = [], coming: [Slide] = [], used: [String: Int] = [:], now: Shown?, next: Shown?, change = 0.0, long = 3.4, wait = 0.0, told = false
    private var mode = Mode.idle, fly = Glide(0), land = Glide(0), there = Glide(0), deep = Glide(0.034), horizon = Glide(300), gap = Glide(130), pull = Glide(0), pace = Glide(1), kick = 0.0, aimed = false
    private var light = [RGB](repeating: RGB(), count: cols * rows), target: [RGB]?, met = -10.0, from = SIMD2<Float>(0.5, 1), phase = 0.0, last = 0.0, quiet = 0.0, size = SIMD2<Double>(1000, 700), scale = 2.0
    private(set) var beats: [Double] = [], cost = 0.0; var tests = false
    /// Another film is in the lens. The sound hears of it.
    var passing: ((Slide, Float, Float) -> Void)?

    // MARK: what it is told
    func set(_ m: Mode) { gate.withLock { mode = m; switch m {
        case .idle: fly.goal = 0; land.goal = 0; deep.goal = 0.034; if land.x > 0.5 { wait = 9 }
        case .flying: fly.goal = 1; land.goal = 0; deep.goal = 0.115; wait = 9
        case .landed: fly.goal = 0; land.goal = 1; deep.goal = 0.13 }; pace.goal = 1; quiet = 0 }; wake() }
    /// Another film for the lens. What was found just now is seen next.
    func offer(_ s: Slide) { gate.withLock { guard !stock.contains(where: { $0.id == s.id }) else { return }; stock.append(s); if stock.count > 28, let k = stock.firstIndex(where: { !$0.own && $0.id != now?.slide.id && $0.id != next?.slide.id }) { stock.remove(at: k) }; if mode == .flying { coming.append(s); if coming.count > 8 { coming.removeFirst() } } }; wake() }
    /// New films were found: the lens reacts.
    func push() { gate.withLock { if mode == .flying, !Motion.calm { kick = 1 } } }
    /// The light of one film. It runs through the room from one side.
    func shine(_ s: Slide) { gate.withLock { target = s.cells; met = last; from = SIMD2(.random(in: 0...1), .random(in: 0.3...1)); pace.goal = 1; quiet = 0 }; wake() }
    /// Where the words are, and how much room they need above and below. In points.
    func aim(_ h: Double, _ g: Double) { gate.withLock { horizon.goal = h; gap.goal = g; if !aimed { aimed = true; horizon.x = h; gap.x = g } } }
    /// Somebody scrolls the first page: the frame goes further out of focus, as far as the finger says.
    func drag(_ d: Double) { gate.withLock { pull.goal = d } }
    /// The film that is seen right now.
    var front: Slide? { gate.withLock { change > 0.5 ? next?.slide ?? now?.slide : now?.slide } }
    var seated: Int { gate.withLock { stock.count } }

    /// A colour as a light: as pure as it can be, and as bright as it is by nature. Dark orange would be brown, and yellow in the dark is mud, while blue and red glow deep. What has no colour stays silver.
    static func glowing(_ c: RGB, _ much: Float = 1) -> RGB {
        guard c.max() > 1e-4, c.sum().isFinite else { return RGB() }   // black throws no light
        let lum = RGB(0.2126, 0.7152, 0.0722), hi = max(1e-5, c.max()), n = c / hi, s = 1 - n.min(); guard s > 0.12 else { return n * (0.10 * much / max(0.05, (n * lum).sum())) }
        let pure = (n - RGB(repeating: n.min())) / s, keep = min(1, 0.55 + 0.6 * s), v = pure * keep + n * (1 - keep), g = Self.warm(v), l = (g * lum).sum(); return g * ((0.055 + 0.30 * l) * much / l) }
    /// Yellow and olive have no glow of their own in the dark, they only look like mustard. They lean towards gold and amber, as lamplight does.
    private static func warm(_ v: RGB) -> RGB { guard v.x >= v.y, v.y > v.z else { return v }; let span = v.x - v.z, r = (v.y - v.z) / span; return r < 0.25 ? v : RGB(v.x, v.z + span * (0.25 + (r - 0.25) * 0.42), v.z) }

    // MARK: from picture to picture
    private static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    private struct Room { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float>, d: SIMD4<Float>, one: SIMD4<Float>, two: SIMD4<Float> }
    private struct Scene { var room: Room, light: [SIMD4<Float>], one: Slide?, two: Slide?, tick: (Slide, Float, Float)? }

    /// Which film comes next: while it looks, what it has just found; otherwise one of the opening, and none of them twice before all were seen.
    private func choose() -> Slide? { if mode == .flying, !coming.isEmpty { return coming.removeFirst() }
        return stock.filter { $0.id != now?.slide.id && (mode == .flying || $0.own) }.min { used[$0.id, default: 0] < used[$1.id, default: 0] } }
    private func move(_ t: Double) -> Scene {
        let dt = min(0.05, max(0, t - last)); last = t
        fly.go(dt, 0.9); land.go(dt, 1.2); there.go(dt, 1.8); deep.go(dt, 1.5); horizon.go(dt, 0.8); gap.go(dt, 0.8); pull.go(dt, 0.22); pace.go(dt, 1.6); kick *= exp(-dt / 0.4); phase += dt * (0.30 + 0.5 * fly.x) * pace.x
        var tick: (Slide, Float, Float)?; let calm = Motion.calm, goes = calm ? 0 : pace.x
        wait += dt; now?.age += dt * goes; next?.age += dt * goes
        if next != nil { change += dt / long; if change > 0.5, !told { told = true; if mode == .flying, let s = next?.slide { tick = (s, Float(sin(phase * 2.1)) * 0.4, 0.8) } }; if change >= 1 { now = next; next = nil; change = 0; wait = 0 } }
        else if mode != .landed || now == nil, wait > (now == nil ? 0 : mode == .flying ? (calm ? 2.2 : 0.18) : 10), let s = choose() {
            used[s.id, default: 0] += 1; told = false; let new = Shown(slide: s, way: Double(used.values.reduce(0, +) % 2) * 2 - 1); if now == nil { now = new; there.goal = 1; wait = 0 } else { next = new; change = 0; long = mode == .flying ? 1.25 : 4.2 }; if mode != .landed { target = s.cells; met = -10 } }
        shed(dt, t)
        let H = size.y, W = size.x, turn = Self.ramp(mode == .flying ? 0.1 : 0.32, mode == .flying ? 0.9 : 0.68, change), swell = calm ? 0 : Self.ramp(0, 0.42, change) * Self.ramp(1, 0.58, change)
        let r = deep.x + max(0, 0.150 - deep.x) * swell * (1 - 0.7 * fly.x) + 0.10 * min(1.4, pull.x) + (calm ? 0 : 0.0018 * sin(phase * 1.7) + 0.020 * kick * fly.x)
        func place(_ s: Shown?) -> SIMD4<Float> { guard let s else { return SIMD4(1, 0, 0, 0) }; let a = s.age; return SIMD4(Float(1.05 + 0.0055 * min(40, a)), Float(s.way * 0.0016 * min(40, a)), Float(sin(a * 0.13) * 0.004), min(1.9, max(0.24, 0.105 / max(0.02, s.slide.bright)))) }
        let room = Room(a: SIMD4(Float(W * scale), Float(H * scale), Float(W / H), Float(scale)), b: SIMD4(Float(horizon.x / H), Float(gap.x / H), Float(phase), Float(t.truncatingRemainder(dividingBy: 61))), c: SIMD4(Float(max(0, 1 - fly.x - land.x)), Float(fly.x), Float(min(1, max(0, land.x))), Float(min(1, pull.x))), d: SIMD4(Float(turn), Float(r), Float(there.x), 0), one: place(now), two: place(next))
        quiet = mode == .landed && land.still && target != nil ? quiet + dt : mode == .landed ? quiet + dt * 0.5 : 0; if quiet > 14 { pace.goal = 0 }
        return Scene(room: room, light: light.map { SIMD4($0, 1) }, one: now?.slide, two: next?.slide, tick: tick)
    }
    /// The colours in the room come from the film that is seen, or from the one that was chosen. Brightness never flickers: only the colour changes.
    private func shed(_ dt: Double, _ t: Double) { guard let target else { return }
        for k in light.indices { let d = SIMD2(Double(k % Self.cols) / Double(Self.cols - 1) - Double(from.x), Double(k / Self.cols) / Double(Self.rows - 1) - Double(from.y)), far = (d * d).sum().squareRoot(), rate = mode == .landed ? 3.4 * Self.ramp(0, 0.5, t - met - far * 0.55) : fly.x > 0.4 ? 2.4 : 1.1
            if !light[k].sum().isFinite { light[k] = RGB() }; let to = target[k].sum().isFinite ? target[k] : RGB(); light[k] += (to - light[k]) * Float(1 - exp(-dt * rate)) } }

    // MARK: the thread
    private var loop: CFRunLoop?, link: CAMetalDisplayLink?, layer: CAMetalLayer?, turn = 0
    func attach(_ l: CAMetalLayer) { guard Self.pipes != nil else { return }; let mine: Int = gate.withLock { turn += 1; layer = l; return turn }
        let t = Thread { [self] in let k = CAMetalDisplayLink(metalLayer: l); k.preferredFrameLatency = 2; k.delegate = self; k.add(to: .current, forMode: .default); gate.withLock { if turn == mine { loop = CFRunLoopGetCurrent(); link = k } }
            while gate.withLock({ turn == mine }) { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25)) }; k.invalidate() }
        t.qualityOfService = .userInteractive; t.name = "Reverie"; t.start() }
    func detach(_ l: CAMetalLayer) { gate.withLock { if layer === l { turn += 1; layer = nil; loop = nil; link = nil } } }
    func fit(_ s: CGSize, _ k: Double) { gate.withLock { if s.width > 1, s.height > 1 { size = SIMD2(s.width, s.height); scale = k } }; wake() }
    private var shown = true
    func show(_ yes: Bool) { gate.withLock { shown = yes }; wake() }
    private func wake() { let (l, k, s) = gate.withLock { (loop, link, shown) }; guard let l, let k else { return }; CFRunLoopPerformBlock(l, CFRunLoopMode.defaultMode.rawValue) { if k.isPaused == s { k.isPaused = !s } }; CFRunLoopWakeUp(l) }
    private var rate: Float = 0
    func metalDisplayLink(_ k: CAMetalDisplayLink, needsUpdate u: CAMetalDisplayLink.Update) {
        let t = u.targetPresentationTimestamp; let (scene, done, want): (Scene?, Bool, Float) = gate.withLock {
            guard shown else { return (nil, true, 30) }; if tests { beats.append(t) }; let s = move(t), moving = fly.x > 0.02 || !land.still || !deep.still || pull.x > 0.002 || !there.still; return (s, pace.goal == 0 && pace.still, moving ? Self.best : mode == .landed ? 30 : 60) }
        guard let scene, let b = line?.makeCommandBuffer() else { if done { k.isPaused = true }; return }
        if let t = scene.tick { passing?(t.0, t.1, t.2) }
        if want != rate { rate = want; k.preferredFrameRateRange = CAFrameRateRange(minimum: want == 30 ? 24 : 60, maximum: want, preferred: want) }
        draw(u.drawable.texture, b, scene); b.present(u.drawable); if tests { b.addCompletedHandler { [weak self] b in let t = b.gpuEndTime - b.gpuStartTime; self?.gate.withLock { self?.cost = max(t, (self?.cost ?? 0) * 0.995) } } }; b.commit(); if done { k.isPaused = true }
    }
    #if canImport(UIKit)
    static let best: Float = 60
    #else
    static let best: Float = 120
    #endif
    private static let pipes: (MTLRenderPipelineState, MTLRenderPipelineState)? = { guard let device else { return nil }; do { let l = try device.makeLibrary(source: source, options: nil)
        func pipe(_ f: String, _ p: MTLPixelFormat) throws -> MTLRenderPipelineState { let d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "wall"); d.fragmentFunction = l.makeFunction(name: f); d.colorAttachments[0].pixelFormat = p; return try device.makeRenderPipelineState(descriptor: d) }
        return (try pipe("lens", .rgba16Float), try pipe("room", .bgra8Unorm_srgb)) } catch { print("REVERIE", error); return nil } }()
    private static let none: MTLTexture? = { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false); d.usage = .shaderRead; let t = device?.makeTexture(descriptor: d); var z: [UInt16] = [0, 0, 0, 0]; t?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &z, bytesPerRow: 8); return t }()
    private var soft: MTLTexture?
    /// What is out of focus has no fine detail, so the lens works in a small picture and the room is drawn from it in full size.
    private func draw(_ to: MTLTexture, _ b: MTLCommandBuffer, _ s: Scene) {
        guard let pipes = Self.pipes, let none = Self.none else { return }; let k = max(1, (Double(min(to.width, to.height)) / 480).rounded()), w = max(8, Int(Double(to.width) / k)), h = max(8, Int(Double(to.height) / k)); var room = s.room, light = s.light
        if soft?.width != w || soft?.height != h { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private; soft = Self.device?.makeTexture(descriptor: d) }; guard let soft else { return }
        func pass(_ t: MTLTexture, _ p: MTLRenderPipelineState, _ l: [MTLTexture]) { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; guard let e = b.makeRenderCommandEncoder(descriptor: r) else { return }
            e.setRenderPipelineState(p); e.setFragmentBytes(&room, length: MemoryLayout<Room>.stride, index: 0); e.setFragmentBytes(&light, length: 16 * light.count, index: 1); for (i, x) in l.enumerated() { e.setFragmentTexture(x, index: i) }; e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }
        if s.room.c.z < 0.995 { pass(soft, pipes.0, [s.one?.view ?? none, s.two?.view ?? none]) }; pass(to, pipes.1, [soft])
    }
    /// One picture of it without a window, `after` so many seconds. For looking at it.
    func still(_ s: CGSize, _ k: Double, after: Double) -> (CGImage, Double)? {
        guard let d = Self.device else { return nil }; let w = Int(s.width * k), h = Int(s.height * k), t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false); t.usage = .renderTarget; t.storageMode = .shared; guard let to = d.makeTexture(descriptor: t) else { return nil }
        let start: Double = gate.withLock { size = SIMD2(s.width, s.height); scale = k; return last }; var long = 0.0; let n = max(1, Int(after * 60))
        for i in 1...n { let x = gate.withLock { move(start + Double(i) / 60) }; if i > n - 24, let b = line?.makeCommandBuffer() { draw(to, b, x); b.commit(); b.waitUntilCompleted(); long = b.gpuEndTime - b.gpuStartTime } }
        var px = [UInt8](repeating: 0, count: w * h * 4); to.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let i = c.makeImage() else { return nil }; return (i, long)
    }
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Room { float4 a, b, c, d, one, two; };   // a: size, shape, scale · b: middle of the words, room for them, phase, time · c: idle, looking, chosen, scrolled · d: from one film to the next, how far out of focus, presence · one, two: size, place and strength of each frame
    struct P { float4 at [[position]]; float2 p; };
    constexpr sampler s(filter::linear, mip_filter::linear, address::mirrored_repeat);
    constexpr sampler e(filter::linear, address::clamp_to_edge);
    vertex P wall(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1), p }; }
    static float hash(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float4 spline(float t) { float s = 1 - t, t2 = t * t, t3 = t2 * t; return float4(s * s * s, 3 * t3 - 6 * t2 + 4, -3 * t3 + 3 * t2 + 3 * t + 1, t3) / 6; }
    static float3 cast(float2 u, constant float4 *g) { float2 q = saturate(u) * float2(4, 3), k = min(floor(q), float2(3, 2)), f = q - k; float4 x = spline(f.x), y = spline(f.y); float3 c = 0;
        for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) { int a = clamp(int(k.x) + i - 1, 0, 4), b = clamp(int(k.y) + j - 1, 0, 3); c += g[b * 5 + a].rgb * x[i] * y[j]; } return c; }
    // Each place throws a disc of light, and here all the discs that reach this place are added up: a lamp becomes a disc with a clear edge. Towards the edges of the picture the barrel of the lens cuts it from the side, like a cat's eye, and its rim is a little brighter than its middle
    static float3 through(texture2d<float> t, float2 u, float4 f, float wide, float R) {
        float own = float(t.get_width()) / float(t.get_height()); if (t.get_width() < 2) return 0; float2 k = (wide > own ? float2(1, own / wide) : float2(wide / own, 1)) / f.x, q = (u - .5) * k + .5 + f.yz * k, far = (u - .5) * float2(wide, 1) * .62;
        const int N = 88; float gap = mix(2.0, 4.4, smoothstep(.04, .11, R)) * R / sqrt(float(N)) * k.y * float(t.get_height()), l = max(0., log2(gap)); float3 c = 0; float n = 0;
        for (int i = 0; i < N; i++) { float z = sqrt((i + .5) / N), a = i * 2.39996323; float2 o = z * float2(cos(a), sin(a)); float w = (1 + .55 * pow(z, 5.)) * (1 - smoothstep(.96, 1.10, length(o + far))); c += t.sample(s, q + o * R * float2(1 / wide, 1) * k, level(l)).rgb * w; n += w; }
        c /= max(n, 1e-4); return c / (1 + .94 * max(c.r, max(c.g, c.b))); }
    fragment float4 lens(P in [[stage_in]], constant Room &r [[buffer(0)]], texture2d<float> A [[texture(0)]], texture2d<float> B [[texture(1)]], constant float4 *g [[buffer(1)]]) {
        float2 u = float2(in.p.x, 1 - in.p.y); float3 a = through(A, u, r.one, r.a.z, r.d.y) * r.one.w; if (B.get_width() < 2) return float4(a, 1);
        float3 b = through(B, u, r.two, r.a.z, r.d.y) * r.two.w; float m = saturate(r.d.x * 1.5 - .5 * (1 - saturate(3 * dot(b, float3(.3, .5, .2)))));   // what glows in the new film is there first
        return float4(mix(a, b, m * m * (3 - 2 * m)), 1); }
    static float3 fine(texture2d<float> t, float2 u) { float2 z = float2(t.get_width(), t.get_height()), q = u * z - .5, i = floor(q), f = q - i; float4 x = spline(f.x), y = spline(f.y); float2 gx = float2(x.x + x.y, x.z + x.w), gy = float2(y.x + y.y, y.z + y.w), hx = float2(x.y / gx.x - .5, x.w / gx.y + 1.5), hy = float2(y.y / gy.x - .5, y.w / gy.y + 1.5);
        return (t.sample(e, (i + float2(hx.x, hy.x) ) / z).rgb * gx.x + t.sample(e, (i + float2(hx.y, hy.x)) / z).rgb * gx.y) * gy.x + (t.sample(e, (i + float2(hx.x, hy.y)) / z).rgb * gx.x + t.sample(e, (i + float2(hx.y, hy.y)) / z).rgb * gx.y) * gy.y; }
    fragment float4 room(P in [[stage_in]], constant Room &r [[buffer(0)]], constant float4 *g [[buffer(1)]], texture2d<float> soft [[texture(0)]]) {
        float2 u = in.at.xy / r.a.xy; float t = r.b.z, wide = r.a.z;
        float2 w = u + .10 * float2(sin(3.1 * u.y + 1.10 * t) + .5 * sin(5.3 * u.x - .83 * t + 1.7), sin(2.7 * u.x - .91 * t + .6) + .5 * sin(4.9 * u.y + .71 * t + 4.1));
        float3 glow = cast(w, g), c = 0; float2 m = float2((u.x - .5) * wide, u.y - r.b.x);
        if (r.c.z < .995) { float3 v = fine(soft, u); float l = dot(v, float3(.2126, .7152, .0722)); v = max(0, l + (v - l) * mix(1.22, 1.75, r.c.y)); v *= mix(1., 1.7 * l * l / (l * l + .020), r.c.y);   // while it looks, only the lights and their colours are left
            float y = min(v.r, v.g) - v.b; v.g -= max(y, 0.) * .30 * smoothstep(.50, .95, (v.g - v.b) / max(v.r - v.b, 1e-4));   // yellow in the dark turns olive, lamplight is gold
            float calm = 1 - .50 * exp(-m.y * m.y / (1.1 * r.b.y * r.b.y)) * exp(-m.x * m.x / .42), edge = 1 - .52 * smoothstep(.12, 1.05, dot(m, m) / (.25 * wide * wide + .25)), low = 1 - .45 * smoothstep(.72, 1.05, u.y);
            c = (v * mix(.80, .46, r.c.y) * edge * low + glow * mix(.055, .24, r.c.y) * edge) * calm * r.d.z * (1 - .5 * r.c.w); }
        float rest = mix(1.05, .12, smoothstep(-.08, .64, u.y)) + .13 * smoothstep(.66, 1.1, u.y); c = mix(c, glow * rest, r.c.z * r.c.z * (3 - 2 * r.c.z));
        c = c / (1 + .22 * c); float3 x = select(1.055 * pow(max(c, 1e-6), 1 / 2.4) - .055, 12.92 * c, c < .0031308);
        float2 n = in.at.xy + r.b.w * 60; x += (hash(n) + hash(n + 71.7) - 1) / 255. * 1.6; x = max(x, 0);
        return float4(select(pow((x + .055) / 1.055, 2.4), x / 12.92, x < .04045), 1); }
    """
}

// MARK: on the page
/// The room behind the words. `middle` and `room`: where the words are and how much space they need, in points.
struct Aura {
    let on: Bool, middle: CGFloat, room: CGFloat
    @MainActor fileprivate func tell() { Reverie.shared.aim(middle, room); Reverie.shared.show(on) }
}
#if canImport(UIKit)
extension Aura: UIViewRepresentable {
    final class Sheet: UIView {
        override static var layerClass: AnyClass { CAMetalLayer.self }; var metal: CAMetalLayer { layer as! CAMetalLayer }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; dress(metal) }; required init?(coder: NSCoder) { nil }
        override func layoutSubviews() { super.layoutSubviews(); fit(metal, bounds.size, min(2, window?.screen.scale ?? 2)) }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { Reverie.shared.attach(metal); setNeedsLayout() } else { Reverie.shared.detach(metal) } }
    }
    func makeUIView(context: Context) -> Sheet { tell(); return Sheet(frame: .zero) }
    func updateUIView(_ v: Sheet, context: Context) { tell() }
}
#else
extension Aura: NSViewRepresentable {
    final class Sheet: NSView {
        private let metal = CAMetalLayer()
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; dress(metal) }; required init?(coder: NSCoder) { nil }
        override func makeBackingLayer() -> CALayer { metal }; override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); size() }; override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); size() }
        private func size() { fit(metal, bounds.size, window?.backingScaleFactor ?? 2) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { size(); Reverie.shared.attach(metal) } else { Reverie.shared.detach(metal) } }
    }
    func makeNSView(context: Context) -> Sheet { tell(); return Sheet(frame: .zero) }
    func updateNSView(_ v: Sheet, context: Context) { tell() }
}
#endif
@MainActor private func dress(_ l: CAMetalLayer) { l.device = Reverie.device; l.pixelFormat = .bgra8Unorm_srgb; l.colorspace = CGColorSpace(name: CGColorSpace.sRGB); l.isOpaque = true; l.framebufferOnly = true; l.maximumDrawableCount = 3; l.backgroundColor = CGColor(gray: 0, alpha: 1) }
@MainActor private func fit(_ l: CAMetalLayer, _ s: CGSize, _ k: CGFloat) { guard s.width > 1, s.height > 1 else { return }; CATransaction.begin(); CATransaction.setDisableActions(true); l.contentsScale = k; let d = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded()); if l.drawableSize != d { l.drawableSize = d }; CATransaction.commit(); Reverie.shared.fit(s, k) }
