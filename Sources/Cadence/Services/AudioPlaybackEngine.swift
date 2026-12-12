import AVFoundation
import Foundation

/// AVPlayer-backed streaming engine. It plays local files and URLs explicitly
/// supplied by catalog providers (currently Apple's licensed preview URLs).
/// The engine does not extract or circumvent protected services' streams.
@MainActor
final class AudioPlaybackEngine {
    private let player = AVPlayer()
    private var periodicObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?

    var onTimeUpdate: ((Double) -> Void)?
    var onEnded: (() -> Void)?
    var onFailure: ((String) -> Void)?

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        periodicObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard time.seconds.isFinite else { return }
            Task { @MainActor [weak self] in self?.onTimeUpdate?(time.seconds) }
        }
    }

    deinit {
        if let periodicObserver { player.removeTimeObserver(periodicObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func play(url: URL, volume: Double) {
        clearCurrentItem()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.volume = Float(min(max(volume, 0), 1))
        itemObservation = item.observe(\.status, options: [.new]) { item, _ in
            guard item.status == .failed else { return }
            let message = item.error?.localizedDescription ?? "The audio stream could not be played."
            Task { @MainActor [weak self] in self?.onFailure?(message) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onEnded?() }
        }
        player.play()
    }

    func pause() { player.pause() }
    func resume() { player.play() }

    func seek(to seconds: Double) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setVolume(_ volume: Double) {
        player.volume = Float(min(max(volume, 0), 1))
    }

    func stop() {
        player.pause()
        clearCurrentItem()
    }

    private func clearCurrentItem() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        itemObservation = nil
        player.replaceCurrentItem(with: nil)
    }
}
