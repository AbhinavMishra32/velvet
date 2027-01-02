import Foundation

/// What a copy was made from, read out of its file name the way somebody who knows them would read it. Everything up to the year, the episode or the resolution is the film's own name, so a film called "Cam" is no cinema recording.
enum Make: String, CaseIterable {
    case cam, screener, remux, disc, web, tv, dvd, plain
    /// What nobody wants to start by accident.
    var poor: Bool { self == .cam || self == .screener }
    var label: String { switch self { case .cam: "CAM"; case .screener: "SCREENER"; case .remux: "REMUX"; case .disc: "BLU-RAY"; case .web: "WEB"; case .tv: "TV"; case .dvd: "DVD"; case .plain: "" } }
    var icon: String { switch self { case .cam: "video.fill"; case .screener: "eye.fill"; case .remux: "opticaldisc.fill"; case .disc, .dvd: "opticaldisc"; case .web: "play.rectangle.fill"; case .tv: "tv"; case .plain: "" } }
    /// Two or three words, beside a version.
    var origin: String { switch self { case .cam: "Filmed in a cinema"; case .screener: "Preview copy"; case .remux: "Disc copy"; case .disc: "From Blu-ray"; case .web: "From streaming"; case .tv: "From TV"; case .dvd: "From DVD"; case .plain: "" } }
    /// One sentence for somebody who has never heard of any of this.
    var say: String { switch self { case .cam: "Filmed in a cinema, so expect a poor picture and sound"; case .screener: "An early preview copy, often with marks in the picture"; case .remux: "The disc’s own picture and sound, untouched"; case .disc: "Made from the Blu-ray"; case .web: "From a streaming service"; case .tv: "Recorded from TV"; case .dvd: "Made from the DVD"; case .plain: "" } }
    /// What stands where the resolution would: how sharp such a copy claims to be means nothing.
    var instead: String { self == .cam ? "Cinema recording" : self == .screener ? "Screener" : "" }
    static func named(_ resolution: String) -> Make? { allCases.first { $0.poor && $0.instead == resolution } }

    // sure: nobody names a film like this. short: could be part of a name, so it only counts behind the film's own name.
    private static let words: [(Make, sure: String, short: String)] = [
        (.cam, "cam-?rip|hd-?cam|hq-?cam|cam-?hd|tele-?sync|hd-?ts|ts-?rip|pdvd|pre-?dvd(rip)?|tele-?cine|hd-?tc", "cam|ts|tc"),
        (.screener, "(dvd|bd|web|hd)-?scr|(dvd|bd|web)-?screener", "scr|screener"),
        (.remux, "(bd|uhd|dvd)?-?remux", ""), (.disc, "blu-?ray|(bd|br|uhd)-?rip|bdmv", "bd|bd25|bd50|bd66|bd100"),
        (.web, "web-?(dl|rip|dlrip)", "web|amzn|nf|dsnp|hmax|atvp"), (.tv, "(hd|pd|ds|sat|u?hd)-?tv(rip)?|tv-?rip", "dsr"), (.dvd, "dvd-?(rip|r|5|9)?", ""), (.disc, "", "uhd")]
    private static func has(_ p: String, _ t: String) -> Bool { !p.isEmpty && t.range(of: "(?<![a-z0-9])(\(p))(?![a-z0-9])", options: .regularExpression) != nil }
    /// `names`: file names, one in each line. `tags`: what the add-on says about it, where there is no film's name.
    static func read(_ names: String, tags: String = "") -> Make {
        let l = names.lowercased().split(separator: "\n").map { String($0).replacingOccurrences(of: "\\.(mkv|mp4|m4v|avi|mov|ts|m2ts|webm)$", with: "", options: .regularExpression).replacingOccurrences(of: "_", with: ".") }, tags = tags.lowercased()
        let tails = l.compactMap { s in s.range(of: "(?<![a-z0-9])((19|20)[0-9]{2}|s[0-9]{1,2}[ .]?e[0-9]{1,3}|[0-9]{3,4}[pi]|4k)(?![a-z0-9])", options: .regularExpression).map { String(s[$0.lowerBound...]) } }
        return words.first { w in l.contains { has(w.sure, $0) } || tails.contains { has(w.short, $0) } || has(w.sure, tags) || has(w.short, tags) }?.0 ?? .plain
    }
}
