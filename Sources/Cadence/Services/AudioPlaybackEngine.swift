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
    private var currentItemGeneration = UUID()
    private var playbackRate: Float = 1

    var onTimeUpdate: ((Double) -> Void)?
    var onDurationUpdate: ((Double) -> Void)?
    var onEnded: (() -> Void)?
    var onFailure: ((String) -> Void)?

    var hasCurrentItem: Bool { player.currentItem != nil }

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
        currentItemGeneration = UUID()
        let generation = currentItemGeneration
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.volume = Float(min(max(volume, 0), 1))
        itemObservation = item.observe(\.status, options: [.new]) { [weak self, generation] observedItem, _ in
            switch observedItem.status {
            case .failed:
                let message = observedItem.error?.localizedDescription ?? "The audio stream could not be played."
                Task { @MainActor [weak self, generation] in
                    guard let self, self.currentItemGeneration == generation else { return }
                    self.onFailure?(message)
                }
            case .readyToPlay:
                let duration = observedItem.duration.seconds
                guard duration.isFinite, duration > 0 else { return }
                Task { @MainActor [weak self, generation] in
                    guard let self, self.currentItemGeneration == generation else { return }
                    self.onDurationUpdate?(duration)
                }
            default:
                break
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, generation] _ in
            Task { @MainActor [weak self, generation] in
                guard let self, self.currentItemGeneration == generation else { return }
                self.onEnded?()
            }
        }
        player.play()
        if playbackRate != 1 { player.rate = playbackRate }
    }

    func pause() { player.pause() }
    func resume() {
        player.play()
        if playbackRate != 1 { player.rate = playbackRate }
    }

    /// Playback speed for AVPlayer previews (0.5...2.0). Web playback speed
    /// is controlled by the website player and is not forced from here.
    func setRate(_ rate: Float) {
        playbackRate = min(max(rate, 0.5), 2.0)
        if player.currentItem != nil, player.timeControlStatus == .playing {
            player.rate = playbackRate
        }
    }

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
        currentItemGeneration = UUID()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        itemObservation = nil
        player.replaceCurrentItem(with: nil)
    }
}
