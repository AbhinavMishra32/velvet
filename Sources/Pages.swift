import AVFoundation
import SwiftUI

/// The other way to look at what was found: every film is a page of its own, as large as the window. Its trailers and clips run whole, just as they were made. What people wrote stands in the picture, and each of it lights up when the scene comes that it speaks of.
@MainActor final class Album: ObservableObject {
    static let shared = Album()
    /// Where in which video something that was said belongs.
    struct Spot: Equatable { let word: Int, reel: Int, at: Double, sure: Bool }   // sure: the agent has seen the scene. Until then they are only spread out evenly
    /// One film and all there is to it.
    @MainActor final class Leaf: ObservableObject, Identifiable {
        let title: Title; var why: String; nonisolated let id: String
        @Published fileprivate(set) var reels: [Short]?; @Published fileprivate(set) var words: [Director.Quote] = []; @Published fileprivate(set) var spots: [Spot] = []
        fileprivate var jobs: [Task<Void, Never>] = [], art: Projector.Stay?, file: URL?
        init(_ t: Title, _ w: String) { title = t; why = w; id = t.id }
        func spot(_ w: Int) -> Spot? { spots.first { $0.word == w } }
        /// In the order in which they come.
        var order: [Int] { words.indices.sorted { a, b in let x = spot(a), y = spot(b); return (x?.reel ?? 99, x?.at ?? 0, a) < (y?.reel ?? 99, y?.at ?? 0, b) } }
    }
    /// How far the video is. Kept apart, so that only the line redraws.
    final class Clock: ObservableObject { @Published var at = 0.0; @Published var long = 0.0 }
    /// One video, ready to run.
    @MainActor private final class Run { let player: AVPlayer, stay: Projector.Stay
        init(_ key: String, _ u: URL) { let i = AVPlayerItem(url: u), tap = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]); i.add(tap); i.preferredForwardBufferDuration = 12; player = AVPlayer(playerItem: i); player.actionAtItemEnd = .pause; player.volume = 0; stay = Projector.Stay(key, tap: tap) }
        func close() { player.pause(); player.replaceCurrentItem(with: nil) } }

    // They say that they have changed, not that they are about to, as in the room behind it
    private(set) var on = false { didSet { objectWillChange.send() } }
    /// Whether films come as pages from now on.
    @Published private(set) var wanted = quiet ? ProcessInfo.processInfo.environment["TEST_PAGES"] != nil : UserDefaults.standard.bool(forKey: "talk.pages")
    @Published private(set) var leaves: [Leaf] = []
    @Published private(set) var i = 0
    @Published private(set) var reel = 0
    @Published private(set) var lit: Int?          // what is spoken of right now
    @Published private(set) var held = false
    @Published private(set) var near = true        // somebody moves: everything there is to touch comes
    @Published private(set) var fetching: Int?     // a video that was asked for and isn't there yet
    let clock = Clock()
    private static let quiet = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil || ProcessInfo.processInfo.environment["TEST_PAGES"] != nil
    private var tall = false
    /// `tall`: an upright phone or tablet. There the film stands at the top and the page goes on below it, so nothing has to give way.
    func lay(tall: Bool, middle: Double) { self.tall = tall; Projector.shared.raise(tall ? 0.5 - middle : 0) }
    private var x: Usher.Exchange?, run: Run?, turn = 0, tick: Task<Void, Never>?, rest: Task<Void, Never>?, made = Set<String>(), studies: Task<Void, Never>?, wish = ""
    var leaf: Leaf? { leaves.indices.contains(i) ? leaves[i] : nil }

    func want(_ yes: Bool) { guard wanted != yes else { return }; withAnimation(Motion.small) { wanted = yes }; if !Self.quiet { UserDefaults.standard.set(yes, forKey: "talk.pages") }
        if yes, Usher.shared.doing == Usher.rolling { Screening.shared.drop() } }   // the films are being cut right now: nobody waits for that any more

    // MARK: getting ready
    /// Begins as soon as the films are known, while the answer is still being written.
    func prepare(_ l: [Title], _ w: String) { guard l.map(\.id) != leaves.map(\.id) else { return }; clear(); wish = w; Hearsay.shared.begin(); leaves = l.map { Leaf($0, "") }; for (n, f) in leaves.enumerated() { fill(f, n) }; let all = leaves
        studies = Task { var left = all; while !left.isEmpty, !Task.isCancelled { let k = left.firstIndex { self.on && $0 === self.leaf } ?? 0, f = left.remove(at: k); for j in f.jobs { await j.value }; guard !Task.isCancelled else { return }; await self.place(f) } } }   // the one in front of somebody comes first
    private func fill(_ f: Leaf, _ n: Int) {
        Task { let i = await Images.shared.load(f.title.view ?? "", 1600, now: true); if i != nil, f.art == nil { f.art = Projector.Stay(f.id, i) } }
        f.jobs.append(Task { var l = await Shorts.of(f.title); guard !Task.isCancelled else { return }; if let u = await Splice.within(n == 0 ? 7 : 12, { await Screening.fetch(f.title) }) ?? nil { let s = (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0; f.file = u
                // the good one that is here already stands in for the same one from the web
                if let k = l.firstIndex(where: { $0.kind == .trailer && abs($0.long - s) < 2.5 }) { let o = l.remove(at: k); l.insert(Short(name: o.name, kind: .trailer, sort: o.sort, long: s, url: u, face: o.face, tiny: o.tiny), at: 0) } else if s > 12 { l.insert(Short(name: "Trailer", kind: .trailer, sort: "", long: s, url: u, face: nil), at: 0) } }
            var names: [String: Int] = [:]; for k in l.indices { let c = (names[l[k].name] ?? 0) + 1; names[l[k].name] = c; if c > 1 { l[k].name += " \(c)" } }
            guard !Task.isCancelled else { return }; withAnimation(Motion.travel) { f.reels = l }; self.spread(f); if self.on, self.leaf === f, self.run == nil { self.show(0) } })
        f.jobs.append(Task { let l = await Hearsay.shared.about(f.title, show: n == 0).value; guard !Task.isCancelled else { return }; withAnimation(Motion.travel) { f.words = l }; Hearsay.shared.show(l, f.id); self.spread(f) }) }
    /// Until the scenes are known, they come one after the other.
    private func spread(_ f: Leaf) { guard !f.words.isEmpty, let r = f.reels?.first, !f.spots.contains(where: \.sure) else { return }; let from = 5.0, step = max(6, (r.long - 12) / Double(f.words.count)); withAnimation(Motion.travel) { f.spots = f.words.indices.map { Spot(word: $0, reel: 0, at: from + step * Double($0), sure: false) }.filter { $0.at < r.long - 3 } } }
    /// The agent watches the trailer and finds the scene for everything that was said.
    private func place(_ f: Leaf) async {
        guard !f.words.isEmpty, let l = f.reels, let r = l.first, r.kind.rawValue < 2 else { return }; let t0 = Date(); var file = f.file, mine = false
        if file == nil { file = await Self.fetch(r.url); mine = file != nil }; guard let file, !Task.isCancelled, let s = await Splice.study(file), !Task.isCancelled else { if mine, let file { try? FileManager.default.removeItem(at: file) }; return }
        let b = await Director.brief(s, f.title.name), found = await Director.place(s, b, f.title, f.words, l.map { "\($0.name)\($0.sort.isEmpty ? "" : " (\($0.sort))"), \(Int($0.long)) seconds" }, wish); if mine { try? FileManager.default.removeItem(at: file) }; guard !Task.isCancelled, !found.isEmpty else { return }
        // two in the same place come one after the other
        var out: [Spot] = []; for (w, k, at) in found.sorted(by: { ($0.reel, $0.at) < ($1.reel, $1.at) }) { let before = out.last.flatMap { $0.reel == k ? $0.at + Self.stands(f.words[$0.word]) : nil } ?? 0; out.append(Spot(word: w, reel: k, at: max(at, min(before, at + 5)), sure: true)) }
        Director.note(String(format: "%@: %d of %d words have their scene after %.1f s\n", f.title.name, out.count, f.words.count, -t0.timeIntervalSinceNow) + out.map { "    \(f.words[$0.word].text) -> \(l[$0.reel].name) \(Int($0.at))" }.joined(separator: "\n")); withAnimation(Motion.travel) { f.spots = out } }
    private static func stands(_ q: Director.Quote) -> Double { 2.6 + Double(q.words) / 2.9 }
    private nonisolated static func fetch(_ u: URL) async -> URL? {
        var s = u.absoluteString; if s.contains("link.theplatform.com") { s = s.components(separatedBy: "?")[0] + "?formats=MPEG4" }; guard !s.contains(".m3u8"), let v = URL(string: s), let (f, a) = try? await URLSession.shared.download(from: v), (a as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { return nil }
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString).mp4"); return (try? FileManager.default.moveItem(at: f, to: to)) == nil ? nil : to }

    // MARK: coming and going
    /// Which films of an answer get a page.
    static func films(_ x: Usher.Exchange) -> [Usher.Pick] { let e = x.evening.map { Set($0.parts.map(\.id)) } ?? [], l = x.picks.filter { e.contains($0.id) }; return l.isEmpty ? Array(x.picks.prefix(3)) : l }
    func open(_ x: Usher.Exchange, at id: String? = nil) { let l = Self.films(x); guard !l.isEmpty, !on else { return }; self.x = x; let old = leaves
        if Set(old.map(\.id)) == Set(l.map(\.id)) { leaves = l.compactMap { p in old.first { $0.id == p.id } } } else { prepare(l.map(\.title), x.ask) }
        for f in leaves { f.why = l.first { $0.id == f.id }?.why ?? "" }; for f in leaves where f.art == nil { Task { if let i = await Images.shared.load(f.title.view ?? "", 1600, now: true), f.art == nil { f.art = Projector.Stay(f.id, i) } } }   // the next film is there before anybody turns to it
        i = id.flatMap { k in leaves.firstIndex { $0.id == k } } ?? 0; reel = 0; lit = nil; held = false; clock.at = 0; withAnimation(Motion.calm ? nil : .easeInOut(duration: 0.8)) { on = true }; stir(6); enter()
        tick = Task { [weak self] in while !Task.isCancelled { self?.beat(); try? await Task.sleep(for: .milliseconds(120)) } } }
    func close(then: Title? = nil) { guard on else { return }; if full { fill() }; let p = leaf.flatMap { f in x?.picks.first { $0.id == f.id } }, from = run?.stay; turn += 1; tick?.cancel(); rest?.cancel(); if let r = run { Self.fade(r, 0) { r.close() } }; run = nil; fetching = nil; lit = nil
        withAnimation(Motion.calm ? nil : .easeInOut(duration: 0.7)) { on = false }; if let x, let p { Foyer.shared.back(x, p, from: from) } else { Projector.shared.rest(nil) }; if let then { Usher.shared.open?(then) } }
    private func clear() { studies?.cancel(); studies = nil; for f in leaves { for j in f.jobs { j.cancel() } }; leaves = [] }
    /// Something new was asked.
    func forget() { close(); clear() }

    // MARK: running
    /// The film's own picture is there at once, and its first trailer as soon as it can run.
    private func enter() { guard let f = leaf else { return }; turn += 1; let mine = turn, old = run; run = nil; reel = 0; lit = nil; clock.at = 0; clock.long = f.reels?.first?.long ?? 0; if let old { Self.fade(old, 0) { old.close() } }
        Task { if f.art == nil { let i = await Images.shared.load(f.title.view ?? "", 1600, now: true); f.art = Projector.Stay(f.id, i) }; guard mine == turn, on else { return }; if run == nil { Projector.shared.rest(f.art) }; if f.reels?.isEmpty == false { show(0) } } }
    /// Runs one of its videos, from a certain second.
    func show(_ k: Int, at s: Double = 0) { guard on, let f = leaf, let l = f.reels, l.indices.contains(k) else { return }; if held { held = false }
        if k == reel, let r = run { jump(r, s); return }; turn += 1; let mine = turn, new = Run(f.id + l[k].url.absoluteString, l[k].url); withAnimation(Motion.small) { fetching = k }
        Task { let end = Date().addingTimeInterval(12); while new.player.currentItem?.status != .readyToPlay { guard mine == turn, Date() < end, new.player.currentItem?.status != .failed else { new.close(); if mine == turn { withAnimation(Motion.small) { fetching = nil }; if k + 1 < l.count { show(k + 1) } }; return }; try? await Task.sleep(for: .milliseconds(30)) }
            if s > 0 { await new.player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }; _ = await Splice.within(3) { await new.player.preroll(atRate: 1) }; guard mine == turn, on else { new.close(); return }
            let old = run; run = new; Projector.shared.rest(new.stay); if let old { Self.fade(old, 0) { old.close() } }; lit = nil; clock.at = s; clock.long = l[k].long; withAnimation(Motion.reach) { reel = k; fetching = nil }
            await Projector.shared.deep(); guard run === new else { return }; if !held { new.player.play() }; Self.fade(new, Self.quiet ? 0 : 1) } }
    private func jump(_ r: Run, _ s: Double) { turn += 1; let mine = turn; Projector.shared.rest(r.stay, waits: true); Task { await Projector.shared.deep(); guard mine == turn else { return }; r.player.pause(); await r.player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); guard mine == turn else { return }; Projector.shared.arrived(); clock.at = s; if !held { r.player.play() } } }
    private static func fade(_ r: Run, _ to: Float, then: (@MainActor () -> Void)? = nil) { Task { let v = r.player.volume; for i in 1...10 { try? await Task.sleep(for: .milliseconds(38)); r.player.volume = v + (to - v) * Float(i) / 10 }; then?() } }
    private func beat() { guard on, let r = run, let f = leaf else { return }; let t = r.player.currentTime().seconds; guard t.isFinite else { return }; if abs(clock.at - t) > 0.05 { clock.at = t }; if let d = r.player.currentItem?.duration.seconds, d.isFinite, d > 1, abs(d - clock.long) > 0.2 { clock.long = d }
        let now = f.spots.last { $0.reel == reel && t >= $0.at - 0.15 && t < $0.at + Self.stands(f.words[$0.word]) }?.word; if now != lit { withAnimation(Motion.focus) { lit = now } }
        Projector.shared.dusk(tall ? SIMD4(0, 0, 0, 0) : SIMD4(near ? 1 : 0, near || lit != nil ? 0.95 : 0, near ? 0.8 : 0, 0))
        if !held, fetching == nil, clock.long > 2, t > clock.long - 0.3 { if reel + 1 < f.reels?.count ?? 0 { show(reel + 1) } else if i + 1 < leaves.count { step(1) } else { show(0) } } }

    // MARK: what you can do
    /// Nothing but the film, on the whole screen. A phone turns on its side for it.
    @Published private(set) var full = false
    func fill() {
        #if canImport(UIKit)
        withAnimation(Motion.travel) { full.toggle() }; if UIDevice.current.userInterfaceIdiom == .phone || Folio.preview { Turn.film(full) }; stir(3)
        #else
        NSApp.keyWindow?.toggleFullScreen(nil); stir(2)
        #endif
    }
    func turn(to k: Int) { guard on, leaves.indices.contains(k), k != i else { return }; stir(5); held = false; fetching = nil; withAnimation(Motion.travel) { i = k }; enter() }
    func step(_ d: Int) { turn(to: i + d) }
    /// To the scene that somebody speaks of.
    func visit(_ w: Int) { guard let s = leaf?.spot(w) else { return }; stir(); show(s.reel, at: max(0, s.at - 0.1)) }
    private func say(_ d: Int) { guard let f = leaf else { return }; let l = f.order.compactMap { f.spot($0) }; guard !l.isEmpty else { return }; let t = clock.at; let to = d > 0 ? l.first { $0.reel > reel || $0.reel == reel && $0.at > t + 0.3 } : l.last { $0.reel < reel || $0.reel == reel && $0.at < t - 2 }; if let to { visit(to.word) } }
    func seek(_ x: Double) { guard let r = run else { return }; stir(); let s = max(0, min(clock.long - 0.5, x * clock.long)); clock.at = s; r.player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) }
    func hold() { guard let r = run else { return }; withAnimation(Motion.small) { held.toggle() }; if held { r.player.pause() } else { r.player.play() }; stir() }
    func stir(_ long: Double = 3) { if !near { withAnimation(Motion.travel) { near = true } }; rest?.cancel(); rest = Task { try? await Task.sleep(for: .seconds(long)); guard !Task.isCancelled, !held, run != nil else { return }; withAnimation(Motion.travel) { near = false }
        #if !canImport(UIKit)
        if on { NSCursor.setHiddenUntilMouseMoves(true) }
        #endif
    } }
    func key(_ c: UInt16) -> Bool { guard on else { return false }; switch c { case 49: hold(); case 123: step(-1); case 124: step(1); case 125: say(1); case 126: say(-1); case 3: fill(); case 53: close(); case 36, 76: if let t = leaf?.title { close(then: t) }; default: break }; return true }
}

/// The page itself. It lies over everything, like the evening does.
struct Folio: View {
    @ObservedObject private var a = Album.shared; let front: Bool
    /// Upright: the film has the whole width, and the page goes on below it. Low: a phone on its side.
    enum Way { case desk, tall, low }
    /// What belongs to the camera and to the edges of a phone.
    static var edge: EdgeInsets {
        #if canImport(UIKit)
        let i = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets ?? .zero; return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
        #else
        EdgeInsets()
        #endif
    }
    #if canImport(UIKit)
    static var preview: Bool { ProcessInfo.processInfo.isMacCatalystApp }
    #endif
    static func film(_ z: CGSize) -> CGFloat { z.width * 9 / 16 }
    static func head(_ z: CGSize) -> CGFloat { max(edge.top, 14) + 50 }   // where the film begins on an upright one
    var body: some View {
        ZStack { if a.on { GeometryReader { g in let z = g.size, way: Way = z.width < z.height * 0.95 ? (a.full && z.width > 700 ? .desk : .tall) : z.height < 500 ? .low : .desk
            ZStack { Color.black; Veil(wide: way != .tall)
                Color.clear.contentShape(Rectangle()).onTapGesture { touch(way) }.gesture(DragGesture(minimumDistance: 30).onEnded { d in let w = d.translation.width, h = d.translation.height; if abs(w) > 60, abs(w) > 1.8 * abs(h) { a.step(w < 0 ? 1 : -1) } else if !Fit.mac, h > 90, h > 1.8 * abs(w) { a.close() } })
                if let f = a.leaf { Sheet(a: a, f: f, size: z, way: way).id(f.id).transition(.focus) }
                if a.near || way == .tall { top(z, way).transition(.opacity) } }
                .onChange(of: z, initial: true) { a.lay(tall: way == .tall, middle: (Self.head(z) + Self.film(z) / 2) / max(1, z.height)) }
        }.ignoresSafeArea().transition(.opacity).accessibilityAddTraits(.isModal) } }
            .onChange(of: front) { _, f in if !f { a.close() } }.foregroundStyle(.white).environment(\.colorScheme, .dark)
            #if !canImport(UIKit)
            .onContinuousHover { if case .active = $0, a.on { a.stir() } }
            #endif
    }
    private func touch(_ w: Way) { if Fit.mac || w == .tall { a.hold() } else { a.stir(5) } }
    private func top(_ z: CGSize, _ way: Way) -> some View { let slim = z.width < 700
        return HStack(spacing: 12) {
            ScrollView(.horizontal) { HStack(spacing: slim ? 18 : 26) { if a.leaves.count > 1 { ForEach(Array(a.leaves.enumerated()), id: \.element.id) { k, f in Button { a.turn(to: k) } label: { Text(f.title.name).font(.system(size: 16, weight: k == a.i ? .bold : .semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(k == a.i ? 1 : 0.6)).shadow(color: .black.opacity(0.7), radius: 7).frame(height: 44).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.97)).accessibilityAddTraits(k == a.i ? .isSelected : []) } } }.frame(minWidth: slim ? 0 : z.width - 200 - Self.edge.leading - Self.edge.trailing) }.scrollIndicators(.never).scrollClipDisabled(!slim).frame(maxWidth: .infinity, alignment: slim ? .leading : .center).padding(.leading, slim ? 0 : 52)
            Button { a.close() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 40, height: 40).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Back to the Conversation (Esc)").accessibilityLabel("Back to the conversation")
        }.padding(.leading, 20 + Self.edge.leading).padding(.trailing, 18 + Self.edge.trailing).padding(.top, way == .tall ? max(Self.edge.top, 14) + 2 : 18).frame(maxHeight: .infinity, alignment: .top)
    }

    /// One film: what it is, what was said, and everything there is to see of it.
    private struct Sheet: View {
        @ObservedObject var a: Album; @ObservedObject var f: Album.Leaf; let size: CGSize, way: Way; @StateObject private var sign = ImageBox()
        private var slim: Bool { size.width < 700 || way == .low }
        private var side: CGFloat { max(slim ? 20 : 32, size.width * 0.034) + max(Folio.edge.leading, Folio.edge.trailing) }
        private var foot: CGFloat { max(22, Folio.edge.bottom - 4) }
        var body: some View {
            Group {
                if way == .tall { VStack(alignment: .leading, spacing: 0) {
                    line.padding(.top, 4); clips.padding(.top, 2); said(size.width > 700 ? 2 : 1).padding(.horizontal, side).padding(.top, 14); Spacer(minLength: 8); about.padding(.horizontal, side)
                }.padding(.top, Folio.head(size) + Folio.film(size)).padding(.bottom, foot).frame(width: size.width, height: size.height, alignment: .topLeading) }
                else { ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 40) { if a.near { about.frame(width: min(400, size.width * 0.38), alignment: .leading).transition(.focus) }; Spacer(minLength: 0); said(way == .low ? 2 : size.height > 760 ? 5 : 4).frame(width: min(340, size.width * 0.29), alignment: .leading) }
                        .padding(.horizontal, side).padding(.bottom, a.near ? (way == .low ? foot + 44 : 188) : size.height * 0.14)
                    if a.near { VStack(alignment: .leading, spacing: 14) { line; if way == .desk { clips } }.padding(.bottom, foot).transition(.focus) } }.frame(width: size.width, height: size.height, alignment: .bottom) }
            }.task { await sign.load(f.title.logo ?? "https://images.metahub.space/logo/medium/\(f.id)/img", 900, clear: false) }
        }
        private var about: some View { let t = f.title
            return VStack(alignment: .leading, spacing: 14) {
                Group { if let l = sign.image { let r = CGFloat(l.width) / CGFloat(max(1, l.height)), h = min(way == .low ? 58 : slim ? 64 : 112, (slim ? 230 : 320) / r); Image(decorative: l, scale: 1).renderingMode(l.isDark || Projector.dim(l) ? .template : .original).resizable().frame(width: h * r, height: h).shadow(color: .black.opacity(0.45), radius: 12) } else { Text(t.name).font(.system(size: slim ? 32 : 42, weight: .bold)).tracking(-0.8).lineLimit(2).shadow(color: .black.opacity(0.5), radius: 12) } }.accessibilityLabel(t.name)
                if !f.why.isEmpty { Text(f.why).font(.system(size: 18, weight: .semibold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                if way == .desk, let q = f.words.first(where: { $0.kind == .about }) { Text(q.text).font(.system(size: 14, weight: .medium)).lineSpacing(2).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true).transition(.focus) }
                if way != .low { HStack(spacing: 10) { if let r = t.imdbRating, let v = Double(r), v > 0 { Imdb(v: r) }; Text([t.year > 0 ? String(t.year) : "", t.minutes > 0 ? "\(t.minutes / 60) hr \(t.minutes % 60) min" : "", (t.genres ?? []).first ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78)) } }
                HStack(spacing: 10) { Button { a.close(then: t) } label: { Text(t.type == "series" ? "Go to Show" : "Go to Film").modifier(White()) }.buttonStyle(Give()); Plus(title: t); Talk(title: t) { a.close(); Usher.shared.call(about: t) } }.padding(.top, 4)
            }.shadow(color: .black.opacity(0.55), radius: 8) }
        /// What people wrote. While nobody moves, only what belongs to this very scene stands there. Below a film on an upright phone it is what is spoken of now, or else what comes next.
        private func said(_ most: Int) -> some View { let l = f.order.filter { f.words[$0].kind != .about || $0 == a.lit }, at = l.firstIndex { $0 == a.lit } ?? next(l), tall = way == .tall, from = max(0, min(tall ? at : at - 1, l.count - most)), some = a.near || tall ? Array(l.dropFirst(from).prefix(most)) : l.filter { $0 == a.lit }
            return VStack(alignment: .leading, spacing: way == .low ? 12 : 20) { ForEach(some, id: \.self) { w in One(q: f.words[w], spot: f.spot(w), reels: f.reels ?? [], now: a.reel, lit: a.lit == w, big: slim ? 16 : 18) { a.visit(w) }.transition(.focus) } }.frame(minHeight: tall ? (most > 1 ? 160 : 84) : 0, alignment: .topLeading) }
        private func next(_ l: [Int]) -> Int { l.firstIndex { w in f.spot(w).map { $0.reel > a.reel || $0.reel == a.reel && $0.at > a.clock.at } ?? false } ?? 0 }
        /// The line of time with a mark for everything that was said.
        private var line: some View { HStack(spacing: 12) {
            Button { a.hold() } label: { Image(systemName: a.held ? "play.fill" : "pause.fill").font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: Fit.mac ? 32 : 44, height: Fit.mac ? 32 : 44).contentShape(Rectangle()) }.buttonStyle(Press()).help(a.held ? "Continue" : "Pause").accessibilityLabel(a.held ? "Continue" : "Pause").padding(.leading, Fit.mac ? 0 : -14)
            Line(c: a.clock, marks: f.spots.filter { $0.reel == a.reel }, lit: a.lit) { a.seek($0) }
            Button { a.fill() } label: { Image(systemName: a.full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: Fit.mac ? 32 : 44, height: Fit.mac ? 32 : 44).contentShape(Rectangle()) }.buttonStyle(Press()).help("Full Screen (F)").accessibilityLabel(a.full ? "Leave full screen" : "Full screen").padding(.trailing, Fit.mac ? 0 : -14)
            // a phone on its side has no room for the row of pictures
            if way == .low, let l = f.reels, l.count > 1 { Menu { ForEach(Array(l.enumerated()), id: \.element.id) { k, r in Button { a.show(k) } label: { if k == a.reel { Label(r.name, systemImage: "checkmark") } else { Text(r.name) } } } } label: { Image(systemName: "film.stack").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Trailers and clips") }
        }.padding(.horizontal, side) }
        /// All trailers and clips.
        @ViewBuilder private var clips: some View { if let l = f.reels, l.count > 1 { ScrollView(.horizontal) { HStack(alignment: .top, spacing: 12) { ForEach(Array(l.enumerated()), id: \.element.id) { k, r in Still(r: r, t: f.title, now: k == a.reel, waits: k == a.fetching) { a.stir(); a.show(k) } } }.padding(.horizontal, side).padding(.vertical, 5) }.scrollIndicators(.never).frame(height: 98) } }
    }
    /// One thing that was said, and where it is from.
    private struct One: View { let q: Director.Quote, spot: Album.Spot?, reels: [Short], now: Int, lit: Bool, big: CGFloat, go: () -> Void; @Environment(\.openURL) private var open
        private var place: String { guard let s = spot, s.sure else { return "" }; return s.reel == now || !reels.indices.contains(s.reel) ? String(format: "%d:%02d", Int(s.at) / 60, Int(s.at) % 60) : reels[s.reel].name }
        var body: some View { Button(action: go) { VStack(alignment: .leading, spacing: 7) {
            Text(q.kind == .voice ? "\u{201C}\(q.text)\u{201D}" : q.text).font(.system(size: big, weight: .semibold, design: q.kind == .voice && !q.plain ? .serif : .default)).lineSpacing(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if !q.line.isEmpty { HStack(spacing: 7) { if !q.host.isEmpty { Whence.Seal(host: q.host) }; Text(q.line).lineLimit(1); if !place.isEmpty { Text(place).monospacedDigit().lineLimit(1).opacity(0.62) } }.font(.system(size: 13, weight: .semibold)).opacity(0.9) }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.98)).shadow(color: .black.opacity(0.7), radius: 8).opacity(lit ? 1 : 0.58).scaleEffect(lit ? 1 : 0.82, anchor: .leading)
            .contextMenu { if let u = URL(string: q.url), q.url.hasPrefix("https://") { Button("Read It on \(q.place)", systemImage: "safari") { open(u) } } }.accessibilityHint("Goes to the scene") } }
    private struct Line: View { @ObservedObject var c: Album.Clock; let marks: [Album.Spot], lit: Int?, go: (Double) -> Void
        private func told(_ s: Double) -> String { let s = max(0, Int(s)); return String(format: "%d:%02d", s / 60, s % 60) }
        var body: some View { HStack(spacing: 12) { GeometryReader { g in let W = g.size.width, long = max(1, c.long)
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.28)).frame(height: 4); Capsule().fill(.white).frame(width: max(4, W * min(1, c.at / long)), height: 4)
                ForEach(marks.filter { $0.at < long }, id: \.word) { m in Circle().fill(m.word == lit ? Color(red: 0.93, green: 0.16, blue: 0.18) : .white).frame(width: 8, height: 8).scaleEffect(m.word == lit ? 1.5 : 1).shadow(color: .black.opacity(0.5), radius: 2).offset(x: W * m.at / long - 4) } }
                .frame(height: 32).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { go(min(1, max(0, $0.location.x / W))) }) }.frame(height: 32)
            Text(told(c.long - c.at)).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(minWidth: 34, alignment: .trailing) }.accessibilityElement(children: .ignore).accessibilityLabel("Position").accessibilityValue(told(c.at)) } }
    private struct Still: View { let r: Short, t: Title, now: Bool, waits: Bool, go: () -> Void; @StateObject private var box = ImageBox()
        var body: some View { let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Button(action: go) { VStack(alignment: .leading, spacing: 6) {
                Color.white.opacity(0.1).frame(width: 116, height: 65).overlay { if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill() } }.clipShape(shape).overlay { shape.inset(by: -3).stroke(.white, lineWidth: 2).opacity(now ? 1 : 0) }.opacity(waits ? 0.5 : 1)
                Text(r.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(.white.opacity(now ? 1 : 0.74)).shadow(color: .black.opacity(0.7), radius: 5)
            }.frame(width: 116, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.97)).help(r.name).accessibilityLabel("\(r.name), \(r.small)").accessibilityAddTraits(now ? .isSelected : [])
                .task(id: r.url) { guard box.image == nil else { return }; if let f = r.tiny ?? r.face { await box.load(f, 360, clear: false) } else if let i = await Shorts.frame(r) { withAnimation(Motion.rise) { box.image = i } } else if !Task.isCancelled { await box.load(t.view ?? "", 360, clear: false) } } } }
}
/// Which way the films come: made short by the agent, or each as a page.
struct Fashion: View { @ObservedObject private var a = Album.shared
    var body: some View { HStack(spacing: 2) { one("Short Trailers", false); one("Film Pages", true) }.padding(3).modifier(Smoke(shape: Capsule())) }
    private func one(_ s: String, _ yes: Bool) -> some View { let here = a.wanted == yes; return Button { a.want(yes) } label: { Text(s).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(here ? 1 : 0.66)).padding(.horizontal, 12).frame(height: Fit.mac ? 30 : 36).background { if here { Capsule().fill(.white.opacity(0.2)) } }.contentShape(Capsule()) }.buttonStyle(Press()).help(yes ? "Every film as a page, with all its trailers and what people say" : "Every trailer made shorter for you").accessibilityAddTraits(here ? .isSelected : []) } }
