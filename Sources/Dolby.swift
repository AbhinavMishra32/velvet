import CoreImage
import Metal

/// Films that are Dolby Vision and nothing else (profile 5) keep their picture in Dolby's own colours. macOS shows such a film correctly, but hands its single frames out raw, and drawn like any other picture they would be green and purple. Here they become ordinary light, on the graphics chip. The curves Dolby sends along with every scene are read from the frame itself.
final class Dolby {
    /// Whether an MP4 is one of those, where the four letters that name its picture lie, and whether they are the right ones. Reads only a few headers.
    static func pure(_ u: URL) async -> (Int64, Bool)? {
        let read = MKVCues.reader(u.absoluteString); func u32(_ d: [UInt8], _ i: Int) -> Int { i + 4 <= d.count ? d[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) } : 0 }; func word(_ d: [UInt8], _ i: Int) -> String { i + 4 <= d.count ? String(decoding: d[i..<(i + 4)], as: UTF8.self) : "" }
        func look(_ from: Int, _ to: Int, _ path: ArraySlice<String>) async -> (Int, Int)? { var at = from, n = 0
            while at + 8 <= to, n < 64, !Task.isCancelled, let r = try? await read(at, 16) { n += 1; let d = [UInt8](r); guard d.count >= 8 else { return nil }; var z = u32(d, 0), h = 8; if z == 1, d.count == 16 { z = u32(d, 8) << 32 | u32(d, 12); h = 16 } else if z == 0 { z = to == .max ? 1 << 40 : to - at }; guard z >= h else { return nil }
                if word(d, 4) == path.first { if path.count == 1 { return (at, z) }; if let x = await look(at + h, at + z, path.dropFirst()), await seen(x) { return x }; if path.first == "moov" { return nil } }; at += z }
            return nil }
        func seen(_ x: (Int, Int)) async -> Bool { found != nil ? true : await check(x) }
        var found: (Int64, Bool)?; func check(_ x: (Int, Int)) async -> Bool { guard x.1 > 110, let r = try? await read(x.0, min(x.1, 4096)) else { return false }; let d = [UInt8](r), name = word(d, 20); guard ["hvc1", "hev1", "dvh1", "dvhe"].contains(name) else { return false }   // 16 bytes of the list, then its first entry
            var i = 16 + 86; while i + 8 <= d.count { let z = u32(d, i); if z < 8 { break }; if word(d, i + 4) == "dvcC", i + 11 <= d.count, d[i + 10] >> 1 == 5 { found = (Int64(x.0 + 20), name == "dvh1") }; i += z }; return true }
        _ = await look(0, .max, ["moov", "trak", "mdia", "minf", "stbl", "stsd"]); return found
    }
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
        e.setRenderPipelineState(line); let curves = Self.curves(b); curves.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }; e.setFragmentTexture(CVMetalTextureGetTexture(y), index: 0); e.setFragmentTexture(CVMetalTextureGetTexture(c), index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); q.commit(); q.waitUntilCompleted(); guard q.status == .completed else { return nil }
        return CIImage(cvPixelBuffer: o, options: [.colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!])
    }
    // For each of the three parts of a picture: how many pieces its curve has, up to 9 places where they meet, and for each piece its kind (0: a curve, else how deep the mix of all three parts goes) and up to 22 numbers.
    static let wide = 1 + 9 + 8 * 23
    private static let plain: [Float] = { var o = [Float](repeating: 0, count: 3 * wide); for c in 0..<3 { let k = c * wide; o[k] = 1; o[k + 2] = 1; o[k + 12] = 1 }; return o }()   // everything stays as it is
    private static func curves(_ b: CVPixelBuffer) -> [Float] { (CVBufferCopyAttachments(b, .shouldPropagate) as? [String: Any])?.first { $0.key.contains("RPU") }.flatMap { $0.value as? Data }.flatMap(curves) ?? plain }
    /// Reads those curves. Nil if anything about them is unusual.
    static func curves(_ d: Data) -> [Float]? {
        var a: [UInt8] = [], zeros = 0; for x in d { if zeros >= 2, x == 3 { zeros = 0; continue }; zeros = x == 0 ? zeros + 1 : 0; a.append(x) }; guard a.count > 20, a[0] == 0x19 else { return nil }
        var at = 8; func bit() -> Int { defer { at += 1 }; return at >> 3 < a.count ? Int(a[at >> 3] >> (7 - at & 7)) & 1 : 0 }; func u(_ n: Int) -> Int { var v = 0; for _ in 0..<n { v = v << 1 | bit() }; return v }
        func ue() -> Int { var n = 0; while bit() == 0, n < 32, at >> 3 < a.count { n += 1 }; return (1 << n) - 1 + u(n) }; func se() -> Int { let v = ue(); return v & 1 == 1 ? (v + 1) / 2 : -(v / 2) }
        guard u(6) == 2 else { return nil }; let format = u(11); _ = u(8); guard bit() == 1 else { return nil }; _ = bit(); let real = u(2), fine = real == 0 ? ue() : 32; guard fine <= 32 else { return nil }; _ = u(2); _ = bit(); guard format & 0x700 == 0 else { return nil }
        let deep = ue() + 8; _ = ue(); _ = ue(); _ = u(5); let alone = bit() == 1; guard deep <= 16, alone else { return nil }; _ = bit(); guard bit() == 0 else { return nil }; _ = ue(); _ = ue(); _ = ue()
        func number() -> Float { if real != 0 { return Float(bitPattern: UInt32(truncatingIfNeeded: u(32))) }; let i = se(); return Float(Double(i) + Double(u(fine)) / Double(1 << fine)) }
        var o = [Float](repeating: 0, count: 3 * wide), n = [0, 0, 0]
        for c in 0..<3 { n[c] = ue() + 1; guard n[c] <= 8 else { return nil }; o[c * wide] = Float(n[c]); var p = 0; for i in 0...n[c] { p += u(deep); o[c * wide + 1 + i] = Float(p) / Float((1 << deep) - 1) } }; _ = ue(); _ = ue()
        for c in 0..<3 { for i in 0..<n[c] { let k = c * wide + 10 + i * 23
            if ue() == 0 { let m = ue() + 1; guard m <= 2 else { return nil }; if m == 1, bit() == 1 { return nil }; for j in 0...m { o[k + 1 + j] = number() } }
            else { let m = u(2) + 1; guard m <= 3 else { return nil }; o[k] = Float(m); for j in 0..<(1 + 7 * m) { o[k + 1 + j] = number() } } } }
        return at <= a.count * 8 && o.allSatisfy { $0.isFinite && abs($0) < 1e4 } ? o : nil
    }
    private static let code = """
    #include <metal_stdlib>
    using namespace metal; struct V { float4 at [[position]]; float2 uv; };
    vertex V all(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2.0 - 1.0, 0, 1), float2(p.x, 1.0 - p.y) }; }
    float3 pq(float3 v) { float3 e = pow(max(v, 0.0), 1.0 / 78.84375); return pow(max(e - 0.8359375, 0.0) / (18.8515625 - 18.6875 * e), 1.0 / 0.1593017578125) * (10000.0 / 203.0); }   // 1 is the white of ordinary pictures
    float bend(constant float* k, int c, float3 v) { k += c * 194; int n = int(k[0]), i = 0; float x = clamp(v[c], k[1], k[1 + n]); while (i < n - 1 && x >= k[2 + i]) i++; constant float* p = k + 10 + i * 23; int m = int(p[0]);
        if (m == 0) return clamp(p[1] + x * (p[2] + x * p[3]), 0.0, 1.0); float3 a = v; float4 b = float4(v.x * v.y, v.x * v.z, v.y * v.z, v.x * v.y * v.z); float r = p[1]; float3 e = a; float4 f = b;
        for (int j = 0; j < m; j++) { constant float* q = p + 2 + j * 7; r += dot(e, float3(q[0], q[1], q[2])) + dot(f, float4(q[3], q[4], q[5], q[6])); e *= a; f *= b; } return clamp(r, 0.0, 1.0); }
    // Dolby's IPT to what the three kinds of cones see, the crosstalk between them taken out again, and that to red, green and blue
    fragment float4 light(V v [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> c [[texture(1)]], constant float* k [[buffer(0)]]) { constexpr sampler s(filter::linear); float3 z = float3(y.sample(s, v.uv).r, c.sample(s, v.uv).rg) * 65535.0 / 65472.0; float I = bend(k, 0, z); float2 t = float2(bend(k, 1, z), bend(k, 2, z)) - 0.5;
        float3 l = pq(float3(I + 0.0975 * t.x + 0.2052 * t.y, I - 0.1139 * t.x + 0.1332 * t.y, I + 0.0326 * t.x - 0.6769 * t.y)); l = l * 1.0638 - 0.0213 * (l.x + l.y + l.z);
        return float4(max(float3(dot(l, float3(3.4366, -2.5064, 0.0698)), dot(l, float3(-0.7913, 1.9836, -0.1923)), dot(l, float3(-0.0259, -0.0989, 1.1249))), 0.0), 1); }
    """
}
