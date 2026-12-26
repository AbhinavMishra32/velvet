import SwiftUI

/// One continuous scene. Nothing fades: the camera travels over the wall and into films, and panels grow out of their buttons.
struct Canvas: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; let playFile: (Title) -> Void, play: (Version, Title, Bool) -> Void
    var body: some View {
        GeometryReader { g in
            let s = g.size, open = b.open != nil
            ZStack(alignment: .topLeading) {
                Color(white: 0.04)
                Group { if b.mode == "stars" { Constellation(b: b, lift: f.quality ? 206 : 142, size: s) } else { Wall(b: b, lift: f.quality ? 206 : 142, size: s) } }.offset(y: b.arrived ? (b.searching ? -s.height - 40 : 0) : s.height).allowsHitTesting(!b.searching)
                SearchResults(b: b).frame(width: s.width, height: s.height).background(Color(white: 0.04)).offset(y: b.searching ? 0 : s.height + 20).allowsHitTesting(b.searching && !open)
                if let t = b.guest { Film(tile: b.tiles[t.id], title: t, size: s, open: true, small: false, lift: f.quality ? 206 : 142, depth: 0).offset(y: open && b.searching ? 0 : s.height + 40).allowsHitTesting(open) }
                HStack(alignment: .bottom, spacing: 12) {
                    Button { if f.sources.isEmpty { f.show(.sources) } else if let v = f.best, let t = b.open { f.toggleQuality(false); play(v, t, true) } } label: { Label(f.sources.isEmpty ? "Add an Add-on" : "Play", systemImage: f.sources.isEmpty ? "plus" : "play.fill").font(.headline).padding(.horizontal, 26).frame(height: 46).foregroundStyle(.black).background(.white, in: Capsule()) }.buttonStyle(Press()).disabled(!f.sources.isEmpty && f.best == nil)
                    if let e = f.episode { Menu { ForEach(Array(Set(f.episodes.compactMap(\.season))).sorted(), id: \.self) { n in Menu(n == 0 ? "Specials" : "Season \(n)") { ForEach(f.episodes.filter { $0.season == n }) { x in Button("\(x.index). \(x.label)") { f.pick(x) } } } } } label: { Text("S\(e.season ?? 0)  E\(e.index)").font(.headline).padding(.horizontal, 18).frame(height: 46) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().glassEffect(.clear.interactive(), in: Capsule()) }
                    ZStack(alignment: .bottomLeading) {
                        if !f.sources.isEmpty, f.choices.isEmpty { Text(f.searching ? "Finding the best version…" : "No playable version found").font(.callout.weight(.medium)).opacity(0.8).frame(height: 46) }
                        Bubbles(f: f, width: min(222, max(180, (s.width - 330) / 3))) { v in if let t = b.open { play(v, t, true) } }
                    }
                }
                    .padding(.leading, 48).padding(.bottom, 64).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).offset(y: open ? 0 : 170).allowsHitTesting(open)
                if f.panel != .none { Color.clear.contentShape(Rectangle()).onTapGesture { f.show(.none) } }   // click anywhere else to close
                let at = min(48 + 118 + CGFloat(f.choices.count) * (min(222, max(180, (s.width - 330) / 3)) + 12), s.width - 90), tall = min(600, s.height - 200), left = min(at - 30, s.width - 484)
                Popout(open: f.panel == .versions, anchor: UnitPoint(x: (at + 23 - left) / 460, y: 1)) { AllVersions(f: f, openFile: { f.show(.none); if let t = b.open { playFile(t) } }) { v in f.show(.none); if let t = b.open { play(v, t, false) } } }
                    .frame(width: 460, height: tall).offset(x: left, y: s.height - 76 - tall)
                if let p = b.problem { VStack(spacing: 12) { Text(p); Button("Try Again") { Task { await b.start() } } }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.clipped().animation(Motion.travel, value: f.quality).onAppear { b.size = s }.onChange(of: s) { _, n in b.size = n }
        }.foregroundStyle(.white).task { if b.rows.isEmpty { await b.start() } }.onChange(of: b.open) { _, t in f.opened(t) }
    }
}

/// Every film is a window-shaped picture. One number, the zoom, takes the camera from the whole wall to inside a single film.
struct Wall: View {
    @ObservedObject var b: Browser; let lift: CGFloat, size: CGSize; @GestureState private var held: CGFloat? = nil
    struct Spot: Identifiable { let id: String, r: Int, c: Int, title: Title }
    var body: some View {
        let open = b.open != nil && !b.searching, z = open ? 1 : b.zoom, w = size.width * z, h = size.height * z, gx = 22 * min(1, z * 1.6), gy: CGFloat = z < 0.4 ? 46 : 66
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(spots(z)) { p in let at = b.cols[b.kind(p.r)], on = p.r == b.row && p.c == at, x = size.width / 2 + CGFloat(p.c - at) * (w + gx) + (p.r == b.row ? b.pan.width : 0), y = size.height / 2 + CGFloat(p.r - b.row) * (h + gy) + b.pan.height
                Film(tile: b.tiles[p.title.id], title: p.title, size: CGSize(width: w, height: h), open: open && on, small: z < 0.4, quiet: p.r != b.row && z >= 0.4, lift: lift, depth: (x - size.width / 2) / size.width)
                    .clipShape(RoundedRectangle(cornerRadius: open ? 0 : z < 0.4 ? 14 : 24, style: .continuous)).onTapGesture { b.tap(p.r, p.c) }.position(x: x, y: y).zIndex(on ? 1 : 0).transition(.identity)
                    .accessibilityElement().accessibilityLabel(p.title.name).accessibilityAddTraits(.isButton)
            }
            ForEach(b.rows.isEmpty ? [] : Array((b.row - (z < 0.4 ? 3 : 1))...(b.row + (z < 0.4 ? 3 : 1))), id: \.self) { r in
                Text(b.rows[b.kind(r)].id).font(.system(size: z < 0.4 ? 15 : 20, weight: .semibold)).frame(width: 300, alignment: .leading).position(x: (size.width - w) / 2 + 154, y: size.height / 2 + CGFloat(r - b.row) * (h + gy) + b.pan.height - h / 2 - (z < 0.4 ? 18 : 24)).transition(.identity) }
        }.contentShape(Rectangle()).gesture(MagnifyGesture().updating($held) { v, st, _ in let from = st ?? b.zoom; st = from; Task { @MainActor in b.pinch(v.magnification, from: from) } }.onEnded { _ in b.pinched() }).allowsHitTesting(!open)
    }
    /// Films in view, plus a margin so arrivals always start out of sight.
    func spots(_ z: CGFloat) -> [Spot] {
        let wide = Int((0.5 / z).rounded(.up)) + 2, tall = z < 0.4 ? 3 : 1
        guard !b.rows.isEmpty else { return [] }
        return ((b.row - tall)...(b.row + tall)).flatMap { r in let at = b.cols[b.kind(r)]; return ((at - wide)...(at + wide)).map { Spot(id: "\(r)/\($0)", r: r, c: $0, title: b.film(r, $0)) } }
    }
}

/// The film you're on floats in the middle. Its closest relatives float around it, and everything rearranges around whichever one you follow.
struct Constellation: View {
    @ObservedObject var b: Browser; let lift: CGFloat, size: CGSize; @GestureState private var held: CGFloat? = nil
    func place(_ s: Star, _ inside: Bool) -> (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) {
        let push = inside ? 2.6 : max(1, b.zoom / Browser.near)   // flying in sends the others past the camera
        if s.seat < 0 { let w = size.width * 0.41 * (inside ? 1 : push); return inside ? (size.width / 2, size.height / 2, size.width, size.height) : (size.width / 2 + b.pan.width, size.height * 0.485 + b.pan.height, w, w * 9 / 16) }
        let p = Browser.seats[s.seat], away = push * (s.out ? 2.3 : 1), w = size.width * p.w * (inside ? 1.9 : push), near = 0.55 + p.w * 2.2   // nearer films move further than distant ones
        return (size.width * (0.5 + (p.x - 0.5) * away) + b.pan.width * near, size.height * (0.485 + (p.y - 0.485) * away) + b.pan.height * near, w, w * 9 / 16)
    }
    var body: some View {
        let inside = b.open != nil && !b.searching
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(b.stars) { s in let p = place(s, inside)   // each picture throws its own light on the dark around it
                if let i = b.tiles[s.id]?.art { Image(decorative: i, scale: 1).resizable().interpolation(.low).frame(width: 64, height: 36).blur(radius: 7).frame(width: 96, height: 60).drawingGroup().scaleEffect(x: p.w * 1.75 / 96, y: p.h * 2.1 / 60).frame(width: 1, height: 1).opacity(0.5).position(x: p.x, y: p.y).allowsHitTesting(false).transition(.identity) } }
            ForEach(b.stars) { s in let p = place(s, inside), mid = s.seat < 0
                Film(tile: b.tiles[s.id], title: s.title, size: CGSize(width: p.w, height: p.h), open: inside && mid, small: !mid, lift: lift, depth: 0)
                    .clipShape(RoundedRectangle(cornerRadius: inside && mid ? 0 : mid ? 22 : 8 + p.w * 0.03, style: .continuous)).onTapGesture { if mid { b.enter() } else { b.gather(s.title) } }
                    .position(x: p.x, y: p.y).zIndex(mid ? 2 : Double(p.w / size.width)).transition(.identity).accessibilityElement().accessibilityLabel(s.title.name).accessibilityAddTraits(.isButton)
            }
        }.contentShape(Rectangle()).gesture(MagnifyGesture().updating($held) { v, st, _ in let from = st ?? b.zoom; st = from; Task { @MainActor in b.pinch(v.magnification, from: from) } }.onEnded { _ in b.pinched() }).allowsHitTesting(!inside)
    }
}

struct Film: View {
    let tile: Tile?, title: Title, size: CGSize, open: Bool, small: Bool; var quiet = false; let lift: CGFloat, depth: CGFloat
    var body: some View {
        let t = tile?.title ?? title
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.1)
            if let i = tile?.art { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: size.width * 1.08, height: size.height * 1.02).offset(x: -depth * size.width * 0.07).frame(width: size.width, height: size.height).clipped() }   // the picture lags a little behind its frame, for depth
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.38), location: 0.62), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Group { if let l = tile?.logo { Image(decorative: l, scale: 2).renderingMode(tile?.dark == true ? .template : .original).resizable().scaledToFit() } else { Text(t.name).font(.system(size: small ? 20 : 40, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5) } }
                    .frame(width: small ? size.width * 0.5 : min(size.width * 0.36, 380), height: small ? min(44, size.height * 0.36) : open ? 120 : 96, alignment: .bottomLeading)
                VStack(alignment: .leading, spacing: 10) {
                    Text(t.facts).font(.callout.weight(.medium)).lineLimit(1)
                    Text(t.description ?? "").font(.system(size: 15)).lineSpacing(3).lineLimit(3).frame(width: 520, alignment: .leading)   // fixed, so lines never re-wrap while the film grows
                       .fixedSize(horizontal: false, vertical: true).frame(height: open ? nil : 0, alignment: .top).clipped()
                }.frame(height: small ? 0 : nil, alignment: .top).clipped()
            }.frame(maxWidth: .infinity, alignment: .leading).shadow(color: .black.opacity(0.5), radius: 12).padding(.leading, open ? 48 : small ? 18 : 32).padding(.bottom, open ? lift : small ? 8 : 18).offset(y: quiet ? 220 : 0)   // rows above and below show only their pictures
        }.frame(width: size.width, height: size.height).clipped().contentShape(Rectangle())
    }
}

struct PosterArt: View {
    let title: Title; @StateObject private var box = ImageBox()
    var body: some View {
        GeometryReader { g in ZStack { Color(white: 0.16)
            if let i = box.image ?? Images.shared.ready(title.poster ?? "", 640) { Image(decorative: i, scale: 2).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped() } else { Text(title.name).font(.callout.weight(.medium)).multilineTextAlignment(.center).padding(10) } } }
            .task(id: title.poster) { await box.load(title.poster, 640, clear: true) }
    }
}
struct SearchResults: View {
    @ObservedObject var b: Browser
    var body: some View {
        ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 22)], spacing: 26) { ForEach(b.results) { t in
            Button { b.enter(found: t) } label: { PosterArt(title: t).aspectRatio(2 / 3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }.buttonStyle(Press()).accessibilityLabel(t.name).transition(.offset(y: 900)) } }.padding(.horizontal, 48).padding(.top, 92).padding(.bottom, 40) }.scrollIndicators(.never)
    }
}

/// Drops of glass at the top. They split, stretch and flow together as you move, and a lens slides to where you are on the wall.
struct Dock: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; @ObservedObject var player: PlayerModel; @FocusState private var typing: Bool; @Namespace private var glass; @Namespace private var lens
    static let kinds = [("Popular Films", "Films"), ("Popular Series", "Series"), ("Top Rated Films", "Top Films"), ("Top Rated Series", "Top Series")]
    var body: some View {
        let film = player.visible && player.onStage, back = b.open != nil || b.searching || b.zoom < 0.4, wall = b.open == nil && !b.searching
        GeometryReader { g in
            ZStack(alignment: .top) {
                Popout(open: f.panel == .sources, anchor: UnitPoint(x: 0.5, y: 0)) { AddOns(f: f) }.frame(width: 400, height: min(440, 124 + CGFloat(max(1, f.sources.count)) * 53 + (f.note.isEmpty ? 0 : 40))).padding(.top, 66)
                Popout(open: f.panel == .settings, anchor: UnitPoint(x: 0.5, y: 0)) { Settings(b: b) }.frame(width: 440, height: 304).padding(.top, 66)
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 10) {
                        if back { drop("chevron.left", "Back (Esc)") { b.back() }.glassEffectID("back", in: glass) }
                        HStack(spacing: 0) { Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44)
                            TextField("Search", text: $b.query, prompt: Text("Films and series").foregroundStyle(.white.opacity(0.7))).textFieldStyle(.plain).font(.system(size: 15, weight: .medium)).frame(width: 260).focused($typing).disabled(!b.searching).allowsHitTesting(b.searching)
                                .onChange(of: b.query) { b.queryChanged() }.onChange(of: b.searching) { _, on in Task { @MainActor in try? await Task.sleep(for: .milliseconds(60)); typing = on } }
                        }.frame(width: b.searching && b.open == nil ? 320 : 44, height: 44, alignment: .leading).clipShape(Capsule()).contentShape(Capsule()).onTapGesture { if !b.searching || b.open != nil { b.toggleSearch() } }.glassEffect(.clear.interactive(), in: Capsule()).glassEffectID("search", in: glass).help("Search (Command K)")
                        if wall { HStack(spacing: 0) { ForEach(Self.kinds, id: \.0) { id, name in let on = !b.rows.isEmpty && b.rows[b.kind(b.row)].id == id
                            Button { b.visit(id) } label: { Text(name).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 16).frame(height: 36).background { if on { Capsule().fill(.white.opacity(0.24)).matchedGeometryEffect(id: "lens", in: lens) } }.contentShape(Capsule()) }.buttonStyle(.plain) } }.padding(4).shadow(color: .black.opacity(0.35), radius: 4).glassEffect(.clear, in: Capsule()).glassEffectID("kinds", in: glass) }
                        drop("puzzlepiece.extension", "Add-ons") { f.show(f.panel == .sources ? .none : .sources) }.glassEffectID("addons", in: glass)
                        drop("gearshape", "Settings") { f.show(f.panel == .settings ? .none : .settings) }.glassEffectID("settings", in: glass)
                    }
                }.padding(.top, 8)
            }.frame(maxWidth: .infinity, alignment: .top).offset(y: film || !b.arrived ? -560 : 0)
        }.foregroundStyle(.white).animation(Motion.travel, value: film).animation(Motion.travel, value: back).allowsHitTesting(!film)
    }
    func drop(_ icon: String, _ help: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).shadow(color: .black.opacity(0.35), radius: 4).frame(width: 44, height: 44).contentShape(Circle()) }.buttonStyle(Press()).glassEffect(.clear.interactive(), in: Circle()).help(help) }
}

struct Settings: View {
    @ObservedObject var b: Browser
    @AppStorage("glass") private var glass = "clear"; @AppStorage("picture") private var picture = "best"; @AppStorage("memory") private var memory = 256
    var body: some View {
        Form {
            Picker("Home", selection: Binding(get: { b.mode }, set: { b.choose($0) })) { Text("Constellation").tag("stars"); Text("Wall").tag("wall") }
            Picker("Picture", selection: $picture) { Text("Best available").tag("best"); Text("Up to 1080p").tag("1080") }
            Picker("Memory for streaming", selection: $memory) { Text("128 MB").tag(128); Text("256 MB").tag(256); Text("512 MB").tag(512) }
            Picker("Glass", selection: $glass) { Text("Clear").tag("clear"); Text("Same as macOS").tag("system") }
            Text("Films stream through memory and are never saved to disk. Glass changes the next time you open the app.").font(.callout).foregroundStyle(.secondary)
        }.formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true)
    }
}

struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.96 : 1).animation(Motion.small, value: c.isPressed) } }
