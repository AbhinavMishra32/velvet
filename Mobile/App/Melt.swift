import SwiftUI
import AVFoundation

/// The foot of a large picture. The picture goes soft until only its colours are left, and those sink into black. While a trailer runs, its colours are the ones you see, and they move with it.
struct Melt: View { let url: String?, size: CGSize; var player: AVQueuePlayer?; var on = true
    @Own private var hues: [Color] = Self.dark; private static let dark = [Color](repeating: .black, count: 12); private static var kept: [String: [Color]] = [:]
    private static let grid = (0..<12).map { SIMD2<Float>(Float($0 % 4) / 3, Float($0 / 4) / 2) }
    /// Where the picture ends: whole for most of the screen, half gone at seven tenths of it, and away before the foot.
    static func sharp(_ h: CGFloat, _ much: CGFloat = 1) -> some View { VStack(spacing: 0) { Color.black; Look.ease(from: .bottom, to: .top).frame(height: h * 0.34 * much); Color.clear.frame(height: h * 0.05 * much) } }
    /// Over the picture, moving or not: it loses its focus little by little on the way down, long before it fades.
    @ViewBuilder static func soften(_ h: CGFloat, _ on: Bool = true) -> some View { if on, ProcessInfo.processInfo.thermalState.rawValue < 2, !UIAccessibility.isReduceTransparencyEnabled { ZStack(alignment: .bottom) { Rectangle().fill(.ultraThinMaterial).opacity(0.55).mask(alignment: .bottom) { Look.ease().frame(height: h * 0.52) }; Rectangle().fill(.ultraThinMaterial).mask(alignment: .bottom) { Look.ease().frame(height: h * 0.36) } }.environment(\.colorScheme, .dark).allowsHitTesting(false).accessibilityHidden(true) } }
    var body: some View {
        VStack(spacing: 0) { Color.clear; MeshGradient(width: 4, height: 3, points: Self.grid, colors: hues, smoothsColors: true).frame(height: size.height * 0.66).mask { VStack(spacing: 0) { Color.black; Look.ease(from: .bottom, to: .top).frame(height: size.height * 0.32) } } }
            .frame(width: size.width, height: size.height).background(.black).allowsHitTesting(false).accessibilityHidden(true)
            .task(id: "\(url ?? "")\(player != nil && on)") { await run() }
    }
    private var part: Double { min(1, size.width / max(1, size.height * 16 / 9)) }
    private func run() async {
        guard let url else { return }; let part = part
        if player == nil || hues == Self.dark { if let k = Self.kept[url] { show(k, 0.6) } else if let i = await Images.shared.load(url, 700), let c = await Task.detached(priority: .utility, operation: { Self.read(i, part, Relief.place(url) ?? 0.5) }).value, !Task.isCancelled { Self.kept[url] = c; show(c, 0.5) } }
        guard on, let player, !Motion.calm else { return }
        let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 36]); weak var held: AVPlayerItem?; defer { held?.remove(o) }
        var shown: [Color] = []   // while the film is on nothing is read, and the poster's colours never come in between
        while !Task.isCancelled { if let i = player.currentItem, i !== held { held?.remove(o); i.add(o); held = i }
            if player.rate > 0, let b = o.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil), let c = Self.read(b, part) { let far = Self.far(c, shown); if far > 0.09 { shown = c; show(c, 0.35) } else if far > 0.012 { shown = c; show(c, 0.9) } }   // at a cut it is there almost at once, within a scene it drifts
            try? await Task.sleep(for: .milliseconds(200)) }
    }
    /// The largest difference between two sets of colours, 0 to 1.
    private static func far(_ a: [Color], _ b: [Color]) -> Double { guard a.count == b.count else { return 1 }; let e = EnvironmentValues(); return zip(a, b).map { let x = $0.resolve(in: e), y = $1.resolve(in: e); return Double(max(abs(x.red - y.red), abs(x.green - y.green), abs(x.blue - y.blue))) }.max() ?? 0 }
    private func show(_ c: [Color], _ s: Double) { withAnimation(.easeInOut(duration: s)) { hues = c } }

    private nonisolated static func read(_ i: CGImage, _ part: Double, _ x: Double) -> [Color]? { let w = 64, h = 36; var p = [UInt8](repeating: 0, count: w * h * 4)
        return p.withUnsafeMutableBytes { m -> [Color]? in guard let c = CGContext(data: m.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return hues(m.baseAddress!.assumingMemoryBound(to: UInt8.self), w, h, w * 4, part, x) } }
    private static func read(_ b: CVPixelBuffer, _ part: Double) -> [Color]? { CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }; guard let a = CVPixelBufferGetBaseAddress(b) else { return nil }
        return hues(a.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b), CVPixelBufferGetBytesPerRow(b), part, 0.5) }
    /// Twelve colours out of the lower half of what is to be seen, four across. Bars recorded into a trailer don't count, and nothing gets so bright that white words suffer.
    private nonisolated static func hues(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ row: Int, _ part: Double, _ x: Double) -> [Color] {
        let wide = max(4, Double(w) * part), left = min(max(0, Double(w) * x - wide / 2), Double(w) - wide), top = Double(h) * 0.42, tall = Double(h) * 0.42
        return (0..<12).map { n in let x0 = Int(left + wide * Double(n % 4) / 4), x1 = max(x0 + 1, Int(left + wide * Double(n % 4 + 1) / 4)), y0 = Int(top + tall * Double(n / 4) / 3), y1 = max(y0 + 1, Int(top + tall * Double(n / 4 + 1) / 3)); var s = SIMD3<Double>(), c = 0.0
            for y in y0..<min(h, y1) { for x in x0..<min(w, x1) { let q = y * row + x * 4; s += SIMD3(Double(p[q + 2]), Double(p[q + 1]), Double(p[q])) / 255; c += 1 } }
            s /= max(1, c); let l = s.x * 0.3 + s.y * 0.59 + s.z * 0.11; s = simd_clamp(SIMD3(repeating: l) + (s - l) * 1.25, SIMD3(repeating: 0), SIMD3(repeating: 1)); s *= min(0.9, 0.34 / max(0.01, l)); return Color(.sRGB, red: s.x, green: s.y, blue: s.z) } }
}
