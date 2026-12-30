import AVFoundation
import Accelerate
import AudioToolbox
import Speech

/// Takes the sound of a film apart into what is spoken and everything else, and knows what is said and when. Apple's own models do it, on the device.
enum Stems {
    struct Said: Sendable { let at: ClosedRange<Double>, text: String; var whole: [ClosedRange<Double>] = [], marks: [(at: Double, word: String)] = []; var words: Int { text.split(separator: " ").count } }
    /// The voice, and the rest. Both together are exactly the original again.
    static func apart(_ w: Score.Wave) async -> (voice: Score.Wave, rest: Score.Wave)? { await Bench.quick { _ in split(w) } }
    private static func split(_ w: Score.Wave) -> (voice: Score.Wave, rest: Score.Wave)? {
        let n = w.count, kind = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0); var ask = kind
        guard n > 4800, AudioComponentFindNext(nil, &ask) != nil, let f = AVAudioFormat(standardFormatWithSampleRate: Score.rate, channels: 2), let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)), let o = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 4096), let d = b.floatChannelData, let q = o.floatChannelData else { return nil }
        let e = AVAudioEngine(), p = AVAudioPlayerNode(), x = AVAudioUnitEffect(audioComponentDescription: kind); guard (try? e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)) != nil else { return nil }; e.attach(p); e.attach(x); e.connect(p, to: x, format: f); e.connect(x, to: e.mainMixerNode, format: f)
        guard AudioUnitSetParameter(x.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, Float(kAUSoundIsolationSoundType_HighQualityVoice), 0) == noErr, AudioUnitSetParameter(x.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0) == noErr, (try? e.start()) != nil else { return nil }; defer { p.stop(); e.stop() }
        b.frameLength = AVAudioFrameCount(n); w.l.withUnsafeBufferPointer { d[0].update(from: $0.baseAddress!, count: n) }; w.r.withUnsafeBufferPointer { d[1].update(from: $0.baseAddress!, count: n) }; p.scheduleBuffer(b, completionHandler: nil); p.play()
        let late = Int((x.auAudioUnit.latency * Score.rate).rounded()); var l: [Float] = [], r: [Float] = []; l.reserveCapacity(n + late + 4096); r.reserveCapacity(n + late + 4096); while l.count < n + late { guard (try? e.renderOffline(4096, to: o)) == .success, o.frameLength > 0 else { break }; let k = Int(o.frameLength); l += UnsafeBufferPointer(start: q[0], count: k); r += UnsafeBufferPointer(start: q[1], count: k) }
        guard l.count >= n + late else { return nil }; let v = Score.Wave(Array(l[late..<late + n]), Array(r[late..<late + n])); return (v, Score.Wave(vDSP.subtract(w.l, v.l), vDSP.subtract(w.r, v.r)))
    }
    /// From where to where every single sentence goes.
    private static func sentences(_ t: AttributedString) -> [ClosedRange<Double>] { var o: [ClosedRange<Double>] = [], from: Double?, to = 0.0; for r in t.runs { guard let a = r.audioTimeRange else { continue }; if from == nil { from = a.start.seconds }; to = max(to, a.end.seconds); let s = String(t[r.range].characters).trimmingCharacters(in: .whitespacesAndNewlines); if let f = from, let c = s.last, ".?!".contains(c), to > f { o.append(f...to); from = nil } }; if let f = from, to > f { o.append(f...to) }; return o }
    /// Everything that is said, if the device can write it down. It never downloads anything for it.
    static func lines(_ u: URL) async -> [Said] {
        guard SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) else { return [] }; let t = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange]); _ = try? await AssetInventory.reserve(locale: l); guard await AssetInventory.status(forModules: [t]) == .installed, let f = try? AVAudioFile(forReading: u) else { return [] }
        let an = SpeechAnalyzer(modules: [t]); async let all: [Said] = { var o: [Said] = []; do { for try await r in t.results { let x = r.text.runs.compactMap(\.audioTimeRange); if let a = x.first?.start.seconds, let b = x.last?.end.seconds, b > a { o.append(Said(at: a...b, text: String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines), whole: sentences(r.text), marks: r.text.runs.compactMap { q in q.audioTimeRange.map { ($0.start.seconds, String(r.text[q.range].characters).trimmingCharacters(in: .whitespaces)) } }.filter { !$0.1.isEmpty })) } } } catch {}; return o }()
        do { if let e = try await an.analyzeSequence(from: f) { try await an.finalizeAndFinish(through: e) } else { await an.cancelAndFinishNow() } } catch { await an.cancelAndFinishNow() }; return await all
    }
    /// Lines that can stand alone in the dark: short, whole, and not only one word over and over.
    static func alone(_ l: [Said]) -> [Said] { l.filter { let s = $0.at.upperBound - $0.at.lowerBound, w = Set($0.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" })); return s > 0.6 && s < 3.4 && $0.words > 2 && $0.words < 11 && w.count > 2 && !$0.text.contains("...") } }
}
