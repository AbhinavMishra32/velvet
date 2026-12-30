import AppKit
import Cinematic
import CoreImage
import MetalKit
import SwiftUI

/// A picture prepared for the light: its pixels in full range, and how near everything in it is. For a running film the depth is renewed with its frames.
final class Vista {
    let picture, order: MTLTexture, exact: Bool, mean: Float, high: SIMD2<Float>, tint: SIMD4<Float>; var depth: MTLTexture?, scale: Depth.Scale?
    var before: Vista?, part: Float = 1   // the picture of the same place it takes over from, and how far it has done so
    init(picture: MTLTexture, depth: MTLTexture?, scale: Depth.Scale?, order: MTLTexture, exact: Bool, mean: Float, high: SIMD2<Float>, tint: SIMD4<Float>) { self.picture = picture; self.depth = depth; self.scale = scale; self.order = order; self.exact = exact; self.mean = mean; self.high = high; self.tint = tint }
    func early() -> Vista { Vista(picture: picture, depth: depth, scale: scale, order: order, exact: false, mean: mean, high: high, tint: tint) }
}

/// The next pictures of the running film, fetched a moment before they are due. Working out how near everything is takes longer than a picture stays, and whatever moves would have left its own outline behind by then. So a picture is only shown together with the distances that were read from it.
final class Lookout: @unchecked Sendable {
    struct Shot { let time: Double, picture: CIImage }
    private let lock = NSLock(); private var shots: [Shot] = [], read: [(time: Double, depth: MTLTexture)] = [], busy = false, early = 0.0, last = -1.0, took = 0.05, turn = 0, scale: Depth.Scale?, shown = -1.0, own = 0, all = 0
    /// `now`: where the film is as this frame reaches the screen. `at` tells that place for some time later. `make`: what the picture still goes through. Hands out the picture that is due, if it is a new one.
    func next(_ o: AVPlayerItemVideoOutput, now: Double, at: (Double) -> CMTime, scale s: Depth.Scale? = nil, make: (CVPixelBuffer) -> CIImage) -> CIImage? { lock.lock(); defer { lock.unlock() }
        guard now.isFinite else { return nil }; if last >= 0, now < last - 0.05 { empty() } else if last >= 0, now > last + 0.5 { read = []; turn += 1 }; last = now;   // after a pause of the app itself the pictures stay: the film hands out each one only once
        if scale == nil { scale = s }
        early = min(0.16, early + 0.004); let t = at(early); var due = CMTime.zero   // it gets ahead little by little, so the film never waits for it
        if t.isNumeric, o.hasNewPixelBuffer(forItemTime: t), let p = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &due) { let d = due.isNumeric ? due.seconds : t.seconds; if shots.last.map({ d > $0.time }) ?? true { shots.append(Shot(time: d, picture: make(p))) } }
        study(now); guard let k = shots.lastIndex(where: { $0.time <= now + 0.002 }) ?? (shown < 0 && !shots.isEmpty ? 0 : nil) else { return nil }; shots.removeFirst(k); let s = shots[0]; guard s.time != shown else { return nil }; shown = s.time; all += 1; if read.contains(where: { $0.time == s.time }) { own += 1 }; return s.picture
    }
    /// The distances of the picture on the screen, or where time was too short, of the one closest to it.
    var depth: MTLTexture? { lock.withLock { read.min { abs($0.time - shown) < abs($1.time - shown) }?.depth } }
    var known: Depth.Scale? { lock.withLock { scale } }
    var told: String { lock.withLock { "\(own) of \(all), read in \(Int(took * 1000)) ms" } }
    func clear() { lock.withLock { empty() } }
    /// One picture after the other. A slower chip leaves some out, and always those that would be too late anyway.
    private func study(_ now: Double) { let newest = read.last?.time ?? -1, open = shots.filter { $0.time > newest }; guard !busy, let s = open.first(where: { $0.time >= now + took }) ?? open.last else { return }; busy = true; var q = scale; let mine = turn, j = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in let d = Lamp.shared.depth(s.picture, &q); guard let self else { return }; self.lock.withLock { self.busy = false; self.took += (min(0.3, -j.timeIntervalSinceNow) - self.took) * 0.2; guard mine == self.turn, let d else { return }; self.scale = q; self.read.append((s.time, d)); let newest = s.time; self.read.removeAll { $0.time < self.shown - 0.12 && $0.time != newest } } } }
    private func empty() { shots = []; read = []; early = 0; last = -1; shown = -1; turn += 1; scale = nil }
}

/// Everything the light needs to know for one frame. Each value has one job, see `Sky`.
struct Beam { var size = SIMD2<Float>(1, 1); var time: Float = 0, dusk: Float = 0; var frame = SIMD4<Float>(0, 0, 1, 1), tint = SIMD4<Float>(1, 1, 1, 0)
    var here: Float = 0, light: Float = 0, near: Float = 0, far: Float = 0, dawn: Float = 0, deep: Float = 0, breath: Float = 0, crop: Float = 0, had: Float = 0, calm: Float = 0, aspect: Float = 1.78, veil: Float = 1, room: Float = 0, mean: Float = 0.2, high0: Float = 0.6, high1: Float = 0.9, whole: Float = 0, slideA: Float = 0, slideB: Float = 0, own: Float = 0, move: Float = 0, way: Float = 1, pass: Float = 0, glow: Float = 0, focus: Float = -0.1, lensA: Float = 0, lensB: Float = 0, cropB: Float = 0; var frameB = SIMD4<Float>(), sway = SIMD4<Float>(1, 0, 0, 1) }   // sway: how this pass of the lamp differs from the last one: its side, height, slant and width · frameB, cropB: where the new scene lies, if its film has another shape

/// Draws the light on the graphics chip, in the film's own dynamic range. The shader is compiled once in the background when the app starts, because there is no Xcode here to do it earlier.
final class Lamp {
    static let shared = Lamp(), space = CGColorSpace(name: CGColorSpace.extendedDisplayP3)!, raw = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!   // pictures are kept in the values the eye sees, so blurring them never lifts the blacks
    let device: MTLDevice, queue: MTLCommandQueue; private(set) var scene: MTLRenderPipelineState?; private var blend: MTLRenderPipelineState?, real: MTLRenderPipelineState?, seen: MTLRenderPipelineState?, field: MTLRenderPipelineState?, plane: MTLRenderPipelineState?, thick: MTLRenderPipelineState?, pack: MTLRenderPipelineState?, halo: MTLRenderPipelineState?, slice: MTLRenderPipelineState?, fill: MTLRenderPipelineState?, glass: [AnyObject] = [], calm: [ObjectIdentifier?] = [nil, nil], sheets: [String: MTLTexture] = [:]
    private let work = DispatchQueue(label: "vista", qos: .userInitiated), ready = DispatchGroup(), ci: CIContext; private(set) var none: MTLTexture
    private init() {
        device = MTLCreateSystemDefaultDevice()!; queue = device.makeCommandQueue()!; ci = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false, .highQualityDownsample: true]); let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false); none = device.makeTexture(descriptor: d)!; none.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
        ready.enter(); work.async { [self] in defer { ready.leave() }
            guard let l = try? device.makeLibrary(source: Self.code, options: nil) else { return }
            func pipe(_ f: String, _ x: MTLPixelFormat = .rgba16Float, blend: Bool = false) -> MTLRenderPipelineState? { let d = MTLRenderPipelineDescriptor(); d.vertexFunction = l.makeFunction(name: "sheet"); d.fragmentFunction = l.makeFunction(name: f); d.colorAttachments[0].pixelFormat = x; if blend, let c = d.colorAttachments[0] { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .zero }; return try? device.makeRenderPipelineState(descriptor: d) }
            let a = pipe("scene"), x = pipe("real"), y = pipe("seen"), z = pipe("field", blend: true), w = pipe("plane", .r16Float), k = pipe("pack"), h = pipe("halo"), u = pipe("thick"), m = pipe("blend"), n = pipe("slice", .r16Float), q = pipe("fill"); var g: [AnyObject] = []
            if #available(macOS 27.0, *) { g = (0..<2).map { _ in CNImageRenderingSession(configuration: CNImageRenderingSessionConfiguration(quality: .preview)) } }
            DispatchQueue.main.async { self.scene = a; self.real = x; self.seen = y; self.field = z; self.plane = w; self.thick = u; self.pack = k; self.halo = h; self.blend = m; self.slice = n; self.fill = q }
            // Apple's lens gets itself ready on its first picture, so that happens here and not during the first jump
            if #available(macOS 27.0, *), let t = sheet(1280, 720), let o = sheet(1280, 720), let d = sheet(64, 64, .r16Float), let c = queue.makeCommandBuffer() { for s in g { _ = (s as! CNImageRenderingSession).encodeRender(to: c, sourceRGBA: t, sourceDisparity: d, destinationRGBA: o, fNumber: 1, focusDisparity: 1) }; c.commit(); c.waitUntilCompleted() }
            DispatchQueue.main.async { self.glass = g }
        }
    }
    /// A second lens with sheets of its own, for the trailer. It works with the first one's programs
    init(like o: Lamp) { device = o.device; queue = o.queue; ci = o.ci; none = o.none }
    func borrow() -> Bool { let o = Self.shared; guard o.scene != nil, o.armed else { return false }; if scene == nil { scene = o.scene; blend = o.blend; real = o.real; seen = o.seen; field = o.field; plane = o.plane; thick = o.thick; pack = o.pack; halo = o.halo; slice = o.slice; fill = o.fill }; glass = o.glass; return true }
    var armed: Bool { glass.count == 2 || ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 }
    private static let trace = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil
    static var error: String? { do { _ = try shared.device.makeLibrary(source: code, options: nil); return nil } catch { return "\(error)" } }

    func prepare(_ i: CIImage, exact: Bool, _ done: @escaping (Vista) -> Void) { work.async { [self] in if let v = make(i, exact: exact) { DispatchQueue.main.async { done(v) } } } }
    private func sheet(_ w: Int, _ h: Int, _ f: MTLPixelFormat = .rgba16Float) -> MTLTexture? { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: max(2, h), mipmapped: true); d.usage = [.renderTarget, .shaderRead, .shaderWrite]; d.storageMode = .private; return device.makeTexture(descriptor: d) }
    func make(_ i: CIImage, exact: Bool) -> Vista? {
        let t0 = Date(); var said = ""; func mark(_ n: String) { if Self.trace { said += String(format: " %@ %.0f", n, -t0.timeIntervalSinceNow * 1000) } }; defer { if Self.trace { print("prepare, ms:" + said) } }; ready.wait(); mark("ready"); let e = i.extent, W = min(1920, Int(e.width)), H = Int((CGFloat(W) * e.height / e.width).rounded()); guard W > 1, H > 1, let c = queue.makeCommandBuffer(), let pic = sheet(W, H) else { return nil }
        func at(_ w: Int, _ h: Int) -> CIImage { i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height), highQualityDownsample: true) }
        let to = CIRenderDestination(mtlTexture: pic, commandBuffer: c); to.isFlipped = true; to.colorSpace = Self.space; to.isClamped = false; guard (try? ci.startTask(toRender: at(W, H), to: to)) != nil else { return nil }; mark("picture")
        let w = 192, h = 108; var small = [Float](repeating: 0, count: w * h * 4); small.withUnsafeMutableBytes { ci.render(at(w, h), toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: Self.raw) }
        mark("measure"); var scale: Depth.Scale?; let depth = Depth.shared.map(i, ci, device, queue, &scale)
        mark("depth"); func levels(_ t: MTLTexture) { if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: t); m.endEncoding() } }
        levels(pic)
        c.commit()
        let (field, mean, high, tint) = order(small, w, h); c.waitUntilCompleted(); mark("done"); guard let field else { return nil }
        return Vista(picture: pic, depth: depth, scale: scale, order: field, exact: exact, mean: mean, high: high, tint: tint)
    }
    /// A picture for the lens within a few thousandths of a second. How near everything in it is follows as soon as it is known.
    func quick(_ i: CIImage) -> Vista? {
        guard scene != nil, let c = queue.makeCommandBuffer() else { return nil }; let e = i.extent, W = min(1920, Int(e.width)), H = Int((CGFloat(W) * e.height / max(1, e.width)).rounded()); guard W > 1, H > 1, let pic = sheet(W, H) else { return nil }
        let to = CIRenderDestination(mtlTexture: pic, commandBuffer: c); to.isFlipped = true; to.colorSpace = Self.space; to.isClamped = false; guard (try? ci.startTask(toRender: i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: CGFloat(W) / e.width, y: CGFloat(H) / e.height)), to: to)) != nil else { return nil }
        if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: pic); m.endEncoding() }; c.commit(); let v = Vista(picture: pic, depth: nil, scale: nil, order: none, exact: true, mean: 0.2, high: SIMD2(0.6, 0.9), tint: SIMD4(1, 1, 1, 0))
        DispatchQueue.global(qos: .userInteractive).async { [self] in var s: Depth.Scale?; let d = Depth.shared.map(i, ci, device, queue, &s); DispatchQueue.main.async { if v.depth == nil { v.depth = d; v.scale = s } } }; return v
    }
    /// How near everything is in a frame of the running film.
    func depth(_ b: CVPixelBuffer, _ s: inout Depth.Scale?) -> MTLTexture? { depth(Dolby.picture(b), &s) }
    func depth(_ i: CIImage, _ s: inout Depth.Scale?) -> MTLTexture? { Depth.shared.map(i, ci, device, queue, &s) }
    /// The running film as a texture, prepared for the lens like every other picture. Two are kept: the place being left and the one arrived at.
    static let wide = 2560; private var film: [MTLTexture?] = [nil, nil], frame = [0, 0], held: [(MTLTexture, MTLTexture, Int, Float)?] = [nil, nil]
    func film(_ b: CVPixelBuffer, _ k: Int, in c: MTLCommandBuffer) -> MTLTexture? { film(Dolby.picture(b), k, in: c) }
    func film(_ i: CIImage, _ k: Int, in c: MTLCommandBuffer) -> MTLTexture? {
        let e = i.extent, W = min(Self.wide,  Int(e.width)), H = Int((CGFloat(W) * e.height / e.width).rounded()); if film[k]?.width != W || film[k]?.height != H { film[k] = sheet(W, H) }; guard let t = film[k] else { return nil }
        let to = CIRenderDestination(mtlTexture: t, commandBuffer: c); to.isFlipped = true; to.colorSpace = Self.space; to.isClamped = false; guard (try? ci.startTask(toRender: W == Int(e.width) ? i : i.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / e.width, y: CGFloat(H) / e.height)), to: to)) != nil else { return nil }
        if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: t); m.endEncoding() }; frame[k] += 1; return t
    }
    func last(_ k: Int) -> MTLTexture? { film[k] }
    func rest() { film = [nil, nil]; sheets = [:]; held = [nil, nil]; cut = [nil, nil] }
    /// The picture and its distances without the black bars recorded into the film. No blur may ever see them, or it carries their black into the picture. Whole rows are copied, so nothing gets softer; the part of a row that is left over comes back as the new crop, and nothing moves on the screen.
    private var cut: [(from: MTLTexture, near: MTLTexture?, frame: Int, crop: Float, to: MTLTexture, depth: MTLTexture?, rest: Float)?] = [nil, nil]
    private func trim(_ t: MTLTexture, _ depth: MTLTexture?, _ k: Int, _ crop: Float, in c: MTLCommandBuffer) -> (MTLTexture, MTLTexture?, Float) {
        let H = Float(t.height), top = Int((crop * H).rounded(.up)), h = t.height - 2 * top; guard top > 0, h > 16, let slice else { return (t, depth, crop) }
        let old = cut[k], same = old.map { $0.from === t && $0.frame == frame[k] && $0.crop == crop } == true; if let old, same, old.near === depth { return (old.to, old.depth, old.rest) }
        func keep(_ n: String, _ w: Int, _ h: Int, _ f: MTLPixelFormat) -> MTLTexture? { if let s = sheets[n + "\(k)"], s.width == w, s.height == h { return s }; let s = sheet(w, h, f); sheets[n + "\(k)"] = s; return s }
        guard let o = keep("cut", t.width, h, .rgba16Float) else { return (t, depth, crop) }; let rest = (crop * H - Float(top)) / Float(h); var d = depth
        if let z = depth, z.width > 1, let x = keep("near", z.width, max(2, Int(Float(z.height * h) / H)), .r16Float) { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; var v = SIMD2(Float(top) / H, Float(top + h) / H)
            if let e = c.makeRenderCommandEncoder(descriptor: r) { e.setRenderPipelineState(slice); e.setFragmentBytes(&v, length: 8, index: 0); e.setFragmentTexture(z, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); d = x } }
        if let m = c.makeBlitCommandEncoder() { if !same { m.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: top, z: 0), sourceSize: MTLSize(width: t.width, height: h, depth: 1), to: o, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)); m.generateMipmaps(for: o) }; if let d, d !== depth { m.generateMipmaps(for: d) }; m.endEncoding() }
        held[k] = nil; cut[k] = (t, depth, frame[k], crop, o, d, rest); return (o, d, rest)
    }
    /// Apple's own lens, the one behind Cinematic mode on the iPhone, so nothing gets an outline and what stands in front stays whole. There is one plane of focus, as in a camera. In the scene you leave (k 0) it glides from the distance towards you and past you, and everything behind it gets softer the farther behind it lies. Arriving (k 1) the nearest thing is sharp first, and the sharpness opens from there into the distance: what is sharp stays sharp. `p` is how far it has come.
    /// What is in focus keeps the film's own full sharpness.
    private func lens(_ t: MTLTexture, _ depth: MTLTexture, _ k: Int, _ p: Float, in c: MTLCommandBuffer) -> MTLTexture? {
        guard #available(macOS 27.0, *), p > -0.099, p < 1.7, depth.width > 1, glass.count == 2, let real, let seen, let plane else { return nil }; let W = min(1600, t.width), H = max(2, W * t.height / t.width)
        func keep(_ n: String, _ w: Int, _ h: Int, _ f: MTLPixelFormat = .rgba16Float) -> MTLTexture? { if let s = sheets[n + "\(k)"], s.width == w, s.height == h { return s }; let s = sheet(w, h, f); sheets[n + "\(k)"] = s; return s }
        guard let a = keep("a", W, H), let b = keep("b", W, H), let d = keep("d", W / 2, H / 2, .r16Float), let o = keep("o", min(1920, t.width), min(1920, t.width) * t.height / t.width) else { return nil }; if let h = held[k], h.0 === t, h.1 === depth, h.2 == frame[k], abs(h.3 - p) < 0.0005 { return o }; held[k] = (t, depth, frame[k], p); var v = SIMD2(p, Float(k))
        func pass(_ p: MTLRenderPipelineState, _ to: MTLTexture, _ from: [MTLTexture]) { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; guard let e = c.makeRenderCommandEncoder(descriptor: r) else { return }; e.setRenderPipelineState(p); e.setFragmentBytes(&v, length: 8, index: 0); for (i, x) in from.enumerated() { e.setFragmentTexture(x, index: i) }; e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }
        pass(real, a, [t]); pass(plane, d, [depth, t]); guard (glass[k] as! CNImageRenderingSession).encodeRender(to: c, sourceRGBA: a, sourceDisparity: d, destinationRGBA: b, fNumber: 1.0, focusDisparity: 1) else { held[k] = nil; return nil }
        pass(seen, o, [b, t, d]); if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: o); m.endEncoding() }; return o
    }
    /// Which parts catch the light when. Every brightness becomes the share of the picture that is darker, so the light passes evenly through a night scene as well as over snow. Then it is spread out, because light doesn't stop at an outline.
    /// Also measures the scene, so the sheen can suit it: how bright it is, where its highlights begin, and what colour they have.
    private func order(_ p: [Float], _ w: Int, _ h: Int) -> (MTLTexture?, Float, SIMD2<Float>, SIMD4<Float>) {
        var lum = [Float](repeating: 0, count: w * h); for k in 0..<(w * h) { lum[k] = max(0, 0.2126 * p[k * 4] + 0.7152 * p[k * 4 + 1] + 0.0722 * p[k * 4 + 2]) }; let mean = lum.reduce(0, +) / Float(w * h), sorted = lum.sorted(), top = sorted[w * h * 90 / 100], peak = max(sorted[w * h * 995 / 1000], top + 0.05)
        var glow = SIMD3<Float>(repeating: 0.0001); for k in 0..<(w * h) where lum[k] >= top { glow += SIMD3(max(0, p[k * 4]), max(0, p[k * 4 + 1]), max(0, p[k * 4 + 2])) }; glow /= max(0.0001, 0.2126 * glow.x + 0.7152 * glow.y + 0.0722 * glow.z); let tint = (SIMD3<Float>(repeating: 1) + glow.clamped(lowerBound: SIMD3(repeating: 0.4), upperBound: SIMD3(repeating: 1.8))) / 2
        let g = lum.map { UInt8(min(255, pow($0, 1 / 2.2) * 200)) }; var n = [Float](repeating: 0, count: 256); for v in g { n[Int(v)] += 1 }; var s: Float = 0, r = n; for k in 0..<256 { r[k] = (s + n[k] / 2) / Float(w * h); s += n[k] }
        let raw = g.map { 0.7 * r[Int($0)] + 0.3 * Float($0) / 255 }
        func soft(_ f: [Float], _ k: Int) -> [Float] { var a = f; for _ in 0..<3 { var b = a
            for y in 0..<h { var t: Float = 0; for x in -k...k { t += a[y * w + min(max(x, 0), w - 1)] }; for x in 0..<w { b[y * w + x] = t / Float(2 * k + 1); t += a[y * w + min(x + k + 1, w - 1)] - a[y * w + max(x - k, 0)] } }
            for x in 0..<w { var t: Float = 0; for y in -k...k { t += b[min(max(y, 0), h - 1) * w + x] }; for y in 0..<h { a[y * w + x] = t / Float(2 * k + 1); t += b[min(y + k + 1, h - 1) * w + x] - b[max(y - k, 0) * w + x] } } }; return a }
        let near = soft(raw, 2), far = soft(raw, 11); var mix = (0..<(w * h)).map { 0.42 * near[$0] + 0.58 * far[$0] }; let lo = mix.min()!, hi = mix.max()!; mix = mix.map { ($0 - lo) / max(0.05, hi - lo) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w, height: h, mipmapped: false); d.usage = .shaderRead; let t = device.makeTexture(descriptor: d); t?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: mix.map { Float16($0) }, bytesPerRow: w * 2)
        func seen(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }; return (t, mean, SIMD2(seen(top), seen(peak)), SIMD4(tint, 0))
    }

    func draw(_ target: MTLTexture, _ b: Beam, from a: Vista?, to v: Vista?, live: [MTLTexture?] = [nil, nil], in c: MTLCommandBuffer) {
        guard let scene else { return }; var b = b; var own = [live[0] ?? a?.picture, live[1] ?? v?.picture]
        if let v, let o = v.before, v.part < 1, let blend, let t = own[1] { let w = min(1920, t.width), h = max(2, w * t.height / t.width); if sheets["mix"]?.width != w || sheets["mix"]?.height != h { sheets["mix"] = sheet(w, h) }   // a better picture of the same place never jumps in
            if let s = sheets["mix"] { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = s; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; var p = v.part * v.part * (3 - 2 * v.part); if let e = c.makeRenderCommandEncoder(descriptor: r) { e.setRenderPipelineState(blend); e.setFragmentBytes(&p, length: 4, index: 0); e.setFragmentTexture(o.picture, index: 0); e.setFragmentTexture(t, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }; if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: s); m.endEncoding() }; own[1] = s; self.held[1] = nil; cut[1] = nil } }
        var near = [a?.depth, v?.depth]; if b.frameB.z <= 0 { b.cropB = b.crop }; if let t = own[0] { (own[0], near[0], b.crop) = trim(t, near[0], 0, b.crop, in: c) }; if let t = own[1] { (own[1], near[1], b.cropB) = trim(t, near[1], 1, b.cropB, in: c) }
        var held = own
        if b.had > 0.5, b.here < 0.995, let t = own[0], let d = near[0], let o = lens(t, d, 0, b.focus, in: c) { held[0] = o; b.lensA = 1 }
        if b.here > 0.001, let t = own[1], let d = near[1], let o = lens(t, d, 1, b.focus, in: c) { held[1] = o; b.lensB = 1 }
        // The light and the space it moves through are soft everywhere, so they are worked out on a small sheet. That leaves the graphics chip time for every frame
        var soft: [MTLTexture?] = [nil, nil]; for (k, d) in [b.had > 0.5 && b.here < 0.995 ? near[0] ?? none : nil, b.here > 0.001 ? near[1] ?? none : nil].enumerated() { guard let d, let field else { calm[k] = nil; continue }; let h = max(2, Int(512 / b.aspect)); var o = sheets["f\(k)"]; if o?.width != 512 || o?.height != h { o = sheet(512, h); sheets["f\(k)"] = o; calm[k] = nil }; guard let o else { continue }; soft[k] = o
            let me = (k == 0 ? a : v).map { ObjectIdentifier($0) }, same = calm[k] != nil && (calm[k] == me || k == 1 && v?.before != nil && calm[k] == v?.before.map { ObjectIdentifier($0) }); calm[k] = me   // a new reading of the distances glides in over a few frames, so the light on them never flickers. The first one starts on a clean sheet: what is left over in memory may not be a number, and that would never blend away again
            let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = o; r.colorAttachments[0].loadAction = same ? .load : .clear; r.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); r.colorAttachments[0].storeAction = .store; guard let e = c.makeRenderCommandEncoder(descriptor: r) else { continue }; var w = SIMD2(Float(k), same ? Float(0.16) : 1); e.setRenderPipelineState(field); e.setFragmentBytes(&b, length: MemoryLayout<Beam>.stride, index: 0); e.setFragmentBytes(&w, length: 8, index: 1); e.setFragmentTexture(d, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }
        // Apple's lens has the first, finest step out of focus, in full sharpness. Everything beyond is ours: the scene with its real light and its distances, then the lens, then the gaps between its samples
        var deep: [MTLTexture?] = [nil, nil], glows: [MTLTexture?] = [nil, nil]; for k in 0..<2 where k == 0 ? b.had > 0.5 && b.here < 0.995 && b.focus > -0.06 : b.here > 0.001 && b.focus > -0.06 { guard let t = own[k], let pack, let thick, let fill else { continue }; let w = b.focus > 3.2 ? 640 : 1024, h = max(2, w * t.height / t.width), size = w == 1024 ? "" : "s"   // the deepest blur holds nothing a smaller sheet would lose, and that keeps every frame in time
            var from = [t, near[k] ?? none]; for (n, p) in [("p", pack), ("t", thick), ("u", fill)] { var o = sheets[n + size + "\(k)"]; if o?.width != w || o?.height != h { o = sheet(w, h); sheets[n + size + "\(k)"] = o }; guard let o else { break }
                let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = o; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; guard let e = c.makeRenderCommandEncoder(descriptor: r) else { break }; var q = Float(k); e.setRenderPipelineState(p); e.setFragmentBytes(&b, length: MemoryLayout<Beam>.stride, index: 0); e.setFragmentBytes(&q, length: 4, index: 1); for (i, x) in from.enumerated() { e.setFragmentTexture(x, index: i) }; e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
                if n == "p" { if let m = c.makeBlitCommandEncoder() { m.generateMipmaps(for: o); m.endEncoding() }; from = [o]
                    let high = max(2, 256 * h / w); var g = sheets["h\(k)"]; if g?.width != 256 || g?.height != high { g = sheet(256, high); sheets["h\(k)"] = g }; if let g, let halo { let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = g; r.colorAttachments[0].loadAction = .dontCare; r.colorAttachments[0].storeAction = .store; if let e = c.makeRenderCommandEncoder(descriptor: r) { e.setRenderPipelineState(halo); e.setFragmentTexture(o, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); glows[k] = g } } } else { from = [o, from[0]]; if n == "u" { deep[k] = o } } } }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = target; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); r.colorAttachments[0].storeAction = .store
        guard let e = c.makeRenderCommandEncoder(descriptor: r) else { return }; if let v = b.here > 0.5 ? v ?? a : a ?? v { b.mean = v.mean; b.high0 = v.high.x; b.high1 = v.high.y; b.tint = v.tint }; if let v, let o = v.before, v.part < 1, b.here > 0.5 { let k = v.part * v.part * (3 - 2 * v.part); b.mean = o.mean + (v.mean - o.mean) * k; b.high0 = o.high.x + (v.high.x - o.high.x) * k; b.high1 = o.high.y + (v.high.y - o.high.y) * k; b.tint = o.tint + (v.tint - o.tint) * k } else if let a, let v { let k = b.here * b.here * (3 - 2 * b.here); b.mean = a.mean + (v.mean - a.mean) * k; b.high0 = a.high.x + (v.high.x - a.high.x) * k; b.high1 = a.high.y + (v.high.y - a.high.y) * k; b.tint = a.tint + (v.tint - a.tint) * k }; e.setRenderPipelineState(scene); e.setFragmentBytes(&b, length: MemoryLayout<Beam>.stride, index: 0)
        var c = b; e.setFragmentBytes(&c, length: MemoryLayout<Beam>.stride, index: 0)
        let all: [MTLTexture?] = [held[0], held[1], a?.order, v?.order, near[0], near[1], own[0], own[1], soft[0], soft[1], deep[0], deep[1], glows[0], glows[1]]; for (k, t) in all.enumerated() { e.setFragmentTexture(t ?? self.none, index: k) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    }

    static let code = ProcessInfo.processInfo.environment["TEST_SHADER"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? written
    private static let written = """
    #include <metal_stdlib>
    using namespace metal;
    struct Beam { float2 size; float time, dusk; float4 frame, tint; float here, light, near, far, dawn, deep, breath, crop, had, calm, aspect, veil, room, mean, high0, high1, whole, slideA, slideB, own, move, way, pass, glow, focus, lensA, lensB, cropB; float4 frameB, sway; };
    struct V { float4 at [[position]]; float2 uv; };
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    vertex V sheet(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); V o; o.at = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = p; return o; }

    float hash(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }
    float bright(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    float4 lens(texture2d<float> t, float2 uv, float r, float aspect, float turn, int n) {
        if (r < 0.0004) return t.sample(smooth, uv, level(0)); float lod = max(0.0, log2(r * float(t.get_width()) * (n > 10 ? 0.64 : 0.8))); float4 s = 0;
        for (int i = 0; i < n; ++i) { float a = float(i) * 2.39996323 + turn, d = sqrt((float(i) + 0.5) / float(n)) * r; s += t.sample(smooth, uv + float2(cos(a), sin(a) * aspect) * d, level(lod)); } return s / float(n); }
    // The space the light moves through. Nothing in the light may be sharper than the picture it falls on, so r is how far out of focus that is just now
    float space(texture2d<float> depth, float2 uv, float r, float aspect, float turn) { float s = 0, k = 0, lod = max(0.0, log2(r * 518.0 * 0.45)); for (int i = 0; i < 44; ++i) { float a = float(i) * 2.39996323 + turn, d = sqrt((float(i) + 0.5) / 44.0), w = 1.0 - 0.75 * d * d; s += depth.sample(smooth, uv + float2(cos(a), sin(a) * aspect) * d * r * 1.35, level(lod)).r * w; k += w; } return s / k; }

    // Two soft maps of the distance. The first carries the sheen. The second decides where the new scene arrives first and is so wide that nothing of any outline is left in it: a change of scene must never look like something cut out
    fragment float4 field(V v [[stage_in]], constant Beam& b [[buffer(0)]], constant float2& k [[buffer(1)]], texture2d<float> depth [[texture(0)]]) { if (depth.get_width() < 2) return float4(v.uv.y, v.uv.y, 0, k.y); float s = 0, t = 0;
        for (int i = 0; i < 64; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 64.0), w = exp(-2.5 * d * d); s += depth.sample(smooth, v.uv + float2(cos(a), sin(a) * b.aspect) * d * 0.30, level(5.0)).r * w; t += w; }
        return float4(space(depth, v.uv, 0.040, b.aspect, 0.7), saturate((s / t - 0.5) * 1.3 + 0.5), 0, k.y); }
    // A wave through the depth. `out` comes from the farthest thing towards you, `in` runs from what is nearest into the distance. 1 where it has passed
    float out(float z, float p, float w) { return 1.0 - smoothstep(-w, w, z - mix(-w, 1.0 + w, p)); }
    float in(float z, float p, float w) { return smoothstep(-w, w, z - mix(1.0 + w, -w, p)); }
    // The optics of a camera: only one distance is in focus, and what lies behind it is blurred by how far behind it is. No band and no mask, so the place where the blur begins can be seen travelling and still has no edge. ring gives the size of that blur, as a part of the picture's width. most is as much of it as Apple's lens can do; it runs out gently and the rest goes on without a seam
    float toe(float x) { return x <= -0.1 ? 0.0 : x >= 0.1 ? x : (x + 0.1) * (x + 0.1) * 2.5; }
    float speck(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }
    // One real lens. Behind the focus the blur grows evenly with the difference of the inverse distances, which is what the depth picture holds, and it only ever grows while the ring turns on. `spare`: past the nearest thing the ring counts for less, so the deep blur comes no faster than the eye follows
    // k 0 is the scene you leave: there the focus comes from the distance towards you. k 1 is the new one: its nearest thing is sharp first, and from there the sharpness opens into the distance until it is the film itself. What is sharp stays sharp
    float spare(float f) { float t = saturate((f - 0.9) / 2.3); return 1.5 * (2.3 * t * t * t * (1.0 - 0.5 * t) + max(0.0, f - 3.2)); }
    float behind(float z, float f) { return max(0.0, 2.5 * toe(f - z) - max(0.0, spare(f) - spare(z))); }
    float before(float z, float f, float k) { return 2.5 * toe(z - f) * smoothstep(-0.10, 0.42, f) * 0.72 * (1.0 - k); }
    float defocus(float z, float f, float k) { return behind(z, f) + before(z, f, k); }
    // Focus breathing: a lens that focuses nearer sees a slightly narrower part of the scene, so the picture grows a little, and at rest it is exactly the film's
    float loose(float f) { float x = max(0.0, f + 0.1); return 1.0 - exp(-0.8 * x * x); }
    float2 nearer(float2 uv, float f) { return 0.5 + (uv - 0.5) / (1.0 + 0.034 * loose(f)); }
    // Somebody holds this camera. It drifts by a hair, and what is near moves more than what is far, so the flat picture has room in it. The distances for it are so soft that nothing ever tears, and at rest there is none of it
    float2 held(float2 uv, float z, constant Beam& b) { return uv + float2(b.slideA, b.slideB * b.aspect) * loose(b.focus) * (0.0014 + 0.0062 * (z - 0.5)); }
    // Which side of the focus a thing is on: -1 behind, 1 in front, and smoothly through 0 where it is sharp
    float side(float z, float f, float k) { float a = behind(z, f), b = before(z, f, k); return (b - a) / max(a + b, 0.00001); }
    float ring(float z, float f, float k) { return 0.0047 * defocus(z, f, k); }
    // Apple's lens hands over little by little before it is switched off, so no lamp changes its shape at once
    float most(float r, float f) { float q = r / 0.0085; return r / pow(1.0 + q * q * q, 1.0 / 3.0) * (1.0 - smoothstep(2.6, 5.9, f)); }
    // Apple's lens works with real light, the rest with what the eye sees. These two go there and back
    float3 toReal(float3 c) { float3 a = abs(c); return sign(c) * select(pow((a + 0.055) / 1.055, 2.4), a / 12.92, a <= 0.04045); }
    float3 toSeen(float3 c) { float3 a = abs(c); return sign(c) * select(1.055 * pow(a, 1.0 / 2.4) - 0.055, a * 12.92, a <= 0.0031308); }
    float lit(float y, float mean) { return max(y, 0.0) / (max(y, 0.0) + max(mean, 0.02)); }
    // How much light there is around a place, against the whole picture: 0.5 is its average, so dark films wake just as clearly as bright ones. Taken so wide that no outline is left in it
    float light(texture2d<float> t, float2 uv, float aspect) { float y = 0, w = 0; for (int i = 0; i < 16; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 16.0), k = exp(-2.0 * d * d); y += bright(t.sample(smooth, uv + float2(cos(a), sin(a) * aspect) * d * 0.085, level(5.0)).rgb) * k; w += k; }
        return lit(y / w, bright(t.sample(smooth, float2(0.5), level(12.0)).rgb)); }
    // The sheen: one soft lamp that travels through the scene, from behind the camera past you and on into the distance. Every place in the picture gets its position in space from the soft distances.
    // x: how much of the lamp a surface catches, by how near the lamp is and whether the surface faces it. y: the light in the air on the way to that surface. It ends where something stands in front of the lamp, and that is what shows where the lamp is, without any line around things
    float3 spot(texture2d<float> soft, float2 uv, float aspect) { float d = 0.7 + 2.6 * (1.0 - soft.sample(smooth, uv, level(1.5)).r); return float3((uv - 0.5) * float2(1.0, -1.0 / aspect) * 1.25, 1.0) * d; }
    float2 lamp(texture2d<float> soft, float2 uv, float p, float aspect, float4 sway) {
        float3 at = spot(soft, uv, aspect); float2 e = float2(0.022, 0.022 * aspect);
        float3 across = spot(soft, uv + float2(e.x, 0), aspect) - spot(soft, uv - float2(e.x, 0), aspect), up = spot(soft, uv - float2(0, e.y), aspect) - spot(soft, uv + float2(0, e.y), aspect);
        float3 face = normalize(mix(float3(0, 0, -1), normalize(cross(up, across)), 0.55)); if (face.z > 0.0) face = -face;   // turned towards the camera, and gentle: the distances are only relative
        // Its place is told in the picture, not in the room: it comes in from beyond one edge, keeps its pace and leaves past the other one. So it never comes to rest and never shrinks to a point in the distance
        float z = mix(0.55, 2.9, p * (1.25 - 0.25 * p)), u = mix(-0.66, 0.92, p) * sway.x; float3 L = float3(u * 1.25 * z, (0.10 + 0.07 * sin(3.14159 * p) + sway.y + sway.z * (p - 0.5)) * 1.25 * z, z);
        float3 to = L - at; float far = length(to), wide = max(0.42 + 0.30 * z, 0.54 * z) * sway.w, fall = 1.0 / (1.0 + far * far / (wide * wide)); fall = saturate(fall * 1.7 - 0.10);   // it lights a wider space the farther away it is, so it stays as large in the picture as it ought to be
        float faces = (dot(face, to / max(far, 0.001)) + 0.75) / 1.75; faces = smoothstep(0.0, 0.85, faces);
        float way = length(at); float3 v = at / way; float s = dot(L, v), h = max(length(L - s * v), 0.16 + 0.16 * max(0.0, L.z)), air = max(0.0, atan((way - s) / h) + atan(s / h)) / 3.14159;   // the light along the whole line of sight, added up exactly
        float ends = smoothstep(0.0, 0.18, p) * (1.0 - smoothstep(0.66, 1.0, p));
        float halo = length(L - s * v) / wide; return float2(fall * faces, air * exp(-1.6 * halo * halo)) * ends; }
    fragment float4 slice(V v [[stage_in]], constant float2& f [[buffer(0)]], texture2d<float> depth [[texture(0)]]) { return float4(depth.sample(smooth, float2(v.uv.x, mix(f.x, f.y, v.uv.y)), level(0)).r, 0, 0, 1); }
    // The distances as Apple's lens gets them: 1 is in focus, less lies behind it, more stands in front. The order matters, because only what is in front may spread over what is sharp
    fragment float4 plane(V v [[stage_in]], constant float2& f [[buffer(0)]], texture2d<float> depth [[texture(0)]], texture2d<float> film [[texture(1)]]) {
        // the map is coarse and its outline a staircase. So every place asks around for the distance of what has its own colour, and the outline becomes the picture's own
        float lod = max(0.0, log2(float(film.get_width()) * dfdx(v.uv.x))); float2 e = 1.0 / float2(depth.get_width(), depth.get_height()); float3 c = film.sample(smooth, v.uv, level(lod)).rgb; float z = 0.0, n = 0.0;
        for (int i = 0; i < 28; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 28.0); float2 q = v.uv + float2(cos(a), sin(a)) * e * d * 5.0; float3 o = film.sample(smooth, q, level(lod + 0.5)).rgb - c; float w = exp(-34.0 * dot(o, o) - 1.5 * d * d) + 0.002; z += depth.sample(smooth, q, level(0)).r * w; n += w; }
        z /= n; return float4(1.0 + side(z, f.x, f.y) * most(ring(z, f.x, f.y), f.x) / 0.0085, 0, 0, 1); }
    // Real light has no white: a lamp is many times brighter than the paper beside it, and only the film cuts it off there. `open` gives it that strength back before it goes through the lens, `close` takes it away again. Whatever is not blurred comes out exactly as it went in, and a small lamp opens into a bright disc instead of fading away
    float3 open(float3 c) { return c / (1.0 - 0.94 * saturate(max(c.r, max(c.g, c.b)))); }
    float3 close(float3 c) { float t = max(c.r, max(c.g, c.b)); return t * 0.06 > 1.0 ? c * 0.06 : c / (1.0 + 0.94 * t); }
    // Only a small lamp may be that much brighter. A window or a sky with the same strength would swell by the whole width of its disc and stand there with a pale band around it. So each place knows how much of what surrounds it is bright, and weighs every light by that: what is one colour stays exactly that colour, whatever the weight
    float4 weigh(float3 c, float lamp) { float3 o = close(c); float L = 1.0 / (1.0 - 0.94 * saturate(max(o.r, max(o.g, o.b))) * lamp); return float4(o * L, L); }
    // The scene as the lens needs it: its light, and with it how near everything is. The distances are coarse and run a little over every outline, so each place asks its neighbours of the same colour, and where two distances meet it takes one of them and nothing in between, in doubt the nearer one: the lit rim of a person belongs to the person
    fragment float4 pack(V v [[stage_in]], constant Beam& b [[buffer(0)]], texture2d<float> film [[texture(0)]], texture2d<float> depth [[texture(1)]]) {
        float lod = max(0.0, log2(float(film.get_width()) * dfdx(v.uv.x))); float3 c = film.sample(smooth, v.uv, level(lod)).rgb; if (depth.get_width() < 2) return float4(open(max(toReal(c), 0.0)), v.uv.y); if (b.focus > 3.2) return float4(open(max(toReal(c), 0.0)), depth.sample(smooth, v.uv, level(0)).r);   // this deep in the blur no outline is left
        float2 e = 1.0 / float2(depth.get_width(), depth.get_height()); float z = 0.0, w = 0.0, lo = 9.0, hi = -9.0;
        for (int i = 0; i < 12; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 12.0); float2 q = v.uv + float2(cos(a), sin(a)) * e * d * 3.2; float n = depth.sample(smooth, q, level(0)).r; float3 o = film.sample(smooth, q, level(lod + 0.5)).rgb - c; float g = exp(-60.0 * dot(o, o) - 1.6 * d * d) + 0.0004; z += n * g; w += g; lo = min(lo, n); hi = max(hi, n); }
        z /= w; float span = hi - lo; return float4(open(max(toReal(c), 0.0)), mix(z, lo + span * smoothstep(0.16, 0.56, (z - lo) / max(span, 0.0001)), smoothstep(0.06, 0.16, span))); }
    // One real lens, for everything a glance can see to be out of focus. Each place in the scene throws a disc of light as large as it is out of focus, and here all the discs that reach this place are added up. So a lamp becomes a disc with a clear edge
    // Where something stands in front of something else, the two go through the lens one by one. What is in front keeps its size and its edge grows thin, and through that edge shows what is behind it. Of that the film knows nothing, so it is taken from what can be seen beside it. Without this the light behind a person eats the person up
    // What a real lens does to a disc: towards the edges of the picture its barrel cuts it from two sides, so it narrows like a cat's eye
    float barrel(float2 o, float2 lean, float ll, float t) { return 1.0 - smoothstep(0.90, 1.08, t * t + ll + 2.0 * abs(dot(o, lean)) * t); }
    fragment float4 thick(V v [[stage_in]], constant Beam& b [[buffer(0)]], constant float& k [[buffer(1)]], texture2d<float> film [[texture(0)]]) {
        float W = float(film.get_width()), wide = W / float(film.get_height()), dot1 = 0.75 / W, f = b.focus, turn = 0.0047 * (1.0 + 0.055 * b.breath), past = spare(f), wake = 2.5 * 0.72 * smoothstep(-0.10, 0.42, f) * (1.0 - k); float4 own = film.sample(smooth, v.uv, level(0));
        #define disc(z) ((max(0.0, 2.5 * toe(f - (z)) - past) + wake * toe((z) - f)) * turn)
        float zp = own.a, rp = disc(zp), reach = max(rp, max(disc(1.0), disc(0.0))) * 1.3, lo = zp, hi = zp;
        if (reach * W > 0.7) { float l = max(0.0, log2(reach * W * 0.16)); for (int i = 0; i < 18; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 18.0) * reach; float z = film.sample(smooth, v.uv + float2(cos(a), sin(a) * wide) * d, level(l)).a; lo = min(lo, z); hi = max(hi, z); } }
        // Two things go through the lens one by one only where one stands clearly in front of the other. A window and its frame are at almost the same distance: there the light simply mixes, or the frame would stand as a second outline in the glow of the window
        float mid = 0.5 * (lo + hi), dl = disc(lo), dh = disc(hi), apart = smoothstep(0.12, 0.30, hi - lo); bool two = apart > 0.004, ahead = two && zp > mid; float Rf = two ? dh : 0.0, R = max(rp, max(dl, dh)); if (two && !ahead) R = mix(R, max(dl, 0.00001), apart);
        if (max(R, Rf) < 0.0010) return float4(0);
        float2 lean = (v.uv - 0.5) * float2(1.0, 1.0 / wide) * 0.62; float ll = dot(lean, lean);
        // What lies behind. Behind the focus the rim of a disc is brighter than its middle, in front of it softer. And as green meets a little earlier than red and blue, the rim is faintly green behind the focus and faintly magenta in front
        float px = R * W; int n = int(clamp(px * px * 2.0, 48.0, W > 800.0 ? 104.0 : 64.0)); if (two) n = n * 5 / 8;   // a small disc needs fewer samples than a large one to be just as full, and where two things share the lens each gets by with less
        float lod = max(0.0, log2(px * 1.7725 / sqrt(float(n))) - 0.1); float3 s = 0, m = 0;
        float lamp = 0.0; { float l = max(0.0, log2(max(R, Rf) * W * 0.8)), b = 0.0; for (int i = 0; i < 6; ++i) { float a = float(i) * 1.0471976; float3 c = film.sample(smooth, v.uv + float2(cos(a), sin(a) * wide) * max(R, Rf) * 1.1, level(l)).rgb; b += max(c.r, max(c.g, c.b)); } lamp = 1.0 - smoothstep(0.45, 2.2, b / 6.0); }
        if (R >= 0.0010) for (int i = 0; i < n; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / float(n)) * R; float2 o = float2(cos(a), sin(a)); float4 c = film.sample(smooth, v.uv + o * float2(1.0, wide) * d, level(lod));
            float only = two ? 1.0 - apart * smoothstep(mid - 0.03, mid + 0.03, c.a) : 1.0; if (only <= 0.0) continue; float A = max(0.0, 2.5 * toe(f - c.a) - past), B = wake * toe(c.a - f), rs = (A + B) * turn, re = max(ahead ? mix(rs, max(rs, R), apart) : rs, dot1), cov = saturate((re - d) / (0.05 * re + 0.7 * dot1) + 0.5); if (cov <= 0.0) continue;
            float t = d / re, near = (B - A) / max(A + B, 0.00001), w = only * cov * min(R * R / (re * re), 60.0) * barrel(o, lean, ll, t) * max(0.0, 1.0 - 0.9 * near * (t * t - 0.5));
            float rim = 0.5 * smoothstep(0.88, 0.97, t), g = 1.0 - rim * saturate(-near); float3 q = w * float3(g, 1.0 - rim * saturate(near), g); float4 e = weigh(c.rgb, lamp); s += e.rgb * q; m += e.a * q; }
        float3 col = m.g > 0.0001 ? s / m : close(own.rgb); float over = 0.0;
        if (two && Rf < 0.0010) over = ahead ? apart : 0.0;
        if (two && Rf >= 0.0010) {   // what stands in front, and how much of the lens it covers
            float py = Rf * W; int e = int(clamp(py * py * 2.0, 24.0, W > 800.0 ? 96.0 : 56.0)); float l = max(0.0, log2(py * 1.7725 / sqrt(float(e))) - 0.9), all = 0.0, sum = 0.0, pure = 0.0; float3 u = 0;
            for (int i = 0; i < e; ++i) { float a = float(i) * 2.39996323 + 1.1, d = sqrt((float(i) + 0.5) / float(e)) * Rf; float2 o = float2(cos(a), sin(a)); all += barrel(o, lean, ll, d / Rf); float4 c = film.sample(smooth, v.uv + o * float2(1.0, wide) * d, level(l));
                float only = smoothstep(mid - 0.03, mid + 0.03, c.a); if (only <= 0.0) continue; float re = max(disc(c.a), dot1), cov = saturate((re - d) / (0.05 * re + 0.7 * dot1) + 0.5), w = only * cov * min(Rf * Rf / (re * re), 60.0) * barrel(o, lean, ll, d / re); sum += w; w *= smoothstep(mid, mix(mid, hi, 0.7), c.a) + 0.002; float4 g = weigh(c.rgb, lamp); u += g.rgb * w; pure += g.a * w; }   // its colour is told only by what lies wholly on it, or the light beside it would come along
            over = saturate(sum / max(all, 0.001) * 1.02) * apart; if (m.g <= 0.0001 && ahead) over = 1.0; if (sum > 0.0001) col = mix(col, u / max(pure, 0.0000001), over); }   // laid over each other in the film's own light: with the strength lamps have in here, a plain bright sky would shine right through a person
        else if (over > 0.0) col = mix(col, close(own.rgb), over);
        return float4(col, max(smoothstep(0.0016, 0.0038, rp), over * smoothstep(0.0016, 0.0038, Rf))); }
    // Between the samples of a wide disc are gaps, and a lamp would show them as a honeycomb. A second, small disc as wide as those gaps closes them, and the edge stays clear
    fragment float4 fill(V v [[stage_in]], constant Beam& b [[buffer(0)]], constant float& k [[buffer(1)]], texture2d<float> film [[texture(0)]], texture2d<float> scene [[texture(1)]]) {
        float4 own = film.sample(smooth, v.uv, level(0)); float r = ring(scene.sample(smooth, v.uv, level(0)).a, b.focus, k) * (film.get_width() > 800 ? 0.150 : 0.185), wide = float(film.get_width()) / float(film.get_height()); if (r * float(film.get_width()) < 0.6) return float4(toSeen(own.rgb), own.a); float3 s = 0; float n = 0;
        for (int i = 0; i < 20; ++i) { float a = float(i) * 2.39996323 + 0.9, d = sqrt((float(i) + 0.5) / 20.0) * r; float4 c = film.sample(smooth, v.uv + float2(cos(a), sin(a) * wide) * d, level(0)); float w = saturate(1.0 - 2.0 * abs(c.a - own.a)) + 0.0001; float L = 1.0 + 2.0 * saturate(max(c.r, max(c.g, c.b))); s += max(c.rgb, 0.0) * w * L; n += w * L; }
        return float4(toSeen(s / n), own.a); }
    // Bright lamps glow a little inside the glass: most of it close by, a trace of it far out
    fragment float4 halo(V v [[stage_in]], texture2d<float> scene [[texture(0)]]) { float wide = float(scene.get_width()) / float(scene.get_height()), n = 0.0; float3 s = 0;
        for (int i = 0; i < 40; ++i) { float a = float(i) * 2.39996323, e = (float(i) + 0.5) / 40.0, w = exp(-3.2 * e); s += max(scene.sample(smooth, v.uv + float2(cos(a), sin(a) * wide) * 0.11 * e * e, level(mix(2.0, 5.0, e))).rgb - 0.9, 0.0) * w; n += w; }
        s /= n; return float4(s / (1.0 + 0.35 * max(s.r, max(s.g, s.b))), 1); }
    fragment float4 blend(V v [[stage_in]], constant float& p [[buffer(0)]], texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]]) { return float4(mix(a.sample(smooth, v.uv, level(0)).rgb, b.sample(smooth, v.uv, level(0)).rgb, p), 1); }
    fragment float4 real(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { return float4(toReal(t.sample(smooth, v.uv, level(max(0.0, log2(float(t.get_width()) / 1600.0)))).rgb), 1); }
    fragment float4 seen(V v [[stage_in]], constant float2& f [[buffer(0)]], texture2d<float> soft [[texture(0)]], texture2d<float> own [[texture(1)]], texture2d<float> depth [[texture(2)]]) {
        float off = abs(1.0 - depth.sample(smooth, v.uv, level(0)).r), wide = float(own.get_width()) / float(own.get_height());
        // From something in front to what lies behind it the distance passes through the focus. That is no place in focus: only where everything around it is sharp too is it taken from the film, or a thin line of it would stand around every figure
        float2 e = 1.0 / float2(depth.get_width(), depth.get_height()); for (int i = 0; i < 10; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 10.0) * 3.0; off = max(off, abs(1.0 - depth.sample(smooth, v.uv + float2(cos(a), sin(a)) * e * d, level(0)).r)); }
        for (int i = 0; i < 12; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 12.0); off = max(off, depth.sample(smooth, v.uv + float2(cos(a), sin(a) * wide) * d * 0.0085, level(0)).r - 1.0 - d); }   // the soft edge of something in front lies over what is sharp behind it
        return float4(mix(own.sample(smooth, v.uv, level(0)).rgb, toSeen(soft.sample(smooth, v.uv, level(0)).rgb), smoothstep(0.0, 0.15, off)), 1); }
    // The deep blur ends where a figure begins, and that border is a staircase. Up to there Apple's lens draws the outline, clean and round, so ours comes in a little way off it and nobody sees where
    float4 rim(texture2d<float> t, float2 uv) { float4 c = t.sample(smooth, uv, level(0)); float wide = float(t.get_width()) / float(t.get_height()), sum = 0.0, top = c.a;
        for (int i = 0; i < 16; ++i) { float a = float(i) * 2.39996323, d = sqrt((float(i) + 0.5) / 16.0) * 0.0042, x = t.sample(smooth, uv + float2(cos(a), sin(a) * wide) * d, level(0)).a; sum += x; top = max(top, x); }
        c.a = top < 0.002 ? 0.0 : min(c.a, smoothstep(0.55, 0.98, sum / (16.0 * top))); return c; }
    fragment float4 scene(V v [[stage_in]], constant Beam& b [[buffer(0)]], texture2d<float> filmA [[texture(0)]], texture2d<float> filmB [[texture(1)]], texture2d<float> orderA [[texture(2)]], texture2d<float> orderB [[texture(3)]], texture2d<float> depthA [[texture(4)]], texture2d<float> depthB [[texture(5)]], texture2d<float> ownA [[texture(6)]], texture2d<float> ownB [[texture(7)]], texture2d<float> softA [[texture(8)]], texture2d<float> softB [[texture(9)]], texture2d<float> thickA [[texture(10)]], texture2d<float> thickB [[texture(11)]], texture2d<float> haloA [[texture(12)]], texture2d<float> haloB [[texture(13)]]) {
        // Two films can have two shapes. Each scene keeps its own, so neither is ever stretched into the other's
        bool other = b.frameB.z > 0.0; float4 place2 = other ? b.frameB : b.frame; float2 q = (v.uv * b.size - b.frame.xy) / b.frame.zw, p2 = (v.uv * b.size - place2.xy) / place2.zw;
        float inA = any(q < 0.0) || any(q > 1.0) ? 0.0 : 1.0, inB = any(p2 < 0.0) || any(p2 > 1.0) ? 0.0 : 1.0; if (inA + inB < 0.5) return float4(0);
        float2 uv = nearer(float2(q.x, mix(b.crop, 1.0 - b.crop, q.y)), b.focus), ub = nearer(float2(p2.x, mix(b.cropB, 1.0 - b.cropB, p2.y)), b.focus); float n = hash(v.at.xy), turn = n * 6.2831853, cover = 0.0; float3 col = 0;
        float suit = mix(1.3, 0.65, smoothstep(0.02, 0.45, b.mean)); float2 hi = float2(b.high0, b.high1);   // Dark scenes need more sheen to show it, bright ones less
        // Both scenes arrive here as the lens sees them. The change between them has no shape of its own: while both are there, everything is so far out of focus that neither can be told from the other
        float2 fa = softA.sample(smooth, uv, level(0)).rg, fb = softB.sample(smooth, ub, level(0)).rg; float za = fa.x, zb = fb.x; uv = held(uv, za, b); ub = held(ub, zb, b); float had = step(0.5, b.had);
        // The new scene comes in through the depth: it is there first where the old one is farthest away and reaches what is nearest last, like the blur before it. The distance is taken so soft that no outline is left in it, and light leans on it: what glows in the new scene is there a little earlier
        float turned = b.here;
        if (turned > 0.0005 && turned < 0.9995) {
            float place = had > 0.5 ? mix(mix(fa.y, fa.x, 0.75), mix(fb.y, fb.x, 0.75), 0.25) : mix(fb.y, fb.x, 0.75);
            turned = out(saturate(place * 0.88 + 0.12 * (1.0 - smoothstep(0.12, 0.80, light(filmB, ub, b.aspect)))), b.here, 0.40);
        }
        if (had > 0.5 && turned < 0.995) {
            float gone = defocus(za, b.focus, 0.0);
            float4 t = b.lensA > 0.5 ? rim(thickA, uv) : thickA.sample(smooth, uv, level(0));
            col = mix(filmA.sample(smooth, uv, level(0)).rgb, t.rgb, t.a) * inA;
            cover = max(smoothstep(0.0, 0.02, gone), min(1.0, b.glow * 3.0));
        }
        if (turned > 0.001) {
            float4 t = b.lensB > 0.5 ? rim(thickB, ub) : thickB.sample(smooth, ub, level(0));
            float3 c = mix(filmB.sample(smooth, ub, level(0)).rgb, t.rgb, t.a) * inB;
            if (cover > 0.001) {
                // Use the lens's already diffuse light. A bounded bias preserves
                // the endpoints and avoids sampling two full blur kernels per pixel.
                float meanB = bright(filmB.sample(smooth, float2(0.5), level(12.0)).rgb);
                float lead = 0.55 * (lit(bright(c), meanB) - 0.5) + 0.16 * (fb.y - 0.5);
                float g = turned + lead * turned * (1.0 - turned);
                col = mix(mix(col, c, g), toSeen(mix(toReal(col), toReal(c), g)), 0.12);
            } else { col = c; }
            cover = max(cover, turned);
        }
        float3 shine = mix(haloA.sample(smooth, uv, level(0)).rgb * had, haloB.sample(smooth, ub, level(0)).rgb, turned) * 0.034 * loose(b.focus); if (max(shine.r, max(shine.g, shine.b)) > 0.0002) { float3 r = toReal(col); col = toSeen(r + shine * (1.0 - saturate(r))); }
        // Only what has light in it shines, in the scene's own colour. On an HDR picture, real highlights glint above white as it passes
        // It catches on what is brighter than its surroundings, hair, cloth, wet leaves, the way real light glides over things, and the rest gives back a little of it, so the picture as a whole stays as bright as the film
        float y = bright(col);
        // Things answer by their own brightness, measured against the scene they are in: what is bright there catches the lamp, what is dark lets it pass and stays dark. So the light plays along what is already there and never lies over it
        float2 l = mix(lamp(softA, uv, b.pass, b.aspect, b.sway), lamp(softB, ub, b.pass, b.aspect, b.sway), turned) * b.glow; float own = lit(y, b.mean), s = l.x * smoothstep(0.40, 0.80, own), gain = 0.38 * suit;
        // The lamp is an exposure, counted in stops of real light, as in a camera: it opens where the lamp is and closes a little everywhere else, so the light stands out without having to be strong
        float3 light = toReal(col); float top = max(light.r, max(light.g, light.b));
        float stops = s * (5.0 * gain + 0.16 * log2(clamp((y + 0.04) / (b.mean + 0.04), 0.3, 3.0))) - 0.42 * b.glow * (1.0 - s);   // contrast follows the lamp too. It is taken from the picture's own brightness and never from what stands beside it, because that would draw outlines
        if (stops <= 0.0 || top < 0.0001) light *= exp2(stops);
        else {   // the roll-off of film: every place only uses a part of the room it still has up to white, or above it where the screen can. So nothing clips, what is brightest keeps its drawing, and all three colours rise together
            float white = max(1.0 + 0.8 * b.room, top), room = 0.62 * (white - top) + 0.0001, rise = room * (1.0 - exp(-top * (exp2(stops) - 1.0) / room));
            light *= 1.0 + rise / top * mix(float3(1.0), b.tint.rgb / max(b.tint.r, max(b.tint.g, b.tint.b)), 0.5);
        }
        col = toSeen(light);
        col = toSeen(toReal(col) + l.y * 0.012 * saturate(1.15 - max(col.r, max(col.g, col.b))) * smoothstep(0.25, 0.70, own) * min(1.0, 0.25 + 2.0 * b.mean) * b.tint.rgb);   // the lit air
        col *= 1.0 + 0.012 * b.breath;   // the waiting blur breathes
        // The grain of the film lies on the film and not in front of the lens. So it stays sharp however soft the picture is, and that is how the eye tells a camera from a blurred picture
        float deep = smoothstep(0.05, 1.6, mix(defocus(za, b.focus, 0.0) * had, defocus(zb, b.focus, 1.0), turned)); float2 g = floor(v.at.xy / 1.6) + fmod(floor(b.time * 24.0), 97.0) * float2(3.7, 1.7);
        col += (speck(g) + speck(g + 71.3) - 1.0) * 0.020 * deep * sqrt(saturate(bright(col)) + 0.02);
        cover *= 1.0 - smoothstep(0.0, 1.0, b.dawn);
        cover *= b.veil;
        // With the film's own frame at hand, the two are mixed here and the result is never see-through: macOS would mix them slightly too dark
        if (b.whole > 0.5 && cover < 0.999) { float3 film = b.whole > 1.5 ? ownB.sample(smooth, ub, level(0)).rgb * inB : ownA.sample(smooth, uv, level(0)).rgb * inA; col = mix(film, col, cover); cover = 1.0; }
        return float4((col + (n - 0.5) / 700.0 * step(0.002, bright(col))) * cover, cover);
    }
    """
}
