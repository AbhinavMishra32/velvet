import AVFoundation
import SwiftUI

/// One of a film's short videos: a trailer, a scene, a look behind it.
struct Short: Codable, Identifiable, Equatable, Sendable {
    enum Kind: Int, Codable { case trailer, teaser, clip, look, spot }
    var name: String, kind: Kind, sort: String, long: Double, url: URL, face: String?, tiny: String? = nil; var id: URL { url }   // sort: what kind it is, in words, where the name doesn't say so
    var small: String { let s = Int(long.rounded()), t = String(format: "%d:%02d", s / 60, s % 60); return sort.isEmpty ? t : sort + " · " + t }
}
/// Where they come from: the film's page of videos at Rotten Tomatoes, read once and kept for a week. Where that has next to nothing, the trailers the app knows anyway are told apart by how long they are.
enum Shorts {
    private static let room = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.atmoscinema") + "/films")
    private struct Raw: Decodable { let file: String?, title: String?, image: String?, thumbnail: String?, durationInSeconds: Long?
        struct Long: Decodable { let s: Double; init(from d: Decoder) throws { let c = try d.singleValueContainer(); s = (try? c.decode(Double.self)) ?? Double((try? c.decode(String.self)) ?? "") ?? 0 } } }
    static func of(_ t: Title) async -> [Short] {
        let id = String(t.id.prefix { $0.isLetter || $0.isNumber }); guard id.hasPrefix("tt") else { return [] }; let file = room.appendingPathComponent(id + "-reels.json")
        if let a = try? FileManager.default.attributesOfItem(atPath: file.path), let m = a[.modificationDate] as? Date, -m.timeIntervalSinceNow < 7 * 86400, let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([Short].self, from: d) { return l }
        let year = String((t.releaseInfo ?? "").prefix(4)), plain = t.name.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber || " -".contains($0) }.split(whereSeparator: { " -".contains($0) }).joined(separator: "_"); var l: [Short] = []
        for p in [await Wiki.page(t), year.count == 4 && !plain.isEmpty ? "m/\(plain)_\(year)" : nil].compactMap({ $0 }) where l.isEmpty { l = await page(p, t.name); if Task.isCancelled { return [] } }
        if l.count < 3 { for x in await others(t) where !l.contains(where: { abs($0.long - x.long) < 15 }) { l.append(x) } }; if Task.isCancelled { return [] }
        let n = l.filter { $0.kind == .trailer }.count; if n == 1 || Set(l.filter { $0.kind == .trailer }.map(\.name)).count < n { var k = 0; for i in l.indices where l[i].kind == .trailer { k += 1; l[i].name = k == 1 ? "Trailer" : "Trailer \(k)" } }
        if !l.isEmpty { try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(l) { try? d.write(to: file, options: .atomic) } }; return l
    }
    private static func page(_ p: String, _ film: String) async -> [Short] {
        guard p.hasPrefix("m/"), let u = URL(string: "https://www.rottentomatoes.com/\(p)/videos") else { return [] }; var r = URLRequest(url: u, timeoutInterval: 9); r.setValue("FilmLibrary/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200, let s = String(data: d, encoding: .utf8), let from = s.range(of: "[{\"file\""), let to = s.range(of: "</script>", range: from.lowerBound..<s.endIndex), let raw = try? JSONDecoder().decode([Raw].self, from: Data(s[from.lowerBound..<to.lowerBound].utf8)) else { return [] }
        let l = raw.compactMap { r -> Short? in
            // only what carries the film's own name: the rest is talk shows and lists
            guard let t = r.title, let f = r.file, let u = URL(string: f.components(separatedBy: "?")[0] + (f.contains("link.theplatform.com") ? "?formats=M3U+none,MPEG4" : "")),   // as a stream it starts in under a second, as a file it has to come almost whole
                 let s = r.durationInSeconds?.s, s > 12, s < 660, t.lowercased().hasPrefix(film.lowercased() + ":") else { return nil }
            let rest = t.dropFirst(film.count + 1).trimmingCharacters(in: .whitespaces), cut = rest.range(of: " - "), head = (cut.map { String(rest[..<$0.lowerBound]) } ?? rest).replacingOccurrences(of: "Exclusive ", with: "").replacingOccurrences(of: "Official ", with: "").trimmingCharacters(in: .whitespaces), low = head.lowercased()
            var name = cut.map { rest[$0.upperBound...].trimmingCharacters(in: .whitespaces) } ?? head; if name.hasSuffix(" Scene"), name.count > 12 { name.removeLast(6) }
            let (k, w): (Short.Kind, String) = low.contains("teaser") ? (.teaser, "") : low.contains("trailer") ? (.trailer, "") : low.contains("clip") ? (.clip, "Clip") : low.contains("spot") ? (.spot, "TV Spot") : low.contains("featurette") || low.contains("behind") ? (.look, "Featurette") : low.contains("first look") ? (.look, "First Look") : low.contains("preview") ? (.look, "Preview") : (.spot, "?"); guard w != "?" else { return nil }
            return Short(name: k == .teaser && cut == nil ? "Teaser" : name, kind: k, sort: name == head ? "" : w, long: s, url: u, face: r.image, tiny: r.thumbnail) }
        var seen = Set<String>(); let all = l.filter { seen.insert($0.name + $0.sort).inserted }.enumerated().sorted { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }.map(\.element); return Array(all.filter { $0.kind != .spot || all.count < 7 }.prefix(14))
    }
    private static func others(_ t: Title) async -> [Short] {
        let urls = Array((await Trailers.links(t) ?? []).prefix(5)); let long = await withTaskGroup(of: (Int, Double).self) { g in for (i, u) in urls.enumerated() { g.addTask { (i, (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0) } }; var o: [Int: Double] = [:]; for await x in g { o[x.0] = x.1 }; return o }
        var l: [Short] = []; for (i, u) in urls.enumerated() { guard let s = long[i], s.isFinite, s > 12, s < 660, !l.contains(where: { abs($0.long - s) < 15 }) else { continue }; l.append(Short(name: s < 62 ? "Teaser" : "Trailer", kind: s < 62 ? .teaser : .trailer, sort: "", long: s, url: u, face: nil)) }; return l
    }
    /// A picture out of the video itself, for those that come without one.
    static func frame(_ r: Short) async -> CGImage? { let g = AVAssetImageGenerator(asset: AVURLAsset(url: r.url)); g.maximumSize = CGSize(width: 480, height: 480); g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .init(seconds: 2, preferredTimescale: 600); g.requestedTimeToleranceAfter = .init(seconds: 2, preferredTimescale: 600); return try? await g.image(at: .init(seconds: r.long * 0.4, preferredTimescale: 600)).image }
}

/// A film's trailers and clips, right under Play. A click puts one behind the page in place of the one that runs. A click on the one that runs opens it in the whole window.
struct Snips: View {
    @ObservedObject var d: Dossier; let on: Bool, size: CGSize
    var body: some View { let high = Guide.high(size.height), tall = high - 38, wide = (tall * 16 / 9).rounded(), l = d.reels ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text(!l.isEmpty && l.allSatisfy { $0.kind.rawValue < 2 } ? "Trailers" : "Trailers & Clips").font(.system(size: 15, weight: .semibold)).foregroundStyle(Paper.ink).frame(height: 26).padding(.leading, Page.side).shadow(color: Paper.hush, radius: 6).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { if d.reels == nil { ForEach(0..<9, id: \.self) { _ in RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Paper.pill.opacity(0.6)).frame(width: wide, height: tall) } } else if let t = d.title { ForEach(l) { One(r: $0, all: l, t: t, size: CGSize(width: wide, height: tall)) } } }.padding(.horizontal, Page.side) }.scrollIndicators(.never).scrollClipDisabled().frame(height: high + 10, alignment: .top)
        }.frame(width: size.width, height: size.height, alignment: .bottomLeading).offset(y: on ? -64 : high + 120).animation(Motion.travel, value: on) }
    struct One: View {
        let r: Short, all: [Short], t: Title, size: CGSize; @ObservedObject private var p = Preview.shared; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
        var body: some View { let now = p.id == t.id && p.shown && p.still == nil && (p.reel.map { $0 == r } ?? (all.first { $0.kind.rawValue < 2 && abs($0.long - p.long) < 2.5 } == r)), shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Button { p.pick(r, t, now: now) } label: { VStack(alignment: .leading, spacing: 0) {
                ZStack { Paper.pill; if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill() } }.frame(width: size.width, height: size.height).clipShape(shape).overlay { shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }.overlay { shape.inset(by: -3.5).stroke(Paper.ink, lineWidth: 2).scaleEffect(now ? 1 : 1.06).opacity(now ? 1 : 0).animation(Motion.reach, value: now) }.scaleEffect(hand.on && !now ? 1.03 : 1)
                Text(r.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Paper.ink).lineLimit(1).padding(.top, 8); ZStack(alignment: .leading) { Text(now ? "Playing" : r.small).id(now).transition(.blurReplace) }.font(.system(size: 12)).foregroundStyle(Paper.soft).lineLimit(1).animation(Motion.small, value: now).padding(.top, 1)
            }.frame(width: size.width, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.97)).onHover { h in withAnimation(Motion.reach) { hand.on = h }; if h, !now { Task { @MainActor in try? await Task.sleep(for: .milliseconds(120)); if hand.on { p.near(r) } } } }.help(now ? "Watch It in the Whole Window" : "Play \(r.name)").accessibilityLabel("\(r.name), \(r.small)")
                .task(id: r.url) { if let f = r.face { if box.image == nil, let s = r.tiny { await box.load(s, 270, clear: false) }; await box.load(f, 480, clear: false) } else if box.image == nil { if let i = await Shorts.frame(r) { withAnimation(Motion.rise) { box.image = i } } else if !Task.isCancelled { await box.load(t.art, 480, clear: false) } } } }   // from some videos no picture can be taken: then the film's own
    }
}
