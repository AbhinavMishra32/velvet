import AVFoundation
import Accelerate

/// The sound library. The agent can describe a sound nobody has recorded yet, and ElevenLabs makes it, only ever with the free credits of the month. Every sound is kept with its name and what it is, so it is made once and can be used for ever.
/// What is sent out is the description of the sound and its length, nothing else.
actor Foley {
    static let shared = Foley()
    /// strike: it hits at one moment. rise: it grows and ends there. bed: it lies under something and begins there. `land` is that moment inside the recording, measured.
    struct Sound: Codable, Sendable { let name: String, says: String, kind: String, long: Double, file: String, made: Date; var land: Double, used: Int, last: Date }
    private static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/Sounds"), index = dir.appendingPathComponent("library.json")
    private var all: [Sound] = [], read = false, orders: [String: Task<String?, Never>] = [:], key: String?, looked = false, left = 0, asked = Date.distantPast
    /// Which names there are, for whoever can't wait.
    private static let lock = NSLock(); nonisolated(unsafe) private static var names: [String: String] = [:]
    static func kind(_ n: String) -> String? { lock.withLock { names[n] } }

    private func load() { guard !read else { return }; read = true; let c = JSONDecoder(); c.dateDecodingStrategy = .iso8601; if let d = try? Data(contentsOf: Self.index), let l = try? c.decode([Sound].self, from: d) { all = l.filter { FileManager.default.fileExists(atPath: Self.dir.appendingPathComponent($0.file).path) } }; let l = all; Self.lock.withLock { for s in l { Self.names[s.name] = s.kind } } }
    private func save() { let c = JSONEncoder(); c.dateEncodingStrategy = .iso8601; c.outputFormatting = [.prettyPrinted, .sortedKeys]; try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true); if let d = try? c.encode(all) { try? d.write(to: Self.index, options: .atomic) } }

    /// What the agent is told: what there is, and how many it may still have made.
    func told() async -> (text: String, fresh: Bool) { load(); let can = await credits() >= 160, l = all.sorted { $0.last > $1.last }.prefix(70)
        func f(_ x: Double) -> String { String(format: "%.2f", x) }
        return ("\n\nYOUR SOUND LIBRARY, made for earlier pieces: name, kind, length, what it is\n" + (l.isEmpty ? "still empty" : l.map { "\($0.name): \($0.kind), \(f($0.long)) s, \($0.kind == "rise" ? "grows for \(f($0.land)) s" : $0.kind == "strike" ? "rings \(f($0.long - $0.land)) s" : "even"). \($0.says)" }.joined(separator: "\n")) + (can ? "\nYou can have up to three new sounds made for this piece." : "\nNo new sounds can be made right now."), can) }

    /// Has a sound made that isn't there yet. It is on its way while the piece is being laid out.
    func order(_ name: String, _ says: String, _ kind: String, _ long: Double, not film: String) { load(); guard !all.contains(where: { $0.name == name }), orders[name] == nil else { return }
        var says = String(says.prefix(400)); if film.count > 2 { says = says.replacingOccurrences(of: film, with: "", options: .caseInsensitive) }; let l = min(kind == "bed" ? 12 : 8, max(0.5, (long * 10).rounded() / 10)), what = says
        Self.lock.withLock { Self.names[name] = kind }; orders[name] = Task { await self.make(name, what, kind, l) } }
    /// Nil: it is there. Otherwise why not.
    private func make(_ name: String, _ says: String, _ kind: String, _ long: Double) async -> String? {
        let cost = Int((long * 40).rounded(.up)); guard await credits() >= cost, let key else { return "no free credits left" }; left -= cost
        guard let u = URL(string: "https://api.elevenlabs.io/v1/sound-generation?output_format=mp3_44100_128") else { return "no address" }; var q = URLRequest(url: u, timeoutInterval: 20); q.httpMethod = "POST"; q.setValue(key, forHTTPHeaderField: "xi-api-key"); q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        q.httpBody = try? JSONSerialization.data(withJSONObject: ["text": says + ". No speech.", "duration_seconds": long, "prompt_influence": 0.5, "model_id": "eleven_text_to_sound_v3"] as [String: Any])
        guard let (d, r) = try? await URLSession.shared.data(for: q), let c = (r as? HTTPURLResponse)?.statusCode else { left += cost; return "ElevenLabs didn't answer" }; guard c == 200, d.count > 2000 else { left += cost; if c == 401 || c == 402 || c == 429 { asked = .distantPast }; return "ElevenLabs said no (\(c))" }
        let file = name + ".mp3", to = Self.dir.appendingPathComponent(file); try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true); guard (try? d.write(to: to, options: .atomic)) != nil, let w = await Self.wave(to) else { return "it could not be read" }
        all.append(Sound(name: name, says: says, kind: kind, long: Double(w.count) / Score.rate, file: file, made: Date(), land: Self.land(w, kind), used: 0, last: Date())); save(); await Director.note("a new sound, \(cost) credits, about \(left) left: \(name), \(kind): \(says)"); return nil }

    /// The sounds of a piece, each with the second it begins at and how loud it is, and what is missing.
    func kit(_ l: [(name: String, at: Double)]) async -> (sounds: [(Score.Wave, Double, Double)], missing: [String]) { load(); var o: [(Score.Wave, Double, Double)] = [], no: [String] = []
        for x in l { if let t = orders[x.name], let why = await t.value { orders[x.name] = nil; no.append("\(x.name): \(why)"); continue }; guard let i = all.firstIndex(where: { $0.name == x.name }), var w = await Self.wave(Self.dir.appendingPathComponent(all[i].file)) else { no.append("\(x.name): there is no such sound"); continue }
            let s = all[i]; Self.level(&w, s.kind); o.append((w, x.at - s.land, s.kind == "strike" ? 0.62 : s.kind == "rise" ? 0.4 : 0.26)); if let k = all.firstIndex(where: { $0.name == x.name }) { all[k].used += 1; all[k].last = Date() } }
        if !o.isEmpty { save() }; return (o, no) }

    // MARK: measuring
    private static func wave(_ u: URL) async -> Score.Wave? { let a = AVURLAsset(url: u, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]); guard let t = try? await a.loadTracks(withMediaType: .audio).first else { return nil }; return await Score.read(a, t) }
    private static func loud(_ w: Score.Wave) -> [Float] { let b = Int(Score.rate / 100); return stride(from: 0, to: max(0, w.count - b), by: b).map { ((vDSP.meanSquare(w.l[$0..<$0 + b]) + vDSP.meanSquare(w.r[$0..<$0 + b])) / 2).squareRoot() } }
    /// The moment that belongs on the cut: where a blow begins, where something that grows is at its top.
    private static func land(_ w: Score.Wave, _ kind: String) -> Double { let l = loud(w); guard let top = l.max(), top > 0 else { return 0 }; switch kind { case "strike": return Double(l.firstIndex { $0 > top * 0.5 } ?? 0) / 100; case "rise": return Double((l.lastIndex { $0 > top * 0.8 } ?? l.count - 1) + 1) / 100; default: return 0 } }
    private static func level(_ w: inout Score.Wave, _ kind: String) { let top = max(vDSP.maximumMagnitude(w.l), vDSP.maximumMagnitude(w.r)); guard top > 1e-4 else { return }; let g = 0.92 / top; vDSP.multiply(g, w.l, result: &w.l); vDSP.multiply(g, w.r, result: &w.r)
        if kind == "bed" { let n = min(w.count / 3, Int(Score.rate * 0.7)); for i in 0..<n { let v = Float(i) / Float(n); w.l[i] *= v; w.r[i] *= v; w.l[w.count - 1 - i] *= v; w.r[w.count - 1 - i] *= v } } }

    // MARK: the free credits
    /// How many are left. Zero without a key, and on any plan that isn't the free one: then something could cost money.
    private func credits() async -> Int { if !looked { looked = true; key = await Self.secret() }; guard let key else { return 0 }; if -asked.timeIntervalSinceNow < 600 { return left }; asked = Date(); left = 0
        guard let u = URL(string: "https://api.elevenlabs.io/v1/user/subscription") else { return 0 }; var q = URLRequest(url: u, timeoutInterval: 6); q.setValue(key, forHTTPHeaderField: "xi-api-key")
        guard let (d, _) = try? await URLSession.shared.data(for: q), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["tier"] as? String == "free", let used = o["character_count"] as? Int, let most = o["character_limit"] as? Int else { return 0 }; left = max(0, most - used); return left }
    private static func secret() async -> String? {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["TEST_PART"] != nil, ProcessInfo.processInfo.environment["TEST_SOUNDS"] == nil { return nil }
        return await Bench.quick { _ -> String? in let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/security"); p.arguments = ["find-generic-password", "-a", "velvet", "-s", "velvet-elevenlabs", "-w"]; p.standardOutput = o; p.standardError = FileHandle.nullDevice; guard (try? p.run()) != nil else { return nil }; let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines); return p.terminationStatus == 0 && !s.isEmpty ? s : nil }
        #else
        return nil
        #endif
    }
}
