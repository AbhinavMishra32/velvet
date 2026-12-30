import SwiftUI
import AVFoundation

/// Everything a film's page knows.
@MainActor final class Film: ObservableObject {
    @Published var title: Title; @Published private(set) var facts = Facts(); @Published private(set) var reels: [Short] = []; @Published private(set) var near: [Title] = []; private var begun = false
    init(_ t: Title) { title = t }
    func load() async {
        guard !begun else { return }; begun = true; let t = title
        async let d = Catalog.details(t); async let f = Facts.of(t); async let r = Shorts.of(t)
        let full = await d; withAnimation(Motion.travel) { title = full }; let known = await f; withAnimation(Motion.travel) { facts = known }; let l = await r; withAnimation(Motion.travel) { reels = l }
        guard t.type != "series" else { return }; let n = await Alike.of(full, among: Array(Shelves.pool.values), leaving: []); withAnimation(Motion.travel) { near = Array(n.prefix(14)) }
    }
}

struct TitleView: View {
    @StateObject private var film: Film; @StateObject private var trailer = Trailer(); @StateObject private var guide = Shown()
    @EnvironmentObject private var finder: Finder; @EnvironmentObject private var theatre: Theatre; @ObservedObject private var diary = Diary.shared; @ObservedObject private var later = Later.shared
    @Environment(\.horizontalSizeClass) private var width; @AppStorage("autoTrailers") private var auto = true
    @Own private var room = CGSize(width: 393, height: 852); @Own private var whole = false; @Own private var choosing = false; @Own private var setup = false; @Own private var sunk = false; @Own private var offer: [Finder.Pick] = []; @Own private var asking = false; @Own private var onward = false; @Own private var laying = false; @Own private var way = 0.0; @Own private var taken: String?; @Own private var button = CGRect(x: 65, y: 34, width: 220, height: 50); @Own private var tallness = 190.0; @Own private var loads = false
    final class Shown: ObservableObject { @Published var past = false }
    private let straight: Bool; @Own private var went = false
    init(title: Title, play: Bool = false) { _film = StateObject(wrappedValue: Film(title)); straight = play }
    private var wide: Bool { width == .regular }; private var t: Title { film.title }
    private var rest: Visit? { diary.rest(finder.episode?.id ?? (t.type == "series" ? nil : t.id)) }
    var body: some View { GeometryReader { g in let z = CGSize(width: g.size.width, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom); page(z).onChange(of: z, initial: true) { _, z in room = z } } }
    private func page(_ room: CGSize) -> some View {
        let h = room.height * (wide ? 0.84 : 0.9), side = Look.side(wide), lift = wide ? 0 : room.height * 0.1   // the words stand higher than the picture ends, so the next heading is seen above the tabs
        return ScrollView { ScrollViewReader { r in
            VStack(alignment: .leading, spacing: 36) {
                ZStack(alignment: wide ? .bottomLeading : .bottom) {
                    ZStack {
                        Melt(url: t.art, size: CGSize(width: room.width, height: h), player: theatre.carry.map { $0.shown ? $0.player : nil } ?? (trailer.shown ? trailer.player : nil), on: theatre.show == nil && !guide.past).recedes()
                        ZStack { Deep(url: t.art, live: !trailer.shown && theatre.show == nil && !guide.past); if let c = theatre.carry, c.shown { Reeled(trailer: c, here: theatre.show == nil).scaleEffect(c.cut) } else if trailer.shown { Reeled(trailer: trailer, here: theatre.show == nil).scaleEffect(trailer.cut).transition(.opacity) } }.frame(width: room.width, height: h).clipped()
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { theatre.place = $0.minY > -160 ? $0 : nil }
                            .modifier(Rests(way: past)).overlay { Melt.soften(h, theatre.show == nil) }.mask { Melt.sharp(h) }
                            .overlay { LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.22)) }
                            .overlay { if !offer.isEmpty { LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .black.opacity(0.62), location: 0.42), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom).comes(max(way, taken == nil ? 0 : 1), 0, 1).contentShape(Rectangle()).onTapGesture { shut() } } }
                            .recedes()
                    }.frame(width: room.width, height: h)
                    Group { if wide { broad(room) } else { tall(room) } }.opacity(sunk ? 0 : 1).padding(.horizontal, side).padding(.bottom, wide ? 30 : 16 + lift)
                }.frame(width: room.width, height: h).padding(.bottom, -lift).id("top")
                if t.type == "series" { Seasonal(finder: finder, wide: wide, room: room) { e in finder.pick(e); play() }.arrives(4) }
                if !trailers.isEmpty { clips("Trailers", trailers).rises() }
                if !bonus.isEmpty { clips("Bonus Content", bonus).rises() }
                if film.near.count > 3 { RowView(row: Row(id: "Related", titles: film.near), wide: wide, room: room).rises() }
                if !film.facts.people.isEmpty { people.rises() }
                about.padding(.horizontal, side)
            }.padding(.bottom, 50).frame(width: room.width, alignment: .leading).onChange(of: offer.isEmpty) { _, none in if !none { withAnimation(.smooth(duration: 0.45)) { r.scrollTo("top", anchor: .top) } } }
        } }
        .scrollIndicators(.hidden).scrollEdgeEffectHidden(!guide.past, for: .top).defaultScrollAnchor(.top, for: .initialOffset).ignoresSafeArea(edges: .top).background(.black).overlay(alignment: .topTrailing) { FrameName(aim: trailer.aim).padding(.trailing, 24).padding(.top, 4) }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 300 } action: { _, past in guide.past = past; trailer.hold(past && theatre.show == nil) }
        .navigationBarTitleDisplayMode(.inline).navigationTitle(guide.past ? t.name : "").toolbarBackgroundVisibility(guide.past ? .automatic : .hidden, for: .navigationBar)
        .toolbar { ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Choose a Version", systemImage: "slider.horizontal.3") { choosing = true }.disabled(finder.best == nil)
                if t.id.hasPrefix("tt"), let u = URL(string: "https://www.imdb.com/title/\(t.id.prefix { $0 != ":" })/") { ShareLink(item: u, subject: Text(t.name)) } }
            if trailer.shown { ToolbarSpacer(.fixed, placement: .topBarTrailing); ToolbarItemGroup(placement: .topBarTrailing) { if Bench.phone { FrameSwitch(aim: trailer.aim, bar: true) }; Button(trailer.loud ? "Mute Trailer" : "Unmute Trailer", systemImage: trailer.loud ? "speaker.wave.2.fill" : "speaker.slash.fill") { trailer.hear(!trailer.loud) } } } }
        .task { finder.opened(film.title); if straight, !went { went = true; play() }; Warm.shared.want(film.title, page: true, finder); if Bench.e["SOON"] != nil { Soon.way = play; Soon.turn = { loads = true }; Soon.taking = { if let p = offer.last { take(p) } } }; async let x: Void = test(); await film.load(); await x }
        .task(id: film.reels.first?.id) { await run() }
        .toolbarVisibility(sunk ? .hidden : .visible, for: .navigationBar).background { Steady(bar: !sunk).frame(width: 0, height: 0).accessibilityHidden(true) }
        .onChange(of: theatre.show == nil) { _, free in if free { offer = []; way = 0; taken = nil; withAnimation(.easeOut(duration: 0.45)) { sunk = false }; Images.shared.slim(false); theatre.carry?.close(); theatre.carry = nil; theatre.trailer = trailer; if trailer.shown { trailer.back(); trailer.aim.rest(false); trailer.hold(guide.past) } else { Task { await run() } } } else { Images.shared.slim(true) } }.onAppear { theatre.trailer = straight ? theatre.carry ?? trailer : trailer }.onDisappear { if theatre.show == nil { theatre.carry?.close(); theatre.carry = nil; trailer.close(); Warm.shared.want(nil, page: true, finder) } }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.8), trigger: offer.isEmpty) { _, none in !none }.sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: taken) { _, n in n != nil }
        .sheet(isPresented: $choosing, onDismiss: { onward = false; laying = false }) { VersionsView(finder: finder) { v in let on = onward; choosing = false; finder.choose(v); if laying { lay(v); shut() }; if on { Task { try? await Task.sleep(for: .milliseconds(420)); start(v) } } } }
        .onChange(of: finder.episode?.id ?? t.id, initial: true) { _, i in later.page = i }.onChange(of: finder.chosen?.id, initial: true) { _, _ in later.pick = finder.chosen }.onAppear { later.page = finder.spot ?? t.id; later.pick = finder.chosen }.onDisappear { if later.page == finder.spot ?? t.id { later.page = nil } }.onChange(of: finder.episode?.id) { _, _ in if !offer.isEmpty { shut() } }
        .alert("Add an Add-on First", isPresented: $setup) { Button("OK") {} } message: { Text("Velvet finds films through add-ons. Paste the link of one in Settings.") }
    }
    /// The trailer goes on behind the lens until the film is there. Then it lets go of everything.
    private func run() async { guard auto, !Motion.calm, theatre.show == nil, let r = film.reels.first else { return }; try? await Task.sleep(for: .seconds(1.2)); if !Task.isCancelled, theatre.show == nil { await trailer.open(r.url); if theatre.show != nil { if !trailer.given { trailer.close() } } else if guide.past { trailer.hold(true) } } }
    private func test() async { if let n = Bench.e["ASK"] { for _ in 0..<100 where finder.best == nil { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(2)); if n > "2" { while !Bench.go { try? await Task.sleep(for: .milliseconds(20)) } }; play(); if n == "3" { try? await Task.sleep(for: .milliseconds(1500)); shut() }; if n == "4" { try? await Task.sleep(for: .milliseconds(1300)); if let p = offer.last { take(p) } }; return }; if Bench.e["VERSIONS"] != nil { for _ in 0..<60 where finder.best == nil { try? await Task.sleep(for: .milliseconds(100)) }; choosing = finder.best != nil }; if Bench.e["REAL"] != nil { if Bench.e["TRAIL"] != nil { for _ in 0..<120 where !trailer.shown { try? await Task.sleep(for: .milliseconds(100)) }; print("trailer shown", trailer.shown, film.reels.count); if let i = trailer.player.currentItem { let a = (try? await i.asset.loadTracks(withMediaType: .audio))?.count ?? -1; print("EARS kind", (i.asset as? AVURLAsset)?.url.pathExtension ?? "?", "asset tracks", a, "playing", i.tracks.compactMap { $0.assetTrack?.mediaType.rawValue }, "mix", i.audioMix != nil) }; if let k = Bench.e["EAR"] { trailer.hear(true); if k != "old" { Task { try? await Task.sleep(for: .seconds(3)); Swell.shared.warm() } }; try? await Task.sleep(for: .seconds(5)); let j = Date(); Task { for _ in 0..<130 { print(String(format: "EAR %.1f trailer %.2f lens %.3f", -j.timeIntervalSinceNow, trailer.shown ? trailer.player.volume / 0.004 * (trailer.player.isMuted ? 0 : 1) : 0, Swell.shared.level)); try? await Task.sleep(for: .milliseconds(150)) }; exit(0) } } }; for _ in 0..<150 where finder.versions.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1)); let k = Int(Bench.e["REAL"] ?? "") ?? 0, v = finder.versions; print("versions", v.count, v.prefix(8).map { "\($0.labels) \($0.infoHash == nil ? "link" : "torrent")" }); if v.indices.contains(k) { theatre.play(v[k], film.title, finder.episode) } } }
    /// Going on where one stopped starts at once, and so does a series whose kind of copy is known. Otherwise Play asks how, once.
    private func play() { if trailer.loud { Swell.shared.warm() }; guard !finder.sources.isEmpty else { setup = true; return }; if finder.chosen == nil, offer.isEmpty, let j = later.job(finder.spot), j.step != .failed { return on(j) }; guard let v = finder.best else { finder.eager = true; return }
        if rest != nil || finder.chosen != nil || t.type == "series" && finder.last != nil { return start(v) }; guard !asking, offer.isEmpty else { return }; asking = true; let e = finder.episode?.id
        Task { for _ in 0..<4 where finder.searching { try? await Task.sleep(for: .milliseconds(100)) }; asking = false; guard finder.episode?.id == e, theatre.show == nil, let v = finder.best else { return }   // the other add-ons get a moment, so nothing moves under the finger afterwards
            let l = Array(finder.answers.prefix(3)); if l.count < 2 { start(v) } else { loads = false; taken = nil; way = 0; offer = l; try? await Task.sleep(for: .milliseconds(16)); withAnimation(Offer.part) { way = 1 } } } }
    /// Not now: what was watched last goes on loading by itself, otherwise the same question as Play, only that the film stays away.
    private func fetch() { guard !finder.sources.isEmpty else { setup = true; return }; if finder.chosen == nil, let r = rest, let h = r.last.hash, !finder.dead.contains(h) { return Later.shared.add(r) }; guard let v = finder.best, !asking, offer.isEmpty else { return }
        let l = Array(finder.answers.prefix(3)); if l.count < 2 || finder.chosen != nil || t.type == "series" && finder.last != nil { return lay(v) }; loads = true; taken = nil; way = 0; offer = l; Task { try? await Task.sleep(for: .milliseconds(16)); withAnimation(Offer.part) { way = 1 } } }
    private func lay(_ v: Version) { let id = finder.episode?.id ?? t.id; Later.shared.add(v, t, finder.episode, at: diary.place(id) ?? 0) }
    private func start(_ v: Version) { withAnimation(.easeOut(duration: 0.2)) { sunk = true }; let e = finder.episode; Task { try? await Task.sleep(for: .milliseconds(170)); theatre.play(v, t, e, soft: taken != nil) } }   // what was here before stays away until the film is over
    private func on(_ j: Job) { withAnimation(.easeOut(duration: 0.2)) { sunk = true }; Task { try? await Task.sleep(for: .milliseconds(170)); theatre.goOn(j.visit) } }
    private var job: Job? { later.waiting(finder.spot ?? t.id, rest, finder.chosen) }
    private func shut() { guard !offer.isEmpty, taken == nil else { return }; withAnimation(Offer.join) { way = 0 } completion: { if way == 0, taken == nil { offer = [] } } }
    /// All of it flows back into the button, and while it does the film takes over.
    private func take(_ p: Finder.Pick) { guard taken == nil else { return }; if loads { finder.choose(p.v); lay(p.v); return shut() }; taken = p.id; finder.choose(p.v); withAnimation(Offer.join) { way = 0 }; Task { try? await Task.sleep(for: .milliseconds(230)); start(p.v) } }
    private var past: Double { taken == nil ? way : 1 }   // once one is taken, what stood here before doesn't come back
    private var face: String { finder.episode.map { ($0.season ?? 1) == 1 && $0.index == 1 && wide ? "Play First Episode" : "Play S\($0.season ?? 1) E\($0.index)" } ?? "Play" }
    @ViewBuilder private var choices: some View { if !offer.isEmpty { Offer(face: face, from: button, tall: tallness, width: wide ? 400 : room.width - 2 * Look.side(false), under: 48, picks: offer, way: way, taken: taken, spot: finder.spot, loads: $loads, take: take, all: { onward = !loads; laying = loads; choosing = true }, close: shut) } }
    private var trailers: [Short] { film.reels.filter { ($0.name + $0.small).range(of: "trailer|teaser", options: [.regularExpression, .caseInsensitive]) != nil } }
    private var bonus: [Short] { let l = Set(trailers.map(\.id)); return film.reels.filter { !l.contains($0.id) } }
    /// On a phone: the name, the button, the story, one below the other.
    private func tall(_ room: CGSize) -> some View { VStack(spacing: 12) {
        Sign(title: t, high: 78, wide: min(260, room.width - 90)).allowsHitTesting(false).arrives(0)
        ZStack(alignment: .top) { VStack(spacing: 12) { Text(t.kind).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9)).goes(past, 0, 0.3).arrives(1); actions.padding(.top, 2).arrives(2)
        VStack(alignment: .leading, spacing: 8) { story; plain }.goes(past, 0, 0.3).arrives(3) }.onGeometryChange(for: Double.self) { $0.size.height } action: { if offer.isEmpty { tallness = $0 } }.allowsHitTesting(offer.isEmpty).accessibilityHidden(!offer.isEmpty); choices }.coordinateSpace(.named("deck")) } }
    /// On an iPad: everything in one narrow column at the left, the people at the right, and the picture free between them.
    private func broad(_ room: CGSize) -> some View { let l = room.width > 1000, who = film.facts.people.prefix(3).map(\.name).joined(separator: ", "), by = film.facts.makers.prefix(2).joined(separator: ", ")
        return HStack(alignment: .bottom, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) { Sign(title: t, high: 110, wide: 340, align: .bottomLeading).allowsHitTesting(false); Text(t.kind).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9)) }.arrives(0)
                ZStack(alignment: .topLeading) { VStack(alignment: .leading, spacing: 12) { VStack(alignment: .leading, spacing: 8) { story; plain }.frame(maxWidth: whole ? 520 : 370, alignment: .leading).goes(past, 0, 0.3).arrives(1); actions.fixedSize().padding(.top, 6).arrives(2) }.onGeometryChange(for: Double.self) { $0.size.height } action: { if offer.isEmpty { tallness = $0 } }.allowsHitTesting(offer.isEmpty).accessibilityHidden(!offer.isEmpty); choices.frame(width: 400) }.coordinateSpace(.named("deck")) }
            Spacer(minLength: 0); if l { VStack(alignment: .leading, spacing: 6) { if !who.isEmpty { credit("Starring", who) }; if !by.isEmpty { credit("Director", by) } }.frame(width: 230, alignment: .leading).goes(past, 0, 0.3).arrives(3) } } }
    private func credit(_ a: String, _ b: String) -> some View { (Text(a + "  ").foregroundStyle(.white.opacity(0.6)) + Text(b)).font(.footnote.weight(.medium)).lineLimit(2) }
    private var actions: some View {
        HStack(spacing: 12) {
            Button { play() } label: { if let job { PlayFill(j: job, high: 50, side: wide ? 20 : 16, least: wide ? 220 : 120, most: wide ? 220 : .infinity, font: .headline) } else { HStack(spacing: 10) { if finder.eager { ProgressView().tint(.black) } else { Image(systemName: "play.fill") }
                if let r = rest { Capsule().fill(.black.opacity(0.2)).frame(width: wide ? 60 : 40, height: 5).overlay(alignment: .leading) { Capsule().fill(.black).frame(width: (wide ? 60 : 40) * r.share) }; Text(Page.long("\(max(1, Int((r.long - r.at) / 60)))") + (wide ? " left" : "")) } else { Text(face) } }.lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, wide ? 20 : 12).frame(minWidth: wide ? 220 : 120, maxWidth: wide ? 220 : .infinity) } }.buttonStyle(Main(bare: job != nil)).modifier(PlayStop(id: finder.spot ?? t.id, visit: rest, high: 50, pick: finder.chosen)).contextMenu { if let job { Button("Stop Getting Ready", systemImage: "xmark") { later.drop(job.id) } } else { Button("Get Ready", systemImage: "play") { fetch() } } }.opacity(offer.isEmpty ? 1 : 0).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("deck")) } action: { if offer.isEmpty { button = $0 } }
            Plus(title: t).goes(past, 0, 0.3); Discuss(title: t).goes(past, 0, 0.3)
        }.onChange(of: finder.best?.id) { _, b in if b != nil, finder.eager { finder.eager = false; play() } }
    }
    /// When it is from, how long it takes, and in what quality it will play.
    private var plain: some View { let marks = Marks(labels: finder.best?.labels ?? [], fine: true)
        return ViewThatFits(in: .horizontal) { HStack(spacing: 12) { Text(t.when); marks }; HStack(spacing: 12) { Text(t.bare); marks } }.font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).frame(minHeight: 24, alignment: .leading) }
    @ViewBuilder private var story: some View { let s = film.facts.story.isEmpty ? t.description ?? t.story ?? "" : film.facts.story
        Text(s.isEmpty ? " " : s).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(whole ? nil : 2).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .mask { VStack(spacing: 0) { Color.black; HStack(spacing: 0) { Color.black; if !whole, s.count > 90 { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 44); Color.clear.frame(width: 58) } }.frame(height: 20) } }
            .overlay(alignment: .bottomTrailing) { if !whole, s.count > 90 { Text("MORE").font(.caption.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 9).frame(height: 20).background(.white.opacity(0.22), in: Capsule()) } }
            .contentShape(Rectangle()).onTapGesture { withAnimation(Motion.travel) { whole.toggle() } }.accessibilityHint(whole ? "" : "Shows the whole story") }
    private func clips(_ name: String, _ l: [Short]) -> some View { VStack(alignment: .leading, spacing: 12) { Opening(text: name) { ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: Slab<EmptyView>.size(wide).width), spacing: 16)], spacing: 16) { ForEach(l) { r in Button { theatre.watch(r, t) } label: { Slab(urls: [r.face, r.tiny, t.art], wide: wide, title: r.name, foot: r.small) }.buttonStyle(Touch()) } }.padding(Look.side(wide)) } }.padding(.horizontal, Look.side(wide))
        ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: Look.gap(wide)) { ForEach(l) { r in Button { theatre.watch(r, t) } label: { Slab(urls: [r.face, r.tiny, t.art], wide: wide, title: r.name, foot: r.small) }.buttonStyle(Touch()) } }.scrollTargetLayout() }
            .contentMargins(.horizontal, Look.side(wide), for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden) } }
    private func person(_ p: Facts.Person) -> some View { VStack(spacing: 6) { ZStack { Circle().fill(.white.opacity(0.1)); if let f = p.face { Art(url: f, px: 240, anchor: .top) } else { Text(p.name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined()).font(.title3.weight(.semibold)).foregroundStyle(.secondary) } }.frame(width: 100, height: 100).clipShape(Circle()).overlay { Look.hair(50) }; Text(p.name).font(.footnote.weight(.semibold)); Text(p.part).font(.caption).foregroundStyle(.secondary) }.multilineTextAlignment(.center).lineLimit(2).frame(width: 104).accessibilityElement(children: .combine) }
    private var people: some View { VStack(alignment: .leading, spacing: 12) { Opening(text: "Cast & Crew") { ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 22) { ForEach(film.facts.people) { person($0) } }.padding(Look.side(wide)) } }.padding(.horizontal, Look.side(wide))
        ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { ForEach(film.facts.people.prefix(24)) { person($0) } } }
            .contentMargins(.horizontal, Look.side(wide), for: .scrollContent).scrollIndicators(.hidden) } }
    private var about: some View { let f = film.facts, l: [(String, String)] = [("Director", f.makers.joined(separator: ", ")), ("Writers", f.writers.joined(separator: ", ")), ("Released", f.released?.formatted(date: .long, time: .omitted) ?? ""), ("Country", f.country), ("Language", f.language), ("Awards", f.awards)].filter { !$0.1.isEmpty }
        return VStack(alignment: .leading, spacing: 14) { if !l.isEmpty { Head(text: "Information") }; LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), alignment: .topLeading)], alignment: .leading, spacing: 14) { ForEach(l, id: \.0) { a in VStack(alignment: .leading, spacing: 2) { Text(a.0).font(.footnote).foregroundStyle(.secondary); Text(a.1).font(.subheadline) } } } } }
}

/// Cuts straight at the bottom edge, and lets the picture grow upwards when the page is pulled down.

/// The seasons and their episodes. A tap plays.
struct Seasonal: View {
    @ObservedObject var finder: Finder; @ObservedObject private var guide: Guide; let wide: Bool, room: CGSize, play: (Episode) -> Void
    init(finder: Finder, wide: Bool, room: CGSize, play: @escaping (Episode) -> Void) { self.finder = finder; guide = finder.guide; self.wide = wide; self.room = room; self.play = play }
    var body: some View {
        if let p = guide.part { VStack(alignment: .leading, spacing: 14) {
            if guide.parts.count > 1 { Menu { Picker("Season", selection: .init(get: { guide.at }, set: { n in withAnimation(Motion.travel) { guide.turn(to: n) } })) { ForEach(guide.parts) { Text($0.name).tag($0.id) } } } label: { HStack(spacing: 6) { Text(p.name).font(.title3.weight(.bold)); Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary) }.frame(minHeight: 44) }.padding(.horizontal, Look.side(wide)) } else { Head(text: "Episodes").padding(.horizontal, Look.side(wide)) }
            ScrollViewReader { r in ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: Look.gap(wide)) { ForEach(p.list) { e in Button { play(e) } label: { card(e) }.buttonStyle(Touch()).disabled(e.upcoming).id(e.id) } }.scrollTargetLayout() }.contentMargins(.horizontal, Look.side(wide), for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).id(p.id).transition(.blurReplace).onAppear { if let e = finder.episode, p.list.contains(where: { $0.id == e.id }) { r.scrollTo(e.id, anchor: .center) } } }
        } }
    }
    private func card(_ e: Episode) -> some View { let v = Diary.shared.visits.first { $0.last.key == e.id }
        return Chapter(e: e, wide: wide, share: v.map { $0.done ? 1 : $0.share }) }
}

/// An episode: its picture above, and beneath it, still in its light, what happens in it.
private struct Chapter: View { private static let kept: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 40; return c }(); let e: Episode, wide: Bool, share: Double?; @StateObject private var box = ImageBox(); @Own private var soft: CGImage?
    var body: some View { let w = Slab<EmptyView>.size(wide).width, h = w * 9 / 16, all = h + 124
        ZStack(alignment: .top) { Color(white: 0.11)
            if let soft { Image(decorative: soft, scale: 1).resizable().interpolation(.high).frame(width: w, height: all).transition(.opacity) }   // drawn once: a live blur on every card would warm the phone for nothing
            VStack(alignment: .leading, spacing: 3) { Text("EPISODE \(e.index)").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.62)); Text(e.label).font(.subheadline.weight(.semibold)).lineLimit(1); Text(e.story).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(3).multilineTextAlignment(.leading); Spacer(minLength: 0)
                HStack(spacing: 8) { Image(systemName: "play.fill").font(.caption2); if let share { Capsule().fill(.white.opacity(0.3)).frame(width: 46, height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(4, 46 * min(1, share))) } }; if let m = e.minutes { Text("\(m)m").font(.footnote.weight(.medium)) } }.foregroundStyle(.white.opacity(0.75)) }
                .padding(.horizontal, 13).padding(.bottom, 12).padding(.top, h - 14).frame(width: w, height: all, alignment: .topLeading)
        }.frame(width: w, height: all).clipShape(.rect(cornerRadius: Look.card, style: .continuous)).overlay { Look.hair(Look.card) }.compositingGroup().opacity(e.upcoming ? 0.5 : 1).task(id: e.id) { await box.load(e.thumbnail ?? e.still, 700, clear: true); if let i = box.image { let key = "\(e.id)\(wide)" as NSString; if let k = Self.kept.object(forKey: key) { soft = k; return }; let g = await Task.detached(priority: .utility) { i.sinking(w, h, all) }.value; if let g { Self.kept.setObject(g, forKey: key); withAnimation(.easeOut(duration: 0.3)) { soft = g } } } }.accessibilityElement(children: .combine) }
}

/// "What should I play?" The app has chosen already; this is for having it another way.
struct VersionsView: View {
    @ObservedObject var finder: Finder; let done: (Version) -> Void; @Own private var open: String?; @Environment(\.dismiss) private var dismiss
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 0) {
        HStack { Text("Versions").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader); Spacer(); Button { dismiss() } label: { Glyph(kind: .close, size: 20).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityLabel("Close").padding(.trailing, -12) }.padding(.top, 14).padding(.bottom, 6)
        ForEach(finder.answers) { p in let on = p.v.id == finder.best?.id
            Button { done(p.v) } label: { HStack(alignment: .top, spacing: 14) { Image(systemName: "checkmark").font(.body.weight(.semibold)).opacity(on ? 1 : 0).frame(width: 20)
                VStack(alignment: .leading, spacing: 5) { HStack(alignment: .firstTextBaseline) { Text(p.id).font(.headline); Spacer(minLength: 12); Text(p.v.big).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.6)) }
                    HStack { Marks(labels: p.v.labels, all: true, fine: true).foregroundStyle(.white.opacity(0.75)); Spacer(minLength: 12); Text(Later.said(p.v, finder.spot) ?? p.v.crowd).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.6)) } } }.multilineTextAlignment(.leading).padding(.vertical, 14).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityAddTraits(on ? .isSelected : []); hair }
        Text("All Versions").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader).padding(.top, 30).padding(.bottom, 4)
        ForEach(finder.kinds) { k in let on = open == k.id
            Button { withAnimation(.smooth(duration: 0.32)) { open = on ? nil : k.id } } label: { HStack(spacing: 12) { if k.labels.isEmpty { Text("Other") } else { Marks(labels: k.labels, all: true, fine: true) }; Spacer(); Text(k.lines.count == 1 ? "1 copy" : "\(k.lines.count) copies").font(.subheadline).foregroundStyle(.white.opacity(0.55)); Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.45)).rotationEffect(.degrees(on ? 180 : 0)) }.frame(minHeight: 52).contentShape(Rectangle()) }.buttonStyle(Touch()).accessibilityValue(on ? "Open" : "Closed")
            if on { VStack(spacing: 0) { ForEach(k.lines) { l in let v = finder.shown(l); Button { done(v) } label: { HStack(spacing: 12) { Text(v.maker).lineLimit(1); Spacer(minLength: 8); Text([Later.said(v, finder.spot) ?? v.crowd, v.big].filter { !$0.isEmpty }.joined(separator: "  ·  ")).foregroundStyle(.white.opacity(0.55)).monospacedDigit().lineLimit(1).layoutPriority(1) }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(Touch()) } }.padding(.leading, 16).padding(.bottom, 8).transition(.opacity) }
            hair }
    }.padding(.horizontal, 22).padding(.bottom, 30) }.scrollIndicators(.hidden).foregroundStyle(.white).presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color(white: 0.06)).environment(\.colorScheme, .dark)
        .onAppear { if Bench.e["VERSIONS"] == "2" { open = finder.kinds.first?.id } } }
    private var hair: some View { Rectangle().fill(.white.opacity(0.09)).frame(height: 0.5) }
}

/// The trailer behind a film's page: silent until asked, round and round.
@MainActor final class Trailer: ObservableObject {
    let aim = Aim(); let player = AVQueuePlayer(); private(set) lazy var sheet: Screen.Sheet = { let v = Screen.Sheet(); v.film.player = player; v.film.videoGravity = .resizeAspectFill; v.film.preferredDynamicRange = .high; return v }(); var of = ""   // whose it is
    @Published private(set) var cut: CGFloat = 1 { didSet { aim.cut = cut } }   // how much larger it has to be so that its own black bars stay outside
    @Published private(set) var shown = false; @Published private(set) var loud = false; private var loop: AVPlayerLooper?
    /// Its running picture, handed to the lens. The film goes round, and the way out moves on to each new round.
    private var out: AVPlayerItemVideoOutput?, round: NSKeyValueObservation?, fade: Task<Void, Never>?; private weak var held: AVPlayerItem?; private(set) var opening = false; var given: Bool { out != nil }
    func hand() -> (AVPlayerItemVideoOutput, CGSize)? { guard shown, let i = player.currentItem else { return nil }; back(); aim.rest(true); player.play(); let z = i.presentationSize, s = z.width > 0 ? z : CGSize(width: 16, height: 9), o = Lens.eye(s, wide: false, dolby: false); out = o; i.add(o); held = i
        round = player.observe(\.currentItem) { [weak self] _, _ in Task { @MainActor in guard let self, let o = self.out, let i = self.player.currentItem, i !== self.held else { return }; self.held?.remove(o); i.add(o); self.held = i; Swell.shared.follow(i) } }; return (o, s) }
    func back() { fade?.cancel(); round = nil; if let o = out { held?.remove(o) }; out = nil; held = nil; player.volume = Self.full }
    private static let full: Float = Bench.e["EAR"] == nil ? 1 : 0.004   // listening to it with numbers needs no noise in the room
    /// The film is there: the trailer's sound goes, and when its picture is covered it stops.
    func leave() { round = nil; Task { try? await Task.sleep(for: .milliseconds(1100)); close() } }
    /// It stays as loud as it is until the sound the lens makes out of it can be heard, and then melts into it, evenly to the ear. Fading before that would leave a hole.
    func melt() { guard loud else { return }; fade?.cancel(); let v = player.volume; fade = Task { if Bench.e["EAR"] != "old" { let j = Date(); while !Swell.shared.sounding, -j.timeIntervalSinceNow < 3 { try? await Task.sleep(for: .milliseconds(10)); if Task.isCancelled { return } }; try? await Task.sleep(for: .milliseconds(420)); if Task.isCancelled { return } }
        let from = Date(); var t = 0.0; while t < 1 { try? await Task.sleep(for: .milliseconds(16)); if Task.isCancelled { return }; t = min(1, -from.timeIntervalSinceNow / 1.5); player.volume = v * Float(pow(cos(.pi / 2 * t), 2)) } } }
    func open(_ u: URL, page: Bool = false) async { opening = true; defer { opening = false }; loud = false; player.isMuted = true; let i = AVPlayerItem(url: u); loop = AVPlayerLooper(player: player, templateItem: i); player.play(); aim.start(u, player)
        let eye = Lens.eye(CGSize(width: 640, height: 360), wide: false, dolby: false); weak var seen: AVPlayerItem?; defer { Task { for _ in 0..<12 { try? await Task.sleep(for: .milliseconds(500)); look(eye) }; seen?.remove(eye) } }; cut = 1; bars = nil
        weak var heard: AVPlayerItem?; for k in 0..<80 { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return close() }; if k == 0 || heard !== player.currentItem, let i = player.currentItem { heard = i; Swell.shared.follow(i); if seen == nil { seen = i; i.add(eye) } }; look(eye); if player.currentTime().seconds > 0.2, bars != nil || player.currentTime().seconds > 3 { withAnimation(.easeInOut(duration: 0.9)) { shown = true }; return } }; close() }
    private var bars: CGFloat?
    /// Most trailers have black bars recorded into them. The narrowest seen counts, so nothing of the picture is lost to a dark shot.
    private func look(_ o: AVPlayerItemVideoOutput) { guard let b = o.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) else { return }; CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else { return }; let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), n = CVPixelBufferGetBytesPerRowOfPlane(b, 0); func dark(_ y: Int) -> Bool { var x = w / 20; while x < w * 19 / 20 { if p[y * n + x] > 30 { return false }; x += 5 }; return true }
        var a = 0, z = 0; while a < h / 3, dark(a) { a += 1 }; while z < h / 3, dark(h - 1 - z) { z += 1 }; let s = CGFloat(min(a, z)) / CGFloat(h), v = min(bars ?? 1, s < 0.02 ? 0 : s + 0.004); guard v != bars else { return }; bars = v; let k = 1 / (1 - 2 * v); if shown { withAnimation(.easeInOut(duration: 0.6)) { cut = k } } else { cut = k } }
    /// The device is told now that this is film sound: doing it only when the film starts would interrupt the sound on its way over.
    func hear(_ on: Bool) { loud = on; if on { player.volume = Self.full; if Bench.e["EAR"] != "old" { Speaker.take() } }; player.isMuted = !on }
    /// How far it has come. Without sound its turn is over after forty seconds.
    func share(_ whole: Bool) -> Double { guard shown, let i = player.currentItem, i.duration.seconds.isFinite else { return 0 }; let l = i.duration.seconds - 0.6; return player.currentTime().seconds / max(1, whole ? l : min(40, l)) }
    func hold(_ on: Bool) { guard shown else { return }; on ? player.pause() : player.play() }
    func close() { aim.stop(); back(); player.pause(); loop?.disableLooping(); loop = nil; player.removeAllItems(); shown = false }
}
struct Screen: UIViewRepresentable { let player: AVPlayer; var gravity = AVLayerVideoGravity.resizeAspectFill, made: ((AVPlayerLayer) -> Void)? = nil; var kept: (Sheet?, (Sheet) -> Void)? = nil   // the small window belongs to one view, so a film that comes back out of it needs the same one
    final class Sheet: UIView { override static var layerClass: AnyClass { AVPlayerLayer.self }; var film: AVPlayerLayer { layer as! AVPlayerLayer } }
    func makeUIView(context: Context) -> Sheet { let v = kept?.0 ?? Sheet(); v.removeFromSuperview(); v.film.player = player; v.film.videoGravity = gravity; v.film.preferredDynamicRange = .high; made?(v.film); kept?.1(v); return v }
    func updateUIView(_ v: Sheet, context: Context) { if v.film.player !== player { v.film.player = player }; v.film.videoGravity = gravity } }

