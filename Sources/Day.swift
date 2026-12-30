import SwiftUI

/// Light or dark, as the Mac is set. The page, the words on it and the sidebar follow. Pictures, what is written on them, a film's own page and the player are the same in both, as in a cinema.
@MainActor final class Day: ObservableObject {
    static let shared = Day(); @Published private(set) var light = false; private var eye: NSKeyValueObservation?
    /// Follows the Mac from now on, also when it turns by itself in the evening.
    func follow() { light = Self.now; eye = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in guard let self, self.light != Self.now else { return }; withAnimation(Motion.travel) { self.light = Self.now } } } }
    private static var now: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }
}
/// For what follows the Mac. Everything else in the window is dark.
struct Daylight: ViewModifier { @ObservedObject private var day = Day.shared; var on = true; func body(content: Content) -> some View { content.environment(\.colorScheme, day.light && on ? .light : .dark) } }

/// The colours of the page, each for light and for dark.
enum Paper {
    private static func mix(_ l: NSColor, _ d: NSColor) -> Color { Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l }) }
    private static func black(_ a: CGFloat) -> NSColor { NSColor(white: 0, alpha: a) }
    private static func white(_ a: CGFloat) -> NSColor { NSColor(white: 1, alpha: a) }
    static let ground = mix(white(1), NSColor(srgbRed: 0.118, green: 0.114, blue: 0.112, alpha: 1))
    static let ink = mix(black(0.86), white(0.95)), soft = mix(black(0.56), white(0.55))            // words, and what is said beside them
    static let line = mix(black(0.12), white(0.16)), edge = mix(black(0.08), white(0.1))            // a line between things, and the rim of a picture
    static let pill = mix(black(0.075), white(0.15)), empty = mix(NSColor(white: 0.92, alpha: 1), NSColor(white: 0.1, alpha: 1))   // the block behind a choice, and a picture's place before it is there
    static let velvet = mix(NSColor(srgbRed: 0.62, green: 0.07, blue: 0.13, alpha: 1), NSColor(srgbRed: 0.96, green: 0.40, blue: 0.43, alpha: 1))   // the curtain's red, only for where you are: the colours belong to the films
    static let hush = mix(black(0), black(0.5))   // a shadow that only words on a picture need
    static let film = mix(white(0.5), black(0.42)), seam = mix(black(0.1), black(0.4)), fall = mix(black(0.3), black(0.6))   // over the sidebar's material, at its edge, and a shadow
}
