import AppKit
import IOKit.pwr_mgt

/// The screen stays bright while a film runs, the way Apple's TV app does it: macOS is told so directly. Apple's player does this only for films it shows by itself, not reliably for ours. Paused, finished, minimised or stuck for ten minutes, the Mac may rest again as usual.
@MainActor final class Awake {
    static let shared = Awake()
    private var held: IOPMAssertionID?, watch: Timer?, at = -1.0, moved = Date()
    func mind(_ p: PlayerModel) { watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self, weak p] _ in MainActor.assumeIsolated { if let self, let p { self.look(p) } } }; watch?.tolerance = 0.5 }
    private func look(_ p: PlayerModel) {
        if abs(p.clock - at) > 0.01 || !p.visible { at = p.clock; moved = Date() }
        let seen = !NSApp.isHidden && !NSApp.windows.contains { $0.contentView is Stage && $0.isMiniaturized }
        keep(p.visible && p.error == nil && (p.playing || !p.poised) && seen && -moved.timeIntervalSinceNow < 600)
    }
    private func keep(_ on: Bool) {
        if on, held == nil { var id = IOPMAssertionID(0); if IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Playing video" as CFString, &id) == kIOReturnSuccess { held = id } }
        else if !on, let id = held { held = nil; var t = IOPMAssertionID(0); if IOPMAssertionDeclareUserActivity("Video ended" as CFString, kIOPMUserActiveLocal, &t) == kIOReturnSuccess { IOPMAssertionRelease(t) }; IOPMAssertionRelease(id) }   // the time without a touch counts from now, so the screen doesn't go dark the moment a film ends
    }
}
