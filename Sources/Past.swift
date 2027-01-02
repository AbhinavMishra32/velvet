import CoreImage.CIFilterBuiltins
import SwiftUI

/// Everything you saw of one film in one evening, however often you went out and came back.
struct Seen: Identifiable {
    let visits: [Visit]; var id: UUID { visits[0].id }; var v: Visit { visits[0] }                       // the latest one knows the place
    var long: Double { visits.reduce(0) { $0 + $1.seen } }; var began: Date { visits.map(\.began).min() ?? v.began }
}
struct Night: Identifiable {
    let id: Date, films: [Seen]; var long: Double { films.reduce(0) { $0 + $1.long } }
    /// An evening isn't over at midnight. It lasts until five.
    static func day(_ d: Date) -> Date { Calendar.current.startOfDay(for: d.addingTimeInterval(-5 * 3600)) }
    static func all(_ v: [Visit]) -> [Night] { Dictionary(grouping: v) { day($0.ended) }.map { d, l in Night(id: d, films: Dictionary(grouping: l) { $0.last.key }.values.map { Seen(visits: $0.sorted { $0.ended > $1.ended }) }.sorted { $0.v.ended < $1.v.ended }) }.sorted { $0.id > $1.id } }   // newest evening first, each in its own order
    var name: String { let c = Calendar.current, t = Self.day(Date()), n = c.dateComponents([.day], from: id, to: t).day ?? 0
        return n <= 0 ? "Today" : n == 1 ? "Yesterday" : n < 7 ? id.formatted(.dateTime.weekday(.wide)) : c.isDate(id, equalTo: t, toGranularity: .year) ? id.formatted(.dateTime.weekday(.wide).day().month(.wide)) : id.formatted(.dateTime.day().month(.wide).year()) }
    var note: String { "\(Past.words(long)) · \(films.count == 1 ? "1 title" : "\(films.count) titles")" }
}

/// Which evening you are in, and which film of it you have in hand.
final class Evenings: ObservableObject {
    @Published private(set) var nights: [Night] = []; @Published private(set) var at: Date?; @Published private(set) var film: UUID?
    @Published private(set) var way: CGFloat = 1; @Published private(set) var pull: CGFloat = 0
    @Published private(set) var glow: CGImage?; private var lit = ""
    var go: ((Seen) -> Void)?; private var sum = CGSize.zero, turned = false, notch = Date.distantPast
    var index: Int { nights.firstIndex { $0.id == at } ?? 0 }
    var night: Night? { nights.indices.contains(index) ? nights[index] : nil }
    var now: Seen? { night?.films.first { $0.id == film } ?? night?.films.last }
    @MainActor func fill(_ v: [Visit]) { let new = Night.all(v); if nights.isEmpty { nights = new } else { withAnimation(Motion.travel) { nights = new } }; if at == nil || !new.contains(where: { $0.id == at }) { at = new.first?.id } }
    /// The page opens on the last thing you saw.
    @MainActor func fresh() { at = nights.first?.id; film = nil; pull = 0 }
    @MainActor func take(_ s: Seen?) { guard let s, s.id != now?.id else { return }; withAnimation(Motion.reach) { film = s.id } }
    @MainActor func turn(to i: Int) { guard nights.indices.contains(i), i != index else { if pull != 0 { withAnimation(Motion.travel) { pull = 0 } }; return }; way = i > index ? 1 : -1; withAnimation(Motion.travel) { at = nights[i].id; film = nil; pull = 0 } }
    @MainActor func step(_ d: Int) { guard let n = night, let i = n.films.firstIndex(where: { $0.id == now?.id }) else { return }; if n.films.indices.contains(i + d) { take(n.films[i + d]) } }
    @MainActor func key(_ e: NSEvent) -> Bool { guard !nights.isEmpty else { return false }; switch e.keyCode { case 123: step(-1); case 124: step(1); case 125: turn(to: index + 1); case 126: turn(to: index - 1); case 36, 49: if let now { go?(now) }; default: return false }; return true }
    /// Down leads into the past, one evening for each swipe. The page follows the fingers and lets go of them when it turns. Sideways goes from film to film.
    @MainActor func scroll(_ e: NSEvent) -> Bool {
        guard !nights.isEmpty else { return false }
        if e.phase.isEmpty, e.momentumPhase.isEmpty { guard abs(e.scrollingDeltaY) + abs(e.scrollingDeltaX) > 0.3, -notch.timeIntervalSinceNow > 0.3 else { return true }; notch = Date(); abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? step(e.scrollingDeltaX < 0 ? 1 : -1) : turn(to: index + (e.scrollingDeltaY < 0 ? 1 : -1)); return true }
        guard e.momentumPhase.isEmpty else { return true }; if e.phase.contains(.began) || e.phase.contains(.mayBegin) { sum = .zero; turned = false }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { if pull != 0 { withAnimation(Motion.travel) { pull = 0 } }; return true }
        guard !turned else { return true }; sum.width += e.scrollingDeltaX; sum.height += e.scrollingDeltaY
        if abs(sum.width) > abs(sum.height) { if abs(sum.width) > 44 { step(sum.width < 0 ? 1 : -1); sum = .zero }; return true }
        let more = nights.indices.contains(index + (sum.height < 0 ? 1 : -1)); if more, abs(sum.height) > 90 { turned = true; turn(to: index + (sum.height < 0 ? 1 : -1)) } else { pull = more ? sum.height * 0.6 : 34 * tanh(sum.height / 120) }; return true
    }
    /// The colours of the picture in focus, for everything that lies on it.
    @MainActor func shine(_ s: Focus.Shot?) { guard let s, s.key != lit else { return }; lit = s.key; Task { @MainActor in let i = s.picture, g = await Task.detached(priority: .userInitiated) { i.glow }.value; guard lit == s.key else { return }; withAnimation(Motion.focus) { glow = g } } }
}

/// The history as evenings. One evening has the whole window: its films stand in a strip in the order you saw them, each as the very moment you left it, and wide for as long as you stayed. The one in hand unfolds and the room behind it comes into focus. Scrolling leads into the evening before.
struct Past: View {
    @ObservedObject var d: Diary; let size: CGSize, side: CGFloat, play: (Visit, Double) -> Void, show: (Title) -> Void; @StateObject private var f = Focus(); @ObservedObject private var e = Past.hand; static let hand = Evenings()
    var body: some View {
        let wide = max(300, size.width - side - 2 * Page.side), high = Guide.high(size.height), now = e.now
        ZStack(alignment: .topLeading) {
            (e.night == nil ? Paper.ground : .black).modifier(Daylight())
            if let s = f.shot { Image(decorative: s.picture, scale: 1).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped().blur(radius: f.near ? 0 : 44, opaque: true).allowsHitTesting(false).accessibilityHidden(true) }
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.3), location: 0.45), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).frame(width: side + wide * 0.62).opacity(e.night == nil ? 0 : 1).allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 190).opacity(e.night == nil ? 0 : 1).allowsHitTesting(false)
            Group { if let g = e.glow { Image(decorative: g, scale: 1).resizable().interpolation(.high).scaledToFill() } else if e.night != nil { Color.black } }.frame(width: size.width, height: size.height).clipped()
                .mask(alignment: .top) { VStack(spacing: 0) { Color.clear.frame(height: size.height * 0.2); Melt.edge.frame(height: size.height * 0.62); Rectangle() } }.allowsHitTesting(false)
            if let n = e.night, let now {
                ZStack(alignment: .topLeading) { evening(n, now, wide, high).id(n.id).transition(.asymmetric(insertion: .offset(y: e.way * size.height), removal: .offset(y: -e.way * size.height))) }.frame(width: size.width, height: size.height, alignment: .topLeading).offset(y: e.pull)
                if e.nights.count > 1 { Skyline(e: e, wide: wide * 0.45).frame(width: wide, alignment: .trailing).offset(x: side + Page.side, y: 58) }
            } else { VStack(alignment: .leading, spacing: 6) { Text("Your evenings will be here").font(.system(size: 28, weight: .bold)); Text("Everything you play is kept with the exact moment you left it.").font(.system(size: 15)).foregroundStyle(Paper.soft) }.foregroundStyle(Paper.ink).modifier(Daylight()).offset(x: side + Page.side, y: size.height * 0.42) }
        }.frame(width: size.width, height: size.height).clipped()
            .onAppear { e.fill(d.visits.filter { $0.told != true }); e.fresh(); e.go = open }.onChange(of: d.visits.map(\.ended)) { e.fill(d.visits.filter { $0.told != true }) }
            .onChange(of: now?.id, initial: true) { a, b in f.look(now.map { [$0.v.title.background, Diary.scene($0.v)] } ?? [], px: 1920, after: a == b ? 0 : 110) }.onChange(of: f.shot?.key, initial: true) { e.shine(f.shot) }
    }
    private func open(_ s: Seen) { s.v.done ? play(s.v, 0) : play(s.v, s.v.at) }
    private func evening(_ n: Night, _ now: Seen, _ wide: CGFloat, _ high: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 3) { Text(n.name).font(.system(size: 28, weight: .bold)); Text(n.note).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7)) }.shadow(color: .black.opacity(0.4), radius: 8).offset(y: 58).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .bottomLeading) { About(s: now).id(now.id).transition(.asymmetric(insertion: .offset(y: 176), removal: .offset(y: -176))) }.frame(width: min(520, wide), height: 172, alignment: .bottomLeading).clipped()
                HStack(spacing: 12) {
                    Button { open(now) } label: { Group { if now.v.done { Label("Play Again", systemImage: "play.fill") } else { Resume(v: now.v) } }.font(.system(size: 15, weight: .semibold)).padding(.horizontal, 24).frame(minWidth: 130).frame(height: 36).foregroundStyle(.black).background(.white, in: Capsule()) }.buttonStyle(Press())
                    Button { show(now.v.title) } label: { Text(now.v.episode == nil ? "Go to Film" : "Go to Show").font(.system(size: 15, weight: .medium)).padding(.horizontal, 18).frame(height: 36).contentShape(Capsule()) }.modifier(Smoke(shape: Capsule())).buttonStyle(Press())
                }.fixedSize().padding(.top, 16).padding(.bottom, 26)
                Moments(n: n, now: now, wide: wide, high: high, take: { e.take($0) }, play: open, again: { play($0.v, 0) }, show: show) { s in for v in s.visits { d.remove(v) } }
            }.frame(width: wide, height: size.height - 40, alignment: .bottomLeading)
            if let i = e.nights.firstIndex(where: { $0.id == n.id }), e.nights.indices.contains(i + 1) {
                Button { e.turn(to: i + 1) } label: { HStack(spacing: 6) { Text(e.nights[i + 1].name); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).frame(height: 26).contentShape(Rectangle()) }.buttonStyle(Press()).fixedSize().frame(width: wide, height: size.height - 8, alignment: .bottom) }
        }.offset(x: side + Page.side).geometryGroup()   // pictures that arrive on the way travel along
    }
    static func words(_ s: Double) -> String { let m = Int((s / 60).rounded()); return m < 1 ? "Under a minute" : m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
}

/// What the film in hand is, and how it went.
struct About: View {
    let s: Seen; @StateObject private var logo = ImageBox()
    var body: some View { let v = s.v
        VStack(alignment: .leading, spacing: 10) {
            Group { if let l = logo.image ?? Images.shared.ready(v.title.logo ?? "", 600) { Image(decorative: l, scale: 2).renderingMode(l.isDark ? .template : .original).resizable().scaledToFit() } else { Text(v.title.name).font(.system(size: 40, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5) } }.frame(width: 300, height: 92, alignment: .bottomLeading)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { Text(v.episode?.label ?? (v.done ? "Watched" : "Stopped at \(clock(v.at))")).font(.system(size: 17, weight: .bold)); if let e = v.episode { Text(e.place).font(.system(size: 13, weight: .medium)).opacity(0.75).fixedSize() } }.lineLimit(1)
                Text([v.episode == nil ? "" : v.done ? "Watched" : "Stopped at \(clock(v.at))", "\(Past.words(s.long)) \(Night.day(v.ended) == Night.day(Date()) ? "today" : "that day")", v.done ? "" : "\(Past.words(v.long - v.at)) left"].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }.monospacedDigit()
        }.shadow(color: .black.opacity(0.5), radius: 10).task(id: v.title.logo) { await logo.load(v.title.logo, 600, clear: true) }.accessibilityElement(children: .combine)
    }
}

/// The strip of an evening.
struct Moments: View {
    let n: Night, now: Seen, wide: CGFloat, high: CGFloat, take: (Seen) -> Void, play: (Seen) -> Void, again: (Seen) -> Void, show: (Title) -> Void, remove: (Seen) -> Void
    /// How much of the strip belongs to each film: a little to everyone, the rest by the time you gave it. This never changes under the pointer; only how it is drawn does.
    static func share(_ long: [Double], _ wide: CGFloat, _ full: CGFloat) -> [CGFloat] {
        let least = min(20, wide / CGFloat(max(1, long.count))); var out = long.map { _ in least }, room = wide - least * CGFloat(long.count), w = long.map { pow(max(1, $0), 0.7) }
        for _ in 0..<6 where room > 0.5 { let sum = w.reduce(0, +); guard sum > 0 else { break }; let give = room; for i in out.indices where w[i] > 0 { let x = min(full - out[i], give * w[i] / sum); out[i] += x; room -= x; if out[i] >= full - 0.1 { w[i] = 0 } } }
        return out
    }
    var body: some View {
        let c = n.films.count, full = (high * 16 / 9).rounded(), gap: CGFloat = c > 24 ? 3 : 6, whole = CGFloat(c) * (full + gap) - gap <= wide, at = n.films.firstIndex { $0.id == now.id } ?? 0
        let zone = whole ? n.films.map { _ in full + gap } : Self.share(n.films.map(\.long), wide, full), k = whole ? 1 : (wide - full - gap * CGFloat(c - 1)) / max(1, wide - zone[at]), w = zone.indices.map { whole || $0 == at ? full : zone[$0] * k }, x = w[..<at].reduce(0, +) + gap * CGFloat(at)
        func place(_ p: CGFloat) -> Seen? { guard p >= 0 else { return nil }; var e: CGFloat = 0; for (i, z) in zone.enumerated() { e += z; if p < e { return n.films[i] } }; return nil }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: gap) { ForEach(Array(n.films.enumerated()), id: \.element.id) { i, s in
                Moment(s: s, on: i == at, wide: w[i], full: full, high: high)
                    .contextMenu { Button(s.v.done ? "Play Again" : "Continue") { play(s) }; LaterMenu(v: s.v); if !s.v.done { Button("Play from the Beginning") { again(s) } }; Button(s.v.title.type == "series" ? "Go to Show" : "Go to Film") { show(s.v.title) }; Divider(); Button("Remove from History") { remove(s) } }
                    .accessibilityElement().accessibilityLabel("\(s.v.headline), \(s.v.small.isEmpty ? "" : s.v.small + ", ")\(s.v.done ? "watched" : "stopped at \(clock(s.v.at))")").accessibilityAddTraits(i == at ? [.isButton, .isSelected] : .isButton).accessibilityAction { i == at ? play(s) : take(s) }
            } }.frame(width: wide, alignment: .leading).contentShape(Rectangle())
                .onContinuousHover { if case .active(let q) = $0, let s = place(q.x) { take(s) } }.onTapGesture { q in if let s = place(q.x) { s.id == now.id ? play(s) : take(s) } }
            Text(Self.when(now)).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText()).frame(width: full, alignment: .center).offset(x: x).frame(height: 18).accessibilityHidden(true)   // the clock of the evening, under the film in hand
        }.frame(width: wide, alignment: .leading)
    }
    static func when(_ s: Seen) -> String { let a = s.began.formatted(date: .omitted, time: .shortened), b = s.v.ended.formatted(date: .omitted, time: .shortened); return a == b ? b : "\(a) – \(b)" }
}

/// The moment you left a film. The picture never changes size: unfolding only shows more of it.
struct Moment: View {
    let s: Seen, on: Bool, wide: CGFloat, full: CGFloat, high: CGFloat; @StateObject private var box = Print(); @StateObject private var art = ImageBox()
    var body: some View {
        ZStack(alignment: .bottom) {
            Color(white: 0.16)
            if let i = box.image ?? art.image { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: full, height: high).clipped() }
            Color.black.opacity(on ? 0 : 0.28)
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).frame(height: 60).offset(y: on ? 0 : 60)
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.35)); Capsule().fill(.white).frame(width: max(4, (full - 28) * (s.v.done ? 1 : s.v.share))) }.frame(width: full - 28, height: 4).padding(.bottom, 14).offset(y: on ? 0 : 30)   // how far into the film that was
        }.frame(width: max(1, wide), height: high).overlay(alignment: .topTrailing) { if on || wide > 60 { LaterSign(id: s.v.last.key, visit: s.v).shadow(color: .black.opacity(0.6), radius: 4).padding(11) } }.clipShape(RoundedRectangle(cornerRadius: min(14, max(4, wide * 0.24)), style: .continuous))
            .task(id: Diary.scene(s.v)) { await box.load(Diary.scene(s.v)); if box.image == nil { await art.load(s.v.title.background, 560, clear: false) } }
    }
}

/// A frame of a film as a picture to look at: without its black bars, and a dark one developed longer. One with nothing in it at all is none.
final class Print: ObservableObject {
    @Published private(set) var image: CGImage?; private static let done = NSCache<NSString, CGImage>(), kit = CIContext(options: [.cacheIntermediates: false])
    @MainActor func load(_ url: String?) async {
        guard let url else { image = nil; return }; if let i = Self.done.object(forKey: url as NSString) { image = i; return }
        guard let raw = await Images.shared.load(url, 560) else { image = nil; return }; let i = await Task.detached(priority: .userInitiated) { Self.develop(raw) }.value; guard !Task.isCancelled else { return }; if let i { Self.done.setObject(i, forKey: url as NSString) }; image = i
    }
    private static func develop(_ i: CGImage) -> CGImage? {
        let w = 48, h = 108; var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return i }; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let l = (0..<w * h).map { 0.3 * Double(px[$0 * 4]) + 0.59 * Double(px[$0 * 4 + 1]) + 0.11 * Double(px[$0 * 4 + 2]) }, lit = { (y: Int) in l[(y * w)..<((y + 1) * w)].max()! > 9 }
        guard let a = (0..<h).first(where: lit), let b = (0..<h).last(where: lit), b - a > h / 3 else { return nil }; let sorted = l[(a * w)..<((b + 1) * w)].sorted(), high = sorted[sorted.count * 97 / 100]; guard high > 14 else { return nil }
        let bar = min(a, h - 1 - b), y = bar > 2 ? CGFloat(bar + 1) / CGFloat(h) * CGFloat(i.height) : 0, cut = i.cropping(to: CGRect(x: 0, y: y, width: CGFloat(i.width), height: CGFloat(i.height) - 2 * y)) ?? i   // bars come in pairs
        func flat(_ i: CGImage) -> CGImage { guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return i }; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return c.makeImage() ?? i }   // as the screen wants it, so the strip moves evenly
        guard high < 120 else { return flat(cut) }; let e = CIFilter.gammaAdjust(); e.inputImage = CIImage(cgImage: cut); e.power = Float(max(0.5, log(120.0 / 255) / log(high / 255))); return flat(e.outputImage.flatMap { kit.createCGImage($0, from: $0.extent) } ?? cut)
    }
}

/// All evenings at once, as a line of lights: the longer the evening, the taller. The one you are in is bright.
struct Skyline: View {
    @ObservedObject var e: Evenings; let wide: CGFloat
    var body: some View {
        let fit = max(2, Int(wide / 9)), i = e.index, from = min(max(0, i - fit / 2), max(0, e.nights.count - fit)), l = Array(e.nights[from..<min(e.nights.count, from + fit)].enumerated()), top = max(1, l.map(\.element.long).max() ?? 1)
        HStack(alignment: .bottom, spacing: 0) { ForEach(l.reversed(), id: \.element.id) { k, n in
            Button { e.turn(to: from + k) } label: { Capsule().fill(.white.opacity(from + k == i ? 1 : 0.38)).frame(width: 4, height: 6 + 30 * sqrt(n.long / top)).frame(width: 9, height: 40, alignment: .bottom).contentShape(Rectangle()) }.buttonStyle(.plain).help("\(n.name), \(Past.words(n.long))").accessibilityLabel("\(n.name), \(Past.words(n.long))").accessibilityAddTraits(from + k == i ? .isSelected : [])
        } }.shadow(color: .black.opacity(0.4), radius: 5)
    }
}
