import CoreImage
import Vision
import CoreML
import MetalKit
import VideoToolbox

/// How near every spot of a picture is, for every frame of the running film. Apple's small depth model runs on the Neural Engine, about 26 ms a frame on an M2, so the graphics chip stays free for the picture. Nothing leaves this Mac.
final class Depth {
    static let shared = Depth()
    /// How the model's values become distances in this scene. It follows the film slowly, so nothing flickers.
    struct Scale { var lo: Float, hi: Float, rank: [Float], tones: [Float] = [], face: Float? = nil, front: Float? = nil, reach: Float = 0.35, count = 0 }   // reach: how much real distance lies between the nearest and the farthest thing, as a lens counts it: 1 from arm's length to the horizon, close to 0 when everything is far away · face: how near the largest face is. front: how near the thing is that stands clearly in front of it, if there is one
    private let q = DispatchQueue(label: "depth", qos: .userInitiated), lock = NSLock(), one = NSLock(); private var model: MLModel?, pool: CVPixelBufferPool?, asked = false, size = (518, 392), input = "image", output = "depth"
    private static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil; private(set) var took: [Double] = []
    /// macOS prepares a model for this chip once per place on the disk. So it gets one that stays the same, and a new version of the app doesn't have to wait those seconds again.
    private static func home() -> URL? {
        guard let own = Bundle.main.url(forResource: "depth", withExtension: "mlmodelc") else { return nil }; let f = FileManager.default; guard let base = f.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("local.atmoscinema", isDirectory: true) else { return own }
        func weight(_ u: URL) -> [Int] { ["weights/weight.bin", "model.mil", "coremldata.bin"].map { ((try? f.attributesOfItem(atPath: u.appendingPathComponent($0).path))?[.size] as? Int) ?? 0 } }
        let u = base.appendingPathComponent("depth.mlmodelc", isDirectory: true); if weight(u) == weight(own), weight(own)[0] > 0 { return u }
        let new = base.appendingPathComponent("depth-\(UUID().uuidString)", isDirectory: true); try? f.createDirectory(at: base, withIntermediateDirectories: true); guard (try? f.copyItem(at: own, to: new)) != nil else { return own }; try? f.removeItem(at: u); do { try f.moveItem(at: new, to: u); return u } catch { try? f.removeItem(at: new); return own }
    }
    var awake: Bool { lock.withLock { model != nil } }
    /// Loads it once, when the app starts. The very first time macOS prepares it for this chip, which takes a few seconds.
    func wake() { guard !asked else { return }; asked = true; q.async { [self] in
        let j = Date(), k = MLModelConfiguration(); k.computeUnits = .cpuAndNeuralEngine; guard let u = Self.home(), let m = try? MLModel(contentsOf: u, configuration: k), let i = m.modelDescription.inputDescriptionsByName.first, let z = i.value.imageConstraint, let o = m.modelDescription.outputDescriptionsByName.first else { return }
        input = i.key; output = o.key; size = (z.pixelsWide, z.pixelsHigh); CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: z.pixelFormatType, kCVPixelBufferWidthKey: z.pixelsWide, kCVPixelBufferHeightKey: z.pixelsHigh, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &pool); lock.withLock { model = m }
        if Self.told { print(String(format: "depth: loaded in %.0f ms", -j.timeIntervalSinceNow * 1000)) } } }
    /// How the brightness of a picture is spread. When that changes at once, the film has cut to another shot.
    private static func tones(_ b: CVPixelBuffer) -> [Float] {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA else { return [] }; CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return [] }; let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var t = [Float](repeating: 0, count: 48), n: Float = 0; for y in stride(from: 4, to: h, by: 11) { for x in stride(from: 4, to: w, by: 11) { let o = y * row + x * 4; for c in 0..<3 { t[c * 16 + Int(p[o + c]) / 16] += 1 }; n += 3 } }; return t.map { $0 / max(1, n) }
    }
    /// A film's own frame is made small without the graphics chip. During a change that one is busy with the lens, and waiting for it took longer than the model itself.
    private var shrink: VTPixelTransferSession?
    private func small(_ i: CIImage, _ to: CVPixelBuffer) -> Bool {
        guard let p = i.pixelBuffer, i.extent.width == CGFloat(CVPixelBufferGetWidth(p)), i.extent.height == CGFloat(CVPixelBufferGetHeight(p)) else { return false }
        if shrink == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &shrink); if let s = shrink { VTSessionSetProperty(s, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal); VTSessionSetProperty(s, key: kVTPixelTransferPropertyKey_DestinationColorPrimaries, value: kCVImageBufferColorPrimaries_ITU_R_709_2); VTSessionSetProperty(s, key: kVTPixelTransferPropertyKey_DestinationTransferFunction, value: kCVImageBufferTransferFunction_ITU_R_709_2) } }
        guard let shrink else { return false }; return VTPixelTransferSessionTransferImage(shrink, from: p, to: to) == noErr
    }
    /// The map knows what is nearer, not how near. People tell that: a face is about 19 cm high and a person 1.7 m, so how large they look says how many metres away they are, through one lens of a cinema camera: 50 mm at f/2, on a picture 24.9 mm wide and 14 mm high. A lens counts in inverse metres, and so does the map, so one known thing gives the whole scene its measure. With nobody in it the scene is taken for a wide one.
    private func span(_ scale: inout Scale?, _ faces: [CGRect], _ h: VNImageRequestHandler, _ first: Bool, _ near: (CGFloat, CGFloat) -> Float) {
        func measure(_ b: CGRect, _ tall: Float) -> Float { let m = tall * 50 / (Float(b.height) * 14), z = max(0.2, near(b.midX, b.midY)); return min(1, max(0.08, 1 / (m * z) / 0.77)) }   // this lens blurs by 2.5 % of the picture's width for each inverse metre, and the shader's full blur is 1.9 %, so that is 0.77 of them: from 1.3 m to the horizon
        var got = faces.filter { $0.height > 0.025 }.max { $0.height < $1.height }.map { measure($0, 0.19) }
        if got == nil { let r = VNDetectHumanRectanglesRequest(); r.upperBodyOnly = false; try? h.perform([r]); got = (r.results ?? []).map(\.boundingBox).filter { $0.height > 0.08 }.max { $0.height < $1.height }.map { measure($0, 1.7) } }
        if let got, let now = scale?.reach { scale?.reach = first ? got : now + (got - now) * 0.3 }
    }
    /// 1 is near, 0 far away, spread out so the light passes evenly through a close-up as well as a landscape.
    func map(_ i: CIImage, _ ci: CIContext, _ device: MTLDevice, _ queue: MTLCommandQueue, _ scale: inout Scale?) -> MTLTexture? {
        guard let m = lock.withLock({ model }), let pool else { return nil }; one.lock(); defer { one.unlock() }; let j = Date(); var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); guard let b else { return nil }; let e = i.extent, (w, h) = size
        if !small(i, b) { ci.render(i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height), highQualityDownsample: true), to: b, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        guard let f = try? MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(pixelBuffer: b)]), let r = try? m.prediction(from: f), let d = r.featureValue(for: output)?.imageBufferValue else { return nil }
        CVPixelBufferLockBaseAddress(d, .readOnly); defer { CVPixelBufferUnlockBaseAddress(d, .readOnly) }; let W = CVPixelBufferGetWidth(d), H = CVPixelBufferGetHeight(d), row = CVPixelBufferGetBytesPerRow(d) / 2; guard CVPixelBufferGetPixelFormatType(d) == kCVPixelFormatType_OneComponent16Half, let p = CVPixelBufferGetBaseAddress(d)?.assumingMemoryBound(to: Float16.self) else { return nil }
        var few: [Float] = []; few.reserveCapacity(W * H / 49 + 64); for y in stride(from: 3, to: H, by: 7) { for x in stride(from: 3, to: W, by: 7) { few.append(Float(p[y * row + x])) } }; few.sort(); let lo = few[few.count * 2 / 100], hi = max(few[few.count * 98 / 100], lo + 0.02), n = 128; let tones = Self.tones(b); if let o = scale?.tones, !o.isEmpty, !tones.isEmpty, zip(o, tones).reduce(0, { $0 + abs($1.0 - $1.1) }) > 0.55 { scale = nil; if Self.told { print("depth: the film cut to another shot") } }; var s = scale ?? Scale(lo: lo, hi: hi, rank: []); s.tones = tones; let look = s.count % 8 == 0, first = s.count == 0; s.count += 1; s.lo += (lo - s.lo) * 0.25; s.hi += (hi - s.hi) * 0.25
        var now = [Float](repeating: 0, count: n), k = 0; for b in 0..<n { let v = s.lo + (s.hi - s.lo) * Float(b) / Float(n - 1); while k < few.count, few[k] <= v { k += 1 }; now[b] = Float(k) / Float(few.count) }; s.rank = s.rank.isEmpty ? now : zip(s.rank, now).map { $0 + ($1 - $0) * 0.25 }; scale = s
        let g = Float(n - 1) / (s.hi - s.lo); var all = [Float16](repeating: 0, count: W * H); s.rank.withUnsafeBufferPointer { rank in all.withUnsafeMutableBufferPointer { out in for y in 0..<H { for x in 0..<W { let v = min(Float(n - 1), max(0, (Float(p[y * row + x]) - s.lo) * g)), a = min(n - 2, Int(v)), f = v - Float(a); out[y * W + x] = Float16(0.7 * v / Float(n - 1) + 0.3 * (rank[a] + (rank[a + 1] - rank[a]) * f)) } } } }
        if look { let k = 640 / e.width, r = VNDetectFaceRectanglesRequest(), h = VNImageRequestHandler(ciImage: i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: k, y: k)), options: [:]); try? h.perform([r]); let faces = (r.results ?? []).map(\.boundingBox)   // where somebody's face is, the last look rests on it
            span(&scale, faces, h, first) { x, y in Float(all[min(H - 1, max(0, Int((1 - y) * CGFloat(H)))) * W + min(W - 1, max(0, Int(x * CGFloat(W))))]) }
            if let f = faces.filter({ $0.height > 0.08 }).max(by: { $0.width * $0.height < $1.width * $1.height }) { var v: [Float16] = []; for y in stride(from: 0.3, through: 0.7, by: 0.1) { for x in stride(from: 0.3, through: 0.7, by: 0.1) { let a = min(W - 1, max(0, Int((f.minX + f.width * x) * CGFloat(W)))), c = min(H - 1, max(0, Int((1 - f.minY - f.height * y) * CGFloat(H)))); v.append(all[c * W + a]) } }; v.sort(); let z = Float(v[v.count / 2]); scale?.face = s.face.map { $0 + (z - $0) * 0.5 } ?? z
                var ahead: [Float] = [], n = 0; for y in stride(from: 3, to: H, by: 7) { for x in stride(from: 3, to: W, by: 7) { n += 1; let a = Float(all[y * W + x]); if a > z + 0.2 { ahead.append(a) } } }; ahead.sort()   // a few specks are nothing to look at: it has to fill a part of the picture
                scale?.front = ahead.count * 16 > n ? { let a = ahead[ahead.count / 2]; return s.front.map { $0 + (a - $0) * 0.5 } ?? a }() : nil } else { scale?.face = nil; scale?.front = nil } }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: W, height: H, mipmapped: true); t.usage = .shaderRead; guard let o = device.makeTexture(descriptor: t) else { return nil }; o.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: all, bytesPerRow: W * 2)
        if let c = queue.makeCommandBuffer(), let l = c.makeBlitCommandEncoder() { l.generateMipmaps(for: o); l.endEncoding(); c.commit() }
        if Self.told { lock.withLock { took.append(-j.timeIntervalSinceNow * 1000) } }; return o
    }
    /// Development only.
    func tell() { let t = lock.withLock { let t = took.sorted(); took = []; return t }; if !t.isEmpty { print(String(format: "depth: %d frames, usually %.0f ms, slowest %.0f ms", t.count, t[t.count / 2], t.last!)) } }
}
