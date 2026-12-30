import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var house: House; @ObservedObject private var diary = Diary.shared
    @Environment(\.horizontalSizeClass) private var width; @Own private var room = CGSize(width: 393, height: 852); @Own private var at: String?; @StateObject private var trailer = Trailer(); @StateObject private var glide = Glide(); @EnvironmentObject private var theatre: Theatre; @Environment(\.scenePhase) private var phase; @AppStorage("autoTrailers") private var auto = true; @AppStorage("clipsLoud") private var loud = false; @Own private var here = false; @Own private var itself: String?; @Own private var past = false; @Own private var kind = Kind.all; @Own private var inset: CGFloat = 59; @StateObject private var choice = Choice(); @EnvironmentObject private var finder: Finder; @Own private var place = CGRect.zero; @Own private var listing = false; @Own private var onward = false; @Own private var setup = false
    enum Kind: String, CaseIterable { case all = "Everything", films = "Films", series = "Series" }
    private func fits(_ t: Title) -> Bool { kind == .all || (t.type == "series") == (kind == .series) }
    private var rows: [Row] { kind == .all ? house.rows : house.rows.compactMap { r in var x = r; x.titles = r.titles.filter(fits); return x.titles.count >= (r.look == .single ? 1 : 4) ? x : nil } }
    /// The films Home opens with; where the choice leaves too few, the best of the rows step in.
    private var lead: [Title] { let l = house.lead.filter(fits); guard kind != .all, l.count < 5 else { return l }; var s = Set(l.map(\.id)); return Array((l + rows.flatMap(\.titles).filter { $0.logo != nil && $0.background != nil && s.insert($0.id).inserted }).prefix(7)) }
    private var wide: Bool { width == .regular }
    /// What isn't finished yet, each film and series once.
    private var open: [Visit] { var s = Set<String>(); return Array(diary.visits.filter { s.insert($0.title.id).inserted && !$0.done && $0.at > 30 }.prefix(12)) }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                if !house.lead.isEmpty { top.padding(.bottom, -20) }
                if !open.isEmpty { Going(visits: open, wide: wide).rises() }
                ForEach(rows) { RowView(row: $0, wide: wide, room: room).rises() }
            }.padding(.bottom, 40)
        }
        .scrollIndicators(.hidden).scrollEdgeEffectHidden(true, for: .top).ignoresSafeArea(edges: .top).background(.black)
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width, height: $0.size.height + $0.safeAreaInsets.bottom) } action: { room = $0 }.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if $0 > 0 { inset = $0 } }
        .overlay { if house.problem { ContentUnavailableView { Label("No Connection", systemImage: "wifi.slash") } description: { Text("Velvet couldn't load its films.") } actions: { Button("Try Again") { Task { await house.start() } }.buttonStyle(.glassProminent) } } else if house.rows.isEmpty { ProgressView().controlSize(.large) } }
        // Under the clock the rows go out of focus and into the dark
        .overlay(alignment: .top) { ZStack { Rectangle().fill(.ultraThinMaterial).mask { Look.ease(from: .bottom, to: .top) }; Look.ease(.black.opacity(0.7), from: .bottom, to: .top) }.frame(height: inset + 26).ignoresSafeArea(edges: .top).opacity(past ? 1 : 0).animation(.easeInOut(duration: 0.3), value: past).allowsHitTesting(false).accessibilityHidden(true) }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 380 } action: { _, p in past = p; trailer.hold(p); if p { choice.shut() } }.onChange(of: phase) { _, p in trailer.hold(p != .active || past) }
        .onAppear { here = true }.onDisappear { here = false; if theatre.carry !== trailer { trailer.close() } }
        .onChange(of: at) { _, _ in choice.shut() }.onChange(of: here) { _, on in if !on { choice.shut() } }.onChange(of: theatre.show == nil) { _, free in Images.shared.slim(!free); if free { choice.rest() } }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.8), trigger: choice.open) { _, on in on }.sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: choice.taken) { _, n in n != nil }
        .sheet(isPresented: $listing, onDismiss: { onward = false }) { VersionsView(finder: finder) { v in onward = true; listing = false; if choice.loads, let t = now { choice.loads = false; Later.shared.add(v, t, finder.episode, at: Diary.shared.place(finder.episode?.id ?? t.id) ?? 0); return choice.shut() }; finder.choose(v); Task { try? await Task.sleep(for: .milliseconds(420)); choice.start(v, finder, begin) } } }
        .alert("Add an Add-on First", isPresented: $setup) { Button("OK") {} } message: { Text("Velvet finds films through add-ons. Paste the link of one in Settings.") }
        // The film on top is looked up once you rest on it, so Play can answer at once
        .task(id: "\(at ?? lead.first?.id ?? "")\(here)\(theatre.show == nil)") { guard here, theatre.show == nil, let t = now, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }; try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled, !past, !choice.busy { finder.opened(t) } }
        .onChange(of: past ? nil : now?.art, initial: true) { _, a in house.tone = a }
        .task { await test() }
        .task(id: "\(at ?? lead.first?.id ?? "")\(here)\(theatre.show == nil)\(kind)") { await run() }
    }
    /// The trailer of the film on top plays by itself. After a while the next film has its turn, unless you are listening: then this one runs to its end.
    private func run() async {
        guard here, theatre.show == nil else { return }; trailer.close(); let l = lead; guard auto, !Motion.calm, !ProcessInfo.processInfo.isLowPowerModeEnabled, ProcessInfo.processInfo.thermalState.rawValue < 2, let i = l.firstIndex(where: { $0.id == at }) ?? (l.isEmpty ? nil : 0) else { return }
        try? await Task.sleep(for: .seconds(1.4)); guard !Task.isCancelled, let r = await Shorts.of(l[i]).first, !Task.isCancelled else { return }; trailer.of = l[i].id; await trailer.open(r.url); guard !Task.isCancelled, trailer.shown else { return }; trailer.hear(loud); if past { trailer.hold(true) }
        while !Task.isCancelled, l.count > 1 { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return }; if !choice.busy, !listing, trailer.share(loud) >= 1 { itself = l[(i + 1) % l.count].id; withAnimation(.easeInOut(duration: 0.7)) { at = l[(i + 1) % l.count].id }; return } }
    }
    private var now: Title? { let l = lead; return l.first { $0.id == at } ?? l.first }
    private func play() { guard let t = now else { return }; if loud, trailer.shown { Swell.shared.warm() }; if finder.sources.isEmpty { setup = true } else { choice.ask(t, finder, begin: begin) } }
    /// The picture on top is the way in, and the way back. It is a little wider than the screen, because it drifts under a swipe.
    private func begin(_ v: Version, _ e: Episode?) { guard let t = now else { return choice.rest() }; theatre.trailer = trailer.shown && trailer.of == t.id ? trailer : nil; theatre.place = past ? nil : place.insetBy(dx: -place.width * 0.1, dy: 0); theatre.play(v, t, e, soft: choice.taken != nil, home: true) }
    private func test() async { guard Bench.e["FILM"] == nil, let n = Bench.e["ASK"] else { return }; for _ in 0..<150 where finder.best == nil { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(1)); if n > "2" { while !Bench.go { try? await Task.sleep(for: .milliseconds(20)) } }; play(); if n == "3" { try? await Task.sleep(for: .milliseconds(1700)); choice.shut() }; if n == "4" { try? await Task.sleep(for: .milliseconds(1700)); if let p = choice.offer.last { choice.take(p, finder, now, begin: begin) } } }
    /// Where a film stands among the ten everybody watches.
    private func rank(_ t: Title) -> String? { for r in house.rows where r.look == .ten { if let i = r.titles.firstIndex(where: { $0.id == t.id }) { return "#\(i + 1) in \(r.title)" } }; return nil }
    /// The name of the page. A tap on it leaves only films or only series.
    private var words: some View { Menu { Picker("Show", selection: Binding(get: { kind }, set: { k in withAnimation(Motion.travel) { kind = k; at = nil } })) { ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } label: { HStack(spacing: 7) { Text(kind == .all ? "Home" : kind.rawValue).font(.largeTitle.weight(.bold)).contentTransition(.opacity); Image(systemName: "chevron.down").font(.footnote.weight(.heavy)).opacity(0.7) }.foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 8).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).sensoryFeedback(.selection, trigger: kind).accessibilityAddTraits(.isHeader) }
    private var top: some View {
        let h = max(440, room.height * (wide ? 0.88 : 0.9)), l = lead
        return ZStack { Scenes(list: l, glide: glide, trailer: trailer, room: CGSize(width: room.width, height: h), awake: here && !past && theatre.show == nil, soft: choice.past)
            if choice.open { LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .black.opacity(0.62), location: 0.42), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom).comes(choice.past, 0, 1).allowsHitTesting(false) }
            ScrollView(.horizontal) {
            LazyHStack(spacing: 0) { ForEach(l) { t in Lead(title: t, wide: wide, room: CGSize(width: room.width, height: h), live: t.id == (at ?? l.first?.id), way: choice.way, past: choice.past, cards: choice.offer.count).containerRelativeFrame(.horizontal).id(t.id) } }.scrollTargetLayout()
                // The buttons lie in the row, so a swipe may begin on them, but they never leave their place
                .overlay(alignment: .bottomLeading) { if let t = l.first(where: { $0.id == at }) ?? l.first { ZStack(alignment: .bottomLeading) { if choice.open { Color.clear.contentShape(Rectangle()).onTapGesture { choice.shut() }.accessibilityHidden(true) }; Deeds(title: t, wide: wide, width: wide ? 400 : room.width - 2 * Look.side(false), choice: choice, finder: finder, play: play, take: { choice.take($0, finder, now, begin: begin) }, all: { listing = true }).padding(.horizontal, Look.side(wide)).padding(.bottom, 56) }.frame(width: room.width, height: h, alignment: .bottomLeading).stays() } }
        }.scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden).scrollDisabled(choice.busy).opacity(choice.sunk ? 0 : 1).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x / max(1, $0.containerSize.width) } action: { _, x in glide.x = x } }.frame(height: h).id(kind)
            .overlay(alignment: .bottom) { Dots(count: l.count, at: l.firstIndex { $0.id == at } ?? 0, trailer: trailer, loud: loud).padding(.bottom, 24).goes(choice.past, 0, 0.3) }
            .overlay(alignment: .topLeading) { HStack(spacing: 12) { words; Spacer(); if trailer.shown, Bench.phone { FrameSwitch(aim: trailer.aim).overlay(alignment: .bottom) { FrameName(aim: trailer.aim).fixedSize().offset(y: 24) }.transition(.opacity) }; if trailer.shown { Button { loud.toggle(); trailer.hear(loud) } label: { Image(systemName: loud ? "speaker.wave.2.fill" : "speaker.slash.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(.white.opacity(0.18), in: Circle()).contentTransition(.symbolEffect(.replace)) }.buttonStyle(Touch()).accessibilityLabel(loud ? "Mute Trailer" : "Unmute Trailer").transition(.opacity) }; Me() }.padding(.top, inset).padding(.horizontal, wide ? Look.side(true) : 16).opacity(choice.sunk ? 0 : 1) }.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
            .recedes().sensoryFeedback(trigger: at) { _, n in n == itself ? nil : .selection }
    }
}

/// Which film it is, and how far its trailer has come.
private struct Dots: View { let count: Int, at: Int; @ObservedObject var trailer: Trailer; let loud: Bool
    var body: some View { TimelineView(.periodic(from: .now, by: 0.3)) { _ in let f = trailer.shown ? min(1, trailer.share(loud)) : 0
        HStack(spacing: 10) { ForEach(0..<count, id: \.self) { i in let on = i == at; Capsule().fill(.white.opacity(0.35)).frame(width: on ? 25 : 8, height: 8).overlay(alignment: .leading) { if on { Capsule().fill(.white).frame(width: 8 + 17 * f).animation(.linear(duration: 0.3), value: f) } } } }.animation(Motion.small, value: at) }.accessibilityHidden(true) }
}
/// How far the row on top has been moved, in pages. Only the pictures listen to it, so the rest of Home stays still under a swipe.
final class Glide: ObservableObject { @Published var x: CGFloat = 0 }
/// The pictures on top. They don't travel with the finger: each one dissolves into the next in its place and only drifts a little, while the words go by in front. The neighbours are there before you ask for them.
private struct Scenes: View { let list: [Title]; @ObservedObject var glide: Glide; @ObservedObject var trailer: Trailer; let room: CGSize, awake: Bool, soft: Double; @Environment(\.space) private var space
    var body: some View { let x = min(CGFloat(max(0, list.count - 1)), max(0, glide.x)), now = Int(x.rounded())
        ZStack { ForEach(Array(list.enumerated()).filter { abs($0.offset - now) <= 1 }, id: \.element.id) { i, t in let p = CGFloat(i) - x, on = i == now
            // The one on the right lies above and becomes clear; the one below stays whole until it is covered. So it never gets darker in between
            let seen = p <= -1 ? 0 : p <= 0 ? 1 : max(0, 1 - p), soft = seen * seen * (3 - 2 * seen)
            ZStack { Melt(url: t.art, size: room, player: on && awake && trailer.shown && trailer.of == t.id ? trailer.player : nil, on: awake); picture(t, on).frame(width: room.width * 1.2, height: room.height).clipped().overlay { Melt.soften(room.height, on) }.mask { Melt.sharp(room.height) }.offset(x: Motion.calm ? 0 : p * room.width * 0.09) }.frame(width: room.width, height: room.height).opacity(p <= 0 ? seen : soft).zIndex(Double(i)) } }
            .frame(width: room.width, height: room.height).clipped().modifier(Rests(way: soft))
            .overlay { LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.24)) }
            .allowsHitTesting(false)
    }
    @ViewBuilder private func picture(_ t: Title, _ on: Bool) -> some View { let v = ZStack { Deep(url: t.art, live: on && awake && !trailer.shown); if on, trailer.shown, trailer.of == t.id { Reeled(trailer: trailer, here: awake).scaleEffect(trailer.cut).transition(.opacity) } }
        if let space { v.matchedTransitionSource(id: "lead/" + t.id, in: space) } else { v } }
}

/// One of the films Home opens with. The picture reaches behind the status bar, has depth, and melts into the page.
struct Lead: View {
    let title: Title, wide: Bool, room: CGSize, live: Bool; var way = 0.0, past = 0.0, cards = 0; @Own private var age: String?; @Own private var low = 21.0
    var body: some View {
        ZStack(alignment: wide ? .bottomLeading : .bottom) {
            NavigationLink(value: Door(title: title, from: "lead/" + title.id)) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(title.name)
            VStack(alignment: wide ? .leading : .center, spacing: 0) {
                Laurels(title: title, live: live).padding(.bottom, 28).goes(past, 0, 0.3)
                Sign(title: title, high: wide ? 88 : 72, wide: wide ? 260 : 250, align: wide ? .bottomLeading : .center).padding(.bottom, 13)
                VStack(alignment: wide ? .leading : .center, spacing: 0) { HStack(spacing: 10) { Text(title.kind).font(.callout); if let age { Text(age).font(.system(size: 9.5, weight: .bold)).padding(.horizontal, 4).frame(minWidth: 13, minHeight: 13).overlay { RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(lineWidth: 1) }.accessibilityLabel("Rated \(age)") } }.lineLimit(1).foregroundStyle(.white.opacity(0.92))
                if wide, let s = title.story { Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.78)).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: 520, alignment: .leading).padding(.top, 8) } }.onGeometryChange(for: Double.self) { $0.size.height } action: { low = $0 }.goes(past, 0, 0.3)
            }.padding(.horizontal, Look.side(wide)).padding(.bottom, 56 + 48 + 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .bottomLeading : .bottom).offset(y: live && cards > 0 ? -way * (Offer.high(cards) + 56 + 14 - (56 + 48 + 18 + 13 + low)) : 0).allowsHitTesting(false).stays(fades: true)   // the name rides up on the cards
                .task(id: title.id) { age = await Wiki.film(title)?.age }
        }.frame(width: room.width, height: room.height)
    }
}

/// Play and plus for the film on top. One pair for all of them: the next film only changes what Play says. Play opens into the choice right here.
private struct Deeds: View { let title: Title, wide: Bool, width: Double; @ObservedObject var choice: Choice; @ObservedObject var finder: Finder; let play: () -> Void, take: (Finder.Pick) -> Void, all: () -> Void; @EnvironmentObject private var theatre: Theatre; @ObservedObject private var diary = Diary.shared; @ObservedObject private var later = Later.shared; @Own private var button = CGRect(x: 60, y: 0, width: 160, height: 48)
    var body: some View { let v = diary.visits.first { $0.title.id == title.id }.flatMap { !$0.done && $0.at > 30 ? $0 : nil }, words = choice.none ? "No Version Found" : v.map { x in x.episode.map { "Resume S\($0.season ?? 1), E\($0.index)" } ?? "Resume" } ?? "Play", j = later.waiting(title.id, v)
        ZStack(alignment: wide ? .bottomLeading : .bottom) {
            HStack(spacing: 12) {
                Button { if let j = later.job(title.id), j.step != .failed { theatre.goOn(j.visit) } else if let v { theatre.goOn(v) } else { play() } } label: { if let j { PlayFill(j: j, high: 48, side: 22, least: 160, font: .headline) } else { pill(words) } }.buttonStyle(Touch()).modifier(PlayStop(id: title.id, visit: v, high: 48)).contextMenu { Keep(title: title) }.accessibilityLabel("\(words) \(title.name)").opacity(choice.open ? 0 : 1).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("deeds")) } action: { if !choice.open { button = $0 } }
                Plus(title: title, size: 48).goes(choice.past, 0, 0.3)
            }.animation(Motion.calm ? nil : .smooth(duration: 0.4), value: words).allowsHitTesting(!choice.open).accessibilityHidden(choice.open)
            if choice.open { Offer(face: words, from: button, tall: 48, width: width, under: 0, picks: choice.offer, way: choice.way, taken: choice.taken, spot: finder.spot, loads: $choice.loads, take: take, all: all, close: choice.shut).frame(width: width) }
        }.frame(width: width, alignment: wide ? .bottomLeading : .bottom).coordinateSpace(.named("deeds")) }
    private func pill(_ t: String) -> some View { HStack(spacing: 10) { if choice.waiting { ProgressView().tint(.black).frame(width: 17, height: 17) } else if !choice.none { Image(systemName: "play.fill") }; Text(t).contentTransition(.opacity).fixedSize() }.font(.headline).foregroundStyle(.black).padding(.horizontal, 30).frame(minWidth: 160).frame(height: 48).background(.white, in: Capsule()) }
}
private extension View {
    /// Keeps its place on the screen while its page goes by, and if it fades, it is gone halfway: two films never lie over each other.
    func stays(fades: Bool = false) -> some View { visualEffect { c, g in let x = g.frame(in: .scrollView(axis: .horizontal)).minX, t = min(1, abs(x) / max(1, g.size.width) * 2.1); return c.offset(x: -x).opacity(fades ? 1 - t * t * (3 - 2 * t) : 1) } }
}

/// What a film has won, between two branches of laurel, for the first seconds it is on top.
private struct Laurels: View { let title: Title, live: Bool; @Own private var honour: Honour?; @Own private var on = false; private static var known: [String: Honour?] = [:]
    var body: some View { ZStack { if let h = honour { VStack(spacing: 6) { if !h.top.isEmpty { Text(h.top).font(.subheadline.weight(.medium)) }
            HStack(spacing: 8) { Image(systemName: "laurel.leading").resizable().scaledToFit().frame(height: 64); Text(h.big).font(.system(size: 24, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity); Image(systemName: "laurel.trailing").resizable().scaledToFit().frame(height: 64) }.frame(width: 298) }.foregroundStyle(.white).shadow(color: .black.opacity(0.55), radius: 10).opacity(on ? 1 : 0).accessibilityElement(children: .combine) } }.frame(height: 90).allowsHitTesting(false)
        .task(id: live) { guard live else { withAnimation(.easeOut(duration: 0.3)) { on = false }; return }
            if let k = Self.known[title.id] { honour = k } else { let f = await Facts.of(title); guard !Task.isCancelled else { return }; let h = Honour.told(f.awards); Self.known[title.id] = h; honour = h }
            try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled else { return }; withAnimation(.easeOut(duration: 0.6)) { on = true }; try? await Task.sleep(for: .seconds(7)); guard !Task.isCancelled else { return }; withAnimation(.easeInOut(duration: 0.8)) { on = false } } }
}

/// Continue Watching: the frame you left, and one tap goes on.
struct Going: View {
    let visits: [Visit], wide: Bool; @EnvironmentObject private var theatre: Theatre
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Head(text: "Continue Watching").padding(.horizontal, Look.side(wide))
            ScrollView(.horizontal) { LazyHStack(spacing: Look.gap(wide)) { ForEach(visits) { v in
                Button { theatre.goOn(v) } label: { Slab(urls: [Diary.scene(v), v.episode?.thumbnail, v.title.art], wide: wide, over: v.small, title: v.headline, foot: left(v), share: v.share) }.buttonStyle(Touch()).overlay(alignment: .topTrailing) { LaterSign(id: v.last.key, visit: v, size: 20).shadow(color: .black.opacity(0.5), radius: 4).padding(12).allowsHitTesting(false) }
                    .overlay(alignment: .bottomTrailing) { Menu { NavigationLink(value: Door(title: v.title, from: "going")) { Label(v.title.type == "series" ? "Go to Series" : "Go to Film", systemImage: "info.circle") }; LaterMenu(v: v); Keep(title: v.title); Button("Remove from History", systemImage: "trash", role: .destructive) { Diary.shared.remove(v) } } label: { Image(systemName: "ellipsis").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.75)).frame(width: 48, height: 44, alignment: .center).contentShape(Rectangle()) }.accessibilityLabel("More") }
            } }.scrollTargetLayout() }.contentMargins(.horizontal, Look.side(wide), for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
        }
    }
    private func left(_ v: Visit) -> String { "\(Page.long("\(max(1, Int((v.long - v.at) / 60)))")) left" }
}
struct Still: View { let visit: Visit; @StateObject private var box = ImageBox()
    var body: some View { ZStack(alignment: .bottom) { Art(url: box.image == nil ? visit.episode?.thumbnail ?? visit.title.art : nil, px: 900); if let i = box.image { Image(decorative: i, scale: 1).resizable().scaledToFill() }
        Look.ease(.black.opacity(0.7)).frame(height: 70)
        HStack(spacing: 10) { Image(systemName: "play.fill").font(.footnote); Capsule().fill(.white.opacity(0.3)).frame(height: 4).overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: max(4, g.size.width * visit.share)) } } }.padding(12)
    }.task(id: visit.ended) { await box.load(Diary.scene(visit), 900, clear: false) } } }

/// All of a row on a page of its own.
struct Wall: View { let titles: [Title], from: String, wide: Bool
    var body: some View { ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 146 : 104), spacing: Look.gap(wide))], spacing: Look.gap(wide)) { ForEach(titles) { t in Way(title: t, from: "wall/" + from) { Color(white: 0.11).aspectRatio(2 / 3, contentMode: .fit).overlay { Art(url: t.poster2, px: 520) }.clipShape(.rect(cornerRadius: Look.round, style: .continuous)).overlay { Look.hair(Look.round) } } } }.padding(Look.side(wide)) } } }

/// A row of Home. Each kind has its own form, as on the Mac, in sizes for a hand.
struct RowView: View {
    let row: Row, wide: Bool, room: CGSize
    var body: some View {
        if row.look == .single, let t = row.titles.first { alone(t) } else {
            VStack(alignment: .leading, spacing: 12) {
                if row.titles.count > 6, row.look != .maker, row.look != .clock { Opening(text: row.look == .house ? row.id : row.title) { Wall(titles: row.titles, from: row.id, wide: wide) }.padding(.horizontal, Look.side(wide)) } else { Head(text: row.look == .house ? row.id : row.title, small: row.look == .maker ? "Directed by" : "").padding(.horizontal, Look.side(wide)) }
                ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: Look.gap(wide)) { ForEach(Array(row.titles.enumerated()), id: \.element.id) { i, t in card(i, t).scrollTransition(.interactive, axis: .horizontal) { c, p in c.scaleEffect(Motion.calm ? 1 : 1 - 0.07 * abs(p.value), anchor: p.value < 0 ? .trailing : .leading).opacity(1 - 0.45 * abs(p.value)) } } }.scrollTargetLayout() }
                    .contentMargins(.horizontal, Look.side(wide), for: .scrollContent).scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }
    @ViewBuilder private func card(_ i: Int, _ t: Title) -> some View {
        switch row.look {
        case .grand: feature(t, row.years[t.id].map(String.init))
        case .house: broad(t, wide ? 300 : 250, nil)
        case .clock: broad(t, wide ? 300 : 250, "Ends at " + Date().addingTimeInterval(Double(t.minutes) * 60).formatted(date: .omitted, time: .shortened))
        case .ten: let w: CGFloat = wide ? 146 : 122, two = i > 8
            ZStack(alignment: .bottomTrailing) { Text("\(i + 1)").font(.system(size: w * 1.62, weight: .heavy)).fontWidth(.condensed).kerning(two ? -w * 0.1 : 0).foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.22)], startPoint: .top, endPoint: .bottom)).fixedSize().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.bottom, -w * 0.29).padding(.leading, -w * 0.04).accessibilityHidden(true); tall(t, nil).shadow(color: .black.opacity(0.5), radius: 10, x: -4) }.frame(width: w * (two ? 2.05 : 1.6), height: w * 1.5).accessibilityElement(children: .combine).accessibilityLabel("Number \(i + 1), \(t.name)")
        case .time, .maker: tall(t, t.year > 0 ? String(t.year) : nil)
        default: tall(t, nil)
        }
    }
    private func tall(_ t: Title, _ under: String?) -> some View { let w: CGFloat = wide ? 146 : 106
        return Way(title: t, from: row.id) { VStack(alignment: .leading, spacing: 6) { Art(url: t.poster2, px: 520).frame(width: w, height: w * 1.5).clipShape(.rect(cornerRadius: Look.round, style: .continuous)).overlay { Look.hair(Look.round) }; if let under { Text(under).font(.footnote.weight(.medium)).foregroundStyle(.secondary) } } } }
    /// A film with a whole page's width to itself: the picture stands tall around the face, and name and kind lie in its dark foot.
    private func feature(_ t: Title, _ over: String?) -> some View { let w = wide ? min(395, (room.width - 88) / 2) : room.width - Look.side(wide) * 2, h = w * 1.27
        return Way(title: t, from: row.id, round: 22) { ZStack(alignment: .bottomLeading) {
            Color.clear.overlay { Deep(url: t.art, px: 1400, live: false) }.clipped()
            Look.ease(.black.opacity(0.88)).frame(height: h * 0.55)
            VStack(alignment: .leading, spacing: 10) {
                if let over { Text(over).font(.footnote.weight(.semibold)).padding(.horizontal, 9).frame(height: 24).background(.black.opacity(0.35), in: .rect(cornerRadius: 8, style: .continuous)).overlay { Look.hair(8) } }
                Sign(title: t, high: 64, wide: w * 0.66, align: .bottomLeading); Text(t.kind).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }.foregroundStyle(.white).padding(18)
        }.frame(width: w, height: h).clipShape(.rect(cornerRadius: 22, style: .continuous)).overlay { Look.hair(22) } } }
    private func broad(_ t: Title, _ w: CGFloat, _ under: String?) -> some View {
        Way(title: t, from: row.id) { VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) { Art(url: t.art, px: 960).frame(width: w, height: w * 9 / 16); Look.ease(.black.opacity(0.75)).frame(height: w * 0.3); Sign(title: t, high: w * 0.17, wide: w * 0.55, align: .bottomLeading).padding(14) }.frame(width: w, height: w * 9 / 16).clipShape(.rect(cornerRadius: Look.card, style: .continuous)).overlay { Look.hair(Look.card) }
            if let under { Text(under).font(.footnote.weight(.medium)).foregroundStyle(.secondary) } } } }
    /// One film alone: as wide as the page.
    private func alone(_ t: Title) -> some View { let w = room.width - Look.side(wide) * 2, h = wide ? min(420, w * 0.45) : w * 1.12
        return Way(title: t, from: row.id, round: 20) { ZStack(alignment: .bottomLeading) { Art(url: t.art, px: 1600).frame(width: w, height: h); Look.ease(.black.opacity(0.85)).frame(height: h * 0.65)
            VStack(alignment: .leading, spacing: 8) { Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8)); Sign(title: t, high: 76, wide: min(320, w * 0.75), align: .bottomLeading); if let s = t.story { Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: 520, alignment: .leading) } }.padding(20)
        }.frame(width: w, height: h).clipShape(.rect(cornerRadius: 20, style: .continuous)) }.padding(.horizontal, Look.side(wide)) }
}
