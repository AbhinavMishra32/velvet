import Foundation
import os

/// What the debrid service has and hasn't got, as it answered. It outlives the app, so a film you come back to shows it at once and nobody is asked twice.
/// What it has is believed for two weeks, and quietly asked again after three days. What it hasn't got may be there tomorrow: that is asked again after six hours, and each time it still isn't there, after twice as long, up to a week.
final class Ledger: @unchecked Sendable {
    struct Note: Codable, Equatable { var has: Bool, at: Date, no = 0 }   // no: how many times running it wasn't there
    private struct Page: Codable { var house = "", notes: [String: Note] = [:], left: [String] = [] }   // left: what this app has put into the account to look, and not taken out yet
    private let lock = OSAllocatedUnfairLock<Page>(initialState: Page()), file: URL?, q = DispatchQueue(label: "ledger", qos: .utility); private let due = OSAllocatedUnfairLock(initialState: false)
    init(_ f: URL?) { file = f; if let f, let d = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(Page.self, from: d) { lock.withLock { $0 = p } } }
    static func patience(_ n: Int) -> Double { min(7 * 86400, 6 * 3600 * pow(2, Double(max(0, n - 1)))) }
    private static func good(_ n: Note, _ now: Date) -> Bool { let t = now.timeIntervalSince(n.at); return t >= 0 && t < (n.has ? 14 * 86400 : patience(n.no)) }
    /// true: it has it. false: it hasn't. nil: nobody knows, or not any more.
    func has(_ house: String, _ hash: String, now: Date = Date()) -> Bool? { lock.withLock { p in guard p.house == house, let n = p.notes[hash], Self.good(n, now) else { return nil }; return n.has } }
    /// Worth asking about: never asked, or too long ago.
    func stale(_ house: String, _ hash: String, now: Date = Date()) -> Bool { lock.withLock { p in guard p.house == house, let n = p.notes[hash], Self.good(n, now) else { return true }; return n.has && now.timeIntervalSince(n.at) > 3 * 86400 } }
    func put(_ house: String, _ hash: String, _ has: Bool, now: Date = Date()) {
        lock.withLock { p in if p.house != house { p = Page(house: house) }; let old = p.notes[hash], still = old.map { !$0.has } ?? false, soon = old.map { Self.good($0, now) } ?? false   // asked twice in one evening counts once
            p.notes[hash] = Note(has: has, at: now, no: has ? 0 : still ? old!.no + (soon ? 0 : 1) : 1)
            if p.notes.count > 12000 { p.notes = Dictionary(uniqueKeysWithValues: p.notes.sorted { $0.value.at > $1.value.at }.prefix(9000).map { ($0.key, $0.value) }) } }; save() }
    /// What was added to look has to go again, even if the app is closed in between.
    func add(_ house: String, _ id: String) { lock.withLock { p in if p.house != house { p = Page(house: house) }; p.left.append(id) }; save() }
    func gone(_ id: String) { lock.withLock { p in p.left.removeAll { $0 == id } }; save() }
    func left(_ house: String) -> [String] { lock.withLock { $0.house == house ? $0.left : [] } }
    var count: Int { lock.withLock { $0.notes.count } }
    func clear() { lock.withLock { $0 = Page() }; save() }
    /// Many answers come at once, so they are written together.
    private func save() { guard file != nil, due.withLock({ d in defer { d = true }; return !d }) else { return }; q.asyncAfter(deadline: .now() + 1) { [self] in flush() } }
    func flush() { due.withLock { $0 = false }; guard let file, let d = try? JSONEncoder().encode(lock.withLock { $0 }) else { return }; try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
}
