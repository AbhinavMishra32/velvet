import CoreImage
import Metal
import MetalKit
import SwiftUI

/// The light of a conversation. It has no colours of its own: they are taken out of the films. This keeps their frames, says what the lens does, and knows the colours for glass, words and edges.
@MainActor final class Lantern: ObservableObject {
    static let shared = Lantern(); typealias RGB = SIMD3<Float>; typealias Slide = Reverie.Slide
    @Published private(set) var mood = Reverie.Mode.idle
    @Published private(set) var hues = [Color(red: 1, green: 0.62, blue: 0.4), Color(red: 0.95, green: 0.4, blue: 0.5), Color(red: 0.62, green: 0.45, blue: 1), Color(red: 0.4, green: 0.65, blue: 1)]   // the four strongest colours right now
    private var begun = false, known: [String: Slide] = [:], order: [String] = [], loop: Task<Void, Never>?, asked = 0, resting: String?
    private let lens = Reverie.shared

    // MARK: what it does
    /// What the lens sees before anybody has asked for anything: films that are light first of all, chosen by eye. Another one stands at the beginning every time.
    private static let opening = ["tt0780504", "tt0118694", "tt0112913", "tt0335266", "tt8613070", "tt3783958", "tt1191111", "tt1877830", "tt1974419", "tt8185182", "tt0078788", "tt5580390", "tt8579674", "tt1856101"].shuffled()
    func begin() { guard !begun else { return }; begun = true; stock(); if mood == .idle { wander(5) } }
    private func stock() { guard lens.seated < 6 else { return }; Task { for id in Self.opening { if let s = await slide(id, "https://images.metahub.space/background/medium/\(id)/img", own: true) { lens.offer(s) } } } }
    func idle() { resting = nil; asked += 1; set(.idle); stock(); wander(5) }
    func fly() { resting = nil; asked += 1; set(.flying); stock(); wander(1.3) }
    /// These films are being looked at right now: they come into the lens next.
    func look(_ l: [Title]) { guard mood == .flying else { return }; lens.push(); let mine = asked; for t in l.filter({ !($0.poster ?? $0.view ?? "").isEmpty }).shuffled().prefix(10) { Task { if let s = await slide(t), asked == mine, mood == .flying { lens.offer(s) } } } }
    /// It begins to speak: the picture melts away for its words.
    func speak() { if mood == .flying { loop?.cancel(); set(.landed); glow() } }
    /// It has to look again after all.
    func search() { if mood == .landed { set(.flying); wander(1.3) } }
    /// It has chosen. The picture melts, and the light becomes the light of this film.
    func land(_ t: Title?, _ count: Int = 0, quiet: Bool = false) { loop?.cancel(); asked += 1; let mine = asked; set(.landed); guard let t else { glow(); return }; resting = t.id
        Task { let s = await slide(t); guard asked == mine else { return }; if let s { turn(to: s) } else { glow() } } }
    /// Nothing came of it: the lens stops, the light stays as it is.
    func calm(_ wrong: Bool = false) { loop?.cancel(); asked += 1; set(.landed); glow() }
    private func glow() { if let s = lens.front { turn(to: s) } }
    /// The light of one film, for as long as you look at it.
    func shine(_ t: Title) { guard resting != t.id else { return }; resting = t.id; Task { if let s = await slide(t), resting == t.id, mood != .flying { turn(to: s) } } }

    private func set(_ m: Reverie.Mode) { lens.set(m); if mood != m { withAnimation(.easeInOut(duration: 0.8)) { mood = m } } }
    private func tint(_ s: Slide) { let h = Self.strong(s.cells); withAnimation(.easeInOut(duration: 1.1)) { hues = h } }
    private func turn(to s: Slide) { lens.shine(s); tint(s) }
    /// Glass and words take the colours of whatever is in the lens.
    private func wander(_ gap: Double) { loop?.cancel(); loop = Task { while !Task.isCancelled { if let s = lens.front { tint(s); try? await Task.sleep(for: .seconds(gap)) } else { try? await Task.sleep(for: .milliseconds(120)) } } } }

    // MARK: a film as light
    private func slide(_ t: Title) async -> Slide? { guard let u = [t.background, t.poster].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }; return await slide(t.id, u) }
    private func slide(_ id: String, _ url: String, own: Bool = false) async -> Slide? {
        if let s = known[id] { return s }; guard let i = await Images.shared.load(url, 700), let s = await Task.detached(priority: .userInitiated, operation: { Self.develop(id, i, own) }).value else { return nil }
        known[id] = s; order.append(id); while order.count > 34 { known[order.removeFirst()] = nil }; return s
    }
    private nonisolated static let line = Reverie.device?.makeCommandQueue()
    private nonisolated static func develop(_ id: String, _ i: CGImage, _ own: Bool) -> Slide? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.noneSkipLast.rawValue, cols = Reverie.cols, rows = Reverie.rows
        // The frame as light. Real light has no white: a lamp is many times brighter than the paper beside it, and only the picture cuts it off there. It gets that strength back here, so that it can open into a disc
        let w = 448, h = max(64, min(672, Int((448 * Double(i.height) / Double(i.width)).rounded()))); guard let device = Reverie.device else { return nil }; var raw = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &raw, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return nil }; c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let real = (0..<256).map { n -> Float in let v = Float(n) / 255; return v < 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }; var beam = [Float16](repeating: 1, count: w * h * 4), sum: Float = 0
        raw.withUnsafeBufferPointer { raw in beam.withUnsafeMutableBufferPointer { beam in for k in 0..<w * h { let r = raw[k * 4], g = raw[k * 4 + 1], b = raw[k * 4 + 2], hi = max(r, g, b), lr = real[Int(r)], lg = real[Int(g)], lb = real[Int(b)], o = 1 / (1 - 0.94 * real[Int(hi)])
            beam[k * 4] = Float16(lr * o); beam[k * 4 + 1] = Float16(lg * o); beam[k * 4 + 2] = Float16(lb * o); sum += 0.2126 * lr + 0.7152 * lg + 0.0722 * lb } } }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: true); d.usage = .shaderRead; guard let view = device.makeTexture(descriptor: d) else { return nil }; view.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: beam, bytesPerRow: w * 8)
        if let b = line?.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: view); e.endEncoding(); b.commit(); b.waitUntilCompleted() }
        let all1 = Float(w * h)
        // The colours, each from its own part of the frame. What is colourful counts for more than what is grey
        let W = cols * 8, H = rows * 10; var px = [UInt8](repeating: 0, count: W * H * 4); guard let m = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: info) else { return nil }; m.interpolationQuality = .high; m.draw(i, in: CGRect(x: 0, y: 0, width: W, height: H))
        var out = [RGB](), whole = RGB(), all: Float = 0, plain: Float = 0; let lum = RGB(0.2126, 0.7152, 0.0722)
        for r in 0..<rows { for q in 0..<cols { var sum = RGB(), part: Float = 0
            for y in 0..<10 { for x in 0..<8 { let k = ((r * 10 + y) * W + q * 8 + x) * 4, v = RGB(Float(px[k]), Float(px[k + 1]), Float(px[k + 2])) / 255, p = v * v, hi = p.max(), s = hi > 0 ? (hi - p.min()) / hi : 0, w = 0.02 + s * s * hi; sum += p * w; part += w; plain += (p * lum).sum() } }
            out.append(sum / part); whole += sum; all += part } }
        // The film's one light is its strongest colour, not the mean of all of them: a mean is always grey
        var votes = [Float](repeating: 0, count: 24), sums = [RGB](repeating: RGB(), count: 24)
        for k in stride(from: 0, to: px.count, by: 4) { let v = RGB(Float(px[k]), Float(px[k + 1]), Float(px[k + 2])) / 255, hi = v.max(), d = hi - v.min(); guard hi > 0.12, d > 0.06 else { continue }
            let h: Float = hi == v.x ? (v.y - v.z) / d : hi == v.y ? 2 + (v.z - v.x) / d : 4 + (v.x - v.y) / d, q = Int(((h + 6) / 6).truncatingRemainder(dividingBy: 1) * 24) % 24, s = d / hi, w = s * s * hi; votes[q] += w; sums[q] += v * v * w }
        let best = votes.indices.max { a, b in votes[a] + 0.6 * (votes[(a + 1) % 24] + votes[(a + 23) % 24]) < votes[b] + 0.6 * (votes[(b + 1) % 24] + votes[(b + 23) % 24]) }!, colourful = votes.reduce(0, +) / Float(W * H) > 0.035
        let tone = Reverie.glowing(colourful ? sums[best] / max(1e-5, votes[best]) : whole / all), mean = out.map { ($0 * lum).sum() }.reduce(0, +) / Float(out.count), cells = out.map { p -> RGB in Reverie.glowing(p, min(1.35, max(0.4, ((p * lum).sum() / max(0.002, mean)).squareRoot()))) }
        let hi = tone.max(), lo = tone.min(), span = max(1e-4, hi - lo), hue: Float = hi == tone.x ? (tone.y - tone.z) / span / 6 : hi == tone.y ? (2 + (tone.z - tone.x) / span) / 6 : (4 + (tone.x - tone.y) / span) / 6
        return Slide(id, cells, tone, hue < 0 ? hue + 1 : hue, 1 - min(1, plain / Float(W * H) * 3.2), own, sum / all1, view)
    }
    /// Four colours that differ from one another, bright enough for an edge or a word.
    private nonisolated static func strong(_ c: [RGB]) -> [Color] {
        let l = c.map { p -> RGB in let q = p / max(0.001, p.max()); return RGB(q.x.squareRoot(), q.y.squareRoot(), q.z.squareRoot()) }; func score(_ p: RGB) -> Float { p.max() - p.min() }
        func far(_ a: RGB, _ b: RGB) -> Float { let d = a - b; return (d * d).sum().squareRoot() }
        var take: [RGB] = []; for p in l.sorted(by: { score($0) > score($1) }) where take.count < 4 && take.allSatisfy({ far($0, p) > 0.2 }) { take.append(p) }
        let n = take.count; while take.count < 4 { take.append(take[take.count % n] * 0.55 + RGB(repeating: 0.45)) }
        return take.map { let v = $0 * 0.82 + RGB(repeating: 0.16); return Color(.sRGB, red: Double(v.x), green: Double(v.y), blue: Double(v.z)) }
    }
}

/// Words that arrive one after another, unhurried, each of them out of the light: soft and in the colour of the film first, then white and still.
struct Speak: TextRenderer {
    var shown: Double, tint: Color, starts: [Double] = []; static let soft = 24.0, pace = 22.0   // letters: how long a word takes to become clear, and how many come in a second
    /// Where the word of each letter begins, so that a word comes as one.
    static func words(_ t: String) -> [Double] { var o: [Double] = [], at = 0.0; for (i, c) in t.enumerated() { if c.isWhitespace { at = Double(i + 1); o.append(Double(i)) } else { o.append(at) } }; return o }
    /// When everything will have been said.
    @MainActor static var done = Date.distantPast
    @MainActor static func finish() async { try? await Task.sleep(for: .milliseconds(250)); while done > Date(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) } }
    var animatableData: Double { get { shown } set { shown = newValue } }
    var displayPadding: EdgeInsets { EdgeInsets(top: 16, leading: 0, bottom: 16, trailing: 0) }   // room at the sides would make iOS break the lines in other places than it measured
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0.0
        for line in layout { for run in line { for s in run {
            let p = min(1, max(0, (shown - (Int(i) < starts.count ? starts[Int(i)] : i)) / Self.soft)); i += 1; if p >= 1 { ctx.draw(s); continue }; guard p > 0 else { continue }
            let e = 1 - (1 - p) * (1 - p), box = s.typographicBounds.rect; var g = ctx; g.translateBy(x: 0, y: (1 - e) * box.height * 0.22)
            g.opacity = e; g.addFilter(.blur(radius: (1 - e) * box.height * 0.3)); var glow = g; glow.addFilter(.colorMultiply(tint)); glow.addFilter(.blur(radius: 5)); glow.blendMode = .plusLighter; glow.opacity = sin(p * .pi); glow.draw(s); g.draw(s)
        } } }
    }
}
/// Something it says. While it is still being written, the voice follows at its own pace.
struct Uttered: View {
    let text: String, live: Bool, font: Font; @StateObject private var o = Own(); @ObservedObject private var lamp = Lantern.shared
    /// It has a clock of its own. What is written arrives in bursts, and what is said must not.
    final class Own: ObservableObject { @Published var runs = false; var from = 0.0, to = 0.0, since = Date(), rest: Task<Void, Never>?
        func at(_ d: Date) -> Double { min(to, from + max(0, d.timeIntervalSince(since)) * Speak.pace) }
        @MainActor func say(_ n: Int) { let now = Date(), end = Double(n) + Speak.soft; from = end < to ? min(end, at(now)) : at(now); to = end; since = now; let left = max(0, (to - from) / Speak.pace); Speak.done = Motion.calm ? now : now.addingTimeInterval(left); if !runs { runs = true }; rest?.cancel(); rest = Task { try? await Task.sleep(for: .seconds(left + 0.1)); if !Task.isCancelled { runs = false } } } }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live || !o.runs || Motion.calm)) { x in
            Text(text).font(font).textRenderer(Speak(shown: live && !Motion.calm ? o.at(o.runs ? x.date : Date()) : 1e6, tint: lamp.hues[0], starts: live ? Speak.words(text) : [])).transaction { $0.animation = nil }.fixedSize(horizontal: false, vertical: true) }
            .onChange(of: text, initial: true) { _, t in if live { o.say(t.count) } }
    }
}
/// What it is doing right now. The colours of the films run through the words.
struct Doing: View {
    let text: String, looked: Int, font: Font, small: Font; @ObservedObject private var lamp = Lantern.shared
    var body: some View { VStack(spacing: 10) {
        ZStack { Text(text).font(font).id(text).transition(.focus) }.foregroundStyle(.white).overlay {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: Motion.calm)) { x in let t = x.date.timeIntervalSinceReferenceDate / 2.4, p = t - t.rounded(.down), c = lamp.hues
                LinearGradient(stops: [.init(color: c[0].opacity(0), location: 0), .init(color: c[0], location: 0.3), .init(color: c[1], location: 0.5), .init(color: c[2], location: 0.7), .init(color: c[2].opacity(0), location: 1)], startPoint: UnitPoint(x: p * 2.2 - 1.1, y: 0.5), endPoint: UnitPoint(x: p * 2.2, y: 0.5)) }.mask { ZStack { Text(text).font(font).id(text).transition(.focus) } }.allowsHitTesting(false) }.multilineTextAlignment(.center)
        if looked > 0 { Text("\(looked) films looked at").font(small).monospacedDigit().foregroundStyle(.white.opacity(0.62)).contentTransition(.numericText(value: Double(looked))).transition(.focus) } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently) }
}
/// The rim of the field you write in. While it thinks, the colours of the films run around it.
struct Rim: View {
    let round: CGFloat, on: Bool; @ObservedObject private var lamp = Lantern.shared
    var body: some View { let shape = RoundedRectangle(cornerRadius: round, style: .continuous)
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !on || Motion.calm)) { x in let t = x.date.timeIntervalSinceReferenceDate / 2.6, c = lamp.hues
            shape.strokeBorder(AngularGradient(stops: [.init(color: c[0].opacity(0), location: 0), .init(color: c[0], location: 0.18), .init(color: c[1], location: 0.32), .init(color: .white, location: 0.4), .init(color: c[2].opacity(0), location: 0.46), .init(color: c[2].opacity(0), location: 1)], center: .center, angle: .degrees((t - t.rounded(.down)) * 360)), lineWidth: 1.5) }.opacity(on ? 1 : 0).animation(.easeInOut(duration: 0.6), value: on).allowsHitTesting(false).accessibilityHidden(true) }
}
