import SwiftUI

/// Where you talk with Velvet: one page, the same on the Mac, the iPad and the phone. It is dark like a hall before the film, and lit by nothing but the films themselves. How a choice of films looks is up to the device: it is handed in as `shelf`.
struct Salon<Shelf: View>: View {
    @ObservedObject private var u = Usher.shared; @ObservedObject private var pass = Pass.shared; @ObservedObject private var lamp = Lantern.shared; @ObservedObject private var foyer = Foyer.shared; @ObservedObject private var evening = Screening.shared
    let size: CGSize, top: CGFloat; var inset: CGFloat = 0; let on: Bool, wide: Bool; @ViewBuilder let shelf: (Usher.Exchange, CGSize) -> Shelf   // on: nothing lies over the page
    @StateObject private var o = Own(); @FocusState private var typing: Bool
    final class Own: ObservableObject { @Published var at = ScrollPosition(edge: .top) }
    private var side: CGFloat { wide ? 40 : 20 }
    private var room: CGFloat { max(200, min(1120, size.width - 2 * side)) }
    /// Where the words stand that the rows of films go around: the question on the first page, later what it is doing.
    private var middle: CGFloat { inset + top + (ready && !u.turns.isEmpty ? high / 2 + 28 : high / 2) }
    private var ready: Bool { pass.state == .on && !pass.greeting }
    private var high: CGFloat { max(120, (size.height - top - below).rounded()) }
    /// Always the same, whatever the field is doing: nothing on the page may move because of it.
    private var below: CGFloat { ready ? wide ? 160 : 80 : 0 }
    /// How far the rows of films keep away from the middle.
    private var free: CGFloat { if !ready { return wide ? 138 : 168 }; return u.turns.isEmpty ? wide ? 138 : 112 : wide ? 96 : 84 }
    var body: some View {
        ZStack(alignment: .top) { Aura(on: on && !(foyer.on && foyer.lot != nil), middle: middle, room: free).ignoresSafeArea(); Backdrop(on: on, wide: wide, writing: !u.draft.isEmpty || u.about != nil); Weaver(rolling: u.doing == Usher.rolling && !evening.on, wide: wide)   // these two stay out of the fading: a layer that is painted from outside doesn't come back out of it reliably
            scroll.modifier(Dims(out: evening.on)) }
            .overlay(alignment: .bottom) { if ready { foot.transition(.focus).modifier(Dims(out: evening.on)) } }.foregroundStyle(.white).environment(\.colorScheme, .dark).animation(Motion.travel, value: ready).modifier(following)
    }
    private var scroll: some View {
        ScrollView { VStack(alignment: .leading, spacing: wide ? 54 : 44) { pages }.scrollTargetLayout().frame(width: room, alignment: .leading).frame(maxWidth: .infinity) }
            .contentMargins(.top, top, for: .scrollContent).contentMargins(.bottom, below, for: .scrollContent).scrollPosition($o.at).scrollIndicators(.never).scrollDismissesKeyboard(.interactively).scrollEdgeEffectHidden(true, for: .all)
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.4) { seen($0) }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in Reverie.shared.drag(ready && u.turns.isEmpty ? min(1.2, max(0, y / 300)) : 0) }
    }
    @ViewBuilder private var pages: some View {
        if !ready { gate.frame(minHeight: high).transition(.focus) }
        else if u.turns.isEmpty { Blank(u: u, wide: wide, high: high) { withAnimation(Motion.travel) { o.at.scrollTo(id: Blank.earlier, anchor: .top) } }.transition(.focus) }
        else { ForEach(u.turns) { x in passage(x, x.id == u.turns.last?.id) } }
    }
    private func passage(_ x: Usher.Exchange, _ last: Bool) -> some View {
        Passage(x: x, last: last, doing: last ? u.doing : nil, looked: last ? u.looked : 0, spent: u.spent, wide: wide, high: high, again: u.again, go: wide ? nil : { u.ask($0) }, side: side) { shelf(x, CGSize(width: room, height: high)) }
            .frame(minHeight: last ? high : 0, alignment: .top).id(x.id).transition(.focus)
    }
    /// Looking back at an earlier answer brings back its light.
    private func seen(_ l: [UUID]) { guard !u.busy, let x = u.turns.last(where: { l.contains($0.id) }), let t = x.picks.first?.title ?? x.about else { return }; if x.picks.isEmpty { lamp.shine(t) } else { foyer.show(x) } }
    /// The page goes to every new question, and the field is ready when somebody can answer.
    private var following: Following { Following(last: u.turns.last?.id, ready: ready, on: on, called: u.called, busy: u.busy) { old, id in
        guard let id else { withAnimation(Motion.travel) { o.at.scrollTo(edge: .top) }; return }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(old == nil ? 60 : 30)); withAnimation(Motion.travel) { o.at.scrollTo(id: id, anchor: .top) } }
    } start: { u.send(); focus() } focus: { if $0 { focus() } else { typing = false } } }
    private struct Following: ViewModifier { let last: UUID?, ready: Bool, on: Bool, called: Int, busy: Bool, go: (UUID?, UUID?) -> Void, start: () -> Void, focus: (Bool) -> Void
        func body(content: Content) -> some View { content.onChange(of: last) { a, b in go(a, b) }.onChange(of: ready) { _, yes in if yes { start() } }.onChange(of: on, initial: true) { _, yes in focus(yes) }.onChange(of: called) { focus(true) }.onChange(of: busy) { _, b in if !b { focus(true) } } } }
    /// On the Mac the field is always ready to be written in. On a phone the keyboard only comes when it is asked for.
    private func focus() {
        #if !canImport(UIKit)
        guard on, ready else { return }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(120)); if on { typing = true } }
        #else
        if on, ready, u.about != nil, u.turns.isEmpty || !u.busy { Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); if on, u.about != nil { typing = true } } }
        #endif
    }

    // MARK: the field
    private var foot: some View {
        VStack(spacing: 12) {
            if wide, !u.busy, let l = u.turns.last?.next, !l.isEmpty { Ways(all: l, edge: 0) { u.ask($0) }.frame(maxWidth: min(760, room)).transition(.focus) }
            VStack(alignment: .leading, spacing: 0) {
                if let t = u.about { Upon(t: t) { withAnimation(Motion.travel) { u.about = nil } }.padding(.top, 10).padding(.horizontal, 10).transition(.focus) }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask Velvet", text: $u.draft, prompt: Text(u.about != nil ? "Ask about it" : u.turns.isEmpty ? "A mood, a memory, half a title" : "Say more").foregroundStyle(.white.opacity(0.5)), axis: .vertical).textFieldStyle(.plain).font(Fit.field).lineLimit(1...6).focused($typing).padding(.vertical, Fit.mac ? 16 : 15).padding(.leading, 20)
                        .onSubmit(send).onChange(of: u.draft) { _, s in if s.hasSuffix("\n") { u.draft = String(s.dropLast()); send() } }.submitLabel(.send).tint(lamp.hues[0])
                    Button { if u.busy { u.stop() } else { send() } } label: { let off = !u.busy && blank
                        Image(systemName: u.busy ? "stop.fill" : "arrow.up").font(.system(size: u.busy ? 14 : 17, weight: .bold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(off ? .white.opacity(0.5) : .black).frame(width: 38, height: 38).background(.white.opacity(off ? 0.14 : 1), in: Circle()).contentShape(Circle()) }
                        .buttonStyle(Give()).disabled(!u.busy && blank).padding(.trailing, 8).padding(.bottom, Fit.mac ? 8 : 7).accessibilityLabel(u.busy ? "Stop" : "Ask").animation(Motion.small, value: blank)
                }
            }.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 27, style: .continuous)).overlay { Rim(round: 27, on: u.busy) }
                .frame(maxWidth: wide ? 760 : .infinity).padding(.horizontal, wide ? 0 : 14)
            if wide { Link(destination: Pass.usage) { Text("Using ChatGPT plan  ·  Manage usage").font(Fit.tiny).foregroundStyle(.white.opacity(0.5)) }.buttonStyle(.plain) }
        }.padding(.top, 14).padding(.bottom, wide ? 14 : 10).frame(maxWidth: .infinity)
            .animation(Motion.travel, value: u.about).animation(Motion.travel, value: u.busy)
    }
    private var blank: Bool { u.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func send() { guard !blank, !u.busy else { return }
        #if canImport(UIKit)
        typing = false
        #endif
        u.send() }

    // MARK: before the first question
    private var gate: some View {
        VStack(spacing: 16) { let on = pass.state == .on
            Text(on ? "You’re using your\nChatGPT plan" : "Tell Velvet what you’re\nin the mood for").font(Fit.title(wide)).multilineTextAlignment(.center)
            Text(on ? "What Velvet asks counts towards your plan’s limits." : "You talk, it finds the film, with your own ChatGPT plan. What you say, the films it looks at and what you watched lately go to OpenAI.").font(Fit.body).foregroundStyle(.white.opacity(0.78)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 460)
            Button { if on { pass.greeted() } else if pass.state == .asking { pass.cancel() } else { pass.signIn() } } label: { Text(on ? "Got It" : pass.state == .asking ? "Waiting for ChatGPT…" : "Continue with ChatGPT").modifier(White()) }.buttonStyle(Give()).padding(.top, 10)
            if on { Link(destination: Pass.usage) { Text("Manage usage").font(Fit.note).foregroundStyle(.white.opacity(0.7)) }.buttonStyle(.plain) }
            if !pass.note.isEmpty { Text(pass.note).font(Fit.note).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).transition(.focus) }
        }.frame(maxWidth: .infinity)
    }
}

/// Sizes for a desk and for a hand.
enum Fit {
    #if canImport(UIKit)
    static let mac = false, field = Font.body, body = Font.body, note = Font.subheadline, tiny = Font.caption
    static func title(_ wide: Bool) -> Font { .system(size: wide ? 56 : 38, weight: .bold) }
    static func say(_ wide: Bool) -> Font { wide ? .title2.weight(.medium) : .title3.weight(.medium) }
    static func doing(_ wide: Bool) -> Font { .system(wide ? .largeTitle : .title, weight: .bold) }
    #else
    static let mac = true, field = Font.system(size: 16), body = Font.system(size: 15), note = Font.system(size: 13), tiny = Font.system(size: 11)
    static func title(_ wide: Bool) -> Font { .system(size: 52, weight: .bold) }
    static func say(_ wide: Bool) -> Font { .system(size: 21, weight: .medium) }
    static func doing(_ wide: Bool) -> Font { .system(size: 30, weight: .bold) }
    #endif
}
/// Gives way a little when it is pressed.
struct Give: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.95 : 1).brightness(c.isPressed ? -0.05 : 0).animation(c.isPressed ? Motion.push : Motion.lift, value: c.isPressed) } }
struct White: ViewModifier { func body(content: Content) -> some View { content.font(Fit.mac ? .system(size: 15, weight: .semibold) : .headline).foregroundStyle(.black).padding(.horizontal, 26).frame(height: Fit.mac ? 44 : 50).background(.white, in: .capsule).contentShape(Capsule()) } }

/// A row of things to say, sideways. In the middle when there is room for all of them.
private struct Ways: View { let all: [String], edge: CGFloat; var from = 0; let go: (String) -> Void
    var body: some View { let row = HStack(spacing: 8) { ForEach(Array(all.enumerated()), id: \.element) { i, s in Chip(text: s) { go(s) }.modifier(Surface(place: i + from, live: true)) } }.padding(.vertical, 2)
        ViewThatFits(in: .horizontal) { if edge == 0 { row }; ScrollView(.horizontal) { row }.contentMargins(.horizontal, edge, for: .scrollContent).scrollIndicators(.never).scrollClipDisabled() } } }
/// Something to say, ready to be said.
private struct Chip: View { let text: String, go: () -> Void
    var body: some View { Button(action: go) { Text(text).font(Fit.mac ? .system(size: 14, weight: .medium) : .subheadline.weight(.medium)).lineLimit(1).padding(.horizontal, 17).frame(height: Fit.mac ? 38 : 42).glassEffect(.regular.interactive(), in: .capsule).contentShape(Capsule()) }.buttonStyle(Give()) } }
/// The film the next question is about.
private struct Upon: View { let t: Title, off: () -> Void; @StateObject private var box = ImageBox()
    var body: some View { HStack(spacing: 12) {
        Color.white.opacity(0.1).frame(width: 76, height: 43).overlay { if let i = box.image { Image(decorative: i, scale: 1).resizable().scaledToFill() } }.clipShape(.rect(cornerRadius: 10, style: .continuous))
        VStack(alignment: .leading, spacing: 1) { Text(t.name).font(Fit.note.weight(.semibold)).lineLimit(1); Text(t.bare.isEmpty ? t.kind : t.bare).font(Fit.tiny).foregroundStyle(.white.opacity(0.62)).lineLimit(1) }; Spacer(minLength: 0)
        Button(action: off) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: 28, height: 28).background(.white.opacity(0.14), in: Circle()).padding(6).contentShape(Rectangle()) }.buttonStyle(Give()).accessibilityLabel("Ask about something else") }
        .padding(7).background(.white.opacity(0.09), in: .rect(cornerRadius: 17, style: .continuous)).task(id: t.id) { await box.load(t.view, 360, clear: true) } }
}
/// Comes up out of the depth into focus, one after another.
struct Surface: ViewModifier {
    let place: Int, live: Bool; var far = false; @StateObject private var o = Own(); final class Own: ObservableObject { @Published var up = false }
    func body(content: Content) -> some View { let down = live && !o.up, still = Motion.calm
        content.scaleEffect(down && !still ? far ? 1.22 : 0.94 : 1).blur(radius: down && !still ? far ? 34 : 10 : 0).brightness(down && far && !still ? 0.35 : 0).opacity(down ? 0 : 1).offset(y: down && !still && !far ? 12 : 0)
            .onAppear { guard !o.up else { return }; withAnimation(still ? .easeOut(duration: 0.3) : .spring(response: far ? 0.85 : 0.6, dampingFraction: far ? 0.88 : 0.82).delay((far ? 0.05 : 0.15) + (far ? 0.095 : 0.07) * Double(place))) { o.up = true } } }
}

/// The page before you have said anything. It floats slowly through the films of Home.
private struct Blank: View {
    @ObservedObject var u: Usher; let wide: Bool, high: CGFloat, down: () -> Void; static let earlier = UUID()
    var body: some View { let old = u.earlier
        VStack(spacing: 0) {
            VStack(spacing: wide ? 30 : 26) {
                Text("What are you in\nthe mood for?").font(Fit.title(wide)).multilineTextAlignment(.center).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).modifier(Surface(place: 0, live: true, far: true))
                if wide { let l = u.starts; ViewThatFits(in: .horizontal) { HStack(spacing: 10) { chips(l, 0) }; VStack(spacing: 10) { HStack(spacing: 10) { chips(Array(l.prefix(2)), 0) }; HStack(spacing: 10) { chips(Array(l.dropFirst(2)), 2) } } } } else { Ways(all: u.starts, edge: 20, from: 2) { u.ask($0) }.padding(.horizontal, -20) }
            }.frame(maxWidth: .infinity).frame(height: high)
                .overlay(alignment: .bottom) { if !old.isEmpty { Button(action: down) { HStack(spacing: 6) { Text("Earlier"); Image(systemName: "chevron.down").imageScale(.small) }.font(Fit.note.weight(.semibold)).foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 14).frame(height: 34).contentShape(Rectangle()) }.buttonStyle(Give()).modifier(Leaves()).modifier(Surface(place: 7, live: true)) } }
            if !old.isEmpty { VStack(alignment: .leading, spacing: 0) {
                Text("Earlier").font(Fit.mac ? .system(size: 20, weight: .bold) : .title2.weight(.bold)).padding(.bottom, 10).accessibilityAddTraits(.isHeader).modifier(Leaves(whole: true))
                ForEach(old.prefix(30)) { t in Past(t: t) { u.resume(t) } forget: { u.forget(t) }.overlay(alignment: .bottom) { if t.id != old.prefix(30).last?.id { Rectangle().fill(.white.opacity(0.13)).frame(height: 0.5) } }.modifier(Leaves(whole: true)) }
            }.frame(maxWidth: 760).frame(minHeight: high, alignment: .top).padding(.top, 20).id(Self.earlier) }
        }
    }
    private func chips(_ l: [String], _ from: Int) -> some View { ForEach(Array(l.enumerated()), id: \.element) { i, s in Chip(text: s) { u.ask(s) }.modifier(Surface(place: i + from + 2, live: true)) } }
    /// One earlier talk: what it began with, and the films it led to.
    private struct Past: View { let t: Usher.Talk, open: () -> Void, forget: () -> Void
        var body: some View { Button(action: open) { HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) { Text(t.name).font(Fit.mac ? .system(size: 15, weight: .medium) : .body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading); Text(t.day.formatted(.relative(presentation: .named))).font(Fit.note).foregroundStyle(.white.opacity(0.6)) }; Spacer(minLength: 8)
            HStack(spacing: -22) { ForEach(Array(t.covers.enumerated()), id: \.element.id) { i, c in Tiny(t: c).rotationEffect(.degrees(Double(i - (t.covers.count - 1) / 2) * 5)).zIndex(Double(-i)) } } }
            .padding(.vertical, 12).contentShape(Rectangle()) }.buttonStyle(Give()).contextMenu { Button("Delete", systemImage: "trash", role: .destructive, action: forget) } } }
    private struct Tiny: View { let t: Title; @StateObject private var box = ImageBox()
        var body: some View { Color(white: 0.14).frame(width: 40, height: 60).overlay { if let i = box.image { Image(decorative: i, scale: 1).resizable().scaledToFill() } }.clipShape(.rect(cornerRadius: 7, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }.shadow(color: .black.opacity(0.5), radius: 5, y: 2).task(id: t.id) { await box.load(t.poster ?? t.background, 160, clear: false) } } }
}

/// What you said, and what came back.
private struct Passage<Shelf: View>: View {
    let x: Usher.Exchange, last: Bool, doing: String?, looked: Int, spent: Bool, wide: Bool, high: CGFloat, again: () -> Void, go: ((String) -> Void)?, side: CGFloat; @ViewBuilder let shelf: () -> Shelf; @ObservedObject private var lamp = Lantern.shared
    var body: some View {
        VStack(alignment: .leading, spacing: wide ? 26 : 22) {
            VStack(alignment: .trailing, spacing: 8) {
                if let t = x.about { Text(t.name).font(Fit.note.weight(.medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.trailing, 6) }
                Text(x.ask).font(Fit.field).padding(.horizontal, 18).padding(.vertical, 11).glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
            }.frame(maxWidth: wide ? 560 : 320, alignment: .trailing).frame(maxWidth: .infinity, alignment: .trailing).modifier(Leaves()).accessibilityElement(children: .combine)
            ForEach(x.deeds, id: \.self) { d in Label(d, systemImage: "checkmark").font(Fit.note.weight(.medium)).foregroundStyle(.white.opacity(0.8)).transition(.focus) }
            if !x.say.isEmpty { Uttered(text: x.say, live: x.live, font: Fit.say(wide)).lineSpacing(4).frame(maxWidth: 700, alignment: .leading).modifier(Leaves()).transition(.identity).contextMenu { Button("Copy", systemImage: "doc.on.doc") { copy(x.say) } } }
            if !x.say.isEmpty, doing == Usher.rolling { Cutting().onGeometryChange(for: CGRect.self) { let f = $0.frame(in: .global); return CGRect(x: f.minX, y: f.minY, width: min(700, x.say.count > 60 ? 700 : 480), height: f.height) } action: { Loom.shared.aim(words: $0) }.transition(.focus) }
            if x.say.isEmpty, let doing { Doing(text: doing, looked: looked, font: Fit.doing(wide), small: Fit.body).frame(maxWidth: .infinity).frame(height: max(80, high - (x.about == nil ? 130 : 160))).transition(.focus) }
            if let f = x.fault { VStack(alignment: .leading, spacing: 18) { Text(f).font(Fit.say(wide)).foregroundStyle(.white.opacity(0.85))
                if last { if spent { Link(destination: Pass.usage) { Text("Manage Usage").modifier(White()) }.buttonStyle(Give()) } else { Button(action: again) { Text("Ask Again").modifier(White()) }.buttonStyle(Give()) } } }.transition(.focus) }
            if !x.picks.isEmpty { shelf().transition(.identity) }
            if let go, last, doing == nil, !x.next.isEmpty { Ways(all: x.next, edge: side, go: go).padding(.horizontal, -side).padding(.top, x.picks.isEmpty ? 0 : -4).modifier(Leaves(low: 40)).transition(.focus) }   // on a phone they stand under the answer, where nothing is in their way
        }.coordinateSpace(.named("passage"))
    }
    private func copy(_ s: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}
/// What leaves at the top, or waits under the field, is out of focus instead of being cut off. `whole`: a row of a list, which is gone before its lower edge gets under the glass.
struct Leaves: ViewModifier { var low: CGFloat = 104, whole = false; func body(content: Content) -> some View { content.visualEffect { c, g in let f = g.frame(in: .scrollView(axis: .vertical)), h = g.bounds(of: .scrollView(axis: .vertical))?.height ?? 1e5
    let up = min(1, max(0, (4 - f.maxY) / 52)), down = whole ? min(1, max(0, (f.maxY - h + low + 4) / 40)) : min(1, max(0, (f.minY - h + low) / 56)), p = Motion.calm ? 0 : max(up, down); return c.blur(radius: p * 16).opacity(1 - p) } } }
