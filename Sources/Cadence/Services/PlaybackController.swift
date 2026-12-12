import Foundation
import Observation

/// Queue/state owner for both locally available preview files (AVPlayer) and
/// full YouTube Music playback (the official music.youtube.com WebKit player).
@MainActor
@Observable
final class PlaybackController {
    enum Status: Equatable {
        case idle
        case paused
        case playing
    }

    private(set) var status: Status = .idle
    private(set) var currentItem: MediaItem?
    private(set) var queue: [MediaItem] = []
    private(set) var currentIndex: Int?
    private(set) var elapsedSeconds: Double = 0
    private(set) var playbackError: String?
    private(set) var websiteDurationSeconds: Double = 0

    var volume: Double = 0.8 {
        didSet {
            engine.setVolume(volume)
            youtubeMusicPlayer.setVolume(volume)
        }
    }
    var repeatMode: PlaybackRepeatMode = .off
    var isShuffled = false {
        didSet {
            guard oldValue != isShuffled else { return }
            updateShuffleOrder()
        }
    }

    @ObservationIgnored private let engine: AudioPlaybackEngine
    @ObservationIgnored let youtubeMusicPlayer: YouTubeMusicWebPlayer
    @ObservationIgnored private var queueBeforeShuffle: [MediaItem]?

    var isPlaying: Bool { status == .playing }
    var hasPrevious: Bool { (currentIndex ?? 0) > 0 || elapsedSeconds > 3 }
    var hasNext: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < queue.count || repeatMode == .all
    }

    var durationSeconds: Double {
        guard let currentItem else { return 0 }
        if currentItem.videoId != nil, websiteDurationSeconds > 0 {
            return websiteDurationSeconds
        }
        let fullDuration = Double(currentItem.durationSeconds ?? 0)
        // iTunes preview endpoints are excerpts; YouTube Music playback uses
        // the actual duration reported by the official website player.
        return currentItem.previewURL == nil ? fullDuration : min(fullDuration == 0 ? 30 : fullDuration, 30)
    }

    var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(elapsedSeconds / durationSeconds, 0), 1)
    }

    var elapsedText: String { Self.timeText(elapsedSeconds) }
    var durationText: String { Self.timeText(durationSeconds) }

    init(
        engine: AudioPlaybackEngine? = nil,
        youtubeMusicPlayer: YouTubeMusicWebPlayer? = nil
    ) {
        let engine = engine ?? AudioPlaybackEngine()
        let youtubeMusicPlayer = youtubeMusicPlayer ?? YouTubeMusicWebPlayer()
        self.engine = engine
        self.youtubeMusicPlayer = youtubeMusicPlayer
        engine.onTimeUpdate = { [weak self] seconds in
            guard let self, self.currentItem?.videoId == nil else { return }
            self.elapsedSeconds = seconds
        }
        engine.onEnded = { [weak self] in self?.advanceAfterEnd() }
        engine.onFailure = { [weak self] message in
            self?.playbackError = message
            self?.status = .paused
        }
        youtubeMusicPlayer.onTimeUpdate = { [weak self] current, duration, playing in
            guard let self, self.currentItem?.videoId != nil else { return }
            self.elapsedSeconds = current
            self.websiteDurationSeconds = duration
            self.status = playing ? .playing : .paused
        }
        youtubeMusicPlayer.onEnded = { [weak self] in self?.advanceAfterEnd() }
        youtubeMusicPlayer.onFailure = { [weak self] message in
            self?.playbackError = message
            self?.status = .paused
        }
    }

    func restoreQueue(_ restoredQueue: [MediaItem], currentIndex: Int?) {
        queue = restoredQueue
        guard !restoredQueue.isEmpty else { return }
        let index = min(max(currentIndex ?? 0, 0), restoredQueue.count - 1)
        self.currentIndex = index
        currentItem = restoredQueue[index]
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        status = .paused
        if isShuffled {
            queueBeforeShuffle = restoredQueue
            shuffleUpcomingItems()
        }
    }

    func queueForPlayback(from item: MediaItem, fallback: [MediaItem]) -> [MediaItem] {
        guard !fallback.isEmpty else { return [item] }
        guard fallback.contains(item) else { return [item] + fallback }
        return fallback
    }

    func play(_ item: MediaItem, in newQueue: [MediaItem]) {
        queue = newQueue.isEmpty ? [item] : newQueue
        currentIndex = queue.firstIndex(of: item) ?? 0
        currentItem = queue[currentIndex ?? 0]
        if isShuffled {
            queueBeforeShuffle = queue
            shuffleUpcomingItems()
        }
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        playbackError = nil
        beginCurrentItem()
    }

    func signOutYouTubeMusic() async {
        await youtubeMusicPlayer.signOutAndStop()
        if currentItem?.videoId != nil {
            status = .paused
            elapsedSeconds = 0
            websiteDurationSeconds = 0
        }
    }

    func togglePlayback() {
        guard let currentItem else { return }
        if isPlaying {
            if currentItem.videoId != nil { youtubeMusicPlayer.pause() } else { engine.pause() }
            status = .paused
        } else if let videoID = currentItem.videoId {
            youtubeMusicPlayer.play(videoID: videoID, volume: volume)
            status = .playing
            playbackError = nil
        } else if playableURL(for: currentItem) != nil {
            engine.resume()
            status = .playing
            playbackError = nil
        } else {
            playbackError = "This item has no playable YouTube Music ID or local audio file."
            status = .paused
        }
    }

    func seek(to progress: Double) {
        let bounded = min(max(progress, 0), 1)
        elapsedSeconds = durationSeconds * bounded
        if currentItem?.videoId != nil {
            youtubeMusicPlayer.seek(to: elapsedSeconds)
        } else {
            engine.seek(to: elapsedSeconds)
        }
    }

    func skipNext() {
        guard !queue.isEmpty else { return }
        guard let currentIndex else {
            startItem(at: 0)
            return
        }
        if currentIndex + 1 < queue.count {
            startItem(at: currentIndex + 1)
        } else if repeatMode == .all {
            startItem(at: 0)
        } else {
            engine.pause()
            youtubeMusicPlayer.pause()
            status = .paused
            elapsedSeconds = durationSeconds
        }
    }

    func skipPrevious() {
        guard let currentIndex else { return }
        if elapsedSeconds > 3 {
            elapsedSeconds = 0
            seek(to: 0)
        } else if currentIndex > 0 {
            startItem(at: currentIndex - 1)
        } else {
            elapsedSeconds = 0
            seek(to: 0)
        }
    }

    func enqueue(_ item: MediaItem) {
        guard !queue.contains(where: { $0.stableID == item.stableID }) else { return }
        queue.append(item)
        if isShuffled { queueBeforeShuffle?.append(item) }
    }

    func removeFromQueue(at offsets: IndexSet) {
        guard offsets.allSatisfy(queue.indices.contains) else { return }
        let removedCurrentIndex = currentIndex.flatMap { offsets.contains($0) ? $0 : nil }
        let removedIDs = Set(offsets.map { queue[$0].stableID })
        for index in offsets.sorted(by: >) { queue.remove(at: index) }
        queueBeforeShuffle?.removeAll { removedIDs.contains($0.stableID) }
        if queue.isEmpty {
            reset()
        } else if let removedCurrentIndex {
            startItem(at: min(removedCurrentIndex, queue.count - 1))
        } else if let currentItem {
            currentIndex = queue.firstIndex(where: { $0.stableID == currentItem.stableID })
        }
    }

    func moveQueueItems(from offsets: IndexSet, to destination: Int) {
        guard !offsets.isEmpty, offsets.allSatisfy(queue.indices.contains) else { return }
        let moving = offsets.sorted().map { queue[$0] }
        for index in offsets.sorted(by: >) { queue.remove(at: index) }
        let adjustedDestination = max(0, min(destination - offsets.filter { $0 < destination }.count, queue.count))
        queue.insert(contentsOf: moving, at: adjustedDestination)
        if let currentItem {
            currentIndex = queue.firstIndex(where: { $0.stableID == currentItem.stableID })
        }
        if isShuffled { queueBeforeShuffle = queue }
    }

    func clearQueue(keepingCurrentItem: Bool = true) {
        guard keepingCurrentItem, let currentItem else {
            reset()
            return
        }
        queue = [currentItem]
        queueBeforeShuffle = isShuffled ? [currentItem] : nil
        currentIndex = 0
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    private func startItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        currentItem = queue[index]
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        playbackError = nil
        beginCurrentItem()
    }

    private func beginCurrentItem() {
        guard let currentItem else { return }
        if let url = playableURL(for: currentItem) {
            youtubeMusicPlayer.stop()
            engine.play(url: url, volume: volume)
            status = .playing
        } else if let videoID = currentItem.videoId {
            engine.stop()
            youtubeMusicPlayer.play(videoID: videoID, volume: volume)
            // Status is refined by the website's play/pause state events.
            status = .paused
        } else {
            engine.stop()
            youtubeMusicPlayer.stop()
            status = .paused
            playbackError = "This item does not include a playable YouTube Music ID or local audio file."
        }
    }

    private func playableURL(for item: MediaItem) -> URL? {
        if let localFileURL = item.localFileURL,
           FileManager.default.fileExists(atPath: localFileURL.path) {
            return localFileURL
        }
        return item.previewURL
    }

    private func advanceAfterEnd() {
        guard currentItem != nil else { return }
        if repeatMode == .one {
            elapsedSeconds = 0
            if currentItem?.videoId != nil {
                youtubeMusicPlayer.seek(to: 0)
                youtubeMusicPlayer.play()
            } else {
                engine.seek(to: 0)
                engine.resume()
            }
            status = .playing
        } else {
            skipNext()
        }
    }

    private func reset() {
        engine.stop()
        youtubeMusicPlayer.stop()
        status = .idle
        currentItem = nil
        queue = []
        currentIndex = nil
        queueBeforeShuffle = nil
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        playbackError = nil
    }

    private func updateShuffleOrder() {
        if isShuffled {
            queueBeforeShuffle = queue
            shuffleUpcomingItems()
        } else if let original = queueBeforeShuffle {
            let currentID = currentItem?.stableID
            queue = original
            currentIndex = currentID.flatMap { id in queue.firstIndex { $0.stableID == id } }
            queueBeforeShuffle = nil
        }
    }

    private func shuffleUpcomingItems() {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return }
        let current = queue[currentIndex]
        let previous = Array(queue[..<currentIndex])
        let upcoming = Array(queue.dropFirst(currentIndex + 1)).shuffled()
        queue = previous + [current] + upcoming
        self.currentIndex = currentIndex
    }

    private static func timeText(_ time: Double) -> String {
        let wholeSeconds = max(0, Int(time.rounded(.down)))
        return String(format: "%d:%02d", wholeSeconds / 60, wholeSeconds % 60)
    }
}
