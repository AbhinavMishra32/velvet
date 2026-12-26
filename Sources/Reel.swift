import AVFoundation
import CoreImage
import VideoToolbox

/// Small pictures of moments in the film. One keyframe is read straight from the file and decoded by the video chip.
/// Pictures are kept compressed, about 15 KB each and never more than `most`, so a whole film stays near 15 MB. Nothing is written to disk.
final class Reel {
    static let most = 900.0
    let step: Double, slots: Int, instant: Bool   // instant: the file is on this Mac
    var arrived: (() -> Void)?
    /// The real frame at a moment, nearly full size, as soon as its bytes are here. False: it is an earlier frame of the same scene.
    private(set) var full: ((Double) -> (CIImage, Bool)?)?
    /// Runs the film from a moment on, out of the pieces that are in memory. The first picture is there after a few thousandths of a second.
    private(set) var quick: Quick?
    /// Black bars recorded into the picture: the share of the height at the top, and the same at the bottom.
    var bars: ((Double) -> Void)?; private var edges: [Int] = [], told = 0.0
    private let q = DispatchQueue(label: "reel", qos: .userInitiated), lock = NSLock(), make: (Reel, Int) -> Data?
    private var kept: [Int: Data] = [:], bad = Set<Int>(), wanted: Int?, last: (Int, CGImage)?, over = false, session: VTDecompressionSession?, idle: DispatchWorkItem?
    private let delay: Double; private var sizes: [Int: Int] = [:]
    /// How many bytes the picture of this moment needs, as far as it is known by now.
    func size(at t: Double) -> Int { lock.withLock { sizes[slot(t)] ?? 128 << 10 } }
    fileprivate func needs(_ n: Int, _ k: Int) { lock.withLock { sizes[n] = k } }
    private init(_ duration: Double, instant: Bool, delay: Double, _ make: @escaping (Reel, Int) -> Data?) { step = max(5, duration / Self.most); slots = Int(duration / step) + 1; self.instant = instant; self.delay = delay; self.make = make }

    /// The picture for this moment, or a close neighbour while the exact one is on its way.
    func picture(at t: Double, exact: Bool = false) -> CGImage? {
        let n = slot(t); lock.lock(); let k = (exact ? [n] : [n, n - 1, n + 1, n - 2, n + 2]).first { kept[$0] != nil }, d = k.flatMap { kept[$0] }; lock.unlock()
        guard let k, let d else { return nil }; if let l = last, l.0 == k { return l.1 }
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }; last = (k, i); return i
    }
    /// Asks for one picture. Only the newest wish counts.
    func want(_ t: Double) {
        let n = slot(t); lock.lock(); let have = kept[n] != nil || bad.contains(n); wanted = have ? nil : n; lock.unlock(); guard !have else { return }
        q.asyncAfter(deadline: .now() + delay) { [weak self] in guard let self, self.lock.withLock({ self.wanted == n && !self.over }) else { return }; self.lock.withLock { self.wanted = nil }; if self.take(n) { DispatchQueue.main.async { self.arrived?() } } }
    }
    /// Saves pictures of parts that happen to be in memory now, so they can still be shown after those parts are dropped.
    func gather(_ loaded: @escaping (Double) -> Bool) {
        q.async { [weak self] in guard let self else { return }; var n = 0
            for i in 0..<self.slots { if n >= 30 || self.lock.withLock({ self.over || self.wanted != nil }) { break }; if !self.lock.withLock({ self.kept[i] != nil || self.bad.contains(i) }), loaded(Double(i) * self.step), self.take(i) { n += 1 } } }
    }
    func stop() { lock.withLock { over = true; wanted = nil }; q.async { self.rest(); self.lock.withLock { self.kept = [:] } } }
    /// The moments a picture is kept for, in seconds.
    var places: [Double] { lock.withLock { kept.keys.map { Double($0) * step } } }
    var size: (Int, Int) { lock.withLock { (kept.count, kept.values.reduce(0) { $0 + $1.count }) } }
    private func slot(_ t: Double) -> Int { min(max(0, Int((t / step).rounded())), slots - 1) }
    private func take(_ n: Int) -> Bool { guard let d = autoreleasepool(invoking: { make(self, n) }) else { return false }; lock.withLock { if !over { kept[n] = d } }; inspect(d); return true }
    /// What the bars are taken to be until it has seen for itself. Then it says so, also when there are none.
    func presume(_ v: Double) { q.async { self.told = v } }
    /// Looks at a few moments across the film, so bars are found early.
    func survey() { q.async { [weak self] in guard let self else { return }; for i in 1...9 where !self.lock.withLock({ self.over }) { let n = self.slots * i / 10; if self.lock.withLock({ self.kept[n] == nil && !self.bad.contains(n) }) { _ = self.take(n) } } } }
    /// Bars are only believed when several bright pictures agree. The narrowest ever seen wins, so scenes that use the full height are never cut.
    private func inspect(_ d: Data) {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return }; let w = 48, h = i.height; var g = [UInt8](repeating: 0, count: w * h)
        g.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        func top(_ r: Int) -> UInt8 { g[(r * w)..<((r + 1) * w)].max()! }
        guard (h / 3..<h * 2 / 3).contains(where: { top($0) > 60 }) else { return }; let a = (0..<h).first { top($0) > 14 } ?? h, b = (0..<h).first { top(h - 1 - $0) > 14 } ?? h, e = min(a, b); guard Double(e) < 0.2 * Double(h) else { return }
        edges.append(e); let m = edges.min()!; guard edges.count >= 5, edges.filter({ $0 <= m + 1 }).count >= 3 || m < 3 else { return }
        let v = m < 3 ? 0 : (Double(m) + 0.6) / Double(h); if abs(v - told) > 0.004 { told = v; DispatchQueue.main.async { self.bars?(v) } }
    }
    private func rest() { if let s = session { VTDecompressionSessionInvalidate(s) }; session = nil }

    // MARK: MKV
    /// `read` gives as many bytes as are available from a position, and nil when there are none.
    static func mkv(_ m: Media, head: Data, instant: Bool, delay: Double, read: @escaping (Int, Int) -> Data?) -> Reel? {
        guard m.dolbyVision != 5, m.marks.count > 1, m.width > 0 else { return nil }   // profile 5 colours only decode correctly inside Apple's player
        let hevc = m.videoCodec == "hevc", name = hevc ? "hvcC" : "avcC"; guard let atom = box(head, name) else { return nil }
        var x: [CFString: Any] = [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: [name: atom]]
        if m.range != "SDR" { x[kCMFormatDescriptionExtension_ColorPrimaries] = kCMFormatDescriptionColorPrimaries_ITU_R_2020; x[kCMFormatDescriptionExtension_YCbCrMatrix] = kCMFormatDescriptionYCbCrMatrix_ITU_R_2020; x[kCMFormatDescriptionExtension_TransferFunction] = m.range == "PQ" ? kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ : kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG }
        else { x[kCMFormatDescriptionExtension_ColorPrimaries] = kCMFormatDescriptionColorPrimaries_ITU_R_709_2; x[kCMFormatDescriptionExtension_YCbCrMatrix] = kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2; x[kCMFormatDescriptionExtension_TransferFunction] = kCMFormatDescriptionTransferFunction_ITU_R_709_2 }
        var f: CMFormatDescription?; CMVideoFormatDescriptionCreate(allocator: nil, codecType: hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, width: Int32(m.width), height: Int32(m.height), extensions: x as CFDictionary, formatDescriptionOut: &f); guard let f else { return nil }
        let w = 480, h = max(2, Int(480 * Double(m.height) / Double(m.width) / 2) * 2), draw = CIContext(options: [.cacheIntermediates: false]), marks = m.marks, hdr = m.range != "SDR"
        let W = min(1920, m.width), H = max(2, Int(Double(W) * Double(m.height) / Double(m.width) / 2) * 2)
        let reel = Reel(m.duration, instant: instant, delay: delay) { r, n in
            let at = marks[Self.near(marks, Double(n) * r.step)].1; var ask = r.size(at: Double(n) * r.step), frame: Data?
            for _ in 0..<5 { guard let d = read(at, ask), !d.isEmpty else { return nil }; let (got, need) = MKVCues.keyframe([UInt8](d)); if let got { frame = got; break }
                if need > d.count, need < 16 << 20 { r.needs(n, need) }; if d.count < ask { return nil }   // the rest isn't here yet
                guard need > 0, need < 16 << 20 else { r.lock.withLock { _ = r.bad.insert(n) }; return nil }; ask = max(need, ask + 1) }
            guard let frame else { return nil }
            r.idle?.cancel(); let i = DispatchWorkItem { [weak r] in r?.rest() }; r.idle = i; defer { r.q.asyncAfter(deadline: .now() + 2, execute: i) }   // a decoder for 4K holds a lot of memory, so it never lingers
            if r.session == nil { let a: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
                VTDecompressionSessionCreate(allocator: nil, formatDescription: f, decoderSpecification: nil, imageBufferAttributes: a as CFDictionary, outputCallback: nil, decompressionSessionOut: &r.session) }
            guard let s = r.session else { return nil }
            var b: CMBlockBuffer?, sample: CMSampleBuffer?, z = frame.count; CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: z, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: z, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &b); guard let b else { return nil }
            _ = frame.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: b, offsetIntoDestination: 0, dataLength: z) }
            CMSampleBufferCreateReady(allocator: nil, dataBuffer: b, formatDescription: f, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &z, sampleBufferOut: &sample); guard let sample else { return nil }
            var image: CVImageBuffer?; let e = VTDecompressionSessionDecodeFrame(s, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { _, _, i, _, _ in image = i }; VTDecompressionSessionWaitForAsynchronousFrames(s)
            guard e == noErr, let image else { if e == kVTInvalidSessionErr { r.rest() } else { r.lock.withLock { _ = r.bad.insert(n) } }; return nil }
            if hdr { return try? draw.heif10Representation(of: CIImage(cvPixelBuffer: image), colorSpace: CGColorSpace(name: CGColorSpace.itur_2100_PQ)!, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6]) }   // small, and still the film's full range
            return draw.jpegRepresentation(of: CIImage(cvPixelBuffer: image), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6])
        }
        reel.full = { t in
            guard let k = marks.lastIndex(where: { $0.0 <= t + 0.03 }) else { return nil }; var ask = 64 << 10, frame: Data?
            for _ in 0..<8 { guard let d = read(marks[k].1, ask), d.count >= ask else { return nil }; let (got, need) = MKVCues.keyframe([UInt8](d), at: marks[k].0); if let got { frame = got; break }; guard need > 0, need < 16 << 20 else { return nil }; ask = need }
            guard let frame else { return nil }; let a: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: W, kCVPixelBufferHeightKey: H, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            var s: VTDecompressionSession?; VTDecompressionSessionCreate(allocator: nil, formatDescription: f, decoderSpecification: nil, imageBufferAttributes: a as CFDictionary, outputCallback: nil, decompressionSessionOut: &s); guard let s else { return nil }; defer { VTDecompressionSessionInvalidate(s) }
            var b: CMBlockBuffer?, sample: CMSampleBuffer?, z = frame.count; CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: z, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: z, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &b); guard let b else { return nil }
            _ = frame.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: b, offsetIntoDestination: 0, dataLength: z) }
            CMSampleBufferCreateReady(allocator: nil, dataBuffer: b, formatDescription: f, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &z, sampleBufferOut: &sample); guard let sample else { return nil }
            var image: CVImageBuffer?; let e = VTDecompressionSessionDecodeFrame(s, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { _, _, i, _, _ in image = i }; VTDecompressionSessionWaitForAsynchronousFrames(s); guard e == noErr, let image else { return nil }
            return (CIImage(cvPixelBuffer: image), abs(marks[k].0 - t) < 0.15)
        }
        let X = min(Lamp.wide, m.width); reel.quick = Quick(f, [kCVPixelBufferPixelFormatTypeKey: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: X, kCVPixelBufferHeightKey: max(2, Int(Double(X) * Double(m.height) / Double(m.width) / 2) * 2), kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true], Frames.track(head) ?? (1, 1000)); return reel
    }
    /// The keyframe closest to a moment.
    static func near(_ m: [(Double, Int)], _ t: Double) -> Int { var lo = 0, hi = m.count; while lo < hi { let c = (lo + hi) / 2; if m[c].0 <= t { lo = c + 1 } else { hi = c } }; if lo == 0 { return 0 }; return lo < m.count && m[lo].0 - t < t - m[lo - 1].0 ? lo : lo - 1 }
    func moment(_ t: Double) -> Double { Double(slot(t)) * step }

    // MARK: files Apple's player reads by itself
    /// `may` keeps a torrent from being asked for parts that would have to be fetched at a bad time.
    static func apple(_ u: URL, duration: Double, may: @escaping (Double) -> Bool = { _ in true }) -> Reel? {
        guard u.pathExtension.lowercased() != "m3u8", duration > 0 else { return nil }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.maximumSize = CGSize(width: 480, height: 480); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .positiveInfinity; g.requestedTimeToleranceAfter = .positiveInfinity
        let reel = Reel(duration, instant: u.isFileURL, delay: u.isFileURL ? 0 : 0.09) { r, n in guard may(Double(n) * r.step), let i = try? g.copyCGImage(at: CMTime(seconds: Double(n) * r.step, preferredTimescale: 600), actualTime: nil) else { return nil }
            let d = NSMutableData(); guard let o = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) else { return nil }; CGImageDestinationAddImage(o, i, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary); return CGImageDestinationFinalize(o) ? d as Data : nil }
        reel.full = { t in guard may(t) else { return nil }; let b = AVAssetImageGenerator(asset: g.asset); b.maximumSize = CGSize(width: 1920, height: 1920); b.appliesPreferredTrackTransform = true; b.dynamicRangePolicy = .matchSource; b.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600); b.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            return (try? b.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil)).map { (CIImage(cgImage: $0), true) } }
        return reel
    }
}

/// Where every frame of the picture lies in the engine's own pieces, and when it is shown.
enum Frames {
    struct One { let at: Range<Int>, shown: Double, key: Bool }
    typealias Box = (kind: UInt32, all: Range<Int>, body: Range<Int>)
    static func u32(_ d: UnsafeRawBufferPointer, _ i: Int) -> UInt32 { i >= 0 && i + 4 <= d.count ? UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3]) : 0 }
    static func boxes(_ d: UnsafeRawBufferPointer, _ r: Range<Int>) -> [Box] { var o = r.lowerBound, l: [Box] = []; while o + 8 <= r.upperBound { let z = Int(u32(d, o)); guard z >= 8, o + z <= r.upperBound else { break }; l.append((u32(d, o + 4), o..<(o + z), (o + 8)..<(o + z))); o += z }; return l }
    static func kind(_ s: StaticString) -> UInt32 { s.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } } }
    /// The picture's track, and how finely its time is counted.
    static func track(_ head: Data) -> (UInt32, Double)? { head.withUnsafeBytes { d in
        guard let moov = boxes(d, 0..<d.count).first(where: { $0.kind == kind("moov") }) else { return nil }
        for t in boxes(d, moov.body) where t.kind == kind("trak") { let p = boxes(d, t.body); guard let k = p.first(where: { $0.kind == kind("tkhd") }), let m = p.first(where: { $0.kind == kind("mdia") }) else { continue }; let i = boxes(d, m.body)
            guard let h = i.first(where: { $0.kind == kind("hdlr") }), u32(d, h.body.lowerBound + 8) == kind("vide"), let x = i.first(where: { $0.kind == kind("mdhd") }) else { continue }
            return (u32(d, k.body.lowerBound + (d[k.body.lowerBound] == 1 ? 20 : 12)), Double(max(1, u32(d, x.body.lowerBound + (d[x.body.lowerBound] == 1 ? 20 : 12))))) }
        return nil } }
    static func list(_ d: UnsafeRawBufferPointer, _ id: UInt32, _ scale: Double) -> [One] { var l: [One] = []
        for m in boxes(d, 0..<d.count) where m.kind == kind("moof") { for t in boxes(d, m.body) where t.kind == kind("traf") {
            let p = boxes(d, t.body); guard let h = p.first(where: { $0.kind == kind("tfhd") }), u32(d, h.body.lowerBound + 4) == id, let td = p.first(where: { $0.kind == kind("tfdt") }) else { continue }
            let hf = u32(d, h.body.lowerBound); var o = h.body.lowerBound + 8, dur: UInt32 = 0, size: UInt32 = 0, flags: UInt32 = 0; if hf & 1 != 0 { o += 8 }; if hf & 2 != 0 { o += 4 }; if hf & 8 != 0 { dur = u32(d, o); o += 4 }; if hf & 16 != 0 { size = u32(d, o); o += 4 }; if hf & 32 != 0 { flags = u32(d, o) }
            var now = d[td.body.lowerBound] == 1 ? Double(u32(d, td.body.lowerBound + 4)) * 4294967296 + Double(u32(d, td.body.lowerBound + 8)) : Double(u32(d, td.body.lowerBound + 4)), place = m.all.upperBound + 8
            for r in p where r.kind == kind("trun") { let f = u32(d, r.body.lowerBound), n = Int(u32(d, r.body.lowerBound + 4)); var q = r.body.lowerBound + 8, first: UInt32?; if f & 1 != 0 { place = m.all.lowerBound + Int(Int32(bitPattern: u32(d, q))); q += 4 }; if f & 4 != 0 { first = u32(d, q); q += 4 }
                for k in 0..<n { var dd = dur, zz = size, ff = k == 0 ? first ?? flags : flags, c = 0.0; if f & 0x100 != 0 { dd = u32(d, q); q += 4 }; if f & 0x200 != 0 { zz = u32(d, q); q += 4 }; if f & 0x400 != 0 { ff = u32(d, q); q += 4 }; if f & 0x800 != 0 { c = Double(Int32(bitPattern: u32(d, q))); q += 4 }
                    guard place >= 0, place + Int(zz) <= d.count else { return l }; l.append(One(at: place..<(place + Int(zz)), shown: (now + c) / scale, key: ff & 0x10000 == 0)); now += Double(dd); place += Int(zz) } } } }
        return l }
}

/// For a short skip the film runs out of memory while macOS gets its own player there, which takes it a third of a second or more. This is the clock both follow: it starts with the key press, and the real film joins it on the way, in step.
final class Relay {
    let at, host: Double; var thin = false; private let lock = NSLock(); private var frames: [(Double, CIImage)] = [], last: CIImage?, still: Double?, done = false; var first: ((CIImage) -> Void)?   // first: called once, with the very first picture
    init(_ t: Double, runs: Bool) { at = t; host = CACurrentMediaTime(); still = runs ? nil : t }
    /// Which moment of the film is on now.
    func now(_ h: Double = CACurrentMediaTime()) -> Double { lock.withLock { still ?? at + max(0, h - host) } }
    func freeze() { let t = now(); lock.withLock { still = t } }
    var runs: Bool { lock.withLock { still == nil } }; var over: Bool { lock.withLock { done } }; var full: Bool { lock.withLock { frames.count >= 10 } }
    /// The picture for a moment. What is past goes at once, a decoded frame is large.
    func frame(_ t: Double? = nil) -> CIImage? { let t = t ?? now(); return lock.withLock { while frames.count > 1, frames[1].0 <= t + 0.004 { frames.removeFirst() }; if let f = frames.first, f.0 <= t + 0.03 { last = f.1 }; return last } }
    func add(_ t: Double, _ i: CIImage) { lock.lock(); if done { return lock.unlock() }; let k = frames.firstIndex { $0.0 > t } ?? frames.count; frames.insert((t, i), at: k); let f = t <= at + 0.02 ? first : nil; if f != nil { first = nil; last = i }; lock.unlock(); f?(i) }
    func stop() { lock.withLock { done = true; frames = []; first = nil } }
}

/// Decodes the film out of the engine's pieces in memory: from the keyframe before a moment on, unseen, and then every frame. It keeps its decoder for a while, because one press is often followed by another.
final class Quick {
    private let f: CMFormatDescription, looks: [CFString: Any], id: UInt32, scale: Double, q = DispatchQueue(label: "quick", qos: .userInteractive); private var s: VTDecompressionSession?, idle: DispatchWorkItem?
    init(_ f: CMFormatDescription, _ l: [CFString: Any], _ t: (UInt32, Double)) { self.f = f; looks = l; id = t.0; scale = t.1 }
    func play(_ r: Relay, for long: Double, _ piece: @escaping (Double) -> Data?) { q.async { [self] in guard !r.over else { return }
        idle?.cancel(); let w = DispatchWorkItem { [weak self] in if let s = self?.s { VTDecompressionSessionInvalidate(s) }; self?.s = nil }; idle = w; defer { q.asyncAfter(deadline: .now() + 3, execute: w) }
        if s == nil { VTDecompressionSessionCreate(allocator: nil, formatDescription: f, decoderSpecification: nil, imageBufferAttributes: looks as CFDictionary, outputCallback: nil, decompressionSessionOut: &s) }; guard let s else { return }
        var t = r.at, begin = true, bad = false
        while !r.over, !bad, t < r.at + long, let data = piece(t) { data.withUnsafeBytes { d in let l = Frames.list(d, id, scale); guard !l.isEmpty else { bad = true; return }; var from = 0, seen = -1.0
                if begin { guard let want = l.indices.filter({ l[$0].shown <= t + 0.004 }).max(by: { l[$0].shown < l[$1].shown }), let k = l[...want].lastIndex(where: \.key) else { bad = true; return }; from = k; seen = l[want].shown; begin = false }
                for k in from..<l.count { while r.full, !r.over { usleep(3000) }; if r.over || !r.runs && l[k].shown > r.at + 0.2 { bad = true; break }; let x = l[k], quiet = x.shown < seen - 0.0005; var b: CMBlockBuffer?, m: CMSampleBuffer?, z = x.at.count
                    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: z, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: z, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &b); guard let b else { bad = true; break }; CMBlockBufferReplaceDataBytes(with: d.baseAddress! + x.at.lowerBound, blockBuffer: b, offsetIntoDestination: 0, dataLength: z)
                    CMSampleBufferCreateReady(allocator: nil, dataBuffer: b, formatDescription: f, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &z, sampleBufferOut: &m); guard let m else { bad = true; break }
                    if VTDecompressionSessionDecodeFrame(s, sampleBuffer: m, flags: quiet ? [._EnableAsynchronousDecompression, ._DoNotOutputFrame] : [._EnableAsynchronousDecompression], infoFlagsOut: nil, outputHandler: { _, _, i, _, _ in if let i, !quiet { r.add(x.shown, CIImage(cvPixelBuffer: i)) } }) != noErr { bad = true; VTDecompressionSessionInvalidate(s); self.s = nil; break } }
                t = max(t + 0.05, (l.map(\.shown).max() ?? t) + 0.045) } }
        if self.s != nil { VTDecompressionSessionWaitForAsynchronousFrames(s) } } }
}

extension MKVCues {
    /// The first video keyframe in a cluster, or how many bytes are needed to see all of it. (nil, 0) means there is none.
    static func keyframe(_ d: [UInt8], at t: Double? = nil) -> (Data?, Int) {   // t: a cluster can hold several, from different shots. This picks the one shown at that moment
        var p = 0; guard let c = element(d, &p), c.id == 0x1F43B675 else { return (nil, 0) }; let end = c.size < 0 ? Int.max : c.start + c.size; var base = 0, first: Data?
        func early(_ s: Int) -> Bool { guard let t else { return false }; return Double(base + Int(Int16(bitPattern: UInt16(d[s + 1]) << 8 | UInt16(d[s + 2])))) / 1000 < t - 0.02 }
        func video(_ s: Int) -> Bool { s + 4 < d.count && d[s] == 0x81 }   // track 1
        while p < end { guard p + 16 < d.count else { return (nil, p + max(512 << 10, t == nil ? 0 : p)) }; guard let e = element(d, &p), e.size >= 0 else { return (nil, 0) }; let stop = e.start + e.size
            if e.id == 0xE7, e.start + e.size <= d.count { base = d[e.start..<(e.start + e.size)].reduce(0) { $0 << 8 | Int($1) } }
            if e.id == 0xA3, video(e.start), d[e.start + 3] & 0x80 != 0, early(e.start) { if first == nil, stop <= d.count { first = Data(d[(e.start + 4)..<stop]) }; p = stop; continue }
            if e.id == 0xA3, video(e.start), d[e.start + 3] & 0x80 != 0 { return stop <= d.count ? (Data(d[(e.start + 4)..<stop]), 0) : (nil, stop) }
            if e.id == 0xA0 { guard stop <= d.count else { return (nil, stop) }; var at: Element?, refers = false; each(d, e.start, stop) { if $0.id == 0xA1 { at = $0 }; if $0.id == 0xFB { refers = true } }
                if let at, video(at.start), !refers, early(at.start) { if first == nil { first = Data(d[(at.start + 4)..<(at.start + at.size)]) }; p = stop; continue }
                if let at, video(at.start), !refers { return (Data(d[(at.start + 4)..<(at.start + at.size)]), 0) } }
            p = stop }
        return (first, 0)
    }
    /// Blocking read for the preview queue.
    static func plain(_ s: String) -> (Int, Int) -> Data? {
        if s.hasPrefix("http"), let u = URL(string: s) { return { off, n in var r = URLRequest(url: u); r.timeoutInterval = 12; r.setValue("bytes=\(off)-\(off + n - 1)", forHTTPHeaderField: "Range"); let done = DispatchSemaphore(value: 0); var got: Data?
            URLSession.shared.dataTask(with: r) { d, a, _ in if (a as? HTTPURLResponse)?.statusCode == 206 { got = d }; done.signal() }.resume(); done.wait(); return got } }
        let h = try? FileHandle(forReadingFrom: URL(fileURLWithPath: s)); return { off, n in try? h?.seek(toOffset: UInt64(off)); return try? h?.read(upToCount: n) }
    }
}
