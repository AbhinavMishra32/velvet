import Foundation

/// Whether a conversation with Velvet may be heard. Nothing is played but the films themselves: no notes, no tones, no sound of our own.
enum Chime { static var on: Bool { get { UserDefaults.standard.object(forKey: "talk.sounds") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "talk.sounds") } } }
