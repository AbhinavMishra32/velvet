import SwiftUI
import AuthenticationServices
import CryptoKit
import Network
import Security

/// Your own ChatGPT plan, lent to this app: the official "Sign in with ChatGPT" for apps that run on your own device. You sign in on OpenAI's page, never here, and can take it back in ChatGPT's settings. There is no server of ours in between.
@MainActor final class Pass: NSObject, ObservableObject {
    static let shared = Pass()
    enum State: Equatable { case out, asking, on }
    @Published private(set) var state = State.out
    @Published private(set) var name = ""         // whose plan it is
    @Published private(set) var note = ""         // why it didn't work
    @Published private(set) var greeting = UserDefaults.standard.object(forKey: "chatgptGreeted") == nil && (mock == nil || ProcessInfo.processInfo.environment["TEST_GREET"] != nil)   // once, before the first question: whose plan is used
    func greeted() { UserDefaults.standard.set(true, forKey: "chatgptGreeted"); greeting = false }
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    /// Tests speak to a stand-in on this Mac and never touch the real sign-in.
    nonisolated static let mock = ProcessInfo.processInfo.environment["TEST_CHATGPT"].flatMap(URL.init).flatMap { $0.host == "127.0.0.1" ? $0 : nil }

    private struct Card: Codable { var host = "urn:uuid:" + UUID().uuidString.lowercased(), client: String?, subject: String?, email: String?, id: String?, access: String?, refresh: String?, until = Date.distantPast, scopes: [String] = [] }
    private var card = Card(), fresh: Task<String, Error>?, window: ASWebAuthenticationSession?, door: Latch?
    private nonisolated static let auth = "https://auth.openai.com/api/accounts/", issuer = "https://auth.openai.com", api = "https://api.openai.com/v1", scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", plan = "chatgpt.tokens.use.direct"
    private static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/chatgpt-auth.json")
    private static let quiet: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 30; c.urlCache = nil; c.httpCookieStorage = nil; return URLSession(configuration: c) }()   // nothing of this is ever left in a cache

    private override init() {
        super.init(); if Self.mock != nil { state = .on; return }
        if ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil { return }
        if let d = try? Data(contentsOf: Self.file), let c = try? JSONDecoder().decode(Card.self, from: d) { card = c; name = c.email ?? ""; state = c.refresh != nil && c.scopes.contains(Self.plan) ? .on : .out }
    }
    private func save() throws {
        let m = FileManager.default, dir = Self.file.deletingLastPathComponent(); try m.createDirectory(at: dir, withIntermediateDirectories: true); let d = try JSONEncoder().encode(card), new = dir.appendingPathComponent(".chatgpt-\(UUID().uuidString)")
        guard m.createFile(atPath: new.path, contents: d, attributes: [.posixPermissions: 0o600]) else { throw Wire.Trouble.said("The sign-in couldn’t be saved on this device.") }   // never readable by anybody else, not even for a moment
        if m.fileExists(atPath: Self.file.path) { _ = try m.replaceItemAt(Self.file, withItemAt: new) } else { try m.moveItem(at: new, to: Self.file) }; try m.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    // MARK: signing in
    func signIn() {
        guard state != .asking else { return }; note = ""; withAnimation(Motion.small) { state = .asking }
        Task { do { try await enter(); withAnimation(Motion.travel) { state = .on } }
            catch { if !(error is CancellationError) { note = (error as? Wire.Trouble)?.text ?? "Signing in didn’t work. Try again." }; withAnimation(Motion.small) { state = .out } }
            window?.cancel(); window = nil; door?.shut(); door = nil }
    }
    func cancel() { door?.fail(CancellationError()) }
    /// OpenAI registers this app for one account at a time. Whoever signed out can come back as somebody else, so the registration goes with them.
    private func enter() async throws {
        let key = Self.random(48), sign = Self.random(24), once = Self.random(24), d = try await Latch.open(state: sign); door = d; if card.id == nil { card.client = nil; card.subject = nil }; try save()   // this device keeps one number of its own from the first time on
        var q = ["client_id": card.client ?? "dynamic_agent_client", "ext_agent_host_id": card.host, "response_type": "code", "redirect_uri": d.address, "scope": Self.scope, "resource": Self.api, "state": sign, "nonce": once, "code_challenge_method": "S256", "code_challenge": Self.url64(Data(SHA256.hash(data: Data(key.utf8))))]
        if card.client == nil { q["agent_name_hint"] = "Velvet" } else if let h = card.id { q["id_token_hint"] = h }
        let w = ASWebAuthenticationSession(url: URL(string: Self.auth + "authorize?" + Self.form(q))!, callback: .customScheme("velvet-chatgpt")) { [weak d] _, _ in d?.fail(CancellationError()) }   // the answer comes to our own door, this is only told when the page is closed
        w.presentationContextProvider = self; window = w; guard w.start() else { throw Wire.Trouble.said("The sign-in page couldn’t be opened.") }
        let back = try await d.answer(); if let e = back["error"] { if e == "access_denied" { throw CancellationError() }; throw Wire.Trouble.said("ChatGPT refused the sign-in.") }
        guard let code = back["code"], let client = back["client_id"] ?? card.client, client != "dynamic_agent_client", card.client == nil || card.client == client else { throw Wire.Trouble.said("ChatGPT’s answer was incomplete. Try again.") }
        let r = try await Self.post("oauth/token", ["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": key, "redirect_uri": d.address, "resource": Self.api])
        guard r.status == 200, let access = r.body["access_token"] as? String, let refresh = r.body["refresh_token"] as? String, let id = r.body["id_token"] as? String else { throw Wire.Trouble.said("ChatGPT didn’t complete the sign-in. Try again.") }
        let who = try await Self.check(id, client, once); if let s = card.subject, s != who.subject { card.email = nil }
        let scopes = (r.body["scope"] as? String ?? "").split(separator: " ").map(String.init)
        card.client = client; card.subject = who.subject; card.email = who.email; card.id = id; card.access = access; card.refresh = refresh; card.until = Date().addingTimeInterval((r.body["expires_in"] as? NSNumber)?.doubleValue ?? 3600); card.scopes = scopes; try save(); name = who.email ?? ""; Wire.forget()
        guard scopes.contains(Self.plan) else { throw Wire.Trouble.said("You’re signed in, but Velvet may not use your plan yet. Sign in again and allow it.") }
    }
    /// Gives the plan back: OpenAI is told, and what was kept here is thrown away.
    func signOut() {
        let c = card; card.access = nil; card.refresh = nil; card.id = nil; card.email = nil; card.scopes = []; card.client = nil; card.subject = nil; try? save(); fresh?.cancel(); fresh = nil; name = ""; note = ""; Wire.forget(); withAnimation(Motion.travel) { state = .out }; Usher.shared.fresh()
        guard let t = c.refresh, let i = c.client else { return }
        Task { for wait in [0, 2, 8] { try? await Task.sleep(for: .seconds(wait)); if let r = try? await Self.post("oauth/revoke", ["token": t, "token_type_hint": "refresh_token", "client_id": i]), r.status == 200 { return } }
            note = "ChatGPT couldn’t be told that you signed out. You can disconnect Velvet in ChatGPT’s settings." }
    }

    // MARK: the key for one request
    /// A valid key. An old one is exchanged first, and only once, however many ask at the same time.
    func token(renew: Bool = false) async throws -> String {
        if Self.mock != nil { return "test" }
        if !renew, let a = card.access, card.until.timeIntervalSinceNow > 120 { return a }; if let f = fresh { return try await f.value }
        guard let old = card.refresh, let client = card.client else { throw Wire.Trouble.signIn }
        let t = Task { () throws -> String in
            let r = try await Self.post("oauth/token", ["grant_type": "refresh_token", "client_id": client, "refresh_token": old, "resource": Self.api])
            if r.status == 200, let a = r.body["access_token"] as? String { guard self.card.refresh == old else { throw CancellationError() }
                self.card.access = a; self.card.refresh = r.body["refresh_token"] as? String ?? old; self.card.until = Date().addingTimeInterval((r.body["expires_in"] as? NSNumber)?.doubleValue ?? 3600); if let s = r.body["scope"] as? String { self.card.scopes = s.split(separator: " ").map(String.init) }; try self.save(); return a }
            let why = (r.body["error"] as? String) ?? ((r.body["error"] as? [String: Any])?["code"] as? String) ?? ""
            if ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"].contains(why) { self.lapse(); throw Wire.Trouble.signIn }
            throw Wire.Trouble.said("ChatGPT can’t be reached right now. Try again in a moment.") }   // the sign-in itself stays
        fresh = t; defer { fresh = nil }; return try await t.value
    }
    /// The sign-in has run out. Who you are is remembered, so signing in again is one step.
    func lapse() { card.access = nil; card.refresh = nil; try? save(); withAnimation(Motion.small) { state = .out } }

    // MARK: small parts
    private static func random(_ n: Int) -> String { var b = [UInt8](repeating: 0, count: n); precondition(SecRandomCopyBytes(kSecRandomDefault, n, &b) == errSecSuccess); return url64(Data(b)) }
    private nonisolated static func url64(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    private nonisolated static func un64(_ s: String) -> Data? { let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); return Data(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4)) }
    private static func form(_ q: [String: String]) -> String { var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~"); return q.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: ok)!)" }.joined(separator: "&") }
    private static func post(_ path: String, _ q: [String: String]) async throws -> (status: Int, body: [String: Any]) {
        var r = URLRequest(url: URL(string: auth + path)!); r.httpMethod = "POST"; r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); r.httpBody = Data(form(q).utf8)
        let (d, h) = try await quiet.data(for: r); return ((h as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:])
    }
    /// Whether this really is OpenAI saying who you are, to this app, just now.
    private static func check(_ jwt: String, _ client: String, _ nonce: String) async throws -> (subject: String, email: String?) {
        let bad = Wire.Trouble.said("ChatGPT’s answer couldn’t be verified. Try again."), p = jwt.split(separator: ".").map(String.init); func read(_ s: String) -> [String: Any] { un64(s).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
        guard p.count == 3, let sig = un64(p[2]) else { throw bad }; let head = read(p[0]), c = read(p[1]); guard head["alg"] as? String == "RS256" else { throw bad }
        let (d, _) = try await quiet.data(from: URL(string: issuer + "/.well-known/jwks.json")!), keys = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["keys"] as? [[String: Any]]) ?? []
        guard let k = keys.first(where: { $0["kid"] as? String == head["kid"] as? String && $0["kty"] as? String == "RSA" }), let n = (k["n"] as? String).flatMap(un64), let e = (k["e"] as? String).flatMap(un64) else { throw bad }
        // the key as the system wants it: two numbers in a sequence
        func part(_ tag: UInt8, _ d: Data) -> Data { let l = d.count, long: [UInt8] = l < 128 ? [UInt8(l)] : l < 256 ? [0x81, UInt8(l)] : [0x82, UInt8(l >> 8), UInt8(l & 255)]; return Data([tag] + long) + d }; func number(_ d: Data) -> Data { part(2, (d.first ?? 0) > 127 ? Data([0]) + d : d) }
        guard let key = SecKeyCreateWithData(part(0x30, number(n) + number(e)) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil), SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data((p[0] + "." + p[1]).utf8) as CFData, sig as CFData, nil) else { throw bad }
        let to = (c["aud"] as? [String]) ?? [(c["aud"] as? String) ?? ""]; guard c["iss"] as? String == issuer, to.contains(client), c["nonce"] as? String == nonce, let x = (c["exp"] as? NSNumber)?.doubleValue, x > Date().timeIntervalSince1970 - 60, let s = c["sub"] as? String else { throw bad }
        return (s, c["email"] as? String)
    }
}
extension Pass: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { MainActor.assumeIsolated {
        #if canImport(UIKit)
        let s = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }; return s.flatMap(\.windows).first(where: \.isKeyWindow) ?? s.first.map { UIWindow(windowScene: $0) } ?? ASPresentationAnchor()
        #else
        return NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        #endif
    } }
}

/// The door OpenAI's page comes back to: open only on this device, only while you sign in, and only for the one answer that carries our own sign.
private final class Latch: @unchecked Sendable {
    private let q = DispatchQueue(label: "door"), sign: String, ear: NWListener; private(set) var address = ""; private var got: Result<[String: String], Error>?, wait: CheckedContinuation<[String: String], Error>?
    private init(_ s: String, _ p: UInt16) throws { sign = s; let o = NWParameters.tcp; o.allowLocalEndpointReuse = true; o.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!); ear = try NWListener(using: o) }
    static func open(state: String) async throws -> Latch {
        for p in [1455, 1457, UInt16.random(in: 49500...60000)] as [UInt16] { if let d = try? Latch(state, p), await d.start(p) { return d } }; throw Wire.Trouble.said("Signing in is blocked on this device right now. Try again.")
    }
    private func start(_ p: UInt16) async -> Bool {
        address = "http://127.0.0.1:\(p)/auth/callback"; ear.newConnectionHandler = { [weak self] c in guard let self else { return c.cancel() }; c.start(queue: self.q); self.read(c, Data()) }
        return await withCheckedContinuation { k in var told = false; ear.stateUpdateHandler = { s in switch s { case .ready: if !told { told = true; k.resume(returning: true) }; case .failed, .cancelled, .waiting: if !told { told = true; k.resume(returning: false) }; default: break } }; ear.start(queue: q) }
    }
    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] d, _, end, e in guard let self else { return c.cancel() }; let all = had + (d ?? Data())
            guard let s = String(data: all, encoding: .utf8), s.contains("\r\n\r\n") else { if end || e != nil || all.count > 32768 { c.cancel() } else { self.read(c, all) }; return }
            let line = s.prefix { $0 != "\r" }.split(separator: " "); guard line.count > 1, line[0] == "GET", let u = URLComponents(string: "http://127.0.0.1" + line[1]), u.path == "/auth/callback" else { return self.say(c, "404 Not Found", "") }
            var a: [String: String] = [:]; for i in u.queryItems ?? [] { a[i.name] = i.value ?? "" }
            guard a["state"] == self.sign else { return self.say(c, "400 Bad Request", "This sign-in didn’t come from Velvet.") }   // somebody else knocked
            self.say(c, "200 OK", a["error"] == nil ? "You can go back to Velvet." : "Nothing was changed. You can go back to Velvet."); self.finish(.success(a)) }
    }
    private func say(_ c: NWConnection, _ status: String, _ words: String) {
        let page = "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><title>Velvet</title><body style='margin:0;height:100vh;display:grid;place-items:center;background:#000;color:#fff;font:600 22px -apple-system,sans-serif'>\(words)"
        c.send(content: Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n\(page)".utf8), completion: .contentProcessed { _ in c.cancel() })
    }
    private func finish(_ r: Result<[String: String], Error>) { q.async { guard self.got == nil else { return }; self.got = r; self.wait?.resume(with: r); self.wait = nil } }
    func answer() async throws -> [String: String] { try await withCheckedThrowingContinuation { k in q.async { if let g = self.got { k.resume(with: g) } else { self.wait = k } } } }
    func fail(_ e: Error) { finish(.failure(e)) }
    func shut() { fail(CancellationError()); q.asyncAfter(deadline: .now() + 0.5) { self.ear.cancel() } }
}

/// Which of your plan's models answers, and how long it thinks before it does. The list comes from the plan itself.
@MainActor final class Brain: ObservableObject {
    static let shared = Brain()
    struct Model: Identifiable, Hashable { let id: String, name: String, efforts: [String] }
    static let words = ["minimal": "Very Short", "low": "Short", "medium": "Medium", "high": "Long", "xhigh": "Very Long"], order = ["minimal", "low", "medium", "high", "xhigh"]
    private static let test = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    @Published fileprivate(set) var all: [Model] = []
    /// Empty: whichever the plan names first.
    @Published var chosen = test ? "" : UserDefaults.standard.string(forKey: "chat.model") ?? "" { didSet { if !Self.test { UserDefaults.standard.set(chosen, forKey: "chat.model") } } }
    @Published var effort = test ? ProcessInfo.processInfo.environment["TEST_THINKS"] ?? "low" : UserDefaults.standard.string(forKey: "chat.effort") ?? "low" { didSet { if !Self.test { UserDefaults.standard.set(effort, forKey: "chat.effort") } } }
    var now: Model? { all.first { $0.id == chosen } ?? all.first }
    /// What the model can do and comes nearest to what you chose.
    var thinks: String { let l = now?.efforts ?? ["low"], k = Self.order.firstIndex(of: effort) ?? 1; return l.min { abs((Self.order.firstIndex(of: $0) ?? 1) - k) < abs((Self.order.firstIndex(of: $1) ?? 1) - k) } ?? "low" }
    var models: [(String, String)] { [("", "Automatic")] + all.map { ($0.id, $0.name) } }
    var lengths: [(String, String)] { Self.order.filter { (now?.efforts ?? []).contains($0) }.map { ($0, Self.words[$0]!) } }
}

/// One question to the model and what comes back, straight from this device to OpenAI. Nothing is stored there for us.
enum Wire {
    enum Trouble: Error { case said(String), signIn, spent
        var text: String { switch self { case .said(let s): s; case .signIn: "Sign in with ChatGPT to ask Velvet."; case .spent: "Your ChatGPT plan has reached its limit for now." } } }
    private static let home = Pass.mock ?? URL(string: "https://api.openai.com/v1")!
    private static let wire: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 140; c.timeoutIntervalForResource = 240; c.urlCache = nil; c.httpCookieStorage = nil; return URLSession(configuration: c) }()
    @MainActor static func forget() { Brain.shared.all = [] }
    /// Which one answers right now.
    @MainActor static var name: String { Brain.shared.now?.id ?? "not asked yet" }

    /// The model you chose, or the first one the plan offers. OpenAI keeps the order.
    @MainActor private static func pick() async throws -> String {
        let b = Brain.shared; if let m = b.now { return m.id }; let (d, s) = try await ask("models", nil)
        guard s == 200 else { throw trouble(s, d) }; let l = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["models"] as? [[String: Any]] ?? []
        b.all = l.filter { $0["visibility"] as? String == "list" }.compactMap { m in guard let id = m["slug"] as? String else { return nil }; let e = (m["supported_reasoning_levels"] as? [Any] ?? []).compactMap { $0 as? String ?? ($0 as? [String: Any])?["effort"] as? String }.filter { Brain.words[$0] != nil }
            return Brain.Model(id: id, name: (m["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id, efforts: e.isEmpty ? ["low", "medium", "high"] : e) }
        guard let m = b.now else { throw Trouble.said("Your ChatGPT plan offers no model for Velvet right now.") }; Director.note("your plan answers with \(m.id), thinking: \(b.thinks). It offers \(b.all.map(\.id).joined(separator: ", "))"); return m.id
    }
    /// Finds out early which model answers, so the first question does not wait for it.
    @MainActor static func early() { guard Brain.shared.all.isEmpty, Pass.shared.state == .on else { return }; Task { _ = try? await pick() } }
    @MainActor private static func request(_ path: String, _ body: Data?, renew: Bool = false) async throws -> URLRequest {
        var r = URLRequest(url: home.appendingPathComponent(path)); r.setValue("Bearer " + (try await Pass.shared.token(renew: renew)), forHTTPHeaderField: "Authorization"); if let body { r.httpMethod = "POST"; r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("text/event-stream", forHTTPHeaderField: "Accept") }; return r }
    @MainActor private static func ask(_ path: String, _ body: Data?) async throws -> (Data, Int) {
        let (d, h) = try await wire.data(for: request(path, body)); if (h as? HTTPURLResponse)?.statusCode == 401 { let (d, h) = try await wire.data(for: request(path, body, renew: true)); return (d, (h as? HTTPURLResponse)?.statusCode ?? 0) }; return (d, (h as? HTTPURLResponse)?.statusCode ?? 0) }

    /// Sends the whole talk and gives back every item of the answer, just as it came: the next question has to carry them along.
    @MainActor static func send(_ talk: [[String: Any]], tools: [[String: Any]], rules: String, last: String?, tell: Set<String> = ["reply"], quick: Bool = false, heard: @MainActor (String, String) -> Void) async throws -> [[String: Any]] {
        let offered = last.map { n in tools.filter { $0["name"] as? String == n } } ?? tools
        let model = try await pick(); let effort = quick && Brain.shared.now?.efforts.contains("low") != false ? "low" : Brain.shared.thinks; func pack() throws -> Data { try JSONSerialization.data(withJSONObject: ["model": model, "instructions": rules, "input": talk, "store": false, "stream": true, "reasoning": ["effort": effort], "parallel_tool_calls": true, "tool_choice": "required",
            "tools": [["type": "namespace", "name": "velvet", "description": "The film catalogue, this person's history and the screen of Velvet.", "tools": plain ? offered.map(Self.simpler) : offered] as [String: Any]]] as [String: Any], options: .sortedKeys) }   // always in the same order, so that what it says comes before the films it shows
        var body = try pack(), renew = false
        for go in 0..<3 {
            let (bytes, h) = try await wire.bytes(for: request("responses", body, renew: renew)), s = (h as? HTTPURLResponse)?.statusCode ?? 0
            if s == 401, go == 0 { renew = true; continue }; renew = false
            guard s == 200 else { var d = Data(); for try await b in bytes { d.append(b); if d.count > 20000 { break } }; if s == 503, go < 2 { try await Task.sleep(for: .seconds(2)); continue }; let t = trouble(s, d); if s == 400, !plain, go < 2, offered.contains(where: { $0["name"] as? String == "reply" }) { plain = true; body = try pack(); continue }; throw t }
            var items: [[String: Any]] = [], names: [String: String] = [:], words: [String: String] = [:]
            for try await l in bytes.lines where l.hasPrefix("data:") {
                guard let e = try? JSONSerialization.jsonObject(with: Data(l.dropFirst(5).utf8)) as? [String: Any] else { continue }
                switch e["type"] as? String ?? "" {
                case "response.output_item.added": if let i = e["item"] as? [String: Any], let id = i["id"] as? String, let n = i["name"] as? String { names[id] = n }
                case "response.function_call_arguments.delta": if let id = e["item_id"] as? String, let n = names[id], tell.contains(n), let d = e["delta"] as? String { words[id, default: ""] += d; heard(n, words[id]!) }
                case "response.output_item.done": if let i = e["item"] as? [String: Any] { items.append(i) }
                case "response.completed": return items.isEmpty ? ((e["response"] as? [String: Any])?["output"] as? [[String: Any]] ?? []) : items
                case "response.failed", "error": let r = (e["response"] as? [String: Any])?["error"] as? [String: Any] ?? e["error"] as? [String: Any] ?? e; throw named(r["code"] as? String ?? "") ?? Trouble.said("ChatGPT couldn’t answer. Ask again in a moment.")
                case "response.incomplete": throw Trouble.said("ChatGPT stopped halfway. Ask again.")
                default: break }
            }
            throw Trouble.said("The connection broke off. Ask again.")
        }
        throw Trouble.signIn
    }
    /// Lets ChatGPT read on the web. Gives back what it wrote and every page it really had in front of it; `opened` hears of each page as it comes.
    @MainActor static func search(_ ask: String, opened: @MainActor (String) -> Void) async throws -> (String, Set<String>) {
        let model = try await pick(); var full = true
        for go in 0..<3 { var b: [String: Any] = ["model": model, "instructions": "You find real words of real people on the web and copy them exactly.", "input": [["role": "user", "content": ask]], "store": false, "stream": true, "reasoning": ["effort": "low"], "tools": [full ? ["type": "web_search", "search_context_size": "low"] : ["type": "web_search"]]]; if full { b["include"] = ["web_search_call.action.sources"] }
            let (bytes, h) = try await wire.bytes(for: request("responses", JSONSerialization.data(withJSONObject: b), renew: go > 0)), s = (h as? HTTPURLResponse)?.statusCode ?? 0
            guard s == 200 else { var d = Data(); for try await b in bytes { d.append(b); if d.count > 20000 { break } }; if go < 2, s == 401 || s == 503 { continue }; if go < 2, s == 400, full { full = false; continue }; throw trouble(s, d) }
            var text = "", pages = Set<String>(); func page(_ u: Any?) { if let u = u as? String, u.hasPrefix("http"), pages.insert(u).inserted { opened(u) } }
            for try await l in bytes.lines where l.hasPrefix("data:") { guard let e = try? JSONSerialization.jsonObject(with: Data(l.dropFirst(5).utf8)) as? [String: Any] else { continue }
                switch e["type"] as? String ?? "" {
                case "response.output_item.done": guard let i = e["item"] as? [String: Any] else { continue }; if let a = i["action"] as? [String: Any] { page(a["url"]); for x in a["sources"] as? [[String: Any]] ?? [] { page(x["url"]) } }; for c in i["content"] as? [[String: Any]] ?? [] { text += c["text"] as? String ?? ""; for n in c["annotations"] as? [[String: Any]] ?? [] { page(n["url"]) } }
                case "response.completed": return (text, pages)
                case "response.failed", "error", "response.incomplete": throw Trouble.said("The search broke off.")
                default: break } }
            throw Trouble.said("The connection broke off.") }
        throw Trouble.signIn }
    @MainActor private static var plain = false   // it didn't take the evening: then it answers without one
    private static func simpler(_ t: [String: Any]) -> [String: Any] { guard t["name"] as? String == "reply", var p = t["parameters"] as? [String: Any], var q = p["properties"] as? [String: Any] else { return t }; q["evening"] = nil; p["properties"] = q; p["required"] = q.keys.sorted(); var t = t; t["parameters"] = p; return t }
    @MainActor private static func trouble(_ s: Int, _ d: Data) -> Trouble {
        let e = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:], x = e["error"] as? [String: Any]
        #if DEBUG || TESTS
        print("LINE", s, x?["code"] as? String ?? "", x?["param"] as? String ?? "", x?["message"] as? String ?? e["detail"] as? String ?? "")
        #endif
        if let t = named(x?["code"] as? String ?? "") { return t }
        switch s { case 401: return .signIn; case 403: return .said("ChatGPT doesn’t allow this for your account."); case 429: return .spent; case 503: return .said("ChatGPT is busy. Ask again in a moment."); default: return .said("ChatGPT couldn’t answer (\(s)).") }
    }
    private static func named(_ c: String) -> Trouble? { switch c {
        case "subscription_sharing_usage_limit_exceeded": .spent
        case "subscription_sharing_user_not_eligible": .said("Your ChatGPT plan can’t be used in other apps.")
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": .said("ChatGPT is busy. Ask again in a moment.")
        case "subscription_sharing_invalid_user": .signIn
        default: nil } }
}
