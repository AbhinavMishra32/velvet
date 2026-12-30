import Foundation
import os

/// While a film's page is open, the version Play would start is looked up at the debrid service. So you see beforehand where it comes from, and Play has its address already. One version at a time, and only once you have settled on it. What was looked up and never played is taken out of the account again. When you open the list, what stands in it is asked about too, a few at a time: the few answers, or the twenty largest of all. The answers are kept.
@MainActor final class Asker: ObservableObject {
    static let shared = Asker(); @Published private(set) var asking: UUID?; @Published private(set) var eyed: UUID?; @Published private(set) var looking: Set<UUID> = []   // eyed: the pointer has come to rest on it, and it is about to be asked about. looking: it is being asked about
    static let dwell = 0.5   // a pointer on its way through the list is on a line for a tenth or two. Whoever stays this long means it
    private var pause: Task<Void, Never>?, tried: Set<String> = []
    private var work: Task<Void, Never>?, round: Task<Void, Never>?, guests: Set<String> = [], rest = Date.distantPast
    func want(_ page: Bool, _ f: Finder) {
        work?.cancel(); work = nil; round?.cancel(); round = nil; pause?.cancel(); eyed = nil; tried = []; asking = nil; leave(but: nil); guard page, let h = Debrid.house, !h.tells else { return }
        work = Task { @MainActor [weak self] in var last: UUID?, since = Date(), done = Set<String>()
            while true { try? await Task.sleep(for: .milliseconds(300)); guard let self, !Task.isCancelled else { return }
                guard let v = f.best, let x = v.infoHash, v.isTorrent else { last = nil; continue }; if v.id != last { last = v.id; since = Date(); continue }
                let k = Debrid.mark(x, v.fileIndex); guard -since.timeIntervalSinceNow > (f.searching ? 2.5 : 0.9), Date() > self.rest, !done.contains(k), !Later.shared.has(v, f.spot), !Later.shared.carries(x, v.fileIndex), !Later.whole(x, v.fileIndex) else { continue }
                done.insert(k); self.leave(but: x); self.guests.insert(x); self.asking = v.id; let a = await Debrid.glance(x, v.trackers, v.fileIndex)
                if Task.isCancelled { self.leave(x); return }; self.asking = nil; if case .trouble = a { self.rest = Date().addingTimeInterval(300) }; f.refresh() }
        }
        if h == .realdebrid { round = Task { @MainActor [weak self] in await self?.go(f) } } }
    func busy(_ v: Version) -> Bool { asking == v.id || looking.contains(v.id) }
    /// Resting on a line asks about that one, whichever it is. Going away before the time is up asks nothing.
    func hover(_ v: Version, _ on: Bool, _ f: Finder) {
        if !on { if eyed == v.id { pause?.cancel(); eyed = nil }; return }; pause?.cancel(); eyed = nil
        guard Debrid.house == .realdebrid, v.isTorrent, !v.missed, v.blocked == nil, !busy(v), let x = v.infoHash?.lowercased(), !tried.contains(x), Debrid.asks(x), !Debrid.lacks(x), Date() > rest else { return }
        eyed = v.id; pause = Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(Self.dwell)); guard !Task.isCancelled, let self, self.eyed == v.id else { return }; self.tried.insert(x); self.looking.insert(v.id); self.eyed = nil
            Task { @MainActor in if await Debrid.ready() { _ = await self.see(v) }; self.looking.remove(v.id); f.refresh() } }   // once begun it is finished, also when the pointer moves on
    }
    private func see(_ v: Version) async -> Debrid.Word { looking.insert(v.id); let w = await Debrid.peek(v); looking.remove(v.id); if case .wait(let s) = w { rest = Date().addingTimeInterval(s) }; return w }
    /// What is open, four at a time. The bolts light up as the answers come.
    private func go(_ f: Finder) async {
        var asked = Set<String>(), few = 0, busy = 0, has = 0, not = 0, fresh = false, shown = Date(), began: Date?; func rest(_ ms: Int) async -> Bool { try? await Task.sleep(for: .milliseconds(ms)); return !Task.isCancelled }
        guard await rest(700) else { return }; let since = Date()
        while !Task.isCancelled {
            if fresh, -shown.timeIntervalSinceNow > 0.5 || busy == 0 { fresh = false; shown = Date(); f.refresh() }
            if Date() < self.rest || f.versions.isEmpty || f.searching && -since.timeIntervalSinceNow < 2.5 { guard await rest(250) else { return }; continue }
            let first = f.best?.infoHash?.lowercased(), l = busy < 4 && (f.every || few < 3) ? f.wanted.filter { v in guard v.url == nil, let x = v.infoHash?.lowercased() else { return false }; return x != first && !asked.contains(x) && !looking.contains(v.id) && Debrid.asks(x) } : []
            guard let v = l.first, let x = v.infoHash?.lowercased() else {
                if busy == 0, let b = began { Self.diary.notice("asked about \(has + not): \(has) there, \(not) not, in \(Int(-b.timeIntervalSinceNow)) s"); began = nil; has = 0; not = 0 }
                guard await rest(busy > 0 ? 60 : 500) else { return }; continue }   // more may come: another add-on, another episode
            guard await Debrid.ready() else { self.rest = Date().addingTimeInterval(60); continue }; if Task.isCancelled { return }
            if began == nil { began = Date() }; asked.insert(x); busy += 1; if !f.every { few += 1 }
            Task { @MainActor [weak self] in let w = await self?.see(v) ?? .unsure; busy -= 1; switch w { case .has: has += 1; fresh = true; case .hasnt: not += 1; fresh = true; case .unsure: break; case .wait: asked.remove(x) } }
        }
    }
    private static let diary = Logger(subsystem: "local.atmoscinema", category: "asker")   // only how many, never which
    /// Not at once: whoever goes back to the page finds it as it was.
    private func leave(but x: String?) { for g in guests where g != x { leave(g) } }
    private func leave(_ x: String) { guests.remove(x); Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(Self.stay)); if self?.guests.contains(x) != true { await Debrid.back(x) } } }
    private static let stay: Double = Purse.off ? 1 : 60
}
