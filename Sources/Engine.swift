import Foundation
import Network

func box(_ d: Data, _ name: String) -> Data? {
    guard let r = d.range(of: Data(name.utf8)), r.lowerBound >= 4 else { return nil }
    let n = d[(r.lowerBound - 4)..<r.lowerBound].reduce(0) { $0 << 8 | Int($1) }
    guard n >= 8, r.lowerBound - 4 + n <= d.endIndex else { return nil }
    return Data(d[r.upperBound..<(r.lowerBound - 4 + n)])
}

/// Repackages a file into short pieces for Apple's player, only when they are asked for.
/// Nothing is re-encoded. Pieces are held in a capped memory buffer.
final class Engine {
    static let trace = ProcessInfo.processInfo.environment["TRACE"] != nil
    let media: Media; private(set) var atmosObjects = 0
    private let q = DispatchQueue(label: "engine"), batch = 4, limit: Int
    private var cache: [Int: Data] = [:], order: [Int] = [], running: [Int: Process] = [:]
    /// Who is waiting for a piece. They get it in fragments of under half a second, as those are made.
    private enum Bit { case data(Data), done, fail }
    private var here = 0   // the piece being watched
    private var taps: [Int: [(Bit) -> Void]] = [:], growing: [Int: Data] = [:], reached: [Int: Int] = [:]
    private var initSegment = Data(), listener: NWListener?, master = "", playlist = "", closed = false
    /// Subtitles inside the film are read along with the video, never downloaded separately.
    var onText: (([Cue], Int) -> Void)?; private var textIndex: Int?, read = Set<Int>(), side: [Process] = []
    private let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("atmoscinema-" + UUID().uuidString)
    init(_ m: Media, limit: Int = 160 << 20) { media = m; self.limit = limit }
    var head: Data { q.sync { initSegment } }
    /// A disc's sound, which Apple's player can't open: it is decoded here and travels beside the picture.
    private(set) var disc: Disc?; private var fetching: [Int: Process] = [:], failed: [Int: Int] = [:]
    /// What has to be known to read the sound, wherever it travels.
    var ears: Data { disc == nil ? head : Data() }
    var bufferedBytes: Int { q.sync { cache.values.reduce(0) { $0 + $1.count } } }

    func start(at t: Double = 0) async throws -> URL {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        if media.audioIndex >= 0, Disc.opens(media.audioCodec) { disc = Disc(channels: media.channels, atmos: media.isAtmos, cuts: media.cuts, long: media.duration, room: limit) { [weak self] s in self?.fetch(s) }
            guard let d = disc else { throw Failure("This sound track couldn't be played.") }; d.ask(Disc.piece(t)) { _ in } }
        let first: Bool? = await withCheckedContinuation { k in q.async { var told = false; self.segment(t > 0 ? self.piece(t) : 0) { b in guard !told else { return }; told = true; if case .fail = b { k.resume(returning: nil) } else { k.resume(returning: true) } } } }
        let head = q.sync { initSegment }
        guard first != nil, let v = codecString(head) else { throw Failure("This video couldn't be prepared for playback.") }
        if let d = disc { let ok: Bool = await withCheckedContinuation { k in var told = false; d.ask(Disc.piece(t)) { b in guard !told else { return }; told = true; if case .fail = b { k.resume(returning: false) } else { k.resume(returning: true) } } }
            guard ok else { throw Failure("This sound track couldn't be played.") }; if media.isAtmos { atmosObjects = max(1, d.moving) } }
        if let b = box(head, "dec3"), b.count >= 7, b[b.count - 2] & 1 == 1 { atmosObjects = Int(b[b.count - 1]) }
        let a = ["eac3": "ec-3", "ac3": "ac-3", "aac": "mp4a.40.2", "alac": "alac", "flac": "fLaC", "opus": "Opus"][media.audioCodec] ?? disc?.codec ?? "mp4a.40.2"
        var inf = "BANDWIDTH=25000000,CODECS=\"\(v)\(media.audioIndex < 0 ? "" : "," + a)\",VIDEO-RANGE=\(media.range),RESOLUTION=\(media.width)x\(media.height)"
        if media.fps > 0 { inf += String(format: ",FRAME-RATE=%.3f", media.fps) }
        if media.dolbyVision == 8, media.dvCompat == 1 || media.dvCompat == 4 { inf += ",SUPPLEMENTAL-CODECS=\"dvh1.08.\(String(format: "%02d", media.dvLevel))/\(media.dvCompat == 1 ? "db1p" : "db4h")\"" }
        if disc != nil { inf += ",AUDIO=\"a\"" }; let beside = disc.map { "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"Sound\",DEFAULT=YES,AUTOSELECT=YES,CHANNELS=\"\($0.channels)\",URI=\"sound.m3u8\"\n" } ?? ""
        master = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n\(beside)#EXT-X-STREAM-INF:\(inf)\nvideo.m3u8\n"
        let c = media.cuts, len = c.indices.map { ($0 + 1 < c.count ? c[$0 + 1] : max(media.duration, c[$0] + 0.1)) - c[$0] }
        playlist = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int(len.max()!.rounded(.up)))\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MAP:URI=\"init.mp4\"\n" + (t > 0 ? String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=YES\n", t) : "")
            + len.enumerated().map { String(format: "#EXTINF:%.5f,\n%d.m4s\n", $1, $0) }.joined() + "#EXT-X-ENDLIST\n"
        let u = URL(string: "http://127.0.0.1:\(try await listen())/master.m3u8")!; q.sync { base = u }; return u
    }
    private func piece(_ t: Double) -> Int { max(0, (media.cuts.firstIndex { $0 > t } ?? media.cuts.count) - 1) }
    func subtitles(_ index: Int?) { q.async { self.textIndex = index; self.read = []; self.side.forEach { $0.terminate() }; self.side = [] } }
    /// Makes sure the lines around this moment have been read, also when the video there was loaded earlier.
    func lines(at t: Double) { q.async { self.here = self.piece(t); guard let i = self.textIndex, !self.closed else { return }; let n = self.piece(t)
        guard let from = [n, n + 1].first(where: { $0 < self.media.cuts.count && !self.read.contains($0) }), self.side.count < 2 else { return }
        let end = min(from + self.batch, self.media.cuts.count), c = self.media.cuts, p = Process(), out = Pipe(); self.read.formUnion(from..<end)
        var a = ["-v", "error", "-nostdin"]; if from > 0 { a += ["-ss", String(format: "%.3f", c[from] + 0.2)] }; a += ["-copyts", "-i", self.media.source]; if end < c.count { a += ["-to", String(format: "%.3f", c[end])] }
        p.executableURL = Tools.ffmpeg; p.arguments = a + ["-map", "0:\(i)", "-c:s", "srt", "-flush_packets", "1", "-f", "srt", "pipe:1"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }; self.side.append(p); let h = out.fileHandleForReading
        Thread.detachNewThread { [weak self] in self?.follow(h, i); p.waitUntilExit(); self?.q.async { self?.side.removeAll { $0 === p }; if p.terminationStatus != 0, self?.textIndex == i { self?.read.subtract(from..<end) } } } } }
    /// Hands over each line as soon as it has been read completely.
    private func follow(_ h: FileHandle, _ i: Int) { var buf = Data(); let gap = Data("\n\n".utf8)
        while true { let d = h.availableData; if d.isEmpty { if !buf.isEmpty { onText?(Cue.read(String(decoding: buf, as: UTF8.self)), i) }; return }; buf += d
            if let r = buf.range(of: gap, options: .backwards) { onText?(Cue.read(String(decoding: buf[..<r.upperBound], as: UTF8.self)), i); buf = Data(buf[r.upperBound...]) } } }
    /// Never waits long: the queue may be busy handing film to the player, and leaving a film or quitting must not hang on that.
    /// `wait`: only where the app itself is about to end, or the temporary files would stay behind. Anywhere else the window would stand still for it.
    func stop(wait: Bool = false) { let done = DispatchSemaphore(value: 0); q.async(qos: .userInitiated, flags: .enforceQoS) { [self] in closed = true; disc?.close(); fetching.values.forEach { $0.terminate() }; fetching = [:]; side.forEach { $0.terminate() }; running.values.forEach { $0.terminate() }; running = [:]; cache = [:]; listener?.cancel(); let w = taps.values.flatMap { $0 }; taps = [:]; growing = [:]; w.forEach { $0(.fail) }; try? FileManager.default.removeItem(at: tmp); done.signal() }; if wait { _ = done.wait(timeout: .now() + 0.25) } }

    // MARK: pieces (all on q)
    private func segment(_ n: Int, _ tap: @escaping (Bit) -> Void) {
        guard !closed, media.cuts.indices.contains(n) else { return tap(.fail) }
        var tap = tap; if Self.told { let t0 = Date(), inner = tap; var first = true; print(String(format: "   %.3f asked for piece %d%@", t0.timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), n, cache[n] != nil ? " (here)" : "")); tap = { b in if first { first = false; print(String(format: "   %.3f piece %d answers after %.0f ms", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), n, -t0.timeIntervalSinceNow * 1000)) }; inner(b) } }
        if let d = cache[n] { order.removeAll { $0 == n }; order.append(n); tap(.data(d)); tap(.done); return }
        if let d = growing[n], !d.isEmpty { tap(.data(d)) }; taps[n, default: []].append(tap)
        if let g = goal { if (g.0..<(g.0 + batch)).contains(n) { } else if -g.1.timeIntervalSinceNow < 12 { fail(n); return } }   // the old scene plays on for a moment after a jump, but it may not take the download back
        if !running.keys.contains(where: { n >= $0 && n < $0 + batch }) { run(from: n) }
    }
    private func fail(_ n: Int) { growing[n] = nil; taps.removeValue(forKey: n)?.forEach { $0(.fail) } }
    private static let told = ProcessInfo.processInfo.environment["TEST_LAMP"] != nil
    private var goal: (Int, Date)?, left = false, base: URL?
    /// The same film for a second player. It wakes up on a piece that is still in memory, so it is ready at once and can go anywhere from there.
    func fork(near t: Double) -> URL? { q.sync { let n = piece(t); guard let base, let c = cache.keys.min(by: { abs($0 - n) < abs($1 - n) }) else { return nil }; return base.deletingLastPathComponent().appendingPathComponent(String(format: "at-%.3f.m3u8", media.cuts[c] + 0.02)) } }
    func settle() { q.async { self.goal = nil; self.left = false } }
    /// The player leaves the old place now. Whatever it still waits for there is let go, or it would wait a second before asking for the new one.
    func release() { q.async { self.left = true; if let g = self.goal { for k in self.taps.keys where !(g.0..<(g.0 + self.batch)).contains(k) { self.fail(k) } } } }
    /// A jump: drops the old place at once and starts on the new one before the player has even asked.
    func jump(to t: Double) { q.async { guard !self.closed else { return }; let n = self.piece(t); self.disc?.jump(to: Disc.piece(t)); for (k, p) in self.fetching where !(k..<(k + self.batch)).contains(n) { p.terminate() }; self.goal = (n, Date()); self.left = false; for k in self.taps.keys where !(n..<(n + self.batch)).contains(k) { self.fail(k) }
        for (k, p) in self.running where !(k..<(k + self.batch)).contains(n) || (self.reached[k] ?? k) < n { p.terminate(); self.running[k] = nil }
        if self.cache[n] == nil, !self.running.keys.contains(where: { n >= $0 && n < $0 + self.batch }) { self.run(from: n) } } }
    /// The start of a piece close to a moment. Landing there needs no film from before it.
    func landing(_ t: Double, _ cost: (Double) -> Double) -> Double? { let n = piece(t); return (max(0, n - 1)...min(media.cuts.count - 1, n + 1)).map { media.cuts[$0] }.filter { abs($0 - t) <= 5 }.min { cost($0) + abs($0 - t) * 0.12 < cost($1) + abs($1 - t) * 0.12 } }
    /// The film's data between two moments, for its sound: what is here, and with `wait` also what is still arriving.
    func sound(from a: Double, to b: Double, wait: Bool, _ take: @escaping ([Data]) -> Void) { q.async { guard !self.closed else { return }; if let d = self.disc { d.listen(from: a, to: b, wait: wait) { take([Ear.plain($0, $1)]) }; return }; let n = self.piece(a), m = max(n, self.piece(b)); take((n...m).compactMap { self.cache[$0] ?? self.growing[$0] })
        if wait { for k in n...m where self.cache[k] == nil { self.taps[k, default: []].append { if case .data(let d) = $0 { take([d]) } } } } } }
    func has(_ t: Double) -> Bool { q.sync { cache[piece(t)] != nil } }
    /// What is here of the piece around a moment, also while it is still arriving.
    func bits(_ t: Double) -> Data? { q.sync { closed ? nil : cache[piece(t)] ?? growing[piece(t)] } }
    /// The piece of film around a moment, if it is in memory.
    func around(_ t: Double) -> Data? { q.sync { closed ? nil : cache[piece(t)] } }
    private func run(from n: Int) {
        for (k, p) in running where !(k..<(k + batch)).contains(where: { taps[$0] != nil }) { p.terminate() }  // no longer wanted after a jump
        let c = media.cuts, end = min(n + batch, c.count), p = Process(), dir = tmp.appendingPathComponent("\(n)-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<(end - n) { mkfifo(dir.path + "/\(i).mp4", 0o600) }   // pipes, not files: the video only ever passes through memory
        var a = ["-v", "error", "-nostdin", "-y"]
        if n > 0 { a += ["-ss", String(format: "%.3f", c[n] + 0.2)] }
        a += ["-copyts", "-i", media.source]
        if end < c.count { a += ["-to", String(format: "%.3f", c[end])] }
        a += ["-map", "0:V:0"] + (media.audioIndex < 0 || disc != nil ? [] : ["-map", "0:\(media.audioIndex)"]) + ["-c", "copy", "-strict", ["flac", "opus"].contains(media.audioCodec) ? "-2" : "unofficial"]
        if media.videoCodec == "hevc" { a += ["-tag:v", media.dolbyVision == 5 ? "dvh1" : "hvc1"] }
        let times = c[(n + 1)..<max(end, n + 1)].map { String(format: "%.3f", $0 - c[n] - 0.02) }.joined(separator: ",")
        a += ["-avoid_negative_ts", "disabled", "-f", "segment", "-segment_times", times.isEmpty ? "999999" : times, "-segment_format", "mp4",
              "-segment_format_options", "movflags=+frag_keyframe+delay_moov+default_base_moof+frag_discont+negative_cts_offsets:frag_duration=400000" + (media.dolby ? ":strict=unofficial" : ""), "-segment_list", "pipe:1", "-segment_list_type", "flat", dir.path + "/%d.mp4"]   // every picture carries its own true time. Otherwise each piece has a correction in its beginning, the player only knows that of the first, and the picture runs up to an eighth of a second behind the sound
        let text = textIndex, lines = dir.path + "/lines.srt"
        if let text { mkfifo(lines, 0o600); if end < c.count { a += ["-to", String(format: "%.3f", c[end])] }; a += ["-map", "0:\(text)", "-c:s", "srt", "-flush_packets", "1", "-f", "srt", lines]; read.formUnion(n..<end) }
        let heard2 = dir.path + "/sound.mp4"; if disc != nil { mkfifo(heard2, 0o600); a += beside(end) + [heard2] }
        p.executableURL = Tools.ffmpeg; p.arguments = a; let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        var heard = "", announced = n, next = n, ended = Set<Int>(); reached[n] = n; let both = DispatchGroup(), over = Flag()
        func take() { while next < announced, ended.contains(next) { if next < end { finish(next) }; next += 1; if running[n] === p { reached[n] = next } } }   // only whole pieces are kept
        both.enter(); out.fileHandleForReading.readabilityHandler = { [weak self] h in   // each finished piece is announced as a line
            let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil }
            guard let self else { if d.isEmpty { both.leave() }; return }
            self.q.async { heard += String(decoding: d, as: UTF8.self); while let i = heard.firstIndex(of: "\n") { heard = String(heard[heard.index(after: i)...]); announced += 1 }; take(); if d.isEmpty { both.leave() } }
        }
        if let text { Thread.detachNewThread { [weak self] in let fd = Darwin.open(lines, O_RDONLY); if fd >= 0 { self?.follow(FileHandle(fileDescriptor: fd, closeOnDealloc: true), text) }; over.text = true } } else { over.text = true }
        if disc != nil { Thread.detachNewThread { [weak self] in let fd = Darwin.open(heard2, O_RDONLY); over.sound = true; if fd >= 0 { self?.listen(FileHandle(fileDescriptor: fd, closeOnDealloc: true), n, end, p) } } } else { over.sound = true }
        func collect() { both.enter(); Thread.detachNewThread { [weak self] in
            for i in 0..<(end - n) where !over.on { let fd = Darwin.open(dir.path + "/\(i).mp4", O_RDONLY); guard fd >= 0 else { break }
                let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true); var buf = Data(), any = false
                while true { let d = h.availableData; if d.isEmpty { break }; any = true; buf.append(d); let (head, body, used) = Self.boxes(buf); if used > 0 { buf = Data(buf.dropFirst(used)); self?.q.async { if self?.running[n] === p { self?.grow(n + i, head, body) } } } }
                if any { self?.q.async { ended.insert(n + i); take() } } }
            over.read = true; if let self { self.q.async { both.leave() } } else { both.leave() } } }
        p.terminationHandler = { _ in over.on = true; DispatchQueue.global().async { while !over.read || !over.text || !over.sound { if !over.sound { let fd = Darwin.open(heard2, O_WRONLY | O_NONBLOCK); if fd >= 0 { Darwin.close(fd) } }; if !over.text { let fd = Darwin.open(lines, O_WRONLY | O_NONBLOCK); if fd >= 0 { Darwin.close(fd) } }; for i in 0..<(end - n) { let fd = Darwin.open(dir.path + "/\(i).mp4", O_WRONLY | O_NONBLOCK); if fd >= 0 { Darwin.close(fd) } }; usleep(20000) } } }   // wakes a reader whose writer is gone
        running[n] = p; do { try p.run(); collect() } catch { running[n] = nil; over.on = true; for l in [lines, heard2] { let fd = Darwin.open(l, O_WRONLY | O_NONBLOCK); if fd >= 0 { Darwin.close(fd) } }; out.fileHandleForReading.readabilityHandler = nil; both.leave(); fail(n) }
        both.notify(queue: q) { [weak self] in try? FileManager.default.removeItem(at: dir); guard let self else { return }
            let mine = self.running[n] === p; if mine { self.running[n] = nil; self.reached[n] = nil }; if next < end, self.textIndex == text { self.read.subtract(next..<end) }
            for k in next..<max(end, next) where !self.running.keys.contains(where: { k >= $0 && k < $0 + self.batch }) { if mine || self.growing[k] == nil { self.fail(k) } } }
    }
    private final class Flag { private let l = NSLock(); private var a = false, b = false, c = false, d = false
        var sound: Bool { get { l.withLock { d } } set { l.withLock { d = newValue } } }
        var text: Bool { get { l.withLock { c } } set { l.withLock { c = newValue } } }
        var on: Bool { get { l.withLock { a } } set { l.withLock { a = newValue } } }; var read: Bool { get { l.withLock { b } } set { l.withLock { b = newValue } } } }
    // MARK: a disc's sound
    /// The sound alone, a little past the last picture: what comes after can only be picked up where a decoder may begin, and that is up to a tenth of a second later.
    private func beside(_ end: Int) -> [String] { (end < media.cuts.count ? ["-to", String(format: "%.3f", media.cuts[end] + 0.25)] : []) + ["-map", "0:\(media.audioIndex)", "-c", "copy", "-strict", "-2", "-map_chapters", "-1", "-avoid_negative_ts", "disabled", "-movflags", "delay_moov+default_base_moof+frag_discont", "-frag_duration", "200000", "-flush_packets", "1", "-f", "mp4"] }
    private func listen(_ h: FileHandle, _ n: Int, _ end: Int, _ p: Process) {
        var buf = Data(), u = Unpack(), first = true; let since = Date()
        while true { let d = h.availableData; if d.isEmpty { break }; buf.append(d); let (head, body, used) = Self.boxes(buf); guard used > 0 else { continue }; buf = Data(buf.dropFirst(used)); if !head.isEmpty { u.learn(head) }
            var l = u.packets(body); if first, l.count > 1 { first = false; if l[1].at - l[0].at > 1100 { l[0].at = l[1].at - 40 } }   // the first after a jump carries the time of what was left out before it
            if !l.isEmpty { disc?.arrive(l, from: n, to: end, since: since) } }
        p.waitUntilExit(); if p.terminationStatus == 0 { disc?.complete(n..<end, since: since) }
    }
    /// The sound of a stretch is missing. Mostly it is on its way together with the picture; if not, it is read alone.
    private func fetch(_ s: Int) { q.asyncAfter(deadline: .now() + 0.3) { [weak self] in guard let self, !self.closed, let d = self.disc, !d.has(s) else { return }
        func covers(_ k: Int) -> Bool { s >= k && s < k + self.batch }; guard !self.running.keys.contains(where: covers), !self.fetching.keys.contains(where: covers) else { return }
        if self.failed[s, default: 0] > 2 { self.failed[s] = nil; return d.complete(s..<(s + 1), failed: true) }
        let c = self.media.cuts, end = min(s + self.batch, c.count), p = Process(), out = Pipe(); var a = ["-v", "error", "-nostdin"]; if s > 0 { a += ["-ss", String(format: "%.3f", c[s] + 0.2)] }
        p.executableURL = Tools.ffmpeg; p.arguments = a + ["-copyts", "-i", self.media.source] + self.beside(end) + ["pipe:1"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return d.complete(s..<(s + 1), failed: true) }; self.fetching[s] = p; let h = out.fileHandleForReading
        Thread.detachNewThread { [weak self] in self?.listen(h, s, end, p); p.waitUntilExit(); let bad = p.terminationReason == .exit && self?.disc?.has(s) != true; self?.q.async { guard let self else { return }; if self.fetching[s] === p { self.fetching[s] = nil }; if bad { self.failed[s, default: 0] += 1 } else { self.failed[s] = nil } } } } }
    /// Splits off every box that is complete.
    private static func boxes(_ d: Data) -> (Data, Data, Int) {
        var o = d.startIndex, head = Data(), body = Data(), whole = d.startIndex
        while o + 8 <= d.endIndex { let z = Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]), t = String(decoding: d[(o + 4)..<(o + 8)], as: UTF8.self); guard z >= 8, o + z <= d.endIndex else { break }
            if t == "ftyp" || t == "moov" { head += d[o..<(o + z)]; whole = o + z } else if t == "moof" { let m = o + z; guard m + 8 <= d.endIndex else { break }; let y = Int(d[m]) << 24 | Int(d[m + 1]) << 16 | Int(d[m + 2]) << 8 | Int(d[m + 3]); guard y >= 8, m + y <= d.endIndex else { break }; body += d[o..<(m + y)]; whole = m + y; o = m + y; continue } else { whole = o + z }   // a fragment travels together with its film
            o += z }
        return (head, body, whole - d.startIndex)
    }
    private func grow(_ n: Int, _ head: Data, _ body: Data) {
        guard !closed else { return }; if initSegment.isEmpty, !head.isEmpty { initSegment = head }; guard !body.isEmpty, cache[n] == nil else { return }
        growing[n, default: Data()].append(body); taps[n]?.forEach { $0(.data(body)) }
    }
    private func finish(_ n: Int) {
        guard !closed, let body = growing.removeValue(forKey: n) else { return }
        cache[n] = body; order.removeAll { $0 == n }; order.append(n)
        var total = cache.values.reduce(0) { $0 + $1.count }
        while total > limit, order.count > 2, let i = order.firstIndex(where: { $0 != here && $0 != here + 1 }) { total -= cache.removeValue(forKey: order.remove(at: i))?.count ?? 0 }   // what is being watched stays, a jump needs its sound
        taps.removeValue(forKey: n)?.forEach { $0(.done) }
    }

    // MARK: local server, reachable from this Mac only
    private func listen() async throws -> UInt16 {
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any); let l = try NWListener(using: p); listener = l
        l.newConnectionHandler = { [weak self] c in guard let self else { return }; c.start(queue: self.q); self.read(c, Data()) }
        return try await withCheckedThrowingContinuation { k in
            l.stateUpdateHandler = { s in switch s { case .ready: l.stateUpdateHandler = nil; k.resume(returning: l.port!.rawValue); case .failed(let e): l.stateUpdateHandler = nil; k.resume(throwing: e); default: break } }
            l.start(queue: q) }
    }
    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, err in
            guard let self, err == nil else { return c.cancel() }; let b = buf + (d ?? Data())
            guard let stop = b.range(of: Data("\r\n\r\n".utf8)) else { return end || b.count > 65536 ? c.cancel() : self.read(c, b) }
            let path = String(decoding: b, as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let send: (String, Data?) -> Void = { type, body in
                let h = "HTTP/1.1 \(body == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(type)\r\nContent-Length: \(body?.count ?? 0)\r\n\r\n"
                c.send(content: Data(h.utf8) + (body ?? Data()), completion: .contentProcessed { e in e == nil ? self.read(c, Data(b[stop.upperBound...])) : c.cancel() }) }
            let asked = Date(); if Engine.trace { print(String(format: "  %.3f ask %@", asked.timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), path)) }
            switch path {
            case let x where x.hasPrefix("/at-"): send("application/vnd.apple.mpegurl", Data(self.master.replacingOccurrences(of: "video.m3u8", with: "video-" + x.dropFirst(4)).utf8))   // the same film, but it begins at this moment
            case let x where x.hasPrefix("/video-"): let t = Double(x.dropFirst(7).dropLast(5)) ?? 0; send("application/vnd.apple.mpegurl", Data((self.playlist.components(separatedBy: "\n").filter { !$0.hasPrefix("#EXT-X-START") }.joined(separator: "\n").replacingOccurrences(of: "#EXT-X-PLAYLIST-TYPE:VOD\n", with: "#EXT-X-PLAYLIST-TYPE:VOD\n" + String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=YES\n", t))).utf8))
            case "/master.m3u8": send("application/vnd.apple.mpegurl", Data(self.master.utf8))
            case "/video.m3u8": send("application/vnd.apple.mpegurl", Data(self.playlist.utf8))
            case "/init.mp4": send("video/mp4", self.initSegment)
            case "/sound.m3u8" where self.disc != nil: send("application/vnd.apple.mpegurl", Data(self.disc!.playlist.utf8))
            case "/sound.mp4" where self.disc != nil: send("audio/mp4", self.disc!.head)
            default: let beside = path.hasPrefix("/s") && self.disc != nil; guard let n = Int(path.dropFirst(beside ? 2 : 1).replacingOccurrences(of: ".m4s", with: "")) else { return send("text/plain", nil) }
                var begun = false
                let give: (Bit) -> Void = { bit in
                    switch bit {
                    case .data(let d): let h = begun ? "" : "HTTP/1.1 200 OK\r\nContent-Type: video/iso.segment\r\nTransfer-Encoding: chunked\r\n\r\n"; if !begun, Engine.trace { print(String(format: "  %.3f first of %d after %.0f ms", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), n, -asked.timeIntervalSinceNow * 1000)) }; begun = true
                        c.send(content: Data((h + String(d.count, radix: 16) + "\r\n").utf8), completion: .idempotent); c.send(content: d, completion: .idempotent); c.send(content: Data("\r\n".utf8), completion: .idempotent)   // in three parts, so a big piece isn't copied once more
                    case .done: if Engine.trace { print(String(format: "  %.3f sent %d after %.0f ms", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), n, -asked.timeIntervalSinceNow * 1000)) }; c.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { e in e == nil ? self.read(c, Data(b[stop.upperBound...])) : c.cancel() })
                    case .fail: begun ? c.cancel() : send("text/plain", nil)
                    }
                }
                if beside, let d = self.disc { d.ask(n) { b in self.q.async { switch b { case .data(let x): give(.data(x)); case .done: give(.done); case .fail: give(.fail) } } } } else { self.segment(n, give) }
            }
        }
    }
    private func codecString(_ d: Data) -> String? {
        if let a = box(d, "avcC"), a.count > 4 { return String(format: "avc1.%02X%02X%02X", a[1], a[2], a[3]) }
        guard let h = box(d, "hvcC"), h.count > 13 else { return nil }
        if media.dolbyVision == 5 { return String(format: "dvh1.05.%02d", media.dvLevel) }
        let compat = h[2..<6].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }; var rev: UInt32 = 0; for i in 0..<32 where compat >> i & 1 == 1 { rev |= 1 << (31 - i) }
        var cons = Array(h[6..<12]); while cons.last == 0 { cons.removeLast() }
        return "hvc1.\(["", "A", "B", "C"][Int(h[1] >> 6)])\(h[1] & 31)." + String(rev, radix: 16, uppercase: true) + "." + (h[1] >> 5 & 1 == 1 ? "H" : "L") + "\(h[12])" + cons.map { "." + String($0, radix: 16, uppercase: true) }.joined()
    }
}
