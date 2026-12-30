import AVFoundation
import Accelerate
import SoundAnalysis
import Vision
#if canImport(MusicUnderstanding)
import MusicUnderstanding
#endif

/// The editor. It watches a trailer and listens to it, and makes one new piece out of three stretches of it: the first moment that hits, a calm one that leaves room for words, and the climb to the loudest moment right before everything goes quiet. Every join lies where the lens is far out of focus.
/// The sound is never cut: it is one stretch of the trailer that runs up to the place where its own music lands. Exactly there the name of the film appears, and the film goes on behind it.
enum Splice {
    /// The new piece. All times are its own. `hit`: the picture is there. `title`: its name. Until `end` it stays. `far`: when the film is out of focus, `dark`: when there is no picture; each as beginning, there, leaving, gone. `hits`: where it lands.
    struct Cut: @unchecked Sendable { let id: String, video: AVComposition, dissolve: AVVideoComposition, sound: URL, hit: Double, title: Double, end: Double, bridge: Double, aside: [(SIMD4<Double>, Director.Stand)], far: [SIMD4<Double>], dark: [SIMD4<Double>], hits: [Double], push: [ClosedRange<Double>], lines: [Line], clear: [ClosedRange<Double>], shape: CGFloat, still: CGImage?, beats: [Double], root: Float?, minor: Bool, bpm: Double?, out: [Double], slip: Double, theme: URL?, notes: String; var trim = SIMD2<Double>(0.006, 0.018), flat: URL? = nil, wave: [Float] = [], marks: [Scope.Mark] = [], spans: [Scope.Span] = [], middle = false, story = "", trouble: [String] = [], board: [(Double, Double)] = [], torn: [(from: Double, to: Double, with: Score.Carry)] = [], frames: [Double] = []   // torn: moments whose sound begins like a mistake, and what would help. frames: which pictures it is made of; two pieces with the same ones differ only in their sound. middle: the name stands in the middle. board: what is seen when, in the piece and in the trailer
        /// Something to read. `on`: every word comes with a beat; otherwise one after the other.
        struct Line: Sendable { let text: String, from: Double, to: Double, size: Double, on: [Double]; var quote: Director.Quote? = nil; var stand = Director.Stand.full; var seat = 0; var seats = 1; var hand = Director.Hand.clean; var group = 0 }   // seat: which one of those that stand there together
        static func lies(_ l: [SIMD4<Double>], _ t: Double) -> Double { l.reduce(0) { max($0, Projector.ramp($1.x, $1.y, t) * (1 - Projector.ramp($1.z, $1.w, t))) } }
        /// Another version took its place.
        func drop() { for u in [sound, theme, flat].compactMap({ $0 }) { try? FileManager.default.removeItem(at: u) } }
        @MainActor func item() async -> AVPlayerItem {
            if let flat { let c = AVMutableComposition(), a = AVURLAsset(url: flat), b = AVURLAsset(url: sound), all = CMTimeRange(start: .zero, duration: CMTime(seconds: end, preferredTimescale: 600))
                if let v = try? await a.loadTracks(withMediaType: .video).first, let s = try? await b.loadTracks(withMediaType: .audio).first, let x = c.addMutableTrack(withMediaType: .video, preferredTrackID: 1), let y = c.addMutableTrack(withMediaType: .audio, preferredTrackID: 2), (try? x.insertTimeRange(all, of: v, at: .zero)) != nil, (try? y.insertTimeRange(all, of: s, at: .zero)) != nil { return AVPlayerItem(asset: c.copy() as! AVComposition) } }
            let i = AVPlayerItem(asset: video); i.videoComposition = dissolve; return i }
        /// Writes the pictures of the piece one after the other into one file. While it runs, nothing has to jump through the trailer any more, so the picture can't fall behind the sound.
        mutating func press() async { let c = video, look = dissolve, end = end; flat = await Bench.read { stop in Cut.pressed(c, look, end, stop) } }
        private static func pressed(_ c: AVComposition, _ look: AVVideoComposition, _ end: Double, _ stop: Bench.Flag) -> URL? {
            let tracks = c.tracks(withMediaType: .video), z = look.renderSize, u = FileManager.default.temporaryDirectory.appendingPathComponent("piece-\(UUID().uuidString).mov"); guard !tracks.isEmpty, let r = try? AVAssetReader(asset: c), let w = try? AVAssetWriter(outputURL: u, fileType: .mov) else { return nil }
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); o.videoComposition = look; o.alwaysCopiesSampleData = false; r.add(o)
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(z.width), AVVideoHeightKey: Int(z.height), AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(max(4e6, z.width * z.height * 8)), AVVideoMaxKeyFrameIntervalDurationKey: 1, AVVideoAllowFrameReorderingKey: false]]); i.expectsMediaDataInRealTime = false; w.add(i)
            guard r.startReading(), w.startWriting() else { return nil }; w.startSession(atSourceTime: .zero)
            while let b = o.copyNextSampleBuffer() { while !i.isReadyForMoreMediaData, w.status == .writing, !stop.up { usleep(1500) }; guard w.status == .writing, !stop.up else { break }; i.append(b) }
            guard r.status == .completed, w.status == .writing, !stop.up else { r.cancelReading(); w.cancelWriting(); try? FileManager.default.removeItem(at: u); return nil }
            i.markAsFinished(); w.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 600)); let s = DispatchSemaphore(value: 0); w.finishWriting { s.signal() }; s.wait(); return w.status == .completed ? u : nil } }

    // MARK: listening
    /// The sound in steps of a fiftieth of a second.
    struct Ear { static let step = 0.02; var loud: [Float] = [], hit: [Float] = [], talk: [Float] = []; var long: Double { Double(loud.count) * Self.step }
        func at(_ t: Double) -> Int { min(max(0, loud.count - 1), max(0, Int(t / Self.step))) }
        func mean(_ a: Double, _ b: Double) -> Float { guard !loud.isEmpty else { return -80 }; let i = at(a), j = max(i, at(b)); return vDSP.mean(loud[i...j]) }
        func spread(_ a: Double, _ b: Double) -> Float { let i = at(a), j = max(i, at(b)), m = mean(a, b); return (loud[i...j].reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(j - i + 1)).squareRoot() }
        func words(_ a: Double, _ b: Double) -> Float { guard !talk.isEmpty else { return 0.3 }; let i = min(talk.count - 1, max(0, Int(a / 0.5))), j = min(talk.count - 1, max(i, Int(b / 0.5))); return vDSP.mean(talk[i...j]) } }
    private final class Voices: NSObject, SNResultsObserving { var all: [(Double, Float)] = []; func request(_ r: SNRequest, didProduce x: SNResult) { guard let c = x as? SNClassificationResult else { return }; all.append((c.timeRange.start.seconds, Float(c.classification(forIdentifier: "speech")?.confidence ?? 0))) } }

    private static func listen(_ a: AVAsset) async -> Ear? {
        guard let t = try? await a.loadTracks(withMediaType: .audio).first else { return nil }; return await Bench.read { hear(a, t, $0) } }
    private static func hear(_ a: AVAsset, _ t: AVAssetTrack, _ stop: Bench.Flag) -> Ear? {
        guard !stop.up, let r = try? AVAssetReader(asset: a) else { return nil }; let rate = 16000.0
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]); o.alwaysCopiesSampleData = false; guard r.canAdd(o) else { return nil }; r.add(o); guard r.startReading() else { return nil }
        var pcm: [Float] = []; pcm.reserveCapacity(Int(rate * 160)); while let b = o.copyNextSampleBuffer(), let d = CMSampleBufferGetDataBuffer(b) { let n = CMBlockBufferGetDataLength(d) / 4, from = pcm.count; pcm.append(contentsOf: repeatElement(0, count: n)); pcm.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress! + from * 4) }; if stop.up { r.cancelReading(); return nil } }
        guard pcm.count > Int(rate * 12) else { return nil }; var e = Ear(); let hop = Int(rate * Ear.step), n = pcm.count / hop; e.loud.reserveCapacity(n)
        // Loudness, and how suddenly something begins: low, middle and high each count for themselves, so a drum under a voice is heard too
        var lo: Float = 0, mid: Float = 0, was = SIMD3<Float>(repeating: -60); for k in 0..<n { var s = SIMD3<Float>(); for i in k * hop..<(k + 1) * hop { let x = pcm[i]; lo += (x - lo) * 0.055; mid += (x - mid) * 0.55; let v = SIMD3(lo, mid - lo, x - mid); s += v * v }
            let p = s / Float(hop), db = SIMD3(10 * log10(p.x + 1e-8), 10 * log10(p.y + 1e-8), 10 * log10(p.z + 1e-8)), up = db - was; e.loud.append(10 * log10(p.sum() + 1e-8)); e.hit.append(max(0, up.x) * 0.5 + max(0, up.y) * 0.3 + max(0, up.z) * 0.2); was = SIMD3(max(db.x, was.x - 0.9), max(db.y, was.y - 0.9), max(db.z, was.z - 0.9)) }
        // Where somebody speaks. Words on the screen and words in the ear would fight each other
        if let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), let q = try? SNClassifySoundRequest(classifierIdentifier: .version1), let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 16000) { let s = SNAudioStreamAnalyzer(format: f), v = Voices(); q.windowDuration = CMTime(seconds: 1, preferredTimescale: 1000); q.overlapFactor = 0.5
            if (try? s.add(q, withObserver: v)) != nil { var i = 0; while i < pcm.count { let m = min(16000, pcm.count - i); pcm.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + i, count: m) }; b.frameLength = AVAudioFrameCount(m); s.analyze(b, atAudioFramePosition: AVAudioFramePosition(i)); i += m }; s.completeAnalysis()
                e.talk = [Float](repeating: 0, count: Int(e.long / 0.5) + 2); for (t, c) in v.all { let k = Int(t / 0.5); for j in k...k + 1 where j < e.talk.count { e.talk[j] = max(e.talk[j], c) } } } }
        return e
    }

    // MARK: watching
    /// The picture, frame by frame, very small.
    struct Eye { var at: [Double] = [], luma: [Float] = [], move: [Float] = [], colour: [Float] = [], cuts: [Double] = [], shape: CGFloat = 16 / 9, bars: CGFloat = 0, sides: CGFloat = 0, size = CGSize(width: 16, height: 9), cards: [Double] = [], subs: [Double] = [], texts: [(at: Double, says: String)] = [], looks: [(at: Double, face: Float, beauty: Float, rough: Float)] = []   // checked every 0.7 seconds. cards: when there is large writing in the picture. looks: how large the largest face is, and how good a picture it would make
        func look(_ a: Double, _ b: Double) -> Float { let l = looks.filter { $0.at > a - 0.35 && $0.at < b + 0.35 }; return l.isEmpty ? 0 : l.reduce(0) { $0 + $1.beauty * 0.6 + min(0.5, $1.face) } / Float(l.count) }
        func writing(_ a: Double, _ b: Double) -> Float { min(1, Float(cards.filter { $0 > a - 0.4 && $0 < b + 0.4 }.count) * 0.7 / Float(max(0.7, b - a))) }
        /// When the name of the film stands there large, for the first time after `from`.
        func named(_ n: String, _ from: Double) -> Double? { func bare(_ s: String) -> [Character] { Array(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }) }; let n = bare(n); guard n.count > 1 else { return nil }
            func same(_ s: String) -> Bool { let s = bare(s); guard s.count >= min(3, n.count), s.count < n.count * 3 + 12 else { return false }; var row = [Int](repeating: 0, count: n.count + 1), most = 0; for c in s { var old = 0; for (j, d) in n.enumerated() { let k = row[j + 1]; row[j + 1] = c == d ? old + 1 : 0; most = max(most, row[j + 1]); old = k } }; return Double(most) >= max(Double(min(4, n.count)), Double(n.count) * 0.62) }
            return texts.first { $0.at > from && same($0.says) }?.at }
        func under(_ a: Double, _ b: Double) -> Bool { subs.contains { $0 > a - 0.3 && $0 < b + 0.3 } }   // subtitles
        /// How much there is to see at a moment: an empty wall has nothing.
        func rough(_ t: Double) -> Float { looks.min { abs($0.at - t) < abs($1.at - t) }?.rough ?? 0 }
        func near(_ t: Double, _ far: Double) -> Double? { cuts.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) <= far ? $0 : nil } }
        func mean(_ l: [Float], _ a: Double, _ b: Double) -> Float { var s: Float = 0, n: Float = 0; for (i, t) in at.enumerated() where t >= a && t <= b { s += l[i]; n += 1 }; return n > 0 ? s / n : 0 } }
    private static func watch(_ a: AVAsset) async -> Eye? {
        guard let t = try? await a.loadTracks(withMediaType: .video).first, let size = try? await t.load(.naturalSize) else { return nil }; return await Bench.read { see(a, t, size, $0) } }
    private static func see(_ a: AVAsset, _ t: AVAssetTrack, _ size: CGSize, _ stop: Bench.Flag) -> Eye? {
        guard !stop.up, let r = try? AVAssetReader(asset: a) else { return nil }; let W = 384, H = 216; var e = Eye(), kept: [(Double, CVPixelBuffer)] = []; e.size = size
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H]); o.alwaysCopiesSampleData = true; guard r.canAdd(o) else { return nil }; r.add(o); guard r.startReading() else { return nil }
        var w = W / 3, g = H / 3, old = [Float](repeating: 0, count: 48), row = [Float](repeating: 0, count: H / 3), line2 = [Float](repeating: 0, count: W / 3), last = [UInt8](repeating: 0, count: W * H / 9), jump: [Float] = []
        while let b = o.copyNextSampleBuffer() { guard let p = CMSampleBufferGetImageBuffer(b) else { continue }; if stop.up { r.cancelReading(); return nil }
            let now = CMSampleBufferGetPresentationTimeStamp(b).seconds; if now - (kept.last?.0 ?? -1) > 0.7 { kept.append((now, p)) }; CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }; let y = CVPixelBufferGetBaseAddressOfPlane(p, 0)!.assumingMemoryBound(to: UInt8.self), yb = CVPixelBufferGetBytesPerRowOfPlane(p, 0), c = CVPixelBufferGetBaseAddressOfPlane(p, 1)!.assumingMemoryBound(to: UInt8.self), cb = CVPixelBufferGetBytesPerRowOfPlane(p, 1)
            var h = [Float](repeating: 0, count: 48), sum = 0, diff = 0, col = 0; for j in 0..<g { var line = 0; for i in 0..<w { let v = y[j * 3 * yb + i * 3]; h[Int(v) >> 3] += 1; line += Int(v); diff += abs(Int(v) - Int(last[j * w + i])); last[j * w + i] = v }; sum += line; row[j] = max(row[j], Float(line) / Float(w)) }; if e.at.count % 6 == 0 { for i in 0..<w { var c = 0; for j in 0..<g { c += Int(last[j * w + i]) }; line2[i] = max(line2[i], Float(c) / Float(g)) } }
            for j in 0..<g / 2 { for i in 0..<w / 2 { let u = Int(c[j * 3 * cb + i * 6]) - 128, v = Int(c[j * 3 * cb + i * 6 + 1]) - 128; col += abs(u) + abs(v); h[32 + min(7, max(0, (u + 64) >> 4))] += 2; h[40 + min(7, max(0, (v + 64) >> 4))] += 2 } }
            var d: Float = 0; for k in 0..<48 { d += abs(h[k] - old[k]) }; old = h; e.at.append(now); e.luma.append((Float(sum) / Float(w * g) - 16) / 219); e.move.append(Float(diff) / Float(w * g) / 219); e.colour.append(Float(col) / Float(w * g / 4) / 128); jump.append(d / Float(2 * w * g)) }
        guard e.at.count > 200 else { return nil }
        for i in 3..<jump.count - 3 { let near = (jump[i - 3] + jump[i - 2] + jump[i + 1] + jump[i + 2]) / 4; let still = max(e.move[i - 3], e.move[i - 2], e.move[i - 1], e.move[i + 1], e.move[i + 2], e.move[i + 3]), other = e.move[i] > still * 2.4 && e.move[i] > ((e.luma[i - 1] + e.luma[i]) / 2 + 0.02) * 0.4   // two dark pictures have the same colours, but not the same light in the same place
            if (jump[i] > 0.24 && jump[i] > near * 2.6) || other, e.at[i] - (e.cuts.last ?? -1) > 0.16 { e.cuts.append(e.at[i]); if ProcessInfo.processInfo.environment["ED"] != nil, !(jump[i] > 0.24 && jump[i] > near * 2.6) { print(String(format: "dark cut %.2f", e.at[i])) } } }
        // Rating cards, logos and "from the director of": whatever is mostly writing. Subtitles stand low and are small, they may stay
        struct Seen { var card = false, sub = false, face: Float = 0, beauty: Float = 0, rough: Float = 0, says = "" }; let found = UnsafeMutableBufferPointer<Seen>.allocate(capacity: kept.count); found.initialize(repeating: Seen()); defer { found.deinitialize(); found.deallocate() }; let all = kept; nonisolated(unsafe) let to = found
        DispatchQueue.concurrentPerform(iterations: all.count) { k in let p = all[k].1, q = VNRecognizeTextRequest(), f = VNDetectFaceRectanglesRequest(), b = VNCalculateImageAestheticsScoresRequest(), h = VNImageRequestHandler(cvPixelBuffer: p); q.recognitionLevel = .fast; q.usesLanguageCorrection = false; q.minimumTextHeight = 0.035; for x in [q, f, b] as [VNRequest] { try? h.perform([x]) }
            // Doors and windows look like single large letters. Those only count on black
            var black = 0, sum = 0.0, two = 0.0, n = 0.0; CVPixelBufferLockBaseAddress(p, .readOnly); let y = CVPixelBufferGetBaseAddressOfPlane(p, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(p, 0); for j in stride(from: 0, to: H, by: 6) { for i in stride(from: 0, to: W, by: 6) { let v = Double(y[j * row + i]) / 255; sum += v; two += v * v; n += 1; if y[j * row + i] < 30 { black += 1 } } }; CVPixelBufferUnlockBaseAddress(p, .readOnly); let dark = Double(black) / Double((H / 6) * (W / 6))
            let l = (q.results ?? []).filter { $0.boundingBox.midY > 0.24 && $0.boundingBox.midY < 0.94 }.map { ($0.topCandidates(1).first?.string.filter { $0.isLetter || $0.isNumber }.count ?? 0, $0.boundingBox) }, letters = l.filter { $0.1.height > 0.045 }.reduce(0) { $0 + $1.0 }, all = l.reduce(0) { $0 + $1.0 }
            let foot = (q.results ?? []).filter { $0.boundingBox.midY <= 0.24 && abs($0.boundingBox.midX - 0.5) < 0.2 && $0.boundingBox.width > 0.1 }; to[k] = Seen(card: letters > 2 || all > 11 || (dark > 0.5 && l.contains { $0.0 > 0 && $0.1.height > 0.12 }), sub: !foot.isEmpty, face: Float((f.results ?? []).map(\.boundingBox.height).max() ?? 0), beauty: b.results?.first?.overallScore ?? 0, rough: Float(max(0, two / n - sum / n * sum / n).squareRoot()), says: (q.results ?? []).filter { $0.boundingBox.midY > 0.2 }.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")) }
        e.texts = all.indices.filter { !found[$0].says.isEmpty }.map { (all[$0].0, found[$0].says) }
        e.cards = all.indices.filter { found[$0].card }.map { all[$0].0 }; e.subs = all.indices.filter { found[$0].sub }.map { all[$0].0 }; e.looks = all.indices.map { (all[$0].0, found[$0].face, found[$0].beauty, found[$0].rough) }
        // The black borders of a wide film
        var up = 0, down = 0; while up < g / 3, row[up] < 24 { up += 1 }; while down < g / 3, row[g - 1 - down] < 24 { down += 1 }; let b = min(up, down); e.bars = b > 1 ? CGFloat(b) / CGFloat(g) + 0.006 : 0; var a = 0, z = 0; while a < w / 4, line2[a] < 22 { a += 1 }; while z < w / 4, line2[w - 1 - z] < 22 { z += 1 }; let q = min(a, z); e.sides = q > 1 ? CGFloat(q) / CGFloat(w) + 0.005 : 0; e.shape = size.width * (1 - 2 * e.sides) / (size.height * (1 - 2 * e.bars)); return e
    }

    // MARK: deciding
    struct Plan { var a: ClosedRange<Double>, hit: Double, b: ClosedRange<Double>, c: ClosedRange<Double>, frame: [Double] }
    /// The first hit: something begins all at once, and there is something to see. Afterwards it runs until a cut where nobody is speaking.
    static func opening(_ e: Ear, _ v: Eye, _ r: ClosedRange<Double>) -> (score: Float, hit: Double, stop: Double)? {
        let s = e.loud.sorted(), mid = s[s.count / 2], span = max(6, s[s.count * 95 / 100] - mid); func strength(_ a: Double, _ b: Double) -> Float { min(1.3, max(-1, (e.mean(a, b) - mid) / span)) }; var best = -Float.infinity, hit = 0.0
        for t in stride(from: r.lowerBound, to: r.upperBound, by: 0.02) { let i = e.at(t); guard e.hit[i] > 3 else { continue }; let rise = min(24, max(0, e.mean(t + 0.02, t + 0.8) - e.mean(t - 0.9, t - 0.06))) / 24, cut = v.near(t, 0.1) != nil ? Float(0.3) : 0, light = min(1, v.mean(v.luma, t + 0.05, t + 4) * 5), life = min(1, v.mean(v.move, t, t + 5) * 14)
            let q = rise * 1.6 + min(1, e.hit[i] / 14) * 0.7 + cut + light * 0.7 + life * 0.25 + v.look(t + 0.2, t + 5) * 1.6 - e.words(t - 1.4, t) * 0.35 + strength(t, t + 5) * 0.3 - v.writing(t, t + 6) * 3 - v.writing(t, t + 1.6) * 3; if q > best { best = q; hit = t } }
        guard hit > 0 else { return nil }; hit = v.near(hit, 0.16) ?? hit; let stop = v.cuts.filter { $0 > hit + 5.6 && $0 < hit + 8.6 }.min { e.words($0 - 0.4, $0 + 0.4) < e.words($1 - 0.4, $1 + 0.4) } ?? hit + 7; return (best, hit, stop)
    }
    /// The same stretch without its title cards: the sound goes on, and other shots of the film lie over them, cut where something in the sound begins.
    static func clean(_ r: ClosedRange<Double>, _ e: Ear, _ v: Eye, _ used: inout [ClosedRange<Double>], strict: Bool = false) -> [ClosedRange<Double>] {
        let D = v.at.last ?? 0, all = ([0] + v.cuts + [D]), shots = zip(all, all.dropFirst()).flatMap { a, b in let n = max(1, Int((b - a) / 2.6)), l = (b - a) / Double(n); return (0..<n).map { a + Double($0) * l...a + Double($0 + 1) * l } }.filter { $0.upperBound - $0.lowerBound > 0.7 }, edges = [r.lowerBound] + v.cuts.filter { $0 > r.lowerBound + 0.1 && $0 < r.upperBound - 0.1 } + [r.upperBound]; var out: [ClosedRange<Double>] = []
        func bad(_ a: Double, _ b: Double) -> Bool { v.cards.contains { $0 > a - 0.1 && $0 < b + 0.1 } || strict && v.under(a, b) }
        for (a, b) in zip(edges, edges.dropFirst()) { guard bad(a, b) else { out.append(a...b); continue }; var at = a
            while b - at > 0.02 { let left = b - at; func free(_ s: ClosedRange<Double>, _ poor: Bool) -> Bool { (poor || !used.contains { $0.overlaps(s) }) && !s.overlaps(r) && !out.contains { $0.overlaps(s) } && s.lowerBound > 4 && s.upperBound < D * 0.92 && !v.cards.contains { $0 > s.lowerBound - 0.4 && $0 < s.upperBound + 0.4 } && v.mean(v.luma, s.lowerBound, s.upperBound) > (poor ? 0.025 : 0.05) }; let pool = shots.filter { free($0, false) }
                guard let s = (pool.isEmpty ? shots.filter { free($0, true) } : pool).max(by: { v.look($0.lowerBound, $0.upperBound) + min(0.3, Float($0.upperBound - $0.lowerBound) * 0.12) < v.look($1.lowerBound, $1.upperBound) + min(0.3, Float($1.upperBound - $1.lowerBound) * 0.12) }) else { out.append(at...b); break }
                let most = min(left, s.upperBound - s.lowerBound - 0.08); var l = most; if left - l > 0.05 || l > 2.4 { var top: Float = -1; for t in stride(from: max(0.6, min(most, 2.4) - 0.9), through: min(most, 2.4), by: 0.02) { let h = e.hit[e.at(at + t)]; if h > top { top = h; l = t } }; if left - l < 0.45, most < left { l = max(0.6, left - 0.5) } }; l = min(l, left, most); used.append(s); out.append(s.lowerBound + 0.04...s.lowerBound + 0.04 + l); at += l } }
        return out
    }
    /// The film goes on behind its name: its best shots, each long enough to be looked at, without any writing.
    static func living(_ long: Double, _ first: Double?, _ e: Ear, _ v: Eye, _ used: [ClosedRange<Double>], _ end: Double) -> [ClosedRange<Double>] {
        let edges = [0] + v.cuts + [v.at.last ?? 0]; var shots: [ClosedRange<Double>] = []; for (a, b) in zip(edges, edges.dropFirst()) where b - a > 1.3 && a > 4 && b < end { let x = a + 0.05...b - 0.08; if !v.cards.contains(where: { $0 > a - 0.3 && $0 < b + 0.3 }), v.mean(v.luma, a, b) > 0.04 { shots.append(x) } }
        func worth(_ s: ClosedRange<Double>) -> Float { let a = s.lowerBound, b = s.upperBound; var q = v.look(a, b) + min(0.5, Float(b - a) * 0.14) - v.mean(v.move, a, b) * 3 + min(0.2, v.rough((a + b) / 2)) * 2; if v.under(a, b) { q -= 1.5 }; if used.contains(where: { $0.overlaps(s) }) { q -= 1.4 }; if let first, s.contains(first) { q += 1.2 }; return q }
        var out: [ClosedRange<Double>] = [], left = long; for s in shots.sorted(by: { worth($0) > worth($1) }) { guard left > 0.02 else { break }; var l = min(3.6, s.upperBound - s.lowerBound); if left - l < 1.2 { l = min(left, s.upperBound - s.lowerBound) }; out.append(s.lowerBound...s.lowerBound + min(l, left)); left -= min(l, left) }
        return out }
    /// Where the music of a trailer comes home: something begins with full force after a long way up, it may ring out, and very often the name of the film appears in the same moment.
    static func landing(_ e: Ear, _ v: Eye, _ m: Tune?, _ title: String) -> Double? { landings(e, v, m, title).first }
    /// The best few, the best one first.
    static func landings(_ e: Ear, _ v: Eye, _ m: Tune?, _ title: String) -> [Double] {
        let D = min(e.long, v.at.last ?? 0); guard D > 38 else { return [] }; let s = e.loud.sorted(), mid = s[s.count / 2], span = max(6, s[s.count * 95 / 100] - mid); func strength(_ a: Double, _ b: Double) -> Float { min(1.3, max(-1, (e.mean(a, b) - mid) / span)) }; var all: [(q: Float, t: Double)] = []; let named = v.named(title, D * 0.55)
        for t in stride(from: max(30, D * 0.58), to: D - 3.2, by: 0.02) { let i = e.at(t); guard e.hit[i] > 2.5 else { continue }
            let rise = min(20, max(0, e.mean(t + 0.02, t + 0.7) - e.mean(t - 0.6, t - 0.05))) / 20, name = min(1, v.writing(t + 0.1, t + 2.4) * 2), way = strength(t - 13, t - 1.2), full = strength(t, t + 1.4), rings = min(1, max(0, (e.mean(t, t + 0.8) - e.mean(t + 2.2, t + 4.5)) / 14)), late = Float(t / D)
            var q = rise * 1.3 + min(1, e.hit[i] / 14) * 0.6 + name * 0.45 + way * 0.8 + full * 0.8 + rings * 0.5 + late * 2.6 - e.words(t, t + 1.8) * 0.7 - v.writing(t - 11, t - 0.6) * 1.0; if v.near(t, 0.12) != nil { q += 0.2 }; if let named { let d = named - t; q += d > -0.75 && d < 3.6 ? 2.2 : -0.6 }
            if let m { if m.parts.contains(where: { abs($0 - t) < 0.3 }) { q += 0.5 }; if m.bars.contains(where: { abs($0 - t) < 0.09 }) { q += 0.25 } }; all.append((q, t)) }
        var out: [Double] = []; for x in all.sorted(by: { $0.q > $1.q }) where out.count < 4 && !out.contains(where: { abs($0 - x.t) < 4 }) { out.append(x.t) }; return out }
    static func plan(_ e: Ear, _ v: Eye, _ m: Tune? = nil, _ said: [Stems.Said] = [], _ title: String = "") -> Plan? {
        let D = min(e.long, v.at.last ?? 0); guard D > 38 else { return nil }; let s = e.loud.sorted(), mid = s[s.count / 2], top = s[s.count * 95 / 100], span = max(6, top - mid), end = D - max(7, D * 0.09)   // end: names and dates come after it
        func strength(_ a: Double, _ b: Double) -> Float { min(1.3, max(-1, (e.mean(a, b) - mid) / span)) }
        // The drop: loud for a while, and then nothing
        var best = -Float.infinity, drop = 0.0; for t in stride(from: D * 0.5, to: end, by: 0.06) { let before = strength(t - 2.6, t - 0.05), fall = min(30, max(0, e.mean(t - 0.8, t - 0.04) - e.mean(t + 0.12, t + 0.75))) / 30, late = Float(t / D), cut = v.near(t, 0.12) != nil ? Float(0.14) : 0, dark = min(1, v.mean(v.luma, t - 6, t) * 5), q = before * 1.0 + fall * 1.5 + late * 0.9 + cut + dark * 0.25 - v.writing(t - 9, t) * 1.2 + v.look(t - 6, t) * 0.8; if q > best { best = q; drop = t } }
        if let l = landing(e, v, m, title) { drop = l }   // the sound runs on to where it lands
        let whole = said.flatMap(\.whole); func torn(_ t: Double) -> Float { whole.first { $0.lowerBound + 0.12 < t && $0.upperBound - 0.12 > t }.map { Float(min(2, $0.upperBound - t)) } ?? 0 }   // how much of a sentence would be lost
        // The way up to it begins on a cut, in something quieter
        let starts = v.cuts.filter { $0 > drop - 15.5 && $0 < drop - 10 }, from = starts.min { x, y in func bad(_ t: Double) -> Float { strength(t, t + 2.5) + e.words(t - 0.5, t + 0.3) * 0.5 + v.writing(t, drop) * 1.2 - v.look(t, t + 4) * 0.5 + torn(t) * 0.3 }; return bad(x) < bad(y) } ?? max(0, drop - 12.5)
        // The first hit
        var up = min(D * 0.46, from - 1); if up < 9 { up = max(9, D * 0.3) }; guard let o = opening(e, v, max(5.2, D * 0.05)...up) else { return nil }; let hit = o.hit; var stop = o.stop; if !whole.isEmpty { func cost(_ t: Double) -> Float { torn(t) + Float(abs(t - hit - 7)) * 0.12 + (torn(t) > 0 ? 0.4 : 0) }; stop = v.cuts.filter { $0 > hit + 5.2 && $0 < hit + 9.4 }.min { cost($0) < cost($1) } ?? stop }
        // Room for words: calm, even, and nobody is speaking
        best = -.infinity; var calm = stop - 0.5; for t in stride(from: max(5, D * 0.05), to: max(6, from - 9), by: 0.1) where t > stop - 1 || t + 9.6 < hit - 2 { let q = -strength(t, t + 9.6) * 0.8 - e.spread(t, t + 9.6) * 0.03 - e.words(t, t + 9.6) * 1.5 + min(1, v.mean(v.luma, t, t + 9.6) * 6) * 0.8 + (abs(t - stop) < 1 ? 0.15 : 0) - v.writing(t, t + 9.6) * 1.2 + v.look(t, t + 9.6) * 0.5; if q > best { best = q; calm = t } }
        // The frame that stays: colour, light, and hardly anything moves
        var able: [(q: Float, t: Double)] = [(-9, hit + 1)]; for l in v.looks where l.at > 6 && l.at < end - 1 { guard v.near(l.at, 0.2) == nil, v.writing(l.at - 0.3, l.at + 0.3) == 0, !v.under(l.at, l.at) else { continue }; let m = v.mean(v.luma, l.at - 0.05, l.at + 0.05); guard m > 0.05 else { continue }; let q = l.beauty * 1.4 + (l.face > 0.1 ? 0.5 : 0) + min(0.5, l.face) * 1.8 + min(0.2, v.rough(l.at)) * 4 + v.mean(v.colour, l.at - 0.05, l.at + 0.05) * 1.2 + min(0.4, m) * 0.5 - v.mean(v.move, l.at - 0.1, l.at + 0.1) * 6; able.append((q, l.at)) }
        var frame: [Double] = []; for x in able.sorted(by: { $0.q > $1.q }) where frame.count < 6 && !frame.contains(where: { abs($0 - x.t) < 1.5 }) { frame.append(x.t) }
        return Plan(a: max(0, hit - 2.6)...stop, hit: hit, b: calm...min(D, calm + 10), c: from...drop, frame: frame)
    }

    // MARK: cutting
    private static func timed<T: Sendable>(_ f: @Sendable () async -> T) async -> (T, Double) { let t = Date(); let x = await f(); return (x, -t.timeIntervalSinceNow) }
/// A file with everything that is known about it.
    struct Roll: @unchecked Sendable { let a: AVURLAsset, e: Ear, v: Eye, vt: AVAssetTrack, at: AVAssetTrack, turned: CGAffineTransform, rate: Float
        static func open(_ f: URL) async -> Roll? { let a = AVURLAsset(url: f, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]); async let x = listen(a), y = watch(a); guard let e = await x, let v = await y, let vt = try? await a.loadTracks(withMediaType: .video).first, let at = try? await a.loadTracks(withMediaType: .audio).first, let turned = try? await vt.load(.preferredTransform), let rate = try? await vt.load(.nominalFrameRate) else { return nil }; return Roll(a: a, e: e, v: v, vt: vt, at: at, turned: turned, rate: rate) }
        /// Lays the picture, without its black borders, over the whole of `z`.
        func fill(_ z: CGSize) -> CGAffineTransform { let w = v.size.width, h = v.size.height, k = max(z.width / (w * (1 - 2 * v.sides)), z.height / (h * (1 - 2 * v.bars))); return turned.concatenating(CGAffineTransform(translationX: -w / 2, y: -h / 2)).concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: z.width / 2, y: z.height / 2)) } }
    /// How long somebody needs to read this without hurrying.
    static func reading(_ s: String) -> Double { let n = s.split(separator: " ").count; return n == 0 ? 0 : 1.3 + Double(n) / 2.5 }
    private final class Once<T: Sendable>: @unchecked Sendable { let lock = NSLock(); var c: CheckedContinuation<T?, Never>?; func give(_ x: T?) { let k = lock.withLock { let k = c; c = nil; return k }; k?.resume(returning: x) } }
    /// Whatever isn't there in time is done without.
    static func within<T: Sendable>(_ s: Double, _ f: @escaping @Sendable () async -> T?) async -> T? { let o = Once<T>(); return await withCheckedContinuation { k in o.c = k; Task.detached(priority: .userInitiated) { o.give(await f()) }; Task.detached { try? await Task.sleep(for: .seconds(s)); o.give(nil) } } }
    /// The first time, a device needs many seconds to load what it understands music with. This is that first time, on a sound of our own, before anybody waits.
    /// For every new build macOS prepares Apple's models once more, and that takes up to a minute. Better now than while somebody waits for the first film. Once is enough, whoever asks for it.
    static func warm() { _ = warmed; _ = swept }
    /// Pieces an earlier evening left behind, because the app was closed while they were still there.
    private static let swept: Void = Task.detached(priority: .background) { let f = FileManager.default, old = Date(timeIntervalSinceNow: -3 * 3600)
        for u in (try? f.contentsOfDirectory(at: f.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where ["piece-", "score-", "atmoscinema-"].contains(where: u.lastPathComponent.hasPrefix) { if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < old { try? f.removeItem(at: u) } } }.void
    private static let warmed: Void = { Task.detached(priority: .utility) { let j = Date(); if let u = Bundle.main.url(forResource: "bed-A", withExtension: "m4a", subdirectory: "score") ?? Bundle.main.url(forResource: "bed-A", withExtension: "m4a") { _ = await listen(AVURLAsset(url: u)); _ = await music(AVURLAsset(url: u)); _ = await within(90) { await Stems.lines(u) } }; do { var w = Score.Wave(Int(Score.rate * 2)); for i in 0..<w.count { let x = Float.random(in: -0.02...0.02); w.l[i] = x; w.r[i] = x }; _ = await Stems.apart(w) }
        if let g = CGContext(data: nil, width: 384, height: 216, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let i = g.makeImage() { let q = VNRecognizeTextRequest(); q.recognitionLevel = .fast; for x in [q, VNDetectFaceRectanglesRequest(), VNCalculateImageAestheticsScoresRequest()] as [VNRequest] { try? VNImageRequestHandler(cgImage: i).perform([x]) } }; Director.note(String(format: "models ready in %.1f s", -j.timeIntervalSinceNow)) } }()
    /// Right after the app has opened, if this build hasn't done it yet.
    static func prime() { guard ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil, let e = Bundle.main.executableURL, let d = (try? FileManager.default.attributesOfItem(atPath: e.path))?[.modificationDate] as? Date, UserDefaults.standard.double(forKey: "evening.models") != d.timeIntervalSince1970 else { return }; UserDefaults.standard.set(d.timeIntervalSince1970, forKey: "evening.models"); Task { try? await Task.sleep(for: .seconds(5)); warm() } }
    /// The frame that stays at the end. One with writing in it is passed over.
    static func frame(_ a: AVAsset, _ v: Eye, _ p: Plan) async -> (CGImage?, Double?) {
        func trim(_ i: CGImage) -> CGImage { let w = CGFloat(i.width), h = CGFloat(i.height); return i.cropping(to: CGRect(x: w * v.sides, y: h * v.bars, width: w * (1 - 2 * v.sides), height: h * (1 - 2 * v.bars))) ?? i }
        let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1280, height: 1280); g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 25); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 25); var first: (CGImage?, Double?) = (nil, nil)
        for t in p.frame { guard let i = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }; if first.0 == nil { first = (trim(i), t) }; let q = VNDetectTextRectanglesRequest(); try? VNImageRequestHandler(cgImage: i).perform([q]); if (q.results ?? []).isEmpty { return (trim(i), t) } }; return first
    }
    /// Subtitles are small and easy to overlook. Whatever will stand sharp behind a name is looked at once more, in its real size.
    private static func clean(_ l: [ClosedRange<Double>], _ a: AVAsset, _ v: Eye, _ long: Double) async -> [ClosedRange<Double>] {
        let g = AVAssetImageGenerator(asset: a); g.maximumSize = CGSize(width: 960, height: 960); g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 12); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 12); var good: [ClosedRange<Double>] = [], poor = good, have = 0.0
        for r in l { guard have < long else { break }; let i = try? await g.image(at: CMTime(seconds: (r.lowerBound + r.upperBound) / 2, preferredTimescale: 600)).image; var says = false; if let i { let q = VNDetectTextRectanglesRequest(); try? VNImageRequestHandler(cgImage: i).perform([q]); says = (q.results ?? []).contains { $0.boundingBox.width > 0.08 } }; if says { poor.append(r) } else { good.append(r); have += r.upperBound - r.lowerBound } }
        var out: [ClosedRange<Double>] = [], left = long; for r in good + poor { guard left > 0.02 else { break }; let k = min(left, r.upperBound - r.lowerBound); out.append(r.lowerBound...r.lowerBound + k); left -= k }; return out }

    // MARK: what is known about a trailer
    /// Everything that was seen and heard in it. It is worked out once; whoever wants to cut it again has it already.
    struct Study: Sendable { let roll: Roll, tune: Tune?, said: [Stems.Said], watched: Double, heard: Double, wrote: Double }
    private actor Shelf { private var all: [(String, Task<Study?, Never>)] = []; func get(_ f: URL) -> Task<Study?, Never> { if let i = all.firstIndex(where: { $0.0 == f.path }) { let x = all.remove(at: i); all.append(x); return x.1 }; let t = Task.detached(priority: .userInitiated) { await Splice.look(f) }; all.append((f.path, t)); if all.count > 9 { all.removeFirst() }; return t }; func forget(_ f: URL) { all.removeAll { $0.0 == f.path } } }
    private static let shelf = Shelf()
    static func study(_ f: URL) async -> Study? { let s = await shelf.get(f).value; if s == nil { await shelf.forget(f) }; return s }
    private static func look(_ f: URL) async -> Study? { async let r = timed { await Roll.open(f) }; async let t = timed { await within(14) { await music(AVURLAsset(url: f)) } }; async let l = timed { await within(35) { await Stems.lines(f) } ?? [] }; let (a, x) = await r, (b, y) = await t, (c, z) = await l; guard let a else { return nil }; return Study(roll: a, tune: b, said: c, watched: x, heard: y, wrote: z) }

    // MARK: the key it is in
    struct Tune: Sendable { let root: Float?, minor: Bool, bpm: Float?, beats: [Double], bars: [Double], parts: [Double], name: String }   // parts: where a new section or phrase begins
    /// Newer systems know a song's key and its beat, so that Velvet can play in the same one.
    private static func music(_ a: AVURLAsset) async -> Tune? {
        #if canImport(MusicUnderstanding)
        if #available(macOS 27, iOS 27, *) { guard let s = try? await MusicUnderstandingSession(asset: a), let r = try? await s.analyze(for: [.key, .rhythm, .structure]) else { return nil }
            var long: [KeyResult.KeySignature: Double] = [:]; for k in r.key?.ranges ?? [] { long[k.value, default: 0] += k.range.duration.seconds }; let k = long.max(by: { $0.value < $1.value })?.key; guard k != nil || r.rhythm != nil else { return nil }
            let n: [KeyResult.Tonic: Float] = [.c: 0, .cSharp: 1, .dFlat: 1, .d: 2, .dSharp: 3, .eFlat: 3, .e: 4, .f: 5, .fSharp: 6, .gFlat: 6, .g: 7, .gSharp: 8, .aFlat: 8, .a: 9, .aSharp: 10, .bFlat: 10, .b: 11]; return Tune(root: k.map { 48 + (n[$0.tonic] ?? 0) }, minor: k?.mode == .minor, bpm: r.rhythm?.beatsPerMinute, beats: (r.rhythm?.beats ?? []).map(\.seconds), bars: (r.rhythm?.bars ?? []).map(\.seconds), parts: ((r.structure?.sections ?? []) + (r.structure?.segments ?? [])).map(\.start.seconds), name: k.map { "\($0.tonic.rawValue) \($0.mode.rawValue)" } ?? "open key") }
        #endif
        return nil
    }
}
private extension Task where Success == Void, Failure == Never { var void: Void { () } }
