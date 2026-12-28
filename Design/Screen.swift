import AppKit
// Draws the coloured layer of Velvet's icon: the panorama screen, silver above, Velvet's colours gathered at its lower edge. The glass, rim light and shadow come from macOS (Design/Velvet.icon).
//   swiftc -O Design/Screen.swift -o screen && ./screen <color|mono> out.png   (or Design/icon.sh, which does everything)
typealias V = SIMD3<Double>
func lin(_ c: V) -> V { V(pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2)) }   // colours are mixed as light, so that none turns grey on the way to the next
func unlin(_ c: V) -> V { V(pow(c.x, 1 / 2.2), pow(c.y, 1 / 2.2), pow(c.z, 1 / 2.2)) }
let N = 2048, kind = CommandLine.arguments[1], W = 0.735
func bow(_ x: Double) -> Double { 0.372 + 0.215 * x * x }
func raw(_ x: Double, _ y: Double) -> Double { pow(pow(abs(x) / W, 15) + pow(abs(y) / bow(x), 13), 1 / 14.0) - 1 }
let violet = V(0.43, 0.24, 0.96), blue = V(0.22, 0.42, 1), rose = V(0.95, 0.20, 0.50), amber = V(1, 0.62, 0.24)
let pools: [(Double, Double, Double, Double, V, Double)] = [(-0.80, -0.20, 0.34, 0.46, violet, 0.95), (-0.28, -0.52, 0.40, 0.36, rose, 0.92), (0.26, -0.50, 0.38, 0.34, amber, 0.95), (0.82, -0.18, 0.30, 0.48, blue, 0.92)]   // x, y, width, height, colour, strength
var px = [UInt8](repeating: 0, count: N * N * 4)
px.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b
    DispatchQueue.concurrentPerform(iterations: N) { j in var g = SplitMix(UInt64(j) + 1)
        for i in 0..<N { let x = (Double(i) + 0.5) / Double(N) * 2 - 1, y = 1 - (Double(j) + 0.5) / Double(N) * 2, e = 0.001
            let gx = (raw(x + e, y) - raw(x - e, y)) / (2 * e), gy = (raw(x, y + e) - raw(x, y - e)) / (2 * e), d = raw(x, y) / max(hypot(gx, gy), 0.9), a = min(max(0.5 - d * Double(N) / 2, 0), 1); if a == 0 { continue }
            let v = min(max(y / bow(x), -1), 1); var c = lin(V(0.915, 0.915, 0.93) * (0.95 + 0.05 * v))
            for p in pools { let m = p.5 * exp(-pow((x - p.0) / p.2, 2) - pow((y - p.1) / p.3, 2)); c = c * (1 - m) + lin(p.4) * m }
            c = unlin(c); if kind == "mono" { c = V(repeating: 0.55 + 0.40 * min((v + 1) / 1.5, 1)) }
            let n = Double(g.next() >> 11) / Double(1 << 53), o = (j * N + i) * 4   // a little noise, so the colours show no steps
            for k in 0..<3 { b[o + k] = UInt8(min(max(c[k] * 255 + n, 0), 255) * a) }; b[o + 3] = UInt8(a * 255) } } }
struct SplitMix { var s: UInt64; init(_ s: UInt64) { self.s = s &* 0x9E3779B97F4A7C15 }; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
let image = CGContext(data: &px, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
