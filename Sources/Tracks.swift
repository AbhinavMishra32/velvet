import SwiftUI
import AVFoundation

/// A sound or subtitle track, inside the film or from an add-on.
struct Track: Identifiable, Equatable {
    let id: String; var index = 0, codec = "", channels = 0, atmos = false, lang = "", note = "", link: String? = nil, ok = true
    var name: String { lang.isEmpty || lang == "und" ? (note.isEmpty ? "Unknown language" : note) : Track.language(lang) }
    var format: String { atmos ? "Dolby Atmos" : codec == "dts" ? "DTS" : codec == "truehd" ? "TrueHD" : channels == 8 ? "7.1 Surround" : channels > 2 ? "5.1 Surround" : channels == 1 ? "Mono" : "Stereo" }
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
    @ObservedObject var c: Captions; let height: CGFloat
    var body: some View {
        Text(c.line).font(.system(size: max(20, height * 0.036), weight: .semibold)).multilineTextAlignment(.center).lineSpacing(2).foregroundStyle(.white)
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
    @ObservedObject var model: PlayerModel; @ObservedObject var c: Captions; let kind: PlayerModel.Tray
    @AppStorage("range", store: Taste.store) private var range = "hdr"; @AppStorage("space", store: Taste.store) private var space = "full"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(kind == .audio ? model.bright ? "Sound and Picture" : "Audio" : "Subtitles").font(.system(size: 17, weight: .bold)); Spacer()
                if kind == .text, model.text != nil, !model.direct { HStack(spacing: 0) { step("minus", -0.25, "Show earlier"); Text(c.shift == 0 ? "In sync" : String(format: "%+.2f s", c.shift)).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(width: 58); step("plus", 0.25, "Show later") }.background(.white.opacity(0.1), in: Capsule()) }
            }.frame(height: 30).padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 8)
            if kind == .audio, model.roomy {
                Picker("Sound", selection: Binding(get: { space }, set: { model.space(stereo: $0 == "stereo") })) { Text(model.sound.contains("Atmos") ? "Dolby Atmos" : "Surround").tag("full"); Text("Stereo").tag("stereo") }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.large).padding(.horizontal, 20).frame(height: 48, alignment: .top)
            }
            ScrollView { LazyVStack(alignment: .leading, spacing: 2) {
                if kind == .audio { ForEach(model.audios) { t in Platter(on: model.audio == t.id, enabled: t.ok, tap: { model.hear(t) }) { label(t.name, [t.format, t.ok ? "" : "not supported yet", t.note].filter { !$0.isEmpty && $0 != t.name }.joined(separator: "  ·  "), model.audio == t.id) } } }
                else {
                    Platter(on: model.text == nil, tap: { model.read(nil) }) { label("Off", "", model.text == nil) }
                    ForEach(model.texts) { t in Platter(on: model.text == t.id, enabled: t.ok, tap: { model.read(t) }) { label(t.name, [t.ok ? "" : "Picture subtitles aren't supported yet", t.note == t.name ? "" : t.note].filter { !$0.isEmpty }.joined(separator: "  ·  "), model.text == t.id) } }
                    if !model.found.isEmpty { Text("From add-ons").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 14).padding(.top, 12).padding(.bottom, 4) }
                    ForEach(model.found) { t in Platter(on: model.text == t.id, tap: { model.read(t) }) { label(t.name, t.note, model.text == t.id) } }
                    if model.looking { Text("Looking for more…").font(.system(size: 13)).foregroundStyle(.secondary).padding(14) }
                    if !model.problem.isEmpty { Text(model.problem).font(.system(size: 13)).foregroundStyle(.secondary).padding(14) }
                } }.padding(.horizontal, 8).padding(.bottom, 10) }.scrollBounceBehavior(.basedOnSize)
            if kind == .audio, model.bright {
                Toggle(isOn: Binding(get: { range != "standard" }, set: { range = $0 ? "hdr" : "standard" })) { Text(model.picture.contains("Dolby Vision") ? "Dolby Vision" : "HDR").font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }
                    .toggleStyle(.switch).padding(.horizontal, 24).frame(height: 58, alignment: .center)
            }
        }
    }
    func step(_ i: String, _ d: Double, _ help: String) -> some View { Button { c.shift += d } label: { Image(systemName: i).font(.system(size: 11, weight: .bold)).frame(width: 30, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help(help) }
    func label(_ a: String, _ b: String, _ on: Bool) -> some View {
        HStack { VStack(alignment: .leading, spacing: 2) { Text(a).font(.system(size: 15, weight: .medium)).lineLimit(1); if !b.isEmpty { Text(b).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) } }; Spacer(minLength: 8); if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) } }.accessibilityAddTraits(on ? .isSelected : [])
    }
}
