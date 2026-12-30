import SwiftUI
import AVFoundation
/// Only for trying things out: plays films of every kind of HDR and says what came out at the other end. RANGE=address|address, "+" before an address sends it through the engine.
struct RangeTest: View {
    @Own private var player = AVPlayer()
    var body: some View { ZStack { Color.black; Screen(player: player, gravity: .resizeAspect) }.ignoresSafeArea().task { await run() } }
    private func say(_ s: String) { print(s) }
    private func has(_ d: Data, _ w: String) -> Bool { d.range(of: Data(w.utf8)) != nil }
    @MainActor private func run() async {
        setbuf(stdout, nil); UIApplication.shared.isIdleTimerDisabled = true; let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, screen = scene?.screen ?? UIScreen.main
        say("DEVICE \(UIDevice.current.systemVersion) eligible \(AVPlayer.eligibleForHDRPlayback) potential \(screen.potentialEDRHeadroom) now \(screen.currentEDRHeadroom) brightness \(screen.brightness) low power \(ProcessInfo.processInfo.isLowPowerModeEnabled) heat \(ProcessInfo.processInfo.thermalState.rawValue)")
        let room = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0], q = try? room.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey])
        say("STORE kept setting \(Vault.size) held \(Vault.held >> 20) MB limit \(Vault.limit >> 20) MB | free \((q?.volumeAvailableCapacity ?? 0) >> 20) important \((q?.volumeAvailableCapacityForImportantUsage ?? 0) >> 20) opportunistic \((q?.volumeAvailableCapacityForOpportunisticUsage ?? 0) >> 20) MB")
        #if !targetEnvironment(macCatalyst)
        say("MODES hlg \(AVPlayer.availableHDRModes.contains(.hlg)) hdr10 \(AVPlayer.availableHDRModes.contains(.hdr10)) dolby \(AVPlayer.availableHDRModes.contains(.dolbyVision))")
        #endif
        for w in (Bench.e["RANGE"] ?? "").components(separatedBy: "|") { let own = w.hasPrefix("+"), u = (own ? String(w.dropFirst()) : w).replacingOccurrences(of: "tmp:", with: FileManager.default.temporaryDirectory.path + "/"), name = u.components(separatedBy: "/").last?.removingPercentEncoding ?? u; say("== \(name) \(own ? "THROUGH THE ENGINE" : "DIRECT")"); var e: Engine?, store: Kept?
            do { let a: AVURLAsset
                if own { let k = await Kept.open(u); store = k; let m = try await Media.open(k?.url ?? u); say("  read: dolby \(m.dolbyVision) compat \(m.dvCompat) range \(m.range) fps \(m.fps) \(m.width)x\(m.height) \(m.videoCodec) pieces \(m.cuts.count)"); let x = Engine(m, limit: 48 << 20); e = x; let s = try await x.start(at: 0); a = AVURLAsset(url: s)
                    if let t = try? String(data: await URLSession.shared.data(from: s).0, encoding: .utf8) { say("  list: " + (t.split(separator: "\n").first { $0.hasPrefix("#EXT-X-STREAM") }.map(String.init) ?? "?")) }; let h = x.head; say("  boxes: " + ["dvh1", "hvc1", "dvcC", "dvvC", "hvcE", "colr", "mdcv", "clli", "amve"].filter { has(h, $0) }.joined(separator: " ")) }
                else { a = AVURLAsset(url: URL(string: u)!) }
                let i = AVPlayerItem(asset: a), out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]); i.add(out); player.replaceCurrentItem(with: i); player.isMuted = true; player.play(); var most = 0.0, line = [String](), b: CVPixelBuffer?
                for k in 0..<56 { try? await Task.sleep(for: .milliseconds(125)); most = max(most, screen.currentEDRHeadroom); if k % 8 == 7 { line.append(String(format: "%.2f", screen.currentEDRHeadroom)) }; if let p = out.copyPixelBuffer(forItemTime: i.currentTime(), itemTimeForDisplay: nil) { b = p }; if i.status == .failed { break } }
                say("  player: status \(i.status.rawValue) at \(String(format: "%.1f", i.currentTime().seconds)) s \(i.error.map { "ERROR \($0)" } ?? "") size \(i.presentationSize)")
                for v in (try? await a.load(.variants)) ?? [] { if let q = v.videoAttributes { say("  variant: range \(q.videoRange.rawValue) codecs \(q.codecTypes.map { String(format: "%c%c%c%c", $0 >> 24 & 255, $0 >> 16 & 255, $0 >> 8 & 255, $0 & 255) }) fps \(q.nominalFrameRate ?? 0)") } }
                for t in i.tracks { guard let q = t.assetTrack, q.mediaType == .video else { continue }; for f in (try? await q.load(.formatDescriptions)) ?? [] { let c = CMFormatDescriptionGetMediaSubType(f), x = CMFormatDescriptionGetExtensions(f) as? [String: Any] ?? [:], atoms = (x["SampleDescriptionExtensionAtoms"] as? [String: Any])?.keys.sorted() ?? []
                    say("  track: \(String(format: "%c%c%c%c", c >> 24 & 255, c >> 16 & 255, c >> 8 & 255, c & 255)) hdr \(q.hasMediaCharacteristic(.containsHDRVideo)) transfer \(x["CVImageBufferTransferFunction"] ?? "-") colours \(x["CVImageBufferColorPrimaries"] ?? "-") mastering \(x["MasteringDisplayColorVolume"] != nil) light \(x["ContentLightLevelInfo"] != nil) atoms \(atoms)") } }
                if let b { let at = CVBufferCopyAttachments(b, .shouldPropagate) as? [String: Any] ?? [:]; say("  frame: \(CVPixelBufferGetWidth(b))x\(CVPixelBufferGetHeight(b)) \(at.keys.sorted().map { $0.replacingOccurrences(of: "CVImageBuffer", with: "") })") } else { say("  frame: none") }
                say("  screen: above white, each second \(line.joined(separator: " ")) most \(String(format: "%.2f", most))")
            } catch { say("  FAILED \(error)") }
            player.replaceCurrentItem(with: nil); e?.stop(); try? await Task.sleep(for: .milliseconds(800)) }
        say("RANGE DONE"); exit(0)
    }
}
