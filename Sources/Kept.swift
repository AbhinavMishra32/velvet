import Foundation

/// Films stay on this Mac once they have been fetched, up to the size set in Settings: what you haven't finished, every film's beginning and its index go last, what you have already seen goes first. The work is done in `Engine/vault.hpp`.
enum Vault {
    /// Gigabytes: 0 is off, -1 lets the app choose.
    static let key = "kept"; static var size: Int { ProcessInfo.processInfo.environment["TEST_KEPT"].flatMap { Int($0) } ?? UserDefaults.standard.object(forKey: key) as? Int ?? -1 }
    static func setup() { let id = Bundle.main.bundleIdentifier ?? "local.atmoscinema", f = FileManager.default; let d = ProcessInfo.processInfo.environment["TEST_FILMS"].map { URL(fileURLWithPath: $0) } ?? f.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(id + "/films"); try? f.createDirectory(at: d, withIntermediateDirectories: true)
        vault_setup(d.path, size < 0 ? -1 : Int64(size) * 1_000_000_000) }
    static var held: Int64 { vault_held() }; static var limit: Int64 { vault_limit() }
    static func clear() { vault_clear() }
}

/// A film behind a link, read through what is kept of it. Its address on this Mac works for Apple's player and the engine alike.
final class Kept: @unchecked Sendable {
    private let handle: UnsafeMutableRawPointer; let url: String; var raw: UnsafeMutableRawPointer { handle }
    private init(_ h: UnsafeMutableRawPointer, _ s: String) { handle = h; let e = URL(string: s)?.pathExtension.lowercased() ?? ""; url = "http://127.0.0.1:\(link_port(h))/video" + (e.isEmpty ? "" : "." + e) }
    /// Nil when it can't be read in parts, is a live list of pieces, or keeping is off: then the link itself is used.
    /// `again`: gives a new address for the same file when this one has run out, which can be in the middle of the film.
    static func open(_ s: String, again: (@Sendable () async -> String?)? = nil) async -> Kept? { guard Vault.size != 0, s.hasPrefix("http"), URL(string: s)?.pathExtension.lowercased() != "m3u8" else { return nil }
        return await Task.detached(priority: .userInitiated) { link_open(s).map { Kept($0, s) } }.value.map { if let again { $0.mend(again) }; return $0 } }
    private func mend(_ again: @escaping @Sendable () async -> String?) { link_mends(handle); Task.detached(priority: .utility) { [weak self] in while true { try? await Task.sleep(for: .milliseconds(400)); guard let lost = self.map({ link_lost($0.handle) != 0 }) else { return }; if lost { let u = await again(); guard let k = self else { return }; link_move(k.handle, u ?? ""); if u == nil { return } } } } }
    /// Bytes that came over the line, and bytes that were already here.
    var stats: (fetched: Int64, reused: Int64) { var a: Int64 = 0, b: Int64 = 0; link_stats(handle, &a, &b); return (a, b) }
    func label(_ at: Int64) { link_label(handle, at, "dvh1") }
    deinit { let h = handle; DispatchQueue.global(qos: .utility).async { link_close(h) } }
}
