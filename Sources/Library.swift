import SwiftUI

/// The films and series you put aside with the plus, the latest first. One small file on this device, and nobody else reads it.
final class Library: ObservableObject {
    static let shared = Library()
    @Published private(set) var titles: [Title] = []
    private static let test = ProcessInfo.processInfo.environment["TEST_LIBRARY"], off = test == nil && ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil
    private static let file = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AtmosCinema/library.json")
    private static let desk = DispatchQueue(label: "library", qos: .utility)
    init() {
        guard !Self.off, let d = try? Data(contentsOf: Self.file) else { return }
        if let l = try? JSONDecoder().decode([Title].self, from: d) { titles = l } else { try? FileManager.default.moveItem(at: Self.file, to: Self.file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json")) }   // never written over
    }
    func has(_ t: Title) -> Bool { titles.contains { $0.id == t.id } }
    @MainActor func add(_ l: [Title]) { var ids = Set(titles.map(\.id)); let new = l.filter { ids.insert($0.id).inserted }; guard !new.isEmpty else { return }; withAnimation(Motion.travel) { titles += new }; save() }
    @MainActor func toggle(_ t: Title) {
        withAnimation(Motion.travel) { if has(t) { titles.removeAll { $0.id == t.id } } else { titles.insert(t, at: 0) } }
        save()
    }
    private func save() {
        guard !Self.off else { return }; let l = titles
        Self.desk.async { let m = FileManager.default; try? m.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(l) { try? d.write(to: Self.file, options: .atomic); try? m.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path) } }
    }
}
