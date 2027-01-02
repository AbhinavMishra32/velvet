import SwiftUI
import AVFoundation

/// A sound or subtitle track, inside the film or from an add-on.
struct Track: Identifiable, Equatable {
    let id: String; var index = 0, codec = "", channels = 0, atmos = false, lang = "", note = "", link: String? = nil, ok = true
    var name: String { lang.isEmpty || lang == "und" ? (note.isEmpty ? "Unknown language" : note) : Track.language(lang) }
    var format: String { atmos ? "Dolby Atmos" : channels > 6 ? "7.1" : channels > 2 ? "5.1" : channels == 1 ? "Mono" : "Stereo" }
    static func language(_ c: String) -> String { Locale.current.localizedString(forLanguageCode: Locale.Language(identifier: c).languageCode?.identifier ?? c)?.localizedCapitalized ?? c.uppercased() }
    static func same(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && language(a) == language(b) }
}

/// Lines of text with their times. Reads both common subtitle formats.
struct Cue: Hashable { let from: Double, to: Double, text: String
    static func read(_ s: String) -> [Cue] {
        func time(_ x: Substring) -> Double? { let p = x.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) } } ?? []; return p.count < 2 ? nil : p.reduce(0) { $0 * 60 + $1 } }
        var out: [Cue] = []
        for block in s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n") {
            let l = block.split(separator: "\n"); guard let i = l.firstIndex(where: { $0.contains("-->") }) else { continue }; let r = l[i].components(separatedBy: "-->")
            guard r.count == 2, let a = time(Substring(r[0])), let b = time(Substring(r[1])), b > a else { continue }
            if block.range(of: "\\{[^}]*\\\\p[1-9]", options: .regularExpression) != nil { continue }   // a drawing, not words
            let t = l[(i + 1)...].joined(separator: "\n").replacingOccurrences(of: "<[^>]*>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(Cue(from: a, to: b, text: t)) }
        }
        return out
    }
}

/// The line on screen. Kept apart from the player so that only the text redraws.
final class Captions: ObservableObject {
    @Published var line = ""
    @Published var shift = 0.0
    private(set) var cues: [Cue] = []; private var known = Set<Cue>()
    func add(_ c: [Cue]) { for x in c where known.insert(x).inserted { cues.append(x) } }
    func clear() { cues = []; known = []; if !line.isEmpty { line = "" } }
    func show(at t: Double) { let t = t - shift; var seen = Set<String>(); let s = cues.filter { $0.from <= t && t < $0.to }.sorted { $0.from < $1.from }.map(\.text).filter { seen.insert($0).inserted }.joined(separator: "\n"); if s != line { line = s } }
}

struct CaptionView: View {
    @ObservedObject var c: Captions; let height: CGFloat; @AppStorage("textSize", store: Taste.store) private var size = 1.0; @AppStorage("textLook", store: Taste.store) private var look = "light"
    var body: some View { let s = max(20, height * 0.036) * size
        Text(c.line).font(.system(size: s, weight: .semibold)).multilineTextAlignment(.center).lineSpacing(2).foregroundStyle(look == "warm" ? Color(red: 1, green: 0.88, blue: 0.56) : .white)
            .padding(.horizontal, look == "plate" ? s * 0.5 : 0).padding(.vertical, look == "plate" ? s * 0.22 : 0).background(.black.opacity(look == "plate" && !c.line.isEmpty ? 0.72 : 0), in: RoundedRectangle(cornerRadius: s * 0.34, style: .continuous))
            .shadow(color: .black.opacity(0.9), radius: 1.5).shadow(color: .black.opacity(0.7), radius: 6).frame(maxWidth: 1000).padding(.horizontal, 60).allowsHitTesting(false)
    }
}

/// A row in any of the glass lists. Pointing at one lights it softly, as Mac apps do. No lines, no boxes.
struct Platter<V: View>: View {
    var on = false, enabled = true; let tap: () -> Void; @ViewBuilder let content: () -> V; @StateObject private var h = Hover()
    final class Hover: ObservableObject { @Published var on = ProcessInfo.processInfo.environment["TEST_HOVER"] != nil }
    var body: some View {
        Button(action: tap) { content().frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 11)
            .background(.white.opacity(h.on ? 0.14 : on ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
            .buttonStyle(Press()).disabled(!enabled).opacity(enabled ? 1 : 0.4).onHover { h.on = $0 }
    }
}

/// Audio or subtitles: what's in the film first, then what add-ons offer.
struct TrackList: View {
    @ObservedObject var model: PlayerModel; @ObservedObject var c: Captions; let kind: PlayerModel.Tray; var stage: CGFloat = 330; @StateObject private var more = More(); final class More: ObservableObject { @Published var on = ProcessInfo.processInfo.environment["TEST_MORE"] != nil }
    @AppStorage("range", store: Taste.store) private var range = "hdr"; @AppStorage("space", store: Taste.store) private var space = "full"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let spatial = kind == .audio && model.roomy && model.sound.contains("Atmos")
            HStack(spacing: 10) {
                if spatial, more.on { Button { withAnimation(Motion.panel) { more.on = false } } label: { Label("Adjust", systemImage: "chevron.left").font(.system(size: 17, weight: .bold)).contentShape(Rectangle()) }.buttonStyle(Press()).transition(.blurReplace) }
                else if spatial { let o = Out.name(); VStack(alignment: .leading, spacing: 2) { Text("Spatial Audio").font(.system(size: 17, weight: .bold)); Label(o.0, systemImage: o.1).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(.secondary) }.transition(.blurReplace) }
                else { Text(kind == .audio ? "Sound" : "Audio and Subtitles").font(.system(size: 17, weight: .bold)) }
                Spacer()
                if spatial, !more.on { Button { withAnimation(Motion.panel) { more.on = true } } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34).background(.white.opacity(0.10), in: .circle).contentShape(Circle()) }.buttonStyle(Press()).help("Adjust").accessibilityLabel("Adjust").transition(.blurReplace) }
                if kind == .text, model.text != nil, !model.direct { HStack(spacing: 0) { step("minus", -0.25, "Show earlier"); Text(c.shift == 0 ? "In sync" : String(format: "%+.2f s", c.shift)).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(width: 58); step("plus", 0.25, "Show later") }.background(.white.opacity(0.1), in: Capsule()) }
            }.frame(height: spatial ? 38 : 30).padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 8)
            if spatial, !more.on { StagePanel(tall: stage).padding(.horizontal, 18).transition(.blurReplace) }
            else {
            if spatial { if stage > 250 { StageView(tall: stage - 112).padding(.horizontal, 18).padding(.bottom, 10) }; StageSliders().padding(.horizontal, 24).padding(.bottom, 10); switcher("Stereo", Binding(get: { space == "stereo" }, set: { v in withAnimation(Motion.small) { model.space(v ? "stereo" : "full") } })) }
            else if kind == .audio, model.roomy { Choice(all: [("full", "Surround"), ("stereo", "Stereo")], on: space == "stereo" ? "stereo" : "full") { v in model.space(v) }.padding(.horizontal, 18).frame(height: 50, alignment: .top) }
            if kind == .text { ScrollView { LazyVStack(alignment: .leading, spacing: 2) {
                if !model.audios.isEmpty { part("Audio"); ForEach(model.audios) { t in Platter(on: model.audio == t.id, enabled: t.ok, tap: { model.hear(t) }) { label(t.name, seal: Seal.of(t.codec), [t.format, t.ok ? "" : "not supported yet", t.note].filter { !$0.isEmpty && $0 != t.name }.joined(separator: "  ·  "), model.audio == t.id) } } }
                Group {
                    part("Subtitles")
                    Platter(on: model.text == nil, tap: { model.read(nil) }) { label("Off", "", model.text == nil) }
                    ForEach(model.texts) { t in Platter(on: model.text == t.id, enabled: t.ok, tap: { model.read(t) }) { label(t.name, [t.ok ? "" : "Picture subtitles aren't supported yet", t.note == t.name ? "" : t.note].filter { !$0.isEmpty }.joined(separator: "  ·  "), model.text == t.id) } }
                    if !model.found.isEmpty { Text("From add-ons").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 14).padding(.top, 12).padding(.bottom, 4) }
                    ForEach(model.found) { t in Platter(on: model.text == t.id, tap: { model.read(t) }) { label(t.name, t.note, model.text == t.id) } }
                    if model.looking { Text("Looking for more…").font(.system(size: 13)).foregroundStyle(.secondary).padding(14) }
                    if !model.problem.isEmpty { Text(model.problem).font(.system(size: 13)).foregroundStyle(.secondary).padding(14) }
                } }.padding(.horizontal, 8).padding(.bottom, 10) }.scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 0) { ForEach([Float(1), 1.25, 1.5, 2], id: \.self) { x in Button { withAnimation(Motion.small) { model.pace = x } } label: { Text(x == 1 ? "Normal" : String(format: "%g×", x)).font(.system(size: 15, weight: model.pace == x ? .bold : .medium)).monospacedDigit().opacity(model.pace == x ? 1 : 0.55).frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityAddTraits(model.pace == x ? .isSelected : []) } }.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 10).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.horizontal, 22) }.accessibilityElement(children: .contain).accessibilityLabel("Speed") }
            Spacer(minLength: 0)
            }
        }
    }
    func part(_ n: String) -> some View { Text(n).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 16).padding(.top, 10).padding(.bottom, 4) }
    func switcher(_ n: String, _ on: Binding<Bool>) -> some View { Toggle(isOn: on) { Text(n).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).padding(.horizontal, 24).frame(height: 52) }
    func step(_ i: String, _ d: Double, _ help: String) -> some View { Button { c.shift += d } label: { Image(systemName: i).font(.system(size: 11, weight: .bold)).frame(width: 30, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help(help) }
    func label(_ a: String, seal: String = "", _ b: String, _ on: Bool) -> some View {
        HStack { VStack(alignment: .leading, spacing: 2) { Text(a).font(.system(size: 15, weight: .medium)).lineLimit(1); if !b.isEmpty || !seal.isEmpty { HStack(spacing: 7) { if !seal.isEmpty { Seal(name: seal) }; Text(b).font(.system(size: 12)).lineLimit(1).truncationMode(.middle) }.foregroundStyle(.secondary) } }; Spacer(minLength: 8); if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) } }.accessibilityAddTraits(on ? .isSelected : [])
    }
}
