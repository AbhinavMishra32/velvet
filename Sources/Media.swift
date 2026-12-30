import Foundation

struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

/// Our own slim FFmpeg tools, inside the app.
enum Tools {
    static let ffmpeg = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg"), ffprobe = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffprobe")
}

struct Media {
    var source: String, duration: Double, videoCodec = "", width = 0, height = 0, fps = 0.0, range = "SDR", dolbyVision = 0, dvCompat = 0, dvLevel = 6
    var audioIndex = 0, audioCodec = "", channels = 0, isAtmos = false
    var audios: [Track] = [], texts: [Track] = []
    var marks: [(Double, Int)] = []   // every seek point: time, position in the file
    /// Whether Apple's players show this kind of Dolby Vision. Only then are the pieces marked as such, and the mark has to be asked for on the pieces themselves: without it the film is ordinary HDR. Discs (profile 7) keep their second layer to themselves and stay HDR10.
    var dolby: Bool { dolbyVision == 5 || dolbyVision == 8 && (dvCompat == 1 || dvCompat == 4) }
    struct Chapter { let from: Double, to: Double, name: String }; var chapters: [Chapter] = []   // as the file names them
    var cuts: [Double] = []   // segment start times; every one is a real keyframe

    static func open(_ source: String) async throws -> Media {
        async let cues = matroska(source) ? MKVCues.load(source) : []
        let j = try await probe(source)
        guard let streams = j["streams"] as? [[String: Any]] else { throw Failure("This file could not be read.") }
        var m = Media(source: source, duration: Double((j["format"] as? [String: Any])?["duration"] as? String ?? "") ?? 0)
        guard let v = streams.first(where: { $0["codec_type"] as? String == "video" && ($0["disposition"] as? [String: Int])?["attached_pic"] != 1 }) else { throw Failure("This file has no video.") }
        m.videoCodec = v["codec_name"] as? String ?? ""
        guard ["hevc", "h264"].contains(m.videoCodec) else { throw Failure("\(m.videoCodec.uppercased()) video isn't supported yet.") }
        m.width = v["width"] as? Int ?? 0; m.height = v["height"] as? Int ?? 0
        let f = (v["avg_frame_rate"] as? String ?? "").split(separator: "/").compactMap { Double($0) }
        if f.count == 2, f[1] > 0 { m.fps = f[0] / f[1] }
        switch v["color_transfer"] as? String { case "smpte2084": m.range = "PQ"; case "arib-std-b67": m.range = "HLG"; default: break }
        let side = v["side_data_list"] as? [[String: Any]] ?? []
        m.dolbyVision = side.compactMap { $0["dv_profile"] as? Int }.first ?? 0
        if m.dolbyVision == 5 { m.range = "PQ" }   // its colours carry no usual label, but they are HDR
        m.dvCompat = side.compactMap { $0["dv_bl_signal_compatibility_id"] as? Int }.first ?? 0
        m.dvLevel = side.compactMap { $0["dv_level"] as? Int }.first { $0 > 0 } ?? 6
        let playable = streams.filter { $0["codec_type"] as? String == "audio" && (["eac3", "ac3", "aac", "alac", "flac", "opus"].contains($0["codec_name"] as? String ?? "") || Disc.opens($0["codec_name"] as? String ?? "")) }
        // Keep the file's default language, but prefer its Atmos track.
        func lang(_ s: [String: Any]) -> String { (s["tags"] as? [String: Any])?["language"] as? String ?? "" }
        func atmos(_ s: [String: Any]) -> Bool { (s["profile"] as? String ?? "").contains("Atmos") }
        func tag(_ s: [String: Any], _ k: String) -> String { ((s["tags"] as? [String: Any])?[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        for s in streams { let i = s["index"] as? Int ?? 0, c = s["codec_name"] as? String ?? "", kind = s["codec_type"] as? String, d = s["disposition"] as? [String: Int]
            if kind == "audio" { m.audios.append(Track(id: "in/\(i)", index: i, codec: c, channels: s["channels"] as? Int ?? 2, atmos: atmos(s), lang: tag(s, "language"), note: tag(s, "title"), ok: playable.contains { $0["index"] as? Int == i })) }
            if kind == "subtitle" { m.texts.append(Track(id: "in/\(i)", index: i, codec: c, lang: tag(s, "language"), note: [tag(s, "title"), d?["forced"] == 1 && !tag(s, "title").lowercased().contains("forced") ? "Forced" : ""].filter { !$0.isEmpty }.joined(separator: ", "), ok: ["subrip", "ass", "ssa", "mov_text"].contains(c))) } }
        let liked = UserDefaults.standard.string(forKey: "audioLanguage") ?? ""
        func talk(_ s: [String: Any]) -> Bool { let d = s["disposition"] as? [String: Int], n = tag(s, "title").lowercased(); return d?["comment"] == 1 || d?["visual_impaired"] == 1 || n.contains("commentary") || n.contains("descriptive") || n.contains("audio description") }
        let real = playable.filter { !talk($0) }, sounds = streams.filter { $0["codec_type"] as? String == "audio" }, own = sounds.first { ($0["disposition"] as? [String: Int])?["default"] == 1 } ?? sounds.first   // the film's own language, even if that very track can't be played
        if !sounds.isEmpty {   // a silent film has no sound to choose
        guard let base = real.first(where: { Track.same(lang($0), liked) }) ?? real.first(where: { s in own.map { lang($0) == lang(s) } ?? false }) ?? real.first ?? playable.first else { throw Failure("This audio format isn't supported yet.") }
        func worth(_ s: [String: Any]) -> Int { (atmos(s) ? 1000 : 0) + (s["channels"] as? Int ?? 2) * 10 + (["alac": 3, "flac": 3, "eac3": 2, "aac": 1][s["codec_name"] as? String ?? ""] ?? 0) }
        let a = real.filter { lang($0) == lang(base) }.reduce(base) { worth($1) > worth($0) ? $1 : $0 }
        m.audioIndex = a["index"] as? Int ?? 1; m.audioCodec = a["codec_name"] as? String ?? ""; m.channels = a["channels"] as? Int ?? 2; m.isAtmos = atmos(a) } else { m.audioIndex = -1 }
        m.chapters = (j["chapters"] as? [[String: Any]] ?? []).compactMap { c in guard let a = Double(c["start_time"] as? String ?? ""), let b = Double(c["end_time"] as? String ?? ""), let n = (c["tags"] as? [String: Any])?["title"] as? String else { return nil }; return Chapter(from: a, to: b, name: n) }
        var found = (try? await cues) ?? []; if found.isEmpty { if source.hasPrefix("/") { found = await scan(source) } else { found = try await cues } }; m.marks = found.filter { $0.0 < m.duration }; let keys = m.marks.map(\.0)
        guard let first = keys.first, m.duration > 0 else { throw Failure("This file has no seek index.") }
        m.cuts = [first]; for k in keys where k - m.cuts.last! >= 4 { m.cuts.append(k) }
        return m
    }

    /// Told by its first bytes, not by its name. What is behind an address counts as one, as it always has.
    static func matroska(_ s: String) -> Bool { guard s.hasPrefix("/") else { return true }; guard let h = FileHandle(forReadingAtPath: s) else { return false }; defer { try? h.close() }; return (try? h.read(upToCount: 4)) == Data([0x1A, 0x45, 0xDF, 0xA3]) }
    /// A file on this Mac without an index of its own is read through once.
    private static func scan(_ s: String) async -> [(Double, Int)] {
        await Task.detached {
            let p = Process(), o = Pipe(); p.executableURL = Tools.ffprobe; p.arguments = ["-v", "error", "-select_streams", "V:0", "-show_entries", "packet=pts_time,pos,flags", "-of", "compact=p=0:nk=0", s]; p.standardOutput = o; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }; var out: [(Double, Int)] = [], rest = Data(); let h = o.fileHandleForReading
            func line(_ l: Data) { let f = String(decoding: l, as: UTF8.self).split(separator: "|").reduce(into: [String: String]()) { d, x in let k = x.split(separator: "=", maxSplits: 1); if k.count == 2 { d[String(k[0])] = String(k[1]) } }; if f["flags"]?.hasPrefix("K") == true, let t = Double(f["pts_time"] ?? "") { out.append((t, Int(f["pos"] ?? "") ?? 0)) } }
            while true { let d = h.availableData; if d.isEmpty { break }; rest += d; while let i = rest.firstIndex(of: 10) { line(rest[rest.startIndex..<i]); rest = rest[(i + 1)...] }; rest = Data(rest) }
            p.waitUntilExit(); return out.sorted { $0.0 < $1.0 }
        }.value
    }
    /// Chooses the sound track to repackage.
    mutating func use(_ t: Track) { audioIndex = t.index; audioCodec = t.codec; channels = t.channels; isAtmos = t.atmos }
    private static func probe(_ s: String) async throws -> [String: Any] {
        try await Task.detached {
            let p = Process(), o = Pipe(); p.executableURL = Tools.ffprobe
            p.arguments = ["-v", "error", "-show_streams", "-show_format", "-show_chapters", "-of", "json", s]; p.standardOutput = o; p.standardError = FileHandle.nullDevice
            try p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return try JSONSerialization.jsonObject(with: d) as? [String: Any] ?? [:]
        }.value
    }
}

/// Reads only the keyframe index from an MKV, without scanning the file.
enum MKVCues {
    static func load(_ source: String) async throws -> [(Double, Int)] {
        let read = reader(source); let head = [UInt8](try await read(0, 1 << 20))
        guard head.count > 64, head[0] == 0x1A, head[1] == 0x45 else { throw Failure("Only MKV files are supported so far.") }
        var p = 0
        guard let ebml = element(head, &p) else { throw Failure("Damaged file.") }; p = ebml.start + ebml.size
        guard let seg = element(head, &p), seg.id == 0x18538067 else { throw Failure("Damaged file.") }
        let base = seg.start; p = base; var cues: Int?, scale = 1_000_000.0
        while p < head.count, let e = element(head, &p) {
            if e.id == 0x1C53BB6B { cues = e.start - base - e.header; break }
            if e.id == 0x1F43B675 || e.size < 0 { break }
            let end = min(e.start + e.size, head.count)
            if e.id == 0x114D9B74 { each(head, e.start, end) { s in   // SeekHead
                var id = 0, pos = -1
                each(head, s.start, s.start + s.size) { x in if x.id == 0x53AB { id = Int(uint(head, x)) } else if x.id == 0x53AC { pos = Int(uint(head, x)) } }
                if id == 0x1C53BB6B { cues = pos } } }
            if e.id == 0x1549A966 { each(head, e.start, end) { if $0.id == 0x2AD7B1 { scale = Double(uint(head, $0)) } } }
            p = e.start + e.size
        }
        guard let cues else { throw Failure("This file has no seek index.") }
        var d = [UInt8](try await read(base + cues, 1 << 16)); var q = 0
        guard let c = element(d, &q), c.id == 0x1C53BB6B else { throw Failure("Damaged seek index.") }
        if c.start + c.size > d.count { d = [UInt8](try await read(base + cues, c.start + c.size)) }
        var out: [Double: Int] = [:]
        each(d, c.start, min(c.start + c.size, d.count)) { pt in
            var t: UInt64?, track: UInt64 = 1, at = 0
            each(d, pt.start, pt.start + pt.size) { x in
                if x.id == 0xB3 { t = uint(d, x) }
                if x.id == 0xB7 { each(d, x.start, x.start + x.size) { if $0.id == 0xF7 { track = uint(d, $0) }; if $0.id == 0xF1 { at = Int(uint(d, $0)) } } } }
            if let t, track == 1 { out[Double(t) * scale / 1e9] = base + at }
        }
        return out.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    struct Element { let id, start, size, header: Int }
    static func element(_ d: [UInt8], _ p: inout Int) -> Element? {
        let at = p; guard p < d.count, d[p] != 0 else { return nil }
        let n = d[p].leadingZeroBitCount + 1; guard n <= 4, p + n < d.count else { return nil }
        let id = d[p..<(p + n)].reduce(0) { $0 << 8 | Int($1) }; p += n
        guard d[p] != 0 else { return nil }
        let k = d[p].leadingZeroBitCount + 1; guard p + k <= d.count else { return nil }
        var v = Int(d[p]) & ((1 << (8 - k)) - 1); for i in 1..<max(k, 1) where k > 1 { v = v << 8 | Int(d[p + i]) }
        if v == (1 << (7 * k)) - 1 { v = -1 }
        p += k; return Element(id: id, start: p, size: v, header: p - at)
    }
    static func each(_ d: [UInt8], _ from: Int, _ to: Int, _ f: (Element) -> Void) {
        var p = from; let end = min(to, d.count); while p < end, let e = element(d, &p), e.size >= 0, e.start + e.size <= end { f(e); p = e.start + e.size }
    }
    private static func uint(_ d: [UInt8], _ e: Element) -> UInt64 { d[e.start..<(e.start + e.size)].reduce(0) { $0 << 8 | UInt64($1) } }
    static func reader(_ s: String) -> (Int, Int) async throws -> Data {
        if s.hasPrefix("http"), let u = URL(string: s) {
            return { off, n in var r = URLRequest(url: u); r.timeoutInterval = 60; r.setValue("bytes=\(off)-\(off + n - 1)", forHTTPHeaderField: "Range")
                let (d, resp) = try await URLSession.shared.data(for: r)
                guard (resp as? HTTPURLResponse)?.statusCode == 206 else { throw Failure("This stream can't be skipped through.") }; return d }
        }
        return { off, n in let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: s)); defer { try? h.close() }; try h.seek(toOffset: UInt64(off)); return try h.read(upToCount: n) ?? Data() }
    }
}
