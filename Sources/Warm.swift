import Foundation

/// The film in front of you, got ready before Play is pressed: who shares it is found, they are connected and asked for a turn, and its list of files is here. Nothing of the film itself is fetched and nothing is written. One at a time; going on to another film lets go of it at once.
@MainActor final class Warm {
    static let shared = Warm(); private var id: String?, hash: String?, file: Int?, held: Torrent?, work: Task<Void, Never>?; private static let trace = ProcessInfo.processInfo.environment["TRACE"] != nil
    /// `page`: its page is open, so what counts is the version shown there, also when you choose another.
    func want(_ t: Title?, page: Bool, _ f: Finder) {
        Asker.shared.want(page && t != nil, f); work?.cancel(); if t == nil || t?.id != id { drop() }; guard let t, !f.sources.isEmpty else { return }; id = t.id
        work = Task { @MainActor [weak self] in
            var known: String?; func rest(_ ms: Int) async -> Bool { try? await Task.sleep(for: .milliseconds(ms)); return !Task.isCancelled }; let from = Date()
            if !page { guard await rest(500) else { return } }; if let l = Diary.shared.rest(f.episode?.id ?? t.id)?.last ?? (t.type == "series" ? Diary.shared.visits.first(where: { $0.title.id == t.id && !$0.done })?.last : nil), let h = l.hash, !page || f.chosen == nil { self?.hold(h, l.trackers, l.file, crowd: Debrid.crowd(true)); known = h }   // unfinished: the file is known, no add-on is asked
            if !page, known == nil { guard await rest(400) else { return }; var id = t.id
                if t.type == "series" { let e = await Finder.episodes(t); guard !Task.isCancelled, let x = Diary.shared.next(t, in: e) ?? e.first(where: { ($0.season ?? 0) > 0 }) else { return }; id = x.id }
                let v = await f.closest(t.type, id, to: Diary.shared.kin(t)); guard !Task.isCancelled else { return }; self?.hold(v) }
            while await rest(page ? 300 : 1000) { if page { if known != nil, f.chosen == nil, !f.dead.contains(known!), !Debrid.on { continue }; if f.best == nil || f.searching && -from.timeIntervalSinceNow < 1.5 { continue }; self?.hold(f.best) }; if -from.timeIntervalSinceNow > 120 { self?.drop(); return } }   // nobody waits for ever
        } }
    private func hold(_ v: Version?) { guard let h = v?.infoHash, let v else { return drop() }; hold(h, v.trackers, v.fileIndex, crowd: Debrid.crowd(v.held != nil, h)) }
    private func hold(_ h: String, _ l: [String], _ i: Int?, crowd: Bool) { guard crowd else { return drop() }; guard h != hash || i != file else { return }; drop();   // what comes from a debrid service needs nobody
        guard !Later.shared.holds(h, i) else { return }; hash = h; file = i
        Task { @MainActor [weak self] in let s = await Task.detached(priority: .utility) { Torrent(h, l, i, room: 0) }.value; if let self, self.hash == h, self.file == i, self.held == nil { self.held = s } else { s.close() } } }
    /// Play: the connections go straight on into the film.
    func take(_ h: String, _ f: Int?) -> Torrent? { work?.cancel(); defer { held = nil; drop() }; guard h == hash, f == file, let s = held else { return nil }; if Self.trace { let x = s.status; print("warm: file list \(x.state == 1 ? "here" : "not here yet"), \(x.peers) connected, received \(x.received) bytes") }; s.room(nil); return s }
    private func drop() { held?.close(); held = nil; hash = nil; file = nil }
}
