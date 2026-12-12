import Foundation
import MediaPlayer

/// Bridges the in-app AVPlayer to macOS Now Playing and media-key commands.
@MainActor
final class SystemMediaControls {
    private let playback: PlaybackController
    private var targets: [Any] = []
    private(set) var isEnabled = true

    init(playback: PlaybackController) {
        self.playback = playback
        let center = MPRemoteCommandCenter.shared()
        targets.append(center.playCommand.addTarget { [weak playback] _ in
            Task { @MainActor in
                guard let playback else { return }
                if !playback.isPlaying { playback.togglePlayback() }
            }
            return .success
        })
        targets.append(center.pauseCommand.addTarget { [weak playback] _ in
            Task { @MainActor in
                guard let playback, playback.isPlaying else { return }
                playback.togglePlayback()
            }
            return .success
        })
        targets.append(center.togglePlayPauseCommand.addTarget { [weak playback] _ in
            Task { @MainActor in playback?.togglePlayback() }
            return .success
        })
        targets.append(center.nextTrackCommand.addTarget { [weak playback] _ in
            Task { @MainActor in playback?.skipNext() }
            return .success
        })
        targets.append(center.previousTrackCommand.addTarget { [weak playback] _ in
            Task { @MainActor in playback?.skipPrevious() }
            return .success
        })
        targets.append(center.changePlaybackPositionCommand.addTarget { [weak playback] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in
                guard let playback, playback.durationSeconds > 0 else { return }
                playback.seek(to: event.positionTime / playback.durationSeconds)
            }
            return .success
        })
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = enabled
        center.pauseCommand.isEnabled = enabled
        center.togglePlayPauseCommand.isEnabled = enabled
        center.nextTrackCommand.isEnabled = enabled
        center.previousTrackCommand.isEnabled = enabled
        center.changePlaybackPositionCommand.isEnabled = enabled
        update()
    }

    func update() {
        guard isEnabled, let item = playback.currentItem else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playback.elapsedSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: playback.isPlaying ? 1.0 : 0.0
        ]
        if playback.durationSeconds > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = playback.durationSeconds
        }
        if let album = item.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
