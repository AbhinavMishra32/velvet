import CoreImage
import Metal

/// Films that are Dolby Vision and nothing else (profile 5) keep their picture in Dolby's own colours. macOS shows such a film correctly, but hands its single frames out raw, and drawn like any other picture they would be green and purple. Here they become ordinary light, on the graphics chip. Only the fine curve Dolby sends along with every scene is missing, which nobody can tell in the moments of a jump.
final class Dolby {
    private static let shared = Dolby(); private let lock = NSLock(), line: MTLRenderPipelineState?; private var cache: CVMetalTextureCache?, pool: (CVPixelBufferPool, Int, Int)?
    private init() { let d = Lamp.shared.device, p = MTLRenderPipelineDescriptor(); CVMetalTextureCacheCreate(nil, nil, d, nil, &cache); let l = try? d.makeLibrary(source: Self.code, options: nil); p.vertexFunction = l?.makeFunction(name: "all"); p.fragmentFunction = l?.makeFunction(name: "light"); p.colorAttachments[0].pixelFormat = .rgba16Float; line = try? d.makeRenderPipelineState(descriptor: p) }
    /// A frame of the film as a picture. Frames in Dolby's colours are asked for in full range, and only those, so they tell themselves apart.
    static func picture(_ b: CVPixelBuffer) -> CIImage { CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange ? shared.turn(b) ?? CIImage(cvPixelBuffer: b) : CIImage(cvPixelBuffer: b) }
    private func turn(_ b: CVPixelBuffer) -> CIImage? { lock.lock(); defer { lock.unlock() }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b); guard let line, let cache else { return nil }
        if pool?.1 != w || pool?.2 != h { var p: CVPixelBufferPool?; CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_64RGBAHalf, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &p); pool = p.map { ($0, w, h) } }
        var o: CVPixelBuffer?; guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool.0, &o) == kCVReturnSuccess, let o else { return nil }
        func sheet(_ b: CVPixelBuffer, _ f: MTLPixelFormat, _ k: Int, _ w: Int, _ h: Int) -> CVMetalTexture? { var t: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, cache, b, nil, f, w, h, k, &t); return t }
        guard let y = sheet(b, .r16Unorm, 0, w, h), let c = sheet(b, .rg16Unorm, 1, w / 2, h / 2), let t = sheet(o, .rgba16Float, 0, w, h), let q = Lamp.shared.queue.makeCommandBuffer() else { return nil }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = CVMetalTextureGetTexture(t); r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; guard let e = q.makeRenderCommandEncoder(descriptor: r) else { return nil }
        e.setRenderPipelineState(line); e.setFragmentTexture(CVMetalTextureGetTexture(y), index: 0); e.setFragmentTexture(CVMetalTextureGetTexture(c), index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); q.commit(); q.waitUntilCompleted(); guard q.status == .completed else { return nil }
        return CIImage(cvPixelBuffer: o, options: [.colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!])
    }
    private static let code = """
    #include <metal_stdlib>
    using namespace metal; struct V { float4 at [[position]]; float2 uv; };
    vertex V all(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2.0 - 1.0, 0, 1), float2(p.x, 1.0 - p.y) }; }
    float3 pq(float3 v) { float3 e = pow(max(v, 0.0), 1.0 / 78.84375); return pow(max(e - 0.8359375, 0.0) / (18.8515625 - 18.6875 * e), 1.0 / 0.1593017578125) * (10000.0 / 203.0); }   // 1 is the white of ordinary pictures
    // Dolby's IPT to what the three kinds of cones see, the crosstalk between them taken out again, and that to red, green and blue
    fragment float4 light(V v [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> c [[texture(1)]]) { constexpr sampler s(filter::linear); float I = y.sample(s, v.uv).r * 65535.0 / 65472.0; float2 t = c.sample(s, v.uv).rg * 65535.0 / 65472.0 - 0.5;
        float3 l = pq(float3(I + 0.0975 * t.x + 0.2052 * t.y, I - 0.1139 * t.x + 0.1332 * t.y, I + 0.0326 * t.x - 0.6769 * t.y)); l = l * 1.0638 - 0.0213 * (l.x + l.y + l.z);
        return float4(max(float3(dot(l, float3(3.4366, -2.5064, 0.0698)), dot(l, float3(-0.7913, 1.9836, -0.1923)), dot(l, float3(-0.0259, -0.0989, 1.1249))), 0.0), 1); }
    """
}
