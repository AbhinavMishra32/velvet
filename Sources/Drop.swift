import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Any film of your own: dropped on the window or the Dock icon, opened from the Finder, or chosen with ⌘O.
enum OwnFile {
    /// What the Mac itself doesn't know as a film.
    private static let more: Set = ["mkv", "webm", "mk3d", "mka", "m2ts", "mts", "ts", "m4v", "mp4", "mov", "avi", "mpg", "mpeg", "vob", "wmv", "flv", "ogv", "3gp"]
    static func is_(_ u: URL) -> Bool {
        if more.contains(u.pathExtension.lowercased()) { return true }
        guard let t = UTType(filenameExtension: u.pathExtension) else { return false }
        return t.conforms(to: .audiovisualContent) && !t.conforms(to: .playlist)
    }
    /// The film in what was dropped. In a folder it is the biggest one, not the extras beside it.
    static func find(_ l: [URL]) -> URL? {
        if let u = l.first(where: { is_($0) }) { return u }
        for d in l where (try? d.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            var best: (URL, Int)?, seen = 0
            guard let all = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in all { seen += 1; if seen > 5000 { break }; guard is_(u) else { continue }; let n = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0; if n > best?.1 ?? -1 { best = (u, n) } }
            if let best { return best.0 }
        }
        return nil
    }
    /// Whether it is worth lighting up for. Folders are only looked into once they are let go.
    static func may(_ l: [URL]) -> Bool { l.contains { is_($0) || (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true } }
    static func name(_ u: URL) -> String { let n = u.deletingPathExtension().lastPathComponent; return n.contains(" ") ? n : n.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ") }
    static func dragged(_ s: NSDraggingInfo) -> [URL] { s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
}

/// What you see while a film hangs over the window: everything steps back and says what will happen.
struct Landing: View {
    let name: String
    var body: some View {
        ZStack { Color.black.opacity(0.62)
            VStack(spacing: 10) { Text("Drop to play").font(.system(size: 34, weight: .semibold)); Text(name).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 520) }.foregroundStyle(.white).padding(.horizontal, 40)
        }.ignoresSafeArea().accessibilityElement(children: .combine)
    }
}
