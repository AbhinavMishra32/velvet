import AVFoundation
import CoreAudio
import MetalKit
import SwiftUI

/// The stage as light: you from behind, AirPods in, and around you every sound as an arc that breaks into colours like light in a prism. How wide and bright an arc is, is how loud that sound is right now.
struct Halo: NSViewRepresentable {
    struct Arc { var az: Float = 0, el: Float = 0, level: Float = 0, held: Float = 0, solo: Float = 0, tint: Float = 0, pad = SIMD2<Float>() }   // sixteen words are easier to keep in step with the shader than structs of different sizes
    struct World { var size = SIMD2<Float>(), time: Float = 0, gone: Float = -1, count: Float = 11, high: Float = 52, room: Float = 0.5, pad: Float = 0 }
    static let eye = SIMD3<Float>(0, 2.15, 5.2), look = SIMD3<Float>(0, 0.16, 0), zoom: Float = 2.75
    nonisolated static let device = MTLCreateSystemDefaultDevice()
    /// Built once, beside everything else, before anybody opens the panel.
    nonisolated static let pipe: MTLRenderPipelineState? = { guard let device else { return nil }; do { let l = try device.makeLibrary(source: source, options: nil), d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "v"); d.fragmentFunction = l.makeFunction(name: "f"); d.colorAttachments[0].pixelFormat = .bgra8Unorm; return try device.makeRenderPipelineState(descriptor: d) } catch { print("HALO", error); return nil } }()
    /// Where a direction lies in the picture.
    static func spot(_ az: Double, _ el: Double, _ s: CGSize) -> CGPoint { let a = Float(az) * .pi / 180, e = Float(el) * .pi / 180, r: Float = 2, p = SIMD3<Float>(r * sin(a) * cos(e), r * sin(e) * 0.72, -r * cos(a) * cos(e)), f = simd_normalize(look - eye), x = simd_normalize(simd_cross(f, SIMD3(0, 1, 0))), y = simd_cross(x, f), d = p - eye, z = simd_dot(d, f), k = zoom * Float(min(s.height * 1.12, s.width * 0.80)) / 2 / z
        return CGPoint(x: s.width / 2 + CGFloat(simd_dot(d, x) * k), y: s.height / 2 - CGFloat(simd_dot(d, y) * k)) }
    let moves: Bool, arcs: (Date) -> ([Arc], Float), high: Double, room: Double, peaks: [Float]; var point: (CGPoint?) -> Void = { _ in }
    func makeCoordinator() -> Painter { Painter() }
    func makeNSView(context: Context) -> MTKView { let v = Pane(frame: .zero, device: Halo.device); v.colorPixelFormat = .bgra8Unorm; v.clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0); v.layer?.isOpaque = false; v.preferredFramesPerSecond = 60; v.delegate = context.coordinator; updateNSView(v, context: context); return v }
    func updateNSView(_ v: MTKView, context: Context) { (v as? Pane)?.point = point; let c = context.coordinator; c.arcs = arcs; c.high = Float(high); c.room = Float(room); c.peaks = peaks; v.isPaused = !moves; v.enableSetNeedsDisplay = !moves; if !moves { v.needsDisplay = true } }
    /// Feels the pointer itself, so that something changing around it is never taken for the pointer leaving.
    final class Pane: MTKView { var point: (CGPoint?) -> Void = { _ in }; private var area: NSTrackingArea?; static weak var now: Pane?
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { Self.now = self; watch() } }
        override func updateTrackingAreas() { super.updateTrackingAreas(); watch() }
        private func watch() { if let area { removeTrackingArea(area) }; let a = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a }
        override func mouseMoved(with e: NSEvent) { feel(e.locationInWindow) }; override func mouseEntered(with e: NSEvent) { feel(e.locationInWindow) }
        override func mouseExited(with e: NSEvent) { feel(window?.mouseLocationOutsideOfEventStream ?? .init(x: -1, y: -1)) }
        func feel(_ w: CGPoint) { let q = convert(w, from: nil); point(bounds.contains(q) ? CGPoint(x: q.x, y: isFlipped ? q.y : bounds.height - q.y) : nil) } }
    @MainActor final class Painter: NSObject, MTKViewDelegate {
        private let line = Halo.device?.makeCommandQueue(), t0 = CACurrentMediaTime()
        var arcs: (Date) -> ([Arc], Float) = { _ in ([], -1) }, high: Float = 52, room: Float = 0.5, peaks: [Float] = []
        func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) { if v.isPaused { v.needsDisplay = true } }
        private var tries = 0; static var drawn = 0
        func draw(in v: MTKView) { guard let p = Halo.pipe, let r = v.currentRenderPassDescriptor, let b = line?.makeCommandBuffer(), let e = b.makeRenderCommandEncoder(descriptor: r) else { if v.isPaused, tries < 30 { tries += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak v] in v?.needsDisplay = true } }; return }; tries = 0; Self.drawn += 1   // a still picture is drawn only once, so a missed one is asked for again
            var (a, gone) = arcs(Date()); while a.count < 11 { a.append(Arc()) }; var w = World(size: SIMD2(Float(v.drawableSize.width), Float(v.drawableSize.height)), time: Float(CACurrentMediaTime() - t0), gone: gone, high: high, room: room), k = peaks; if k.count < 12 * Room.bars { k = .init(repeating: 0, count: 12 * Room.bars) }
            e.setRenderPipelineState(p); e.setFragmentBytes(&w, length: MemoryLayout<World>.stride, index: 0); e.setFragmentBytes(&a, length: MemoryLayout<Arc>.stride * a.count, index: 1); e.setFragmentBytes(&k, length: k.count * 4, index: 2); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); if let d = v.currentDrawable { b.present(d) }; b.commit() }
    }
    nonisolated static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Arc { float az, el, level, held, solo, tint; float2 pad; };
    struct World { float2 size; float time, gone, count, high, room, pad; };
    struct P { float4 at [[position]]; };
    vertex P v(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }
    static float ell(float3 p, float3 r) { float k = length(p / r), m = length(p / (r * r)); return k * (k - 1) / m; }
    static float cap(float3 p, float3 a, float3 b, float r) { float3 q = p - a, d = b - a; return length(q - d * clamp(dot(q, d) / dot(d, d), 0., 1.)) - r; }
    static float mix2(float a, float b, float k) { float h = clamp(0.5 + 0.5 * (b - a) / k, 0., 1.); return mix(b, a, h) - k * h * (1 - h); }
    static float you(float3 p) { float3 q = float3(abs(p.x), p.yz);
        float head = ell(p - float3(0, 0.20, 0.02), float3(0.315, 0.43, 0.385)); head = mix2(head, ell(p - float3(0, -0.06, -0.14), float3(0.235, 0.27, 0.25)), 0.12);
        float neck = cap(p, float3(0, -0.10, 0.06), float3(0, -0.62, 0.12), 0.165);
        float back = mix2(cap(q, float3(0, -0.74, 0.12), float3(0.60, -0.86, 0.08), 0.20), ell(p - float3(0, -1.25, 0.10), float3(0.78, 0.55, 0.36)), 0.22);
        float ear = ell(q - float3(0.330, 0.13, 0.05), float3(0.045, 0.115, 0.075));
        return mix2(mix2(mix2(head, neck, 0.13), back, 0.24), ear, 0.03); }
    static float pods(float3 p) { float3 q = float3(abs(p.x), p.yz); return min(ell(q - float3(0.358, 0.085, -0.015), float3(0.050, 0.056, 0.058)), cap(q, float3(0.380, 0.07, -0.045), float3(0.368, -0.10, -0.085), 0.026)); }
    static float3 prism(float x) { float3 a = float3(1.0, 0.97, 0.92), b = float3(1.0, 0.74, 0.16), c = float3(0.93, 0.18, 0.62), d = float3(0.24, 0.28, 1.0), e = float3(0.02, 0.30, 0.62);
        return x < 0.14 ? mix(a, b, x / 0.14) : x < 0.38 ? mix(b, c, (x - 0.14) / 0.24) : x < 0.70 ? mix(c, d, (x - 0.38) / 0.32) : mix(d, e, min(1., (x - 0.70) / 0.30)); }
    static float turn(float a) { return atan2(sin(a), cos(a)); }
    fragment float4 f(P in [[stage_in]], constant World& w [[buffer(0)]], constant Arc* arcs [[buffer(1)]], constant float* peaks [[buffer(2)]]) {
        float side = min(w.size.y * 1.12, w.size.x * 0.80); float2 u = float2(in.at.x - w.size.x / 2, w.size.y / 2 - in.at.y) / (side / 2); float3 eye = float3(0, 2.15, 5.2), fw = normalize(float3(0, 0.16, 0) - eye), rt = normalize(cross(fw, float3(0, 1, 0))), up = cross(rt, fw), ray = normalize(fw * 2.75 + rt * u.x + up * u.y);
        // you
        float t = 3.6, d = 1, body = 0; float3 n = 0; bool pod = false; float close = 9; if (abs(u.x) < 0.75 && u.y < 0.75) for (int i = 0; i < 56; i++) { float3 p = eye + ray * t; float a = you(p), b = pods(p); d = min(a, b); close = min(close, d / t); if (d < 0.0012) { body = 1; pod = b < a; break; } t += d * 0.92; if (t > 8) break; }
        float cover = body > 0 ? 1 : smoothstep(0.0016, 0.0, close), hit = body > 0 ? t : 99; float3 col = 0; float alpha = 0;
        if (body > 0) { float3 p = eye + ray * t; float2 e = float2(0.002, 0); auto m = [&](float3 q) { return pod ? pods(q) : you(q); }; n = normalize(float3(m(p + e.xyy) - m(p - e.xyy), m(p + e.yxy) - m(p - e.yxy), m(p + e.yyx) - m(p - e.yyx)));
            float rim = pow(1 - max(0., dot(n, -ray)), 2.6); float low = smoothstep(-1.28, -0.70, p.y); float3 lit = 0; for (int i = 0; i < 11; i++) { float a = arcs[i].az, h = arcs[i].el; float3 to = normalize(float3(sin(a) * cos(h), sin(h) * 0.72 + 0.12, -cos(a) * cos(h))); float g = max(0., dot(n, to)); lit += mix(float3(1, 0.93, 0.84), prism(0.30 + 0.5 * arcs[i].tint), 0.55) * g * g * (0.05 + arcs[i].level * 0.9) * (0.25 + 0.75 * rim); }
            if (pod) { col = float3(0.90, 0.92, 0.95) * (0.42 + 0.58 * max(0., dot(n, normalize(float3(0.2, 0.9, 0.5))))) + 0.25 * lit; }
            else { col = float3(0.030, 0.031, 0.036) + float3(0.055, 0.058, 0.068) * max(0., n.y) + float3(0.42, 0.46, 0.55) * rim * (0.35 + 0.65 * max(0., n.y)) * 0.55 + lit * 0.8; col *= low; }
            alpha = pod ? 1 : low; }
        // the light
        float3 glow = 0; float inch = 2.0 / side;
        for (int k = 0; k < 2; k++) { float h = k == 0 ? 0.0 : 2 * sin(w.high) * 0.72, R = k == 0 ? 2.0 : 2 * cos(w.high); float tp = (h - eye.y) / ray.y; if (tp <= 0) continue; float3 p = eye + ray * tp; float r = length(p.xz), a = atan2(p.x, -p.z), px = inch * tp / 2.75 * (1 + 0.9 * abs(p.z) / max(r, 0.01)); float veil = tp > hit ? 1 - alpha : 1 - (body > 0 ? 0.0 : 0.0);
            float hair = smoothstep(px * 1.6, 0., abs(r - R)) * (k == 0 ? 0.20 : 0.10); glow += hair * float3(0.72, 0.80, 1) * veil; if (k == 0) glow += float3(0.10, 0.12, 0.18) * smoothstep(R, 0.3, r) * 0.30 * (0.5 + w.room) * veil * (r < R);
            for (int i = 0; i < 11; i++) { bool top = arcs[i].el > 0.02; if (top != (k == 1)) continue; float v = arcs[i].level, held = arcs[i].held, solo = arcs[i].solo; float away = turn(a - arcs[i].az), wide = 0.13 + 0.40 * v + 0.05 * held + 0.10 * w.room; float dim = w.gone >= 0 && solo < 0.5 ? 0.16 : 1;
                float in_ = exp(-pow(abs(away) / wide, 3.0)), bar = 1, reach = (0.10 + 0.95 * v) * (k == 1 ? 0.55 : 1);
                float x = (R - r) / reach; float sheet = x > 0 ? exp(-x * 2.6) * smoothstep(1.5, 0.2, x) : 0; float3 hue = prism(clamp(x * 0.78 + 0.16 * arcs[i].tint + 0.05 * sin(a * 3 + w.time * 0.5), 0., 1.));
                float line = exp(-pow((r - R) / (px * (1.1 + 1.6 * v + held)), 2.)); float3 fringe = float3(exp(-pow((r - R + px * 1.6) / (px * 1.8), 2.)), line, exp(-pow((r - R - px * 1.8) / (px * 2.0), 2.)));
                float s = in_ * bar * dim * veil; glow += (hue * sheet * (0.10 + 1.05 * v) + (line * float3(1, 0.98, 0.95) * 0.75 + fringe * float3(0.75, 0.45, 1.0) * 0.6) * (0.28 + 0.95 * v + 0.5 * held)) * s; } }
        // every sound also rises from its place as a curtain of light, as high as it is loud
        for (int k = 0; k < 2; k++) { float h = k == 0 ? 0.0 : 2 * sin(w.high) * 0.72, R = k == 0 ? 2.0 : 2 * cos(w.high); float A = dot(ray.xz, ray.xz), B = dot(eye.xz, ray.xz), C = dot(eye.xz, eye.xz) - R * R, D = B * B - A * C; if (D <= 0) continue; float q0 = sqrt(D), graze = smoothstep(0.0, 0.5, D / A);
            for (int side_ = 0; side_ < 2; side_++) { float tc = (-B + (side_ == 0 ? 1 : -1) * q0) / A; if (tc <= 0) continue; float3 p = eye + ray * tc; float y = p.y - h; if (y < -0.02 || y > 1.6) continue; float veil = tc > hit ? 1 - alpha : 1; float front = side_ == 0 ? 1.0 : 0.62, a = atan2(p.x, -p.z); veil *= mix(0.55, 1., graze) * front;
                // one sound alone: what it plays lies once around you, starts in front, and burns away as it is heard
                if (w.gone >= 0 && k == 0) { float q = fract(a / (2 * M_PI_F) + 1), z = q * 60, f0 = fract(z); int j = clamp(int(z), 0, 59); float amp = 0; for (int i = 0; i < 11; i++) if (arcs[i].solo > 0.5) amp = max(amp, peaks[int(arcs[i].pad.x) * 60 + j]);
                    float tall = 0.03 + 0.62 * pow(amp, 0.8), soft = clamp(fwidth(z), 0.02, 0.5), bar = smoothstep(0.26 - soft, 0.26 + soft, f0) * smoothstep(0.74 + soft, 0.74 - soft, f0) * smoothstep(tall, tall - 0.02, y), on = smoothstep(w.gone - 0.004, w.gone + 0.004, q), edge = exp(-pow((q - w.gone) * 46, 2.)); glow += mix(float3(1, 0.97, 0.93), prism(0.10 + 0.60 * y / max(tall, 0.08)), 0.75) * bar * (0.07 + 0.95 * on + 1.3 * edge) * veil; }
                for (int i = 0; i < 11; i++) { bool top = arcs[i].el > 0.02; if (top != (k == 1)) continue; float v = arcs[i].level, away = turn(a - arcs[i].az), dim = w.gone >= 0 ? (arcs[i].solo < 0.5 ? 0.10 : 0.55) : 1;
                    float wide = 0.16 + 0.42 * v, e = exp(-pow(abs(away) / wide, 2.4)), wave = 0.82 + 0.18 * sin(a * 23 + w.time * 1.7 + float(i)) * sin(a * 11 - w.time * 1.1), tall = (0.05 + 0.92 * v) * wave * (k == 1 ? 0.62 : 1), x = y / tall; if (x < 0 || x > 2.2) continue; float3 hue = prism(clamp(0.03 + x * 0.62 + 0.12 * arcs[i].tint, 0., 1.)); glow += hue * exp(-x * 2.1) * smoothstep(2.2, 0.9, x) * (0.10 + 1.05 * v + 0.25 * arcs[i].held) * e * dim * veil; } } }
        glow = 1 - exp(-glow * 1.15); float3 out = mix(glow, col + glow * (body > 0 ? 1 : 0), cover * alpha); alpha = max(alpha * cover, max(out.x, max(out.y, out.z)));
        float2 s = in.at.xy / w.size; float edge = smoothstep(0., 0.04, s.x) * smoothstep(1., 0.96, s.x) * smoothstep(1., 0.90, s.y) * smoothstep(0., 0.04, s.y); return float4(min(out, alpha), alpha) * edge; }
    """
}

/// What you listen with.
@MainActor enum Out { private static var last: (Date, (String, String))?; static func name() -> (String, String) { if let l = last, -l.0.timeIntervalSinceNow < 3 { return l.1 }; let v = ask(); last = (Date(), v); return v }
    private static func ask() -> (String, String) { var d = AudioDeviceID(0), z: UInt32 = 4, a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0); guard AudioObjectGetPropertyData(1, &a, 0, nil, &z, &d) == noErr else { return ("Spatial Audio", "person.spatialaudio.3d.fill") }
    var n: Unmanaged<CFString>?; z = UInt32(MemoryLayout<CFString?>.size); a.mSelector = kAudioObjectPropertyName; let ok = withUnsafeMutablePointer(to: &n) { AudioObjectGetPropertyData(d, &a, 0, nil, &z, $0) } == noErr; let s = ok ? (n?.takeRetainedValue() as String? ?? "") : "", l = s.lowercased()
    return (s.isEmpty ? "Spatial Audio" : s, l.contains("airpods max") ? "airpods.max" : l.contains("airpods pro") ? "airpods.pro" : l.contains("airpods") ? "airpods" : l.contains("beats") ? "beats.headphones" : l.contains("speaker") ? "macbook" : "headphones") } }
