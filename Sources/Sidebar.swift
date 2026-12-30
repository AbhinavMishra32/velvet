import SwiftUI

/// One picture on black. To show another one the lens lets go of it, the picture changes while it is nothing but light, and then the focus comes back.
final class Focus: ObservableObject {
    struct Shot { let key: String, picture: CGImage }
    @Published private(set) var shot: Shot?
    @Published private(set) var near = false       // in focus
    private var turn: Task<Void, Never>?, want = ""
    /// Shows the first of these pictures that exists.
    @MainActor func look(_ links: [String?], px: Int, after ms: Int = 0) {
        let all = links.compactMap { $0 }.filter { !$0.isEmpty }, key = all.joined(separator: "|"); guard key != want else { return }; want = key; turn?.cancel()
        turn = Task { @MainActor in
            if ms > 0 { try? await Task.sleep(for: .milliseconds(ms)); guard !Task.isCancelled else { return } }
            guard let first = all.first else { shot = nil; near = false; return }
            if shot?.key != first {
                let began = Date(); if near { withAnimation(Motion.blur) { near = false } }
                var s: CGImage?; for l in all { s = await Images.shared.load(l, px); if s != nil { break } }; guard !Task.isCancelled, let s else { return }
                let left = 170 + Int(began.timeIntervalSinceNow * 1000); if shot != nil, left > 0 { try? await Task.sleep(for: .milliseconds(left)) }; guard !Task.isCancelled else { return }
                shot = Shot(key: first, picture: s); try? await Task.sleep(for: .milliseconds(30)); guard !Task.isCancelled else { return }
            }
            withAnimation(Motion.focus) { near = true } }
    }
}
extension Motion {
    static let blur: Animation? = calm ? nil : .timingCurve(0.4, 0, 0.7, 1, duration: 0.17)     // the lens lets go
    static let focus: Animation? = calm ? nil : .spring(response: 0.62, dampingFraction: 0.94)  // and finds its place, without hunting
}

/// Where the pointer is. Kept apart, so that only what is under it redraws.
final class Hand: ObservableObject {
    @Published var on = false
    private var wait: Task<Void, Never>?, been = false
    /// Over a film the glass is away. Resting at the edge it lives on brings it out; it goes again once the pointer has been on it and left.
    @MainActor func edge(_ p: CGPoint?, _ b: Browser) {
        func soon(_ ms: Int, _ on: Bool) { guard wait == nil else { return }; wait = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(ms)); guard !Task.isCancelled else { return }; self?.wait = nil; self?.been = false; b.glance(on) } }
        func calm() { wait?.cancel(); wait = nil }
        guard b.peek else { been = false; if let p, b.inside, b.strip ? p.x < 5 && p.y > 60 : p.y < 5 && abs(p.x - b.room.width / 2) < 330 { soon(90, true) } else { calm() }; return }
        if let p, b.strip ? p.x < Sidebar.wide + 24 : p.y < 74 { been = true; calm() } else if p == nil { soon(600, false) } else if been { soon(220, false) }
    }
}

/// The Mac's own sidebar material, sampled from the films that lie under it.
struct Smoke<S: Shape>: ViewModifier { let shape: S; var still = false; func body(content: Content) -> some View { content.glassEffect(still ? .regular : .regular.interactive(), in: shape).background { shape.fill(.black.opacity(0.5)).blur(radius: 3).clipShape(shape) }.environment(\.colorScheme, .dark) } }   // Liquid Glass for what floats: buttons and the small panel. It bends the light of the film, and the dark layer beneath keeps it from turning milky
struct Backing: NSViewRepresentable {
    final class V: NSVisualEffectView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> V { let v = V(); v.material = .sidebar; v.blendingMode = .withinWindow; v.state = .active; updateNSView(v, context: context); return v }
    func updateNSView(_ v: V, context: Context) { v.appearance = NSAppearance(named: context.environment.colorScheme == .light ? .aqua : .darkAqua) }
}

/// One surface with two shapes. On the left it is a sidebar as macOS 27 draws it: from edge to edge, in the Mac's own material, with the films running on beneath it, and in the sizes of Apple's TV app. Asked to, it rolls up and flows to the top, where Home opens into the kinds of films there are. Nothing is exchanged: every sign travels to its other place.
struct Sidebar: View {
    @ObservedObject var b: Browser; @ObservedObject var d: Diary; @ObservedObject private var mark = Hall.shared.mark; let size: CGSize
    @FocusState private var typing: Bool
    static let wide: CGFloat = 220, bar: CGFloat = 40, row: CGFloat = 32, first: CGFloat = 68
    static let places = [("Search", "magnifyingglass"), ("Home", "house"), ("Ask Velvet", "sparkles.tv"), ("Library", "square.stack"), ("History", "clock"), ("Settings", "gearshape")]
    /// Where everything stands in the bar at the top.
    struct Plan { var toggle: CGFloat = 0, search: CGFloat = 0, field: CGFloat = 0, kinds: [(x: CGFloat, w: CGFloat, name: String, row: Int)] = [], ask: CGFloat = 0, library: CGFloat = 0, history: CGFloat = 0, settings: CGFloat = 0, wide: CGFloat = 0 }
    /// The first rows of Home by name, and in the last place the one you are on.
    static func plan(_ names: [String], _ at: Int, _ room: CGFloat, typing: Bool) -> Plan {
        func short(_ s: String) -> String { s.replacingOccurrences(of: "Popular ", with: "").replacingOccurrences(of: "Because You Watched", with: "Like") }
        func make(_ count: Int, _ brief: Bool) -> Plan { let n = names.count <= count ? Array(names.indices) : Array(0..<(count - 1)) + [max(count - 1, at)]; var p = Plan(), x: CGFloat = 4; p.toggle = x; x += 38; p.search = x; x += 38; if typing { p.field = max(200, min(340, room - 420)); x += p.field + 8 }
            for r in n { let s = brief ? short(names[r]) : names[r], w = typing ? 0 : ((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width + 26).rounded(); p.kinds.append((x, w, s, r)); x += w }; p.ask = x; x += 38; p.library = x; x += 38; p.history = x; x += 38; p.settings = x; x += 38; p.wide = x + 4; return p }
        for (c, brief) in [(5, false), (5, true), (4, true), (3, true)] { let p = make(c, brief); if p.wide <= room - 190 { return p } }; return make(2, true)
    }
    private var here: Int { b.place == .settings ? 5 : b.place == .history ? 4 : b.place == .library ? 3 : b.place == .ask ? 2 : b.searching ? 0 : 1 }
    private static func spring(_ r: Double, _ d: Double, _ wait: Double = 0) -> Animation? { Motion.calm ? nil : .spring(response: r, dampingFraction: d).delay(wait) }
    var body: some View {
        let side = b.strip, here = here, kind = mark.high || b.rows.isEmpty ? 0 : mark.row + 1, p = Self.plan(b.names, kind, size.width, typing: b.searching && here == 0), w = side ? Self.wide : p.wide, h = side ? size.height : Self.bar, shape = RoundedRectangle(cornerRadius: side ? 0 : 20, style: .continuous)
        let flow = side ? Self.spring(0.5, 0.88) : Self.spring(0.48, 0.86), roll = side ? Self.spring(0.54, 0.9, 0.03) : Self.spring(0.42, 0.95), fold = Self.spring(0.2, 1), unfold = Self.spring(0.4, 0.9, 0.12)   // words fold away before anything moves far, and open again when it is nearly there
        ZStack(alignment: .topLeading) {
            Color.clear
            pill(side, here, p, kind).animation(flow, value: side)
            ForEach(0..<Self.places.count, id: \.self) { i in place(i, side, here, p, side ? unfold : fold).animation(flow, value: side) }
            ForEach(Array(p.kinds.enumerated()), id: \.offset) { _, k in   // Home opens into these
                Button { b.show(kind: k.row) } label: { Text(k.name).font(.system(size: 13, weight: here == 1 && kind == k.row ? .semibold : .regular)).foregroundStyle(here == 1 && kind == k.row ? Paper.velvet : Paper.ink.opacity(0.85)).fixedSize().frame(width: side ? 0 : k.w, height: Self.bar).clipped().contentShape(Rectangle()) }.buttonStyle(Press())
                    .animation(side ? fold : unfold, value: side).offset(x: side ? 48 : k.x, y: side ? Self.first + Self.row - Self.bar / 2 : 0).animation(flow, value: side).allowsHitTesting(!side && k.w > 0).accessibilityHidden(side || k.w == 0).accessibilityAddTraits(here == 1 && kind == k.row ? .isSelected : []) }
            Button { b.toggleStrip() } label: { Image(systemName: "sidebar.leading").font(.system(size: 15, weight: .regular)).frame(width: 38, height: 36).contentShape(Rectangle()) }.buttonStyle(Press()).help(side ? "Move to the Top (⌃⌘S)" : "Move to the Side (⌃⌘S)").accessibilityLabel(side ? "Move the sidebar to the top" : "Move the bar to the side").offset(x: side ? Self.wide - 46 : p.toggle, y: side ? 8 : 2).animation(flow, value: side)
            evening(side).animation(flow, value: side)
        }.frame(width: w, alignment: .topLeading).animation(flow, value: side).frame(height: h, alignment: .topLeading).background { ZStack { Backing(); Paper.film } }.clipShape(shape).overlay { shape.strokeBorder(Paper.edge.opacity(side ? 0 : 1), lineWidth: 0.5) }.overlay(alignment: .trailing) { Rectangle().fill(Paper.seam.opacity(side ? 1 : 0)).frame(width: 0.5) }.animation(roll, value: side)
            .offset(x: side ? b.shown ? 0 : -Self.wide - 20 : (size.width - w) / 2).animation(flow, value: side).offset(y: side ? 0 : b.shown ? 6 : -Self.bar - 30).animation(roll, value: side)
            .animation(Motion.travel, value: b.shown).animation(Motion.travel, value: b.searching).foregroundStyle(Paper.ink).allowsHitTesting(b.shown).accessibilityHidden(!b.shown)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .onChange(of: b.query) { b.queryChanged() }.onChange(of: b.searching && b.shown && b.place == .home) { _, on in Task { @MainActor in try? await Task.sleep(for: .milliseconds(60)); typing = on } }
    }
    /// The soft block behind the place you are in. It is one block, and it travels.
    private func pill(_ side: Bool, _ here: Int, _ p: Plan, _ kind: Int) -> some View {
        let k = p.kinds.first { $0.row == kind } ?? (x: 4, w: 38, name: "", row: 0), x: CGFloat = side ? 10 : here == 0 ? p.search : here == 1 ? k.x : here == 2 ? p.ask : here == 3 ? p.library : here == 4 ? p.history : p.settings, w: CGFloat = side ? Self.wide - 20 : here == 0 ? 38 + p.field : here == 1 ? k.w : 38
        return RoundedRectangle(cornerRadius: side ? 8 : 16, style: .continuous).fill(Paper.pill).frame(width: w, height: 32).offset(x: x, y: side ? Self.first + Self.row * CGFloat(here) - Self.row / 2 : 4).animation(Motion.reach, value: here).animation(Motion.reach, value: kind)
    }
    private func place(_ i: Int, _ side: Bool, _ here: Int, _ p: Plan, _ fold: Animation?) -> some View {
        let on = i == here, y = Self.first + Self.row * CGFloat(i) - Self.row / 2, x = i == 0 ? p.search : i == 1 ? (p.kinds.first?.x ?? 80) : i == 2 ? p.ask : i == 3 ? p.library : i == 4 ? p.history : p.settings, words = side || i == 0 && b.searching && here == 0
        return HStack(spacing: 0) {
            Image(systemName: Self.places[i].1).symbolVariant(on && i > 0 ? .fill : .none).font(.system(size: 15, weight: .regular)).frame(width: 38, height: 32).scaleEffect(side || i != 1 ? 1 : 0.001).contentShape(Rectangle()).onTapGesture { go(i) }.animation(fold, value: side)
            Group { if i == 0 { field(side) } else { Text(Self.places[i].0) } }.font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize(horizontal: i > 0, vertical: false).frame(width: words ? side ? 140 : p.field - 6 : 0, height: 32, alignment: .leading).clipped().animation(fold, value: side)
        }.foregroundStyle(on ? Paper.velvet : Paper.ink).contentShape(Rectangle()).onTapGesture { go(i) }.allowsHitTesting(side || i != 1).offset(x: side ? 10 : x, y: side ? y : 4)   // at the top, Home is the row of kinds
            .accessibilityElement(children: i == 0 && b.searching ? .contain : .ignore).accessibilityLabel(Self.places[i].0).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { go(i) }.accessibilityHidden(!side && i == 1).help(side ? "" : Self.places[i].0)
    }
    private func field(_ side: Bool) -> some View { TextField("Search", text: $b.query, prompt: Text("Search").foregroundStyle(b.searching ? Paper.soft : Paper.ink)).textFieldStyle(.plain).focused($typing).onSubmit { b.consult(); Task { @MainActor in typing = true } }.disabled(!b.searching).allowsHitTesting(b.searching) }
    private func go(_ i: Int) { switch i { case 0: if !b.searching || b.open != nil || b.place != .home { b.toggleSearch() }; case 1: b.home(); case 2: b.ask(); case 3: b.turn(to: .library); case 4: b.turn(to: .history); default: b.turn(to: .settings) } }
    /// One film at the foot, with room around it.
    private func evening(_ side: Bool) -> some View { let y = size.height - Tonight.high - 18, fits = y > Self.first + Self.row * CGFloat(Self.places.count) + 24
        return Group { if fits { Tonight(b: b, d: d) } }.frame(width: Self.wide, height: Tonight.high, alignment: .top).opacity(side ? 1 : 0).offset(y: fits ? y : 0).allowsHitTesting(side && fits).accessibilityHidden(!side) }
}

/// One film for right now, and when it would be over: the question everybody asks before they begin. What is ready goes first, then what you put aside, and late in the evening something that still fits.
struct Tonight: View {
    @ObservedObject var b: Browser; @ObservedObject var d: Diary; @ObservedObject private var later = Later.shared; @ObservedObject private var library = Library.shared; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
    static let high: CGFloat = 196
    private struct Pick { let title: Title, end: Date, long: String, id: String }
    private func pick(_ now: Date) -> Pick? {
        func made(_ t: Title, _ m: Int, _ id: String) -> Pick { Pick(title: t, end: now.addingTimeInterval(Double(m) * 60), long: Page.long("\(m) min"), id: id) }
        for j in later.jobs where j.step == .ready { if let e = j.ends(now) { return made(j.title, Int(e.timeIntervalSince(now) / 60), j.id) } }
        let c = Calendar.current, seen = Set(d.visits.map(\.title.id)), day = c.ordinality(of: .day, in: .era, for: now.addingTimeInterval(-5 * 3600)) ?? 0, bed = c.nextDate(after: now.addingTimeInterval(-3600), matching: DateComponents(hour: 0, minute: 45), matchingPolicy: .nextTime) ?? now   // the day turns at five in the morning, as evenings do
        for l in [library.titles, b.rows.flatMap(\.titles)] { let l = l.filter { $0.type == "movie" && $0.minutes > 40 && !seen.contains($0.id) && $0.background != nil }; guard !l.isEmpty else { continue }; let k = day % l.count, turned = Array(l[k...] + l[..<k])
            if let t = turned.first(where: { now.addingTimeInterval(Double($0.minutes) * 60) < bed }) ?? turned.min(by: { $0.minutes < $1.minutes }) { return made(t, t.minutes, t.id) } }
        return nil }
    var body: some View { TimelineView(.everyMinute) { c in if let p = pick(c.date) { card(p) } } }
    private func card(_ p: Pick) -> some View { let shape = RoundedRectangle(cornerRadius: 12, style: .continuous), time = p.end.formatted(date: .omitted, time: .shortened).components(separatedBy: CharacterSet(charactersIn: " \u{202F}\u{00A0}"))
        return Button { b.call(p.title) } label: { VStack(alignment: .leading, spacing: 9) {
            Text("If You Start Now").font(.system(size: 11, weight: .semibold)).foregroundStyle(Paper.soft)
            Paper.empty.frame(width: Sidebar.wide - 32, height: 112).overlay { if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill().scaleEffect(hand.on && !Motion.calm ? 1.04 : 1).transition(.opacity) } }.clipShape(shape).overlay { shape.strokeBorder(Paper.edge, lineWidth: 0.5) }
                .overlay(alignment: .topTrailing) { LaterSign(id: p.id).shadow(color: .black.opacity(0.5), radius: 4).padding(9) }
            HStack(spacing: 10) { HStack(alignment: .firstTextBaseline, spacing: 2) { Text(time[0]).font(.system(size: 26, weight: .bold)).tracking(-0.6); if time.count > 1 { Text(time[1].uppercased()).font(.system(size: 11, weight: .semibold)) } }.monospacedDigit().contentTransition(.numericText()).fixedSize()
                VStack(alignment: .leading, spacing: 1) { Text(p.title.name).font(.system(size: 12, weight: .medium)); Text(p.long).font(.system(size: 12)).foregroundStyle(Paper.soft) }.lineLimit(1) }.frame(height: 34)
        }.frame(width: Sidebar.wide - 32, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.98)).onHover { h in withAnimation(Motion.reach) { hand.on = h } }
            .accessibilityLabel("\(p.title.name). If you start now, it ends at \(p.end.formatted(date: .omitted, time: .shortened))").task(id: p.title.id) { await box.load(p.title.background, 440, clear: true) } }
}

/// Back, beside the window's own buttons, and a little shade so that everything up there can be read on bright pictures.
/// Keeps the buttons at the top readable over a picture. Over a light page there is nothing to keep dark.
private struct Top: View {
    @ObservedObject private var r = Ride.shared; @ObservedObject private var day = Day.shared; let on: Bool
    var body: some View { let up = !on || day.light && r.y > Preview.shared.room.height - 60; LinearGradient(colors: [.black.opacity(0.42), .black.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom).frame(height: 96).offset(y: up ? -110 : 0).animation(Motion.travel, value: up).allowsHitTesting(false) }
}
struct Head: View {
    @ObservedObject var b: Browser; let gone: Bool; @ObservedObject private var day = Day.shared; @ObservedObject private var p = Preview.shared; @ObservedObject private var booth = Booth.shared
    var body: some View {
        let gone = gone || p.wide && !booth.up, film = b.inside, side = b.strip && b.shown, back = film, x: CGFloat = side && !b.peek ? Sidebar.wide + 8 : b.full ? 12 : 88
        ZStack(alignment: .topLeading) {
            Top(on: film || !side && !day.light)
            Button { if p.wide { p.watch(false) } else { b.back() } } label: { Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Back (Esc)").offset(x: x, y: back ? 8 : -50).allowsHitTesting(back).accessibilityHidden(!back).accessibilityLabel("Back")
        }.foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .topLeading).offset(y: gone ? -120 : 0).animation(Motion.travel, value: side).animation(Motion.travel, value: back).animation(Motion.travel, value: gone)
    }
}
