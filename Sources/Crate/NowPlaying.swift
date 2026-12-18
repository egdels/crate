// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CrateCore
import MediaPlayer

/// The system side of playback: what Control Center, the Touch Bar, the
/// media keys and AirPods see. Publishes the current track to
/// `MPNowPlayingInfoCenter` and routes the remote commands back into the
/// model. The model calls `update` whenever something changed; the system
/// extrapolates the position from the rate itself, so no per-tick updates
/// are needed.
@MainActor
final class NowPlaying {
    private let center = MPNowPlayingInfoCenter.default()
    private let commands = MPRemoteCommandCenter.shared()

    init(model: PlayerModel) {
        commands.playCommand.addTarget(handler: Self.handler(model) { model, _ in
            if !model.isPlaying { model.togglePlayPause() }
            return true
        })
        commands.pauseCommand.addTarget(handler: Self.handler(model) { model, _ in
            if model.isPlaying { model.togglePlayPause() }
            return true
        })
        commands.togglePlayPauseCommand.addTarget(handler: Self.handler(model) { model, _ in
            model.togglePlayPause()
            return true
        })
        commands.nextTrackCommand.addTarget(handler: Self.handler(model) { model, _ in
            model.next()
            return true
        })
        commands.previousTrackCommand.addTarget(handler: Self.handler(model) { model, _ in
            model.previous()
            return true
        })
        commands.changePlaybackPositionCommand.addTarget(handler: Self.handler(model) { model, event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return false }
            model.seek(to: event.positionTime)
            return true
        })
        // The jumps, for audiobooks and long tracks only (`update`
        // switches them): where they are on, the system shows them
        // instead of previous and next.
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: Skip.back)]
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: Skip.forward)]
        commands.skipBackwardCommand.addTarget(handler: Self.handler(model) { model, event in
            guard let event = event as? MPSkipIntervalCommandEvent else { return false }
            model.skip(by: -event.interval)
            return true
        })
        commands.skipForwardCommand.addTarget(handler: Self.handler(model) { model, event in
            guard let event = event as? MPSkipIntervalCommandEvent else { return false }
            model.skip(by: event.interval)
            return true
        })
        for command in [commands.seekForwardCommand, commands.seekBackwardCommand, commands.stopCommand] {
            command.isEnabled = false
        }
    }

    /// A remote command's handler. MediaPlayer does not say which
    /// thread it calls these on, so the closure is `@Sendable` (a plain
    /// one inherits the main actor, and the isolation check the release
    /// compiler puts in front of it traps off the main thread, as the
    /// cover's handler did) and goes to the main thread by itself.
    /// `action` says whether it could act; false, or no track, is
    /// "no actionable item".
    private nonisolated static func handler(
        _ model: PlayerModel, _ action: @escaping @MainActor @Sendable (PlayerModel, MPRemoteCommandEvent) -> Bool
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { [weak model] event in
            // The event is only read, on the main thread, while this call waits.
            nonisolated(unsafe) let event = event
            let run: @MainActor @Sendable () -> MPRemoteCommandHandlerStatus = {
                guard let model, model.current != nil, action(model, event) else { return .noActionableNowPlayingItem }
                return .success
            }
            if Thread.isMainThread { return MainActor.assumeIsolated(run) }
            return DispatchQueue.main.sync { MainActor.assumeIsolated(run) }
        }
    }

    func update(
        track: Track?, artwork: CGImage?, duration: TimeInterval, position: TimeInterval, isPlaying: Bool,
        tempo: Double = 1
    ) {
        let skips = track.map(Skip.isOffered) ?? false
        commands.skipBackwardCommand.isEnabled = skips
        commands.skipForwardCommand.isEnabled = skips
        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            // The tempo, so the system's clock runs at the speed of the file.
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? tempo : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artist = track.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let albumArtist = track.albumArtist { info[MPMediaItemPropertyAlbumArtist] = albumArtist }
        if let number = track.trackNumber { info[MPMediaItemPropertyAlbumTrackNumber] = number }
        if let artwork {
            // The request handler runs on MediaPlayer's own queue when the
            // system serialises the cover (macOS 27.0.1 does, for Control
            // Center). A plain closure here would inherit this method's
            // main-actor isolation, and the runtime's isolation check
            // trapped on that queue. @Sendable keeps it nonisolated; the
            // image is built here, never mutated, and only read there.
            let image = NSImage(cgImage: artwork, size: NSSize(width: artwork.width, height: artwork.height))
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
}
