import Accelerate
import SwiftUI

/// The parts of the settings, in the order they stand on the page.
enum Panel: String, Hashable, CaseIterable {
    case video, audio, languages, own, addOns, debrid, films, chatGPT, storage, history, about
    var name: String { switch self { case .video: "Video"; case .audio: "Audio"; case .languages: "Languages"; case .own: "Your Films"; case .addOns: "Add-ons"; case .debrid: "Debrid"; case .films: "Film Database"; case .chatGPT: "ChatGPT"; case .storage: "Storage"; case .history: "Watch History"; case .about: "About" } }
}

/// Where on the page of the settings you are being taken. Nil is its top.
@MainActor final class Prefs: ObservableObject {
    struct Goal: Equatable { var part: Panel?, turn = 0 }
    static let shared = Prefs(); @Published private(set) var goal = Goal()
    func go(_ p: Panel? = nil) { goal = Goal(part: p, turn: goal.turn + 1) }
}

/// The settings, in the app's own look: everything on one page on black, in the light of the film you were looking at. Nothing is behind anything else.
struct SettingsPage: View {
    @ObservedObject var b: Browser; @ObservedObject var f: Finder; @ObservedObject var d: Diary; let size: CGSize, side: CGFloat; @ObservedObject private var p = Prefs.shared; @ObservedObject private var day = Day.shared
    var body: some View {
        let w = size.width - side, art = (b.open ?? b.focus).flatMap { b.tiles[$0.id]?.art }.flatMap(Haze.of)
        ZStack(alignment: .topLeading) {
            Paper.ground
            if let art { Image(decorative: art, scale: 2).resizable().scaledToFill().frame(width: w, height: size.height * 0.7).clipped().saturation(day.light ? 1.9 : 1).brightness(day.light ? 0.42 : 0).opacity(day.light ? 0.3 : 0.34).mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom) }.offset(x: side).allowsHitTesting(false) }
            let wide = w >= 800
            ScrollViewReader { r in ScrollView { VStack(alignment: .leading, spacing: 56) {
                Text("Settings").font(.system(size: 40, weight: .bold)).padding(.bottom, -8).accessibilityAddTraits(.isHeader).id("top")
                ForEach(Panel.allCases, id: \.self) { x in let l = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    l { Text(x.name).font(.system(size: 22, weight: .bold)).padding(.top, wide ? 11 : 0).frame(width: wide ? 176 : nil, alignment: .leading).accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 0) { part(x) }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, wide ? 0 : -16) }.id(x.rawValue) }
            }.frame(maxWidth: 860, alignment: .leading).padding(.horizontal, 40).frame(maxWidth: .infinity) }
                .scrollIndicators(.never).contentMargins(.top, 76, for: .scrollContent).contentMargins(.bottom, 72, for: .scrollContent)
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 40 / max(100, size.height)), .init(color: .black, location: 72 / max(100, size.height))], startPoint: .top, endPoint: .bottom) }
                .onAppear { if let x = p.goal.part { r.scrollTo(x.rawValue, anchor: .top) } }
                .onChange(of: p.goal) { _, g in withAnimation(Motion.travel) { r.scrollTo(g.part?.rawValue ?? "top", anchor: .top) } }
            }.frame(width: w, height: size.height).offset(x: side)
        }.foregroundStyle(Paper.ink).modifier(Daylight()).frame(width: size.width, height: size.height)
    }
    @ViewBuilder private func part(_ x: Panel) -> some View { switch x {
        case .video: VideoSettings(); case .audio: AudioSettings(); case .languages: LanguageSettings(); case .own: OwnSettings(); case .addOns: AddOnSettings(f: f)
        case .debrid: DebridSettings(); case .films: FilmSettings(); case .chatGPT: ChatSettings()
        case .storage: StorageSettings(); case .history: HistorySettings(d: d); case .about: AboutSettings() } }
}

/// A film's picture as nothing but light. Made once, small, so that moving it costs nothing.
@MainActor private enum Haze { private static var last: (of: CGImage, light: CGImage)?
    static func of(_ i: CGImage) -> CGImage? { if let last, last.of === i { return last.light }; let w = 160, h = max(1, w * i.height / max(1, i.width)), n = w * 4
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue), let d = c.data else { return nil }; c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        var a = vImage_Buffer(data: d, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: n); let room = UnsafeMutableRawPointer.allocate(byteCount: n * h, alignment: 16); defer { room.deallocate() }; var b = vImage_Buffer(data: room, height: a.height, width: a.width, rowBytes: n)
        for _ in 0..<2 { vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, 41, 41, nil, vImage_Flags(kvImageEdgeExtend)); swap(&a, &b) }   // twice, so it ends where it began
        guard let l = c.makeImage() else { return nil }; last = (i, l); return l } }

/// What a line looks like: words on the left, what is chosen on the right. The one under the pointer is lit; nothing else has a frame.
private struct Entry<C: View>: View { let name: String; var note = "", lit = false; @ViewBuilder let end: C
    var body: some View { HStack(spacing: 20) { VStack(alignment: .leading, spacing: 3) { Text(name).font(.system(size: 16, weight: .medium)); if !note.isEmpty { Text(note).font(.system(size: 13)).foregroundStyle(Paper.soft).lineLimit(2) } }; Spacer(minLength: 0); end.font(.system(size: 16)) }
        .padding(.horizontal, 16).padding(.vertical, 11).frame(minHeight: 46).background(Paper.pill.opacity(lit ? 1 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle()).animation(Motion.small, value: lit) } }
private struct Said: View { let word: String; var bright = false, menu = false
    var body: some View { HStack(spacing: 8) { Text(word).monospacedDigit().contentTransition(.opacity); if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).opacity(0.7) } }.foregroundStyle(bright ? Paper.ink : Paper.soft).lineLimit(1).fixedSize() } }
/// On or off, said in a word. The whole line turns it.
private struct Turn: View { let name: String, note: String; @Binding var on: Bool; @StateObject private var hand = Hand()
    var body: some View { Button { on.toggle() } label: { Entry(name: name, note: note, lit: hand.on) { Said(word: on ? "On" : "Off", bright: on || hand.on) } }.buttonStyle(Press(deep: 0.99)).onHover { hand.on = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityHint(note).accessibilityValue(on ? "On" : "Off").accessibilityAddTraits(.isToggle).accessibilityAction { on.toggle() } } }
/// One of several, out of a menu. The whole line opens it.
private struct Pick<T: Hashable>: View { let name: String; var note = ""; let all: [(T, String)]; @Binding var on: T; @StateObject private var hand = Hand()
    private var word: String { all.first { $0.0 == on }?.1 ?? "\(on)" }
    var body: some View { Menu { Picker(name, selection: $on) { ForEach(all, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.inline).labelsHidden() } label: { Entry(name: name, note: note, lit: hand.on) { Said(word: word, bright: hand.on, menu: true) } }
        .menuStyle(.button).buttonStyle(Press(deep: 0.99)).menuIndicator(.hidden).onHover { hand.on = $0 }.accessibilityLabel(name).accessibilityValue(word) } }
/// Something that can't be taken back asks first.
private struct Erase: View { let name: String, said: String, button: String, ask: String, warn: String, off: Bool, go: () -> Void; @StateObject private var sure = Hand(); @StateObject private var hand = Hand()
    var body: some View { Button { sure.on = true } label: { Entry(name: name + "\u{2026}", lit: hand.on && !off) { Said(word: said) } }.buttonStyle(Press(deep: 0.99)).disabled(off).opacity(off ? 0.45 : 1).onHover { hand.on = $0 }
        .alert(ask, isPresented: $sure.on) { Button(button, role: .destructive, action: go); Button("Cancel", role: .cancel) {} } message: { Text(warn) } } }
private struct Word: View { let name: String; var off = false; let go: () -> Void; @StateObject private var hand = Hand()
    var body: some View { Button(action: go) { Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(hand.on && !off ? Paper.ground : Paper.ink).padding(.horizontal, 16).frame(height: 32).background(hand.on && !off ? Paper.ink : Paper.pill, in: .capsule).contentShape(Capsule()) }.buttonStyle(Press()).disabled(off).opacity(off ? 0.4 : 1).onHover { hand.on = $0 }.animation(Motion.small, value: hand.on) } }
private struct Aside: View { let text: String; init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(Paper.soft).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 8) } }

// MARK: the parts

private struct VideoSettings: View {
    @AppStorage("picture") private var picture = "best"; @AppStorage("previews") private var previews = true; @AppStorage("range", store: Taste.store) private var range = "hdr"
    var body: some View {
        Pick(name: "Streaming Quality", note: picture == "1080" ? "Uses less data. 4K versions are left out." : "Plays in 4K whenever a title offers it.", all: [("best", "Highest Available"), ("1080", "Up to 1080p")], on: Binding(get: { picture == "1080" ? "1080" : "best" }, set: { picture = $0 }))
        Turn(name: "HDR and Dolby Vision", note: "When off, HDR titles are shown in standard range.", on: Binding(get: { range != "standard" }, set: { range = $0 ? "hdr" : "standard" }))
        Turn(name: "Autoplay Trailers", note: "Silent while you browse, until you turn on the sound.", on: $previews)
    }
}

private struct AudioSettings: View {
    @AppStorage("space", store: Taste.store) private var space = "full"; @ObservedObject private var day = Day.shared
    var body: some View {
        VStack(spacing: 18) { StagePanel(); if space == "ours" { StageSliders().frame(maxWidth: 480).transition(.blurReplace) } }.frame(maxWidth: .infinity).animation(Motion.panel, value: space).padding(.vertical, day.light ? 22 : 0).foregroundStyle(.white).environment(\.colorScheme, .dark).background(Lobby.dark.opacity(day.light ? 1 : 0), in: .rect(cornerRadius: 20, style: .continuous)).padding(.bottom, 18)
        Turn(name: "Stereo Audio", note: "Plays every title in stereo, without Dolby Atmos or surround sound.", on: Binding(get: { space == "stereo" }, set: { Room.shared.choose($0 ? "stereo" : "full") }))
    }
}

private struct LanguageSettings: View {
    @AppStorage("textSize", store: Taste.store) private var size = 1.0; @AppStorage("textLook", store: Taste.store) private var look = "light"; @AppStorage("audioLanguage") private var speech = ""; @AppStorage("textLanguage") private var text = ""
    /// Yours first, then the most common ones. A language already in use is always in the list.
    private func all(_ now: String, none: String) -> [(String, String)] { var out: [String] = []; for l in Locale.preferredLanguages + ["en", "es", "fr", "de", "it", "pt", "hi", "ja", "ko", "zh", "ar", "ru", now] where !l.isEmpty && !out.contains(where: { Track.same($0, l) }) { out.append(l) }; return [("", none)] + out.map { ($0, Track.language($0)) } }
    private func line(_ name: String, none: String, _ now: Binding<String>) -> some View { let a = all(now.wrappedValue, none: none)
        return Pick(name: name, all: a, on: Binding(get: { now.wrappedValue.isEmpty ? "" : a.dropFirst().first { Track.same($0.0, now.wrappedValue) }?.0 ?? "" }, set: { now.wrappedValue = $0 })) }
    var body: some View { line("Audio Language", none: "Original Language", $speech); line("Subtitles", none: "Off", $text); Aside("Used whenever a title offers them.").padding(.bottom, 10)
        Pick(name: "Subtitle Size", all: [(0.8, "Small"), (1.0, "Standard"), (1.3, "Large"), (1.65, "Extra Large")], on: $size); Pick(name: "Subtitle Look", all: [("light", "White"), ("warm", "Warm, as in a Cinema"), ("plate", "On a Dark Plate")], on: $look) }
}

/// The folders your films lie in.
private struct OwnSettings: View {
    @ObservedObject private var own = Own.shared
    var body: some View {
        ForEach(own.folders, id: \.self) { p in let n = own.films.filter { $0.path.hasPrefix(p + "/") }.count; Entry(name: (p as NSString).lastPathComponent, note: !FileManager.default.fileExists(atPath: p) ? "Not connected" : n == 0 ? own.looking ? "Looking" : "Nothing found yet" : n == 1 ? "1 film or episode" : "\(n) films and episodes") { Word(name: "Remove") { own.remove(p) }.accessibilityLabel("Remove \((p as NSString).lastPathComponent)") } }
        Entry(name: own.folders.isEmpty ? "A folder of films" : "Another folder") { Word(name: "Choose") { own.choose?() } }
        Aside("Velvet finds out what each film is and gives it its page. Your files stay where they are. Only the names of the films are looked up.")
    }
}

private struct AddOnSettings: View {
    @ObservedObject var f: Finder
    var body: some View {
        ForEach(f.sources) { s in Entry(name: s.name, note: s.about) { Word(name: "Remove") { f.remove(s) }.accessibilityLabel("Remove \(s.name)") } }
        HStack(spacing: 12) { TextField("Add-on link", text: $f.link, prompt: Text("Paste an add-on link").foregroundStyle(Paper.soft)).textFieldStyle(.plain).labelsHidden().font(.system(size: 16)).onSubmit(f.add); Word(name: "Install", off: f.link.isEmpty, go: f.add) }.padding(.leading, 16).padding(.trailing, 7).frame(height: 46).background(Paper.pill.opacity(0.6), in: .capsule).padding(.top, f.sources.isEmpty ? 0 : 10)
        Aside(f.note.isEmpty ? "Add-ons provide the films, series and subtitles you can play. Any Stremio-compatible one works." : f.note)
    }
}

/// What stands in the field and what came of it.
@MainActor private final class Trying: ObservableObject { @Published var card = Purse.card; @Published var key = ""; @Published var note = ""; @Published var plan = ""; @Published var busy = false
    func put(_ f: (inout Purse.Card) -> Void) -> Bool { do { try Purse.set(f); card = Purse.card; return true } catch { note = "The key couldn\u{2019}t be saved."; return false } }
    /// The key is tried before it is kept.
    func connect(_ h: Debrid.House) { let k = key.trimmingCharacters(in: .whitespacesAndNewlines); guard !k.isEmpty, !busy else { return }; busy = true; note = ""
        Task { defer { busy = false }; do { let p = try await Debrid.account(h, k); if put({ $0.house = h; $0.debrid = k }) { plan = p; key = ""; Debrid.forget() } } catch { note = error.localizedDescription } } }
    func film() { let k = key.trimmingCharacters(in: .whitespacesAndNewlines); guard !k.isEmpty, !busy else { return }; busy = true; note = ""
        Task { defer { busy = false }; do { try await Tmdb.check(k); if put({ $0.film = k }) { key = ""; Task { await Shelves.more() } } } catch { note = error.localizedDescription } } }
    func ask() async { guard let h = card.house, !card.debrid.isEmpty, plan.isEmpty else { return }; do { plan = try await Debrid.account(h, card.debrid) } catch { if !Task.isCancelled { note = error.localizedDescription } } }
}
/// A place for a key, and the button that tries it.
private struct Secret: View { let hint: String; @ObservedObject var t: Trying; let go: () -> Void
    var body: some View { HStack(spacing: 12) { SecureField(hint, text: $t.key, prompt: Text(hint).foregroundStyle(Paper.soft)).textFieldStyle(.plain).labelsHidden().font(.system(size: 16)).onSubmit(go); Word(name: t.busy ? "Checking" : "Connect", off: t.busy || t.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, go: go) }
        .padding(.leading, 16).padding(.trailing, 7).frame(height: 46).background(Paper.pill.opacity(0.6), in: .capsule).padding(.top, 10) } }
/// A service of your own that hands films over from its servers.
private struct DebridSettings: View {
    @StateObject private var t = Trying(); @AppStorage("debrid.house") private var choice = Debrid.House.torbox
    var body: some View {
        Group {
            if let h = t.card.house, !t.card.debrid.isEmpty { Entry(name: h.name, note: t.plan.isEmpty ? "Connected" : t.plan) { Word(name: "Remove") { if t.put({ $0.house = nil; $0.debrid = "" }) { t.plan = ""; t.note = ""; Debrid.forget() } }.accessibilityLabel("Remove \(h.name)") }
                Turn(name: "Use Peers as Well", note: "For films \(h.name) doesn\u{2019}t have", on: Binding { t.card.peers } set: { v in _ = t.put { $0.peers = v } }) }
            else { Pick(name: "Service", all: Debrid.House.allCases.map { ($0, $0.name) }, on: $choice)
                Entry(name: "Your Key", note: "\(choice.name) shows it in your account.") { Word(name: "Show Me") { NSWorkspace.shared.open(choice.page) }.accessibilityLabel("Open \(choice.name)") }
                Secret(hint: "Paste your \(choice.name) key", t: t) { t.connect(choice) } }
            Aside(!t.note.isEmpty ? t.note : t.card.debrid.isEmpty ? "A paid service that has many films ready on its own servers, so they start sooner and don\u{2019}t depend on who shares them. The key stays on this Mac." : t.card.house?.tells == true ? "Versions that \(t.card.house?.name ?? "it") has ready say so, and are preferred." : "\(t.card.house?.name ?? "It") doesn\u{2019}t say beforehand what it has, so it is asked when you press Play.")
        }.task(id: t.card.house) { await t.ask() }
    }
}

/// TMDB, with your own free key.
private struct FilmSettings: View {
    @StateObject private var t = Trying()
    var body: some View {
        if t.card.film.isEmpty { Entry(name: "TMDB", note: "The key is free with an account there.") { Word(name: "Show Me") { NSWorkspace.shared.open(Tmdb.page) }.accessibilityLabel("Open TMDB") }; Secret(hint: "Paste your TMDB key", t: t) { t.film() } }
        else { Entry(name: "TMDB", note: "Connected") { Word(name: "Remove") { _ = t.put { $0.film = "" }; t.note = "" }.accessibilityLabel("Remove TMDB") } }
        Aside(!t.note.isEmpty ? t.note : t.card.film.isEmpty ? "Adds films from more countries, what is trending, better suggestions, everything a person made, and pictures that are missing. Some networks block TMDB\u{2019}s site; its key works in Velvet all the same." : "New rows appear on Home the next time you open Velvet.")
    }
}

/// Whose plan answers when you ask Velvet for a film.
private struct ChatSettings: View {
    @ObservedObject private var pass = Pass.shared; @ObservedObject private var talks = Usher.shared; @ObservedObject private var brain = Brain.shared
    var body: some View {
        if pass.state == .on { Entry(name: pass.name.isEmpty ? "Signed In" : pass.name, note: "Using ChatGPT plan") { Word(name: "Sign Out") { pass.signOut() } }
            Entry(name: "Plan Usage", note: "See what Velvet has used, and set a limit for it.") { Word(name: "Manage Usage") { NSWorkspace.shared.open(Pass.usage) } }
            if let m = brain.now {
                Pick(name: "Model", note: brain.chosen.isEmpty ? "Automatic uses \(m.name) right now." : "Finds your films and edits their trailers.", all: brain.models, on: Binding(get: { brain.all.contains { $0.id == brain.chosen } ? brain.chosen : "" }, set: { brain.chosen = $0 }))
                Pick(name: "Thinking Time", note: "Longer can choose and cut better. The first film is always planned quickly, so you don’t wait for it. It uses more of your plan.", all: brain.lengths, on: Binding(get: { brain.thinks }, set: { brain.effort = $0 }))
            } else { Entry(name: "Model", note: "Asking your plan which models it offers.") { EmptyView() }.onAppear { Wire.early() } } }
        else { Entry(name: "Ask Velvet for a Film", note: "Uses the plan you already have.") { if pass.state == .asking { Word(name: "Cancel") { pass.cancel() } } else { Word(name: "Continue with ChatGPT") { pass.signIn() } } } }
        Turn(name: "Sounds", note: "While you talk with Velvet", on: Binding { Chime.on } set: { Chime.on = $0; talks.objectWillChange.send() })
        if !talks.talks.isEmpty { Erase(name: "Delete Conversations", said: talks.talks.count == 1 ? "1 conversation" : "\(talks.talks.count) conversations", button: "Delete", ask: "Delete all conversations with Velvet?", warn: "They are only on this Mac, and can’t be brought back.", off: false) { talks.forget(nil) } }
        Aside(pass.note.isEmpty ? "What you say, the films Velvet looks at and what you watched lately are sent to OpenAI when you ask. Nothing is sent otherwise. The conversations are kept on this Mac." : pass.note)
    }
}

private struct StorageSettings: View {
    @AppStorage(Vault.key) private var kept = -1; @AppStorage("memory") private var memory = 256
    private static let limits = [(-1, "Automatic"), (5, "5 GB"), (10, "10 GB"), (20, "20 GB"), (50, "50 GB"), (100, "100 GB"), (200, "200 GB"), (0, "Don\u{2019}t Save Video")]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in let h = Vault.held, m = Vault.limit, used = h.formatted(.byteCount(style: .file)); VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text(used).font(.system(size: 28, weight: .bold)); Text(kept == 0 ? "saved" : "of \(m.formatted(.byteCount(style: .file)))").font(.system(size: 16)).foregroundStyle(Paper.soft) }.monospacedDigit()
                GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Paper.line); Capsule().fill(Paper.ink).frame(width: h == 0 || m <= 0 ? 0 : max(4, g.size.width * min(1, CGFloat(h) / CGFloat(m)))) } }.frame(height: 4).accessibilityHidden(true) }.padding(.horizontal, 16).padding(.top, 7).padding(.bottom, 14)
            Pick(name: "Storage Limit", all: Self.limits.contains { $0.0 == kept } ? Self.limits : Self.limits + [(kept, "\(kept) GB")], on: $kept)
            Erase(name: "Delete Saved Video", said: "", button: "Delete", ask: "Delete all saved video?", warn: "Titles will load again the next time you play them.", off: h == 0) { for j in Later.shared.jobs { Later.shared.drop(j.id) }; DispatchQueue.global(qos: .userInitiated).async { Vault.clear() } }
        } }.onChange(of: kept) { _, _ in Vault.setup() }
        Pick(name: "Streaming Buffer", note: "A larger one helps on slower connections, but uses more memory.", all: [(128, "128 MB"), (256, "256 MB"), (512, "512 MB")], on: $memory)
        Aside("Saved video doesn\u{2019}t have to load again. Titles you\u{2019}ve finished are removed first, and at least 4 GB of your disk always stays free.")
    }
}

private struct HistorySettings: View {
    @ObservedObject var d: Diary; @AppStorage("history") private var history = true; @AppStorage("alerts") private var alerts = true; @ObservedObject private var bring = Bring.shared
    var body: some View {
        Turn(name: "Save Watch History", note: "Keeps your place in everything you watch. Stored only on this Mac.", on: $history)
        Turn(name: "New Episodes", note: "Tells you when the next episode of a show you watch is out.", on: $alerts)
        Entry(name: "From Stremio", note: "Your library and everything you have seen") { Word(name: bring.busy ? "Stop" : "Bring Over") { bring.busy ? bring.stop() : bring.stremio() } }
        Entry(name: "From Trakt", note: "Out of the export you can download there") { Word(name: "Choose File", off: bring.busy) { bring.trakt() } }
        if !bring.note.isEmpty { Aside(bring.note).padding(.bottom, 10).transition(.opacity) }
        Erase(name: "Clear Watch History", said: d.visits.isEmpty ? "Nothing Saved" : "", button: "Clear", ask: "Clear your watch history?", warn: "Every title and the place you stopped will be removed from this Mac. This can\u{2019}t be undone.", off: d.visits.isEmpty) { d.clear() } }
}

private struct AboutSettings: View {
    private func fact(_ n: String, _ v: String) -> some View { Entry(name: n) { Said(word: v) } }
    var body: some View {
        fact("Velvet", "Version " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
        fact("Films, Series and People", "Stremio, TMDB"); fact("Season Names", "TVmaze"); fact("Trailers", "Trailerio")
        Aside("This product uses the TMDB API but is not endorsed or certified by TMDB.")
    }
}
