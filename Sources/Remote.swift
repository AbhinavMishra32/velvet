import Combine
import MediaPlayer
import SwiftUI

/// The film in the hands of the Mac: the keys above the numbers, a press on the AirPods, Control Center and the lock screen. Everything goes the same way as the buttons in the player, so a pause from across the room fades just as softly.
@MainActor final class Remote {
    static let shared = Remote(); private static let off = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil && ProcessInfo.processInfo.environment["TEST_REMOTE"] == nil
    private weak var player: PlayerModel?; private var bag = Set<AnyCancellable>(), told = Told(), art: (of: ObjectIdentifier, it: MPMediaItemArtwork)?
    /// What was said last. Control Center counts on by itself, so it only hears of what it can't know.
    private struct Told: Equatable { var name = "", small = "", long = 0.0, on = false, pace: Float = 1, at = 0.0, when = Date.distantPast, scene: ObjectIdentifier? }

    func mind(_ p: PlayerModel) {
        guard !Self.off, player == nil else { return }; player = p; let c = MPRemoteCommandCenter.shared()
        func when(_ x: MPRemoteCommand, _ f: @escaping @MainActor (PlayerModel, MPRemoteCommandEvent) -> Void) { x.isEnabled = true
            x.addTarget { [weak self] e in MainActor.assumeIsolated { guard let p = self?.player, p.visible, p.ready, p.error == nil else { return .noActionableNowPlayingItem }; f(p, e); return .success } } }
        when(c.togglePlayPauseCommand) { p, _ in p.toggle() }; when(c.playCommand) { p, _ in if !p.playing { p.toggle() } }; when(c.pauseCommand) { p, _ in if p.playing { p.toggle() } }; when(c.stopCommand) { p, _ in if p.playing { p.toggle() } }
        c.skipForwardCommand.preferredIntervals = [10]; c.skipBackwardCommand.preferredIntervals = [10]; when(c.skipForwardCommand) { p, _ in p.skip(10) }; when(c.skipBackwardCommand) { p, _ in p.skip(-10) }
        when(c.changePlaybackPositionCommand) { p, e in if let e = e as? MPChangePlaybackPositionCommandEvent { p.seek(to: e.positionTime) } }
        // Two presses on the AirPods mean "next": the next episode where there is one, otherwise a step ahead. Three go back a step
        when(c.nextTrackCommand) { p, _ in if let n = p.next { n.go() } else { p.skip(10) } }; when(c.previousTrackCommand) { p, _ in p.skip(-10) }
        p.objectWillChange.throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true).sink { [weak self] _ in MainActor.assumeIsolated { self?.tell() } }.store(in: &bag)
    }
    private func tell() {
        guard let p = player else { return }; let c = MPNowPlayingInfoCenter.default()
        guard p.visible, p.ready, p.error == nil, p.duration > 0 else { if told != Told() { told = Told(); art = nil; c.nowPlayingInfo = nil; c.playbackState = .stopped }; return }
        let scene = p.net.reel?.picture(at: p.time); var t = Told(name: p.title, small: p.small, long: p.duration, on: p.playing, pace: p.pace, at: p.time, when: Date(), scene: told.scene)
        let due = told.on ? told.at + t.when.timeIntervalSince(told.when) * Double(told.pace) : told.at, moved = abs(due - t.at) > 1.5
        if let scene, told.scene == nil || moved || told.on != t.on { t.scene = ObjectIdentifier(scene) }   // the picture follows where you stop and where you jump, not every second
        guard t.name != told.name || t.small != told.small || t.long != told.long || t.on != told.on || t.pace != told.pace || t.scene != told.scene || moved else { return }; told = t
        if let scene, t.scene == ObjectIdentifier(scene), art?.of != t.scene { let z = NSSize(width: scene.width, height: scene.height); art = (ObjectIdentifier(scene), MPMediaItemArtwork(boundsSize: z) { @Sendable _ in NSImage(cgImage: scene, size: z) }) }
        var i: [String: Any] = [MPMediaItemPropertyTitle: t.name, MPMediaItemPropertyPlaybackDuration: t.long, MPNowPlayingInfoPropertyElapsedPlaybackTime: t.at, MPNowPlayingInfoPropertyPlaybackRate: t.on ? Double(t.pace) : 0.0, MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0, MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue]
        if !t.small.isEmpty { i[MPMediaItemPropertyArtist] = t.small }; if let art { i[MPMediaItemPropertyArtwork] = art.it }
        c.nowPlayingInfo = i; c.playbackState = t.on ? .playing : .paused
    }
}
