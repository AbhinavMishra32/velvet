import Foundation

/// Which languages a copy says it can be heard in. Sources tell it with flags, or the file's name does with a word in capitals.
enum Tongues {
    private static let words: [String: String] = ["ENG": "en", "ENGLISH": "en", "RUS": "ru", "RUSSIAN": "ru", "UKR": "uk", "ITA": "it", "ITALIAN": "it", "FRENCH": "fr", "TRUEFRENCH": "fr", "VFF": "fr", "VFQ": "fr", "GERMAN": "de", "GER": "de",
        "SPANISH": "es", "CASTELLANO": "es", "LATINO": "es", "ESP": "es", "HINDI": "hi", "HIN": "hi", "TAMIL": "ta", "TELUGU": "te", "JAPANESE": "ja", "JPN": "ja", "KOREAN": "ko", "KOR": "ko", "CHINESE": "zh", "POLISH": "pl", "DUBPL": "pl", "TURKISH": "tr", "PORTUGUESE": "pt", "DUTCH": "nl", "CZECH": "cs", "HUNGARIAN": "hu", "SWEDISH": "sv", "DANISH": "da", "THAI": "th", "ARABIC": "ar"]
    private static let lands: [String: String] = Dictionary(uniqueKeysWithValues: Locale.Region.isoRegions.compactMap { r in
        let c = r.identifier; guard c.count == 2, let l = Locale.Language(identifier: Locale.Language(identifier: "und-" + c).maximalIdentifier).languageCode?.identifier, l != "und" else { return nil }
        return (c, ["IN": "hi", "NO": "no", "IE": "en"][c] ?? l)
    })
    /// The languages named, in their order, and whether it only says that there are several.
    static func read(_ text: String, file: String) -> (all: [String], many: Bool) {
        var out: [String] = [], half: Character?
        func add(_ l: String) { if !out.contains(l) { out.append(l) } }
        for u in text.unicodeScalars {   // a flag is a country's two letters, written with letters of their own
            guard (0x1F1E6...0x1F1FF).contains(u.value) else { half = nil; continue }
            let c = Character(UnicodeScalar(u.value - 0x1F1E6 + 65)!)
            if let h = half { if let l = lands[String([h, c])] { add(l) }; half = nil } else { half = c }
        }
        // Only what comes after the year or the picture's size: before that it could be the film's own title.
        if let r = file.range(of: "(19|20)[0-9]{2}|[0-9]{3,4}p", options: .regularExpression) { for w in file[r.upperBound...].split(whereSeparator: { !$0.isLetter }) { if let l = words[String(w)] { add(l) } } }
        let many = text.range(of: "(?i)(?<![a-z])(multi(?![ ._-]*subs?)|dual[ ._-]?audio)(?![a-z])", options: .regularExpression) != nil
        return (out, many)
    }
    static func name(_ l: String) -> String { Track.language(l) }
    /// "English, Russian and 3 more", as the TV app writes them: in words.
    static func said(_ l: [String], many: Bool, first: String?, most: Int = 2) -> String {
        guard !l.isEmpty else { return many ? "Multilingual" : "" }
        let s = l.sorted { ($0 == first ? 0 : 1) < ($1 == first ? 0 : 1) }, n = s.prefix(most).map(name).joined(separator: ", ")
        return l.count > most ? "\(n) +\(l.count - most)" : many && l.count == 1 ? "\(n) and more" : n
    }
    /// The same as small print: "EN HI IT +". Yours first, never more than three.
    static func codes(_ l: [String], many: Bool, first: String?) -> String {
        guard !l.isEmpty else { return many ? "MULTI" : "" }
        let s = l.sorted { ($0 == first ? 0 : 1) < ($1 == first ? 0 : 1) }
        return s.prefix(3).map { $0.uppercased() }.joined(separator: " ") + (l.count > 3 || many && l.count == 1 ? " +" : "")
    }
    /// The language you listen in.
    static var mine: String { let l = UserDefaults.standard.string(forKey: "audioLanguage") ?? ""; return Locale.Language(identifier: l.isEmpty || l == "und" ? Locale.preferredLanguages.first ?? "en" : l).languageCode?.identifier(.alpha2) ?? "en" }
}
