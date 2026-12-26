import SwiftUI
import Vision

/// What a film or a series has won. How many comes with Stremio's catalogue and is there at once; what for, and who, comes from Wikidata a moment later. What neither knows is left out, never guessed.
struct Honour: Identifiable, Equatable {
    struct Line: Equatable { let what: String, who: String }
    let id: String; var won = true, count = 0, year: Int?, lines: [Line] = []   // a count of 0: nobody vouches for the number, so none is shown
    var kin: Kin { Self.kins.first { $0.id == id }! }
    var top: String { [year.map(String.init), won ? "Winner" : "Nominee"].compactMap { $0 }.joined(separator: " ") }
    var big: String { count > 1 ? "\(count) \(kin.many)" : count == 1 ? "1 \(kin.single)" : kin.name }
    var tag: String { [year.map(String.init), kin.name, won ? "Winner" : "Nominee"].compactMap { $0 }.joined(separator: " ") }

    struct Kin { let id: String, many: String, single: String, name: String, starts: [String] }
    static let kins = [Kin(id: "Oscar", many: "Oscars®", single: "Oscar®", name: "Oscar®", starts: ["Academy Award"]), Kin(id: "Primetime Emmy", many: "Emmys®", single: "Emmy®", name: "Emmy®", starts: ["Primetime Emmy Award"]), Kin(id: "Golden Globe", many: "Golden Globes®", single: "Golden Globe®", name: "Golden Globe®", starts: ["Golden Globe Award"]), Kin(id: "BAFTA", many: "BAFTAs", single: "BAFTA", name: "BAFTA", starts: ["BAFTA Award", "British Academy Television Award"])]
        + [("Cannes Film Festival", ["Palme d'Or", "Cannes"]), ("Venice Film Festival", ["Golden Lion", "Volpi Cup"]), ("Berlinale", ["Golden Bear", "Silver Bear"]), ("National Film Award", ["National Film Award"]), ("Filmfare Award", ["Filmfare"]), ("Critics’ Choice Award", ["Critics' Choice"]), ("Screen Actors Guild Award", ["Screen Actors Guild Award"]), ("César", ["César Award"]), ("Independent Spirit Award", ["Independent Spirit Award"]), ("Annie Award", ["Annie Award"]), ("Saturn Award", ["Saturn Award"])].map { Kin(id: $0.0, many: $0.0 + "s", single: $0.0, name: $0.0, starts: $0.1) }
    private static let first = ["Best Picture", "Best Film", "Best Motion Picture", "Outstanding", "Best Television Series", "Best Director", "Best Actor", "Best Actress", "Best Supporting", "Screenplay", "Cinematography", "Original Score", "Film Editing"]

    /// "Won 6 Oscars. 246 wins & 240 nominations total", as the catalogue puts it.
    static func told(_ s: String) -> Honour? {
        guard let m = s.firstMatch(of: #/(Won|Nominated for) (\d+) ([^.]+)/#), let n = Int(m.2), let k = kins.first(where: { m.3.hasPrefix($0.id) }) else { return nil }
        return Honour(id: k.id, won: m.1 == "Won", count: n)
    }
    static func total(_ s: String) -> String { guard let m = s.firstMatch(of: #/(\d+) wins?( & (\d+) nominations?)?/#) else { return "" }; let w = "\(m.1) win\(m.1 == "1" ? "" : "s")"; return m.3.map { "\(w) and \($0) nomination\($0 == "1" ? "" : "s")" } ?? w }

    /// Everything known about it, the most important first.
    static func all(_ t: Title, _ awards: String, _ known: Wiki.Film?) -> [Honour] {
        let lead = told(awards); guard let rows = known?.prizes, !rows.isEmpty else { return [lead].compactMap { $0 } }
        let out = Int(t.releaseInfo?.prefix(4) ?? "") ?? 0; var list: [Honour] = []
        for k in kins { let mine = rows.filter { r in k.starts.contains { r.name.hasPrefix($0) } }, wins = mine.filter(\.won), ours = lead?.id == k.id ? lead : nil
            let won = ours?.won ?? !wins.isEmpty, use = won ? wins : mine; guard ours != nil || !use.isEmpty else { continue }
            var order: [String] = [], who: [String: [String]] = [:]
            for r in use { let a = r.name, c = a.range(of: " for ").map { String(a[$0.upperBound...]) } ?? a, what = c.replacingOccurrences(of: "Best Writing, ", with: "Best "); if who[what] == nil { order.append(what); who[what] = [] }; for w in r.who where who[what]?.contains(w) == false { who[what]?.append(w) } }
            func place(_ s: String) -> Int { first.firstIndex { s.contains($0) } ?? 99 }
            let lines = order.sorted { (place($0), $0) < (place($1), $1) }.map { w in let n = who[w] ?? []; return Line(what: w, who: n.count > 2 || place(w) < 5 ? "" : n.sorted().joined(separator: " & ")) }   // a best picture belongs to nobody alone, and a crowd of names says nothing
            let year = t.type == "movie" && k.id == "Oscar" ? use.compactMap(\.year).first { (1...2).contains($0 - out) } : nil
            list.append(Honour(id: k.id, won: won, count: ours?.count ?? 0, year: year, lines: Array(lines.prefix(max(1, ours?.count ?? 99))))) }
        return list.filter(\.won) + list.filter { !$0.won }
    }
}

/// Laurels as on Apple's TV app, in its sizes: when, what, and below it for what.
struct Wreath: View {
    let h: Honour; var most = 2, ink = Lines.first, even = false   // even: one line below, as everything beside it has
    var body: some View {
        VStack(spacing: 0) {
            Text(h.top).frame(height: 19)
            HStack(spacing: 9.5) { Image(systemName: "laurel.leading").resizable().scaledToFit().frame(height: 48.5); Text(h.big).font(.system(size: 19, weight: .medium)); Image(systemName: "laurel.trailing").resizable().scaledToFit().frame(height: 48.5) }
            if even { Text(h.lines.first?.what ?? (h.big.contains("Oscar") ? "Academy Awards" : " ")).foregroundStyle(Paper.soft).frame(height: 19) } else { ForEach(Array(h.lines.prefix(most).enumerated()), id: \.offset) { i, l in VStack(spacing: 0) { if !l.who.isEmpty { Text(l.who).frame(height: 19) }; Text(l.what).frame(height: 19) }.padding(.top, i == 0 ? 0 : 19) } }
        }.font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(ink).accessibilityElement(children: .combine)
    }
}

/// The laurels hang over the film's picture until its trailer begins. The Mac looks for the faces first, and they hang where there is none.
struct Laurels: View {
    @ObservedObject var d: Dossier; @ObservedObject private var p = Preview.shared; let on: Bool, size: CGSize; @Environment(\.scene) private var scene; @StateObject private var o = Own()
    final class Own: ObservableObject { @Published var faces: [CGRect]?; var of: String? }
    static let box = CGSize(width: 236, height: 156)
    var body: some View { let at = scene.flatMap { s in o.of == d.title?.id ? o.faces.flatMap { Self.place($0, picture: CGSize(width: s.width, height: s.height), in: size) } : nil }, up = on && d.told && at != nil && !(p.shown && p.still == nil) && !p.wide && p.reel == nil
        ZStack(alignment: .topLeading) { Color.clear; if let h = d.prizes.first { Wreath(h: h).shadow(color: .black.opacity(0.5), radius: 7).frame(width: Self.box.width).offset(x: at?.x ?? size.width - 280, y: up ? at?.y ?? 84 : -240).animation(up ? Motion.rise : Motion.sink, value: up).transition(.identity) } }
            .allowsHitTesting(false).accessibilityHidden(!up).task(id: "\(d.title?.id ?? "")\(scene != nil)") { guard let i = scene, let t = d.title?.id, o.of != t else { return }; let f = await Self.faces(i); if !Task.isCancelled { o.of = t; o.faces = f } }
    }
    /// The faces on a picture, from its upper left corner, as parts of its size.
    static func faces(_ i: CGImage) async -> [CGRect] { ((try? await DetectFaceRectanglesRequest().perform(on: i)) ?? []).map { let b = $0.boundingBox.cgRect; return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) } }
    /// As far to the upper right as the faces allow, and never over the film's own words. Nowhere is an answer too.
    static func place(_ faces: [CGRect], picture i: CGSize, in s: CGSize) -> CGPoint? {
        let k = max(s.width * 1.08 / i.width, s.height * 1.02 / i.height), x0 = (s.width - i.width * k) / 2, y0 = (s.height - i.height * k) / 2
        let taken = faces.map { f in CGRect(x: x0 + f.minX * i.width * k, y: y0 + f.minY * i.height * k, width: f.width * i.width * k, height: f.height * i.height * k) }.map { $0.insetBy(dx: -$0.width * 0.22, dy: -$0.height * 0.3) }
        var best: (CGPoint, CGFloat)?; let right = s.width - box.width - 44
        for x in stride(from: right, through: s.width * 0.36, by: -24) { for y in stride(from: CGFloat(84), through: max(84, s.height * 0.5 - box.height), by: 24) { let c = right - x + (y - 84) * 1.4; if c < best?.1 ?? .infinity, !taken.contains(where: { $0.intersects(CGRect(origin: CGPoint(x: x, y: y), size: box)) }) { best = (CGPoint(x: x, y: y), c) } } }
        return best?.0
    }
}

private struct HonourKey: EnvironmentKey { static let defaultValue: Honour? = nil }
extension EnvironmentValues { var honour: Honour? { get { self[HonourKey.self] } set { self[HonourKey.self] = newValue } } }

/// What a film is worth: what the critics say, what everybody says, and what it has won. One line, all in the same measure.
struct Worth: View {
    let imdb: String, film: Wiki.Film?, prizes: [Honour]
    var body: some View { ScrollView(.horizontal) { HStack(alignment: .top, spacing: 54) {
        if let f = film?.fresh { mark("Tomatometer", film?.reviews.map { "\($0.formatted()) reviews" } ?? "") { Tomato(fresh: f, high: 27); Text("\(f)%") }.transition(.settle) }
        if !imdb.isEmpty { mark("IMDb", "out of 10") { Text(imdb) } }
        ForEach(prizes) { Wreath(h: $0, ink: Paper.ink, even: true).transition(.settle) }
    }.padding(.horizontal, Page.side) }.scrollIndicators(.never).frame(height: 88, alignment: .top) }
    /// The same three lines as a prize: what it is, how much, and out of what.
    private func mark<C: View>(_ name: String, _ note: String, @ViewBuilder _ big: () -> C) -> some View { VStack(spacing: 0) { Text(name).frame(height: 19); HStack(spacing: 8) { big() }.font(.system(size: 28, weight: .bold)).monospacedDigit().frame(height: 48.5); Text(note).foregroundStyle(Paper.soft).frame(height: 19) }.font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(Paper.ink).accessibilityElement(children: .combine) }
}
