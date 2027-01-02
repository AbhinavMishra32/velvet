import AVFoundation
import SwiftUI

/// What the download is doing. Separate from the player, so live numbers redraw only the views that show them.
@MainActor final class Signal: ObservableObject {
    @Published var peers = 0
    @Published var house = ""             // the debrid service it plays from, empty for peers
    @Published var aside = ""             // why it isn't that service, though you have one
    @Published var saved: Int64 = 0       // of a film from a server: what came over the line so far
    private var count: (Int64, Date)?
    @Published private(set) var file = ""     // the name of the file that plays
    @Published private(set) var tags: [String] = []; private(set) var make = Make.plain, size = ""   // what its name says about it
    /// The version that was chosen.
    func note(_ v: Version) { file = v.file == "Untitled" ? "" : v.file; tags = v.labels; make = v.make; size = v.size }
    /// Only a name is known, or the real one turns up. `sure`: it is the file's own. Should that admit to a cinema recording, it is believed over whatever was promised.
    func note(name n: String, sure: Bool = false) {
        guard !n.isEmpty, sure || file.isEmpty, n != file else { return }; guard let v = Version(Raw(title: n, infoHash: "-"), source: "", order: 0) else { return }
        if tags.isEmpty || v.make.poor { tags = v.labels; make = v.make } else if make == .plain { make = v.make }; file = n
    }
    /// The file an address leads to, if it says so.
    static func name(_ u: String) -> String { let n = (URL(string: u) ?? URL(fileURLWithPath: u)).lastPathComponent, e = (n as NSString).pathExtension.lowercased(); return ["mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "webm"].contains(e) ? n : "" }
    @Published var speed: Int64 = 0
    @Published var history = [Double](repeating: 0, count: 14)
    @Published var track: [Float] = []    // how much of the film is in memory, start to end
    @Published var cells: [Float] = []    // the same, magnified around `centre`
    @Published var next: [Float] = []     // for each of those: how soon it is wanted, 0 when it is here or not asked for
    @Published var aim: Double?           // the moment under the pointer
    var start = false                    // a film starts out of its page
    var back = false, landed = false     // and goes back into it. landed: the page stands there itself, so nothing needs to be drawn behind it any more
    var focus: Float = 0, turned: Float = 0   // how far out of focus the light is just now, and how far the new scene has taken over
    var old: Preview.Feed?               // the trailer it starts out of, still running
    @Published var recall = false         // a film comes back, out of the scene it was left at
    @Published var waiting = false        // a jump is still filling
    @Published var dry = false            // it stopped by itself, not on the way somewhere: its last picture stays sharp, and the small glass says the rest
    @Published var lamp = false           // meanwhile a band of light glides over that picture, slowly, again and again
    var gliding = false                   // its last pass may still be on its way
    @Published var fill = 0.0             // while waiting: how much of what is needed to go on has arrived
    var pinned = false                    // tests hold the waiting state still
    @Published var held: Int64 = 0        // film in memory right now
    @Published var still: CGImage?        // the film at that moment
    @Published var travelling = false     // a jump that takes long enough to be seen
    @Published var blink = false          // a few seconds left or right inside what is in memory
    var relay: Relay?, joined = false     // what runs meanwhile, and whether the film itself has joined it
    var met = false     // the new place is loaded and only waits to be shown, so the old scene may let go of its last look
    var heavy = false   // the picture is so far out of focus that the players can change places unseen
    var left: Vista?, ahead: Vista?, hop = false, way: Float = 1   // where a jump comes from, where it goes, whether it is only a few seconds away, and in which direction
    var pin: Vista?, veil: Float = 1      // tests hold a picture over the film to compare the two
    /// The film's own frames, for as long as the light lies over it. The light begins and ends on the moving film itself, so there is no moment where one is swapped for the other.
    private(set) var live: AVPlayerItemVideoOutput?; private weak var source: AVPlayerItem?; var running = false, lit = false, near = false, slow = false, clock: (() -> Double)?   // running: the old place still plays. lit: the light is on screen
    @discardableResult func tap(_ i: AVPlayerItem, wide: Bool, dolby: Bool = false) -> AVPlayerItemVideoOutput { if let live, source === i { return live }; untap(); let o = eye(i.presentationSize, wide, dolby: dolby); DispatchQueue.global(qos: .userInitiated).async { i.add(o) }; live = o; source = i; return o }
    /// What draws the film itself. It must have a picture of the film that runs now before the light lets go of the screen, otherwise there would be nothing but black.
    weak var film: AVPlayerLayer?; var stage: ((AVPlayer?) -> Void)?   // stage: the player that comes next gets its place under the picture
    var shows: Bool { guard let film else { return true }; return film.isReadyForDisplay && (source == nil || film.player?.currentItem === source) }
    /// From now on the light looks through another player. The old one is left alone here: it is taken apart as a whole in a moment, and doing both at once could block the app.
    func adopt(_ i: AVPlayerItem, _ o: AVPlayerItemVideoOutput) { live = o; source = i; running = false }
    /// `dolby`: the film is in Dolby's own colours, see `Dolby`.
    func eye(_ z: CGSize, _ wide: Bool, dolby: Bool = false) -> AVPlayerItemVideoOutput { let w = min(CGFloat(Lamp.wide), z.width)
        var a: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: dolby ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : wide ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey as String: true]; if z.width > CGFloat(Lamp.wide) { a[kCVPixelBufferWidthKey as String] = Int(w); a[kCVPixelBufferHeightKey as String] = Int(w * z.height / z.width / 2) * 2 }
        return AVPlayerItemVideoOutput(pixelBufferAttributes: a) }
    /// The light is done with the film's frames. While the pointer is in the player they stay at hand, so a click shows its effect at once.
    func ease() { if near || Date() < fond { running = false } else { untap() } }
    /// After a short skip they stay for a while too: another press often follows, and adding them in front of a skip would cost the player a third of a second.
    private var fond = Date.distantPast
    func fondly(_ i: AVPlayerItem, wide: Bool) { fond = Date(timeIntervalSinceNow: 20); tap(i, wide: wide); DispatchQueue.main.asyncAfter(deadline: .now() + 20.5) { [weak self] in MainActor.assumeIsolated { if let self, Date() > self.fond, !self.lit, !self.near { self.untap() } } } }
    func at(_ i: AVPlayerItem) -> AVPlayerItemVideoOutput? { source === i ? live : nil }
    func untap() { if let live, let source { DispatchQueue.global(qos: .userInitiated).async { source.remove(live) } }; live = nil; source = nil; running = false }
    var stalled: (() -> Void)?            // the film ran out while playing
    @Published var seen: [Double] = []    // moments with a saved picture
    var was: (Double, Double)?, will: (Double, Double)?   // shape and black bars of the film it comes from, and of the one it goes to, until that has taken over
    var reel: Reel?, aspect = 16.0 / 9
    var marks: [(Double, Int)] = [], duration = 0.0; weak var stream: Torrent?; private var late = 0
    static let span = 120.0; nonisolated static let count = 40
    func forget() { file = ""; tags = []; make = .plain; size = "" }
    func reset() { forget(); house = ""; aside = ""; saved = 0; count = nil; peers = 0; speed = 0; history = .init(repeating: 0, count: 14); track = []; cells = []; next = []; aim = nil; waiting = false; dry = false; lamp = false; gliding = false; recall = false; start = false; back = false; landed = false; turned = 0; focus = 0; old = nil; fill = 0; held = 0; marks = []; duration = 0; stream = nil; late = 0; reel?.stop(); reel = nil; still = nil; seen = []; travelling = false; blink = false; relay?.stop(); relay = nil; joined = false; left = nil; ahead = nil; near = false; slow = false; untap() }
    /// Where a moment sits in the file. MKV seek points give exact positions; other files use an even spread.
    func byte(_ t: Double, _ size: Int64) -> Int64 {
        let t = min(max(t, 0), duration); guard duration > 0 else { return 0 }
        guard marks.count > 1 else { return Int64(Double(size) * t / duration) }
        var lo = 0, hi = marks.count; while lo < hi { let m = (lo + hi) / 2; if marks[m].0 <= t { lo = m + 1 } else { hi = m } }
        let a = lo == 0 ? (0.0, 0) : marks[lo - 1], b = lo == marks.count ? (duration, Int(size)) : marks[lo]
        return Int64(Double(a.1) + (b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0) * Double(b.1 - a.1))
    }
    func look(at centre: Double) {
        if let r = reel, !r.instant { let p = r.places; if p.count != seen.count { seen = p } }
        if let r = reel, aim != nil || waiting { let i = r.picture(at: centre); if i !== still, i != nil || !r.instant { withAnimation((i == nil) == (still == nil) ? nil : Motion.small) { still = i } } }
        guard let s = stream, duration > 0 else { return }; let size = s.status.size; guard size > 0 else { return }
        let near = (0...Self.count).map { byte(centre - Self.span / 2 + Self.span * Double($0) / Double(Self.count), size) }, c = s.have(near), n = s.next(near); if c != cells { cells = c }; if n != next { next = n }
        let t = s.have((0...160).map { byte(duration * Double($0) / 160, size) }); if t != track { track = t }
    }
    /// Streams without a torrent: what the player itself has loaded.
    func buffered(_ r: [CMTimeRange]) {
        guard stream == nil, duration > 0 else { return }; let t = (0..<160).map { i -> Float in let a = duration * Double(i) / 160, b = duration * Double(i + 1) / 160; return Float(min(1, r.reduce(0) { $0 + max(0, min(b, $1.end.seconds) - max(a, $1.start.seconds)) } / (b - a))) }; if t != track { track = t }
    }
    func tick(_ st: StreamStatus, busy: Bool) {
        peers = Int(st.peers); speed = st.speed; held = st.held; history = Array(history.dropFirst()) + [Double(st.speed)]; stall(busy)
    }
    /// The same numbers for a film from a server, twice a second at most.
    func served(_ k: Kept?) { guard let k else { return }; let n = k.stats.fetched, now = Date(); guard let (m, at) = count, n >= m else { count = (n, now); return }; let d = now.timeIntervalSince(at); guard d > 0.45 else { return }
        count = (n, now); speed = Int64(Double(n - m) / d); saved = n; history = Array(history.dropFirst()) + [Double(speed)] }
    func stall(_ busy: Bool) {
        guard !pinned else { return }; late = busy ? late + 1 : 0; let w = late > 1; if w != waiting { fill = 0; if w, !travelling { dry = !lit || gliding; stalled?() }; waiting = w; if !w, dry { dry = false }; if !w, lamp { lamp = false } }
    }
    func hold() { late = 2; if !waiting { dry = !travelling && (!lit || gliding); waiting = true } }   // the picture is here, but the film still has to collect a little
    var rate: String { ByteCountFormatter.string(fromByteCount: speed, countStyle: .file) + "/s" }
    var crowd: String { peers == 1 ? "1 peer" : "\(peers) peers" }
}

/// The film from start to end. Point or drag and a small piece of glass rises with the picture there. It floats over everything and moves nothing.
struct Timeline: View {
    @ObservedObject var model: PlayerModel; @ObservedObject var net: Signal
    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1), d = max(model.duration, 1), focus = net.aim, thick: CGFloat = net.aim == nil ? 5 : 9
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                SwiftUI.Canvas { c, s in var p = Path(); for t in net.seen { p.addRect(CGRect(x: t / d * s.width - 2, y: 0, width: 4, height: s.height)) }; c.fill(p, with: .color(.white.opacity(0.07))) }   // a saved picture: a soft glow. One path, so neighbours don't add up
                SwiftUI.Canvas { c, s in let n = CGFloat(net.track.count); for (i, v) in net.track.enumerated() where v > 0 { let a = (CGFloat(i) / n * s.width).rounded(), b = (CGFloat(i + 1) / n * s.width).rounded(); c.fill(Path(CGRect(x: a, y: 0, width: b - a, height: s.height)), with: .color(.white.opacity(0.04 + 0.12 * Double(v)))) } }.clipShape(Capsule())
                Rectangle().fill(.white).scaleEffect(x: max(0.0001, min(1, model.time / d)), anchor: .leading).animation(model.scrubbing || !model.controls ? nil : model.seeking ? Motion.jump : model.playing ? .linear(duration: 0.5) : nil, value: model.time)   // runs evenly, glides on a jump, and stays under the finger
                Rectangle().fill(model.pastFace < model.time ? .black.opacity(0.55) : .white).frame(width: 3).scaleEffect(y: model.past == nil ? 0.001 : 1, anchor: .bottom).offset(x: min(max(0, model.pastFace / d * w - 1.5), w - 3)).opacity(model.past == nil ? 0 : 1)   // where you were
                if let t = net.aim, t > model.time { Rectangle().fill(.white).frame(width: 2).offset(x: min(t / d * w - 1, w - 2)) }   // where you point: inside the bar, never a knob
            }.clipShape(Capsule()).frame(height: thick).frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { model.aim(at: $0.location.x / w * d, dragging: true) }.onEnded { _ in model.scrub(false) })
                .onContinuousHover { if case .active(let p) = $0 { model.aim(at: p.x / w * d, dragging: false) } else { model.aimEnded() } }
                .overlay(alignment: .topLeading) { let s = Lens.size(net), lw = s.width, lh = s.height, x = CGFloat((focus ?? model.time) / d) * w, left = min(max(x - lw / 2, 0), max(0, w - lw))
                    Lens(net: net, time: focus ?? model.time, awake: focus != nil).frame(width: lw, height: lh)
                        .modifier(Smoke(shape: RoundedRectangle(cornerRadius: net.still == nil ? 19 : 22, style: .continuous), still: true))
                        .scaleEffect(focus == nil ? 0.001 : 1, anchor: UnitPoint(x: (x - left) / lw, y: 1.25)).animation(focus == nil ? Motion.tuck : Motion.panel, value: focus == nil)
                        .offset(x: left, y: -lh - 10).allowsHitTesting(false) }
                .animation(thick > 5 ? Motion.panel : Motion.tuck, value: thick)
        }.frame(height: 26).accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(model.time)).accessibilityAdjustableAction { model.skip($0 == .increment ? 10 : -10) }
    }
}

/// The picture at a moment and its time. For torrents, bars below fill up as the two minutes around it arrive.
struct Lens: View {
    @ObservedObject var net: Signal; let time: Double; var awake = true; static let wide: CGFloat = 240, bar: CGFloat = 24
    static func size(_ n: Signal) -> CGSize { let foot: CGFloat = n.stream == nil ? 34 : 74
        return n.still == nil ? CGSize(width: n.stream == nil ? 92 : wide + 12, height: n.stream == nil ? 38 : foot + 4) : CGSize(width: wide + 12, height: tall(n) + 6 + foot) }
    static func tall(_ n: Signal) -> CGFloat { min(180, wide / n.aspect) }
    var body: some View {
        VStack(spacing: 0) {
            if let i = net.still { Image(decorative: i, scale: 2).resizable().allowedDynamicRange(.standard).scaledToFill().frame(width: Self.wide, height: Self.tall(net)).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.top, 6) }
            VStack(spacing: 7) {
                HStack { Text(clock(time)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    if net.stream != nil { let mid = net.cells.isEmpty ? 0 : net.cells[net.cells.count / 2]; Spacer(); Text(mid > 0.98 ? "Ready" : net.rate).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7)) } }
                if net.stream != nil { HStack(alignment: .bottom, spacing: 2) { ForEach(net.cells.indices, id: \.self) { i in let here = i == Signal.count / 2   // three seconds each
                    ZStack(alignment: .bottom) { Color.clear; Capsule().fill(.white.opacity(here ? 1 : 0.65)).frame(height: Self.bar * CGFloat(net.cells[i])) }.frame(height: Self.bar) } }.animation(Motion.small, value: net.cells).background { Pulse(next: net.next, awake: awake) } }
            }.padding(.horizontal, 16).frame(maxHeight: .infinity).geometryGroup()   // the words travel with the card
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// The bars behind the bars. Light runs forward through the parts being fetched: strong where they are asked for now, faint where they come later. What isn't wanted stays still.
struct Pulse: View {
    final class Soft: ObservableObject { var v = [Double](repeating: 0, count: Signal.count), at = Date.distantPast }   // eases every change, and never causes a redraw itself
    let next: [Float], awake: Bool; @StateObject private var soft = Soft()
    static let beat = 1.7, length = 15.0   // seconds per pulse, bars from one crest to the next
    static func crest(_ i: Int, _ t: Double) -> Double { pow(0.5 + 0.5 * cos(2 * .pi * (t / beat - Double(i) / length)), 2.6) }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !awake || !next.contains { $0 > 0 } && soft.v.allSatisfy { $0 < 0.01 })) { k in
            SwiftUI.Canvas { c, s in
                let n = Signal.count, w = (s.width - 2 * CGFloat(n - 1)) / CGFloat(n), t = k.date.timeIntervalSinceReferenceDate, pass = 1 - exp(-min(0.1, max(0, k.date.timeIntervalSince(soft.at))) / 0.16); soft.at = k.date
                for i in 0..<n {
                    soft.v[i] += (Double(next.indices.contains(i) ? next[i] : 0) - soft.v[i]) * pass; let want = soft.v[i], up = Motion.calm ? 0.5 : Self.crest(i, t), grow = CGFloat(1.5 * want * up), base: Double = i == n / 2 ? 0.4 : 0.15, light: Double = min(1, base + want * (0.04 + 0.62 * up))
                    let r = CGRect(x: CGFloat(i) * (w + 2), y: 2 - grow, width: w, height: s.height - 4 + 2 * grow); c.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(.white.opacity(light)))
                }
            }.padding(.vertical, -2)
        }
    }
}

/// What the network is doing, opened from its button. The wave is the last seven seconds.
struct NetPanel: View {
    @ObservedObject var net: Signal
    static func high(_ n: Signal) -> CGFloat { (n.file.isEmpty ? 0 : 62) + plain(n) }
    private static func plain(_ n: Signal) -> CGFloat { n.house.isEmpty ? n.aside.isEmpty ? 218 : n.aside.count > 44 ? 250 : 236 : 186 }
    var body: some View {
        let top = max(net.history.max() ?? 1, 200_000)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) { if !net.house.isEmpty { Image(systemName: "bolt.fill").font(.system(size: 12, weight: .bold)) }; Text(net.house.isEmpty ? "From Peers" : "From \(net.house)").font(.system(size: 15, weight: .bold)) }.padding(.bottom, net.aside.isEmpty ? 14 : 3)
            if !net.aside.isEmpty { Text(net.aside).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12) }
            HStack(alignment: .bottom, spacing: 6) { ForEach(net.history.indices, id: \.self) { i in Capsule().fill(.white.opacity(0.35 + 0.6 * Double(i) / 13)).frame(maxWidth: .infinity).frame(height: 4 + 32 * net.history[i] / top) } }.frame(height: 36, alignment: .bottom).animation(Motion.small, value: net.history).padding(.bottom, 12)
            line("Speed", !net.house.isEmpty && net.speed < 1000 ? "Loaded ahead" : net.rate); if net.house.isEmpty { line("Peers", "\(net.peers)"); line("In memory", ByteCountFormatter.string(fromByteCount: net.held, countStyle: .memory)) } else { line("Received", net.saved < 1000 ? "Already on This Mac" : ByteCountFormatter.string(fromByteCount: net.saved, countStyle: .file)) }
            if !net.file.isEmpty { Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.top, 8); FileName(name: net.file, size: 12).lineLimit(2).truncationMode(.middle).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.top, 10) }
        }.padding(20).frame(maxHeight: .infinity, alignment: .top).accessibilityElement(children: .combine)
    }
    func line(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b).monospacedDigit().foregroundStyle(.white.opacity(0.75)) }.font(.system(size: 14, weight: .medium)).frame(height: 32) }
}
func clock(_ s: Double) -> String { let n = max(0, Int(s.isFinite ? s : 0)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }
