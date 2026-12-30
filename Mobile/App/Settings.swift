import SwiftUI

/// Settings the way the phone's own are made: short groups on black, one line a row, a real switch where something is on or off, and a page of its own for what needs one. An explanation stands under its group, never in the rows.
struct SettingsView: View {
    @ObservedObject private var pass = Pass.shared; @ObservedObject private var talks = Usher.shared; @ObservedObject private var brain = Brain.shared; @AppStorage("talk.sounds") private var sounds = true; @Own private var forgetting = false
    @EnvironmentObject private var finder: Finder; @ObservedObject private var diary = Diary.shared; @AppStorage("name") private var name = ""; @Environment(\.horizontalSizeClass) private var width
    @AppStorage("autoTrailers") private var trailers = true; @AppStorage(Aim.key) private var framed = true; @AppStorage("history") private var history = true; @AppStorage("picture") private var picture = "best"; @AppStorage("kept") private var kept = 1
    @Own private var held: Int64 = 0; @Own private var clearing = false; @Own private var emptying = false
    private var hours: Double { diary.visits.reduce(0) { $0 + $1.seen } / 3600 }
    private var seen: String { guard !diary.visits.isEmpty else { return "Account" }; let n = Set(diary.visits.map(\.title.id)).count, h = hours < 10 ? hours.formatted(.number.precision(.fractionLength(1))) : Int(hours).formatted(); return hours < 0.1 ? "\(n) watched" : "\(n) watched  ·  \(h) hours" }
    var body: some View {
        List {
            Section { NavigationLink { AccountView() } label: { HStack(spacing: 14) { Face(name: name, size: 58); VStack(alignment: .leading, spacing: 3) { Text(name.isEmpty ? "Your Name" : name).font(.title3.weight(.semibold)); Text(seen).font(.subheadline).foregroundStyle(.secondary) } }.padding(.vertical, 6) } }.listRowBackground(Shade.row)
            Section { Picker(selection: $picture) { Text("Best").tag("best"); Text("Up to 1080p").tag("1080") } label: { Tag("Picture Quality", "sparkles.tv") }.tint(.white.opacity(0.6)); Toggle(isOn: $trailers) { Tag("Autoplay Trailers", "play.rectangle") }; if Bench.phone { Toggle(isOn: $framed) { Tag("In Frame", "person.fill.viewfinder") } } } header: { Above("Playback") } footer: { Text(Bench.phone ? "Best plays in 4K when there is one, and needs a fast connection. In Frame keeps whoever a trailer is about in the picture." : "Best plays in 4K when there is one, and needs a fast connection.") }.listRowBackground(Shade.row)
            Section { NavigationLink { AddonsView() } label: { LabeledContent { Text(finder.sources.count.formatted()) } label: { Tag("Add-ons", "puzzlepiece.extension") } }; NavigationLink { DebridView() } label: { Tag("Debrid", "bolt") }; NavigationLink { FilmsView() } label: { Tag("Film Database", "film.stack") } } header: { Above("Sources") }.listRowBackground(Shade.row)
            Section { if pass.state == .on { LabeledContent { Button("Sign Out") { pass.signOut() }.foregroundStyle(Shade.warn) } label: { Tag(pass.name.isEmpty ? "Signed In" : pass.name, "person.crop.circle") }; Link(destination: Pass.usage) { Tag("Manage Usage", "gauge.with.dots.needle.50percent") }
                    if brain.now != nil {
                        Picker(selection: Binding(get: { brain.all.contains { $0.id == brain.chosen } ? brain.chosen : "" }, set: { brain.chosen = $0 })) { ForEach(brain.models, id: \.0) { Text($0.1).tag($0.0) } } label: { Tag("Model", "sparkles") }.tint(.white.opacity(0.6))
                        Picker(selection: Binding(get: { brain.thinks }, set: { brain.effort = $0 })) { ForEach(brain.lengths, id: \.0) { Text($0.1).tag($0.0) } } label: { Tag("Thinking Time", "hourglass") }.tint(.white.opacity(0.6)) } } else { Button { if pass.state == .asking { pass.cancel() } else { pass.signIn() } } label: { Tag(pass.state == .asking ? "Cancel Signing In" : "Continue with ChatGPT", "person.crop.circle") } }
                Toggle(isOn: $sounds) { Tag("Sounds", "music.note") }; Button("Delete Conversations", role: .destructive) { forgetting = true }.foregroundStyle(talks.talks.isEmpty ? Color.secondary : Shade.warn).disabled(talks.talks.isEmpty)
            } header: { Above("Ask Velvet") } footer: { Text(pass.note.isEmpty ? "Uses your ChatGPT plan. What you say, the films Velvet looks at and what you watched lately are sent to OpenAI when you ask. The conversations stay on this device. Thinking Time is for the later films; the first one is always planned quickly." : pass.note) }.listRowBackground(Shade.row)
            Section {
                if kept > 0 { Room(held: held, limit: Int64(kept) * 1_000_000_000).padding(.vertical, 6) }
                Picker(selection: .init(get: { kept }, set: { kept = $0; Task.detached { Vault.setup() } })) { ForEach(Lean.sizes, id: \.0) { Text($0.1).tag($0.0) } } label: { Tag("Keep Up To", "internaldrive") }.tint(.white.opacity(0.6))
                Button("Delete Kept Films", role: .destructive) { emptying = true }.foregroundStyle(held < 1_000_000 ? Color.secondary : Shade.warn).disabled(held < 1_000_000)
            } header: { Above("Storage") } footer: { Text("What you have watched stays on this device for a while, so it starts at once. The oldest goes first.") }.listRowBackground(Shade.row)
            Section { Toggle(isOn: $history) { Tag("Remember What I Watch", "clock") }; Button("Clear History", role: .destructive) { clearing = true }.foregroundStyle(diary.visits.isEmpty ? Color.secondary : Shade.warn).disabled(diary.visits.isEmpty) } header: { Above("History") } footer: { Text("Your history stays on this device.") }.listRowBackground(Shade.row)
            Section {} footer: { VStack(spacing: 6) { Text("Velvet \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").fontWeight(.semibold); Text("Films, series and people from Stremio and TMDB. Season names from TVmaze. Trailers from Trailerio and Rotten Tomatoes. This product uses the TMDB API but is not endorsed or certified by TMDB.") }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 4) }
        }.modifier(Shade()).navigationTitle("Settings").navigationBarTitleDisplayMode(width == .regular ? .inline : .large).onAppear { held = Vault.held; Wire.early() }
            .confirmationDialog("Delete all conversations with Velvet?", isPresented: $forgetting, titleVisibility: .visible) { Button("Delete Conversations", role: .destructive) { talks.forget(nil) } } message: { Text("This can't be undone.") }
            .confirmationDialog("Clear your whole history?", isPresented: $clearing, titleVisibility: .visible) { Button("Clear History", role: .destructive) { diary.clear() } } message: { Text("This can't be undone.") }
            .confirmationDialog("Delete all kept films?", isPresented: $emptying, titleVisibility: .visible) { Button("Delete Kept Films", role: .destructive) { Task { await Task.detached { Vault.clear() }.value; withAnimation(.smooth) { held = Vault.held } } } } message: { Text("They load again when you play them.") }
    }
}
/// What the settings' pages have in common.
struct Shade: ViewModifier { static let row = Color(white: 0.095), warn = Color(red: 1, green: 0.32, blue: 0.32), velvet = Color(red: 0.72, green: 0.11, blue: 0.17), sign = Color(red: 0.90, green: 0.20, blue: 0.26)
    func body(content: Content) -> some View { content.listStyle(.insetGrouped).scrollContentBackground(.hidden).tint(Self.velvet).frame(maxWidth: 720).frame(maxWidth: .infinity).background(.black).environment(\.colorScheme, .dark).scrollIndicators(.hidden) } }
private struct Above: View { let t: String; init(_ t: String) { self.t = t }; var body: some View { Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6)).textCase(nil) } }
private struct Tag: View { let t: String, i: String; init(_ t: String, _ i: String) { self.t = t; self.i = i }
    var body: some View { Label { Text(t).foregroundStyle(.white) } icon: { Image(systemName: i).font(.system(size: 17, weight: .regular)).foregroundStyle(.white.opacity(0.8)) } } }
/// How much of the room for films is taken.
private struct Room: View { let held: Int64, limit: Int64
    var body: some View { let p = min(1, Double(held) / Double(max(1, limit))); VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) { Text(held < 1_000_000 ? "Nothing kept" : held.formatted(.byteCount(style: .file))); Spacer(); Text("of \(limit.formatted(.byteCount(style: .file)))").foregroundStyle(.secondary) }.monospacedDigit()
        GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.12)); if held >= 1_000_000 { Capsule().fill(.white).frame(width: max(6, g.size.width * p)) } } }.frame(height: 6) }.accessibilityElement(children: .combine) } }
/// A key of your own is tried before it is kept.
@MainActor private final class Trying: ObservableObject { @Published var card = Purse.card; @Published var key = ""; @Published var note = ""; @Published var plan = ""; @Published var busy = false
    func put(_ f: (inout Purse.Card) -> Void) -> Bool { do { try Purse.set(f); card = Purse.card; return true } catch { note = "The key couldn\u{2019}t be saved."; return false } }
    func connect(_ go: @escaping (String) async throws -> Void) { let k = key.trimmingCharacters(in: .whitespacesAndNewlines); guard !k.isEmpty, !busy else { return }; busy = true; note = ""; Task { defer { busy = false }; do { try await go(k); key = "" } catch { note = error.localizedDescription } } }
}
private struct Secret: View { @ObservedObject var t: Trying; let go: () -> Void
    var body: some View { HStack(spacing: 10) { SecureField("", text: $t.key, prompt: Text("Your key").foregroundStyle(.white.opacity(0.4))).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(go)
        if t.busy { ProgressView() } else if t.key.isEmpty { PasteButton(payloadType: String.self) { s in Task { @MainActor in t.key = s.first ?? "" } }.labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small) } else { Button("Connect", action: go).fontWeight(.semibold).foregroundStyle(.white).buttonStyle(.borderless) } }.frame(minHeight: 32) } }
/// A service that hands films over from its own servers.
struct DebridView: View { @StateObject private var t = Trying(); @AppStorage("debrid.house") private var choice = Debrid.House.torbox
    var body: some View { List {
        if let h = t.card.house, !t.card.debrid.isEmpty {
            Section { LabeledContent(h.name) { Text(t.plan.isEmpty ? "Connected" : t.plan) }; Toggle("Use Peers as Well", isOn: Binding(get: { t.card.peers }, set: { v in _ = t.put { $0.peers = v } })); Button("Remove", role: .destructive) { if t.put({ $0.house = nil; $0.debrid = "" }) { t.plan = ""; t.note = ""; Debrid.forget() } }.foregroundStyle(Shade.warn) } footer: { Text(t.note.isEmpty ? "Peers are used for films \(h.name) doesn\u{2019}t have." : t.note) }.listRowBackground(Shade.row)
                .task { guard t.plan.isEmpty else { return }; do { t.plan = try await Debrid.account(h, t.card.debrid) } catch { if !Task.isCancelled { t.note = error.localizedDescription } } }
        } else {
            Section { Picker("Service", selection: $choice) { ForEach(Debrid.House.allCases) { Text($0.name).tag($0) } }.tint(.white.opacity(0.6)); Link("Show My Key", destination: choice.page); Secret(t: t) { let h = choice; t.connect { k in let p = try await Debrid.account(h, k); if t.put({ $0.house = h; $0.debrid = k }) { t.plan = p; Debrid.forget() } } } } footer: { Text(t.note.isEmpty ? "A paid service that has many films ready on its own servers, so they start sooner and don\u{2019}t depend on who shares them. The key stays on this device." : t.note) }.listRowBackground(Shade.row) }
    }.modifier(Shade()).navigationTitle("Debrid").navigationBarTitleDisplayMode(.inline) } }
/// TMDB, with your own free key.
struct FilmsView: View { @StateObject private var t = Trying()
    var body: some View { List { Section { if t.card.film.isEmpty { Link("Get a Free Key", destination: Tmdb.page); Secret(t: t) { t.connect { k in try await Tmdb.check(k); if t.put({ $0.film = k }) { Task { await Shelves.more() } } } } } else { LabeledContent("TMDB") { Text("Connected") }; Button("Remove", role: .destructive) { _ = t.put { $0.film = "" } }.foregroundStyle(Shade.warn) } }
        footer: { Text(!t.note.isEmpty ? t.note : t.card.film.isEmpty ? "Adds films from more countries, what is trending, and pictures that are missing." : "New rows appear on Home the next time you open Velvet.") }.listRowBackground(Shade.row) }.modifier(Shade()).navigationTitle("Film Database").navigationBarTitleDisplayMode(.inline) } }
/// Where films and subtitles come from. A link can hold a private key, so it is never shown again.
struct AddonsView: View { @EnvironmentObject private var finder: Finder; @Own private var leaving: Source?; @FocusState private var typing: Bool
    var body: some View {
        List {
            Section { HStack(spacing: 10) { TextField("", text: $finder.link, prompt: Text("Add-on link").foregroundStyle(.white.opacity(0.4))).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).submitLabel(.done).focused($typing).onSubmit(add)
                if finder.link.isEmpty { PasteButton(payloadType: String.self) { s in Task { @MainActor in finder.link = s.first ?? "" } }.labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small) } else { Button("Add", action: add).fontWeight(.semibold).foregroundStyle(.white).buttonStyle(.borderless) } }.frame(minHeight: 32)
            } footer: { Text(finder.note.isEmpty ? "Copy the link on the add-on's own page, then paste it here." : finder.note) }.listRowBackground(Shade.row)
            if !finder.sources.isEmpty { Section { ForEach(finder.sources) { s in LabeledContent { Text(s.plays == false ? "Subtitles" : s.texts == true ? "Films, subtitles" : "Films") } label: { Text(s.name) }
                .swipeActions(allowsFullSwipe: false) { Button("Remove", role: .destructive) { leaving = s } }.contextMenu { Button("Remove Add-on", systemImage: "trash", role: .destructive) { leaving = s } } } } header: { Above("Installed") } footer: { Text("Swipe left on one to remove it.") }.listRowBackground(Shade.row) }
        }.modifier(Shade()).scrollDismissesKeyboard(.interactively).navigationTitle("Add-ons").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Remove \(leaving?.name ?? "")?", isPresented: .init(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) { Button("Remove Add-on", role: .destructive) { if let s = leaving { finder.remove(s) }; leaving = nil } }
    }
    private func add() { typing = false; finder.add() }
}
