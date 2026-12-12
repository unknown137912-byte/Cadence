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
    private(set) var engineDurationSeconds: Double = 0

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

    // Local equivalents: autoplay radio, smart shuffle, sleep timer,
    // AVPlayer preview speed, and resume.
    var autoplayRadioEnabled = false
    var smartShuffleEnabled = false
    var playbackSpeed: Double = 1.0 {
        didSet { engine.setRate(Float(min(max(playbackSpeed, 0.5), 2.0))) }
    }
    /// Called when the current item completes, so persisted resume state can
    /// be cleared before repeat/autoplay decisions are applied.
    var onItemEnded: ((MediaItem) -> Void)?
    /// Lets AppModel discard stale resume state after an explicit user seek.
    var onUserSeek: ((MediaItem, Double) -> Void)?
    /// Called when the queue ends and autoplay is on; AppModel supplies a
    /// radio queue. Return true when a queue was provided.
    var onQueueEnded: (() -> Bool)?
    private(set) var sleepTimerOption: SleepTimerOption = .off
    private(set) var sleepTimerFiresAt: Date?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var sleepEndOfTrackArmed = false

    @ObservationIgnored private let engine: AudioPlaybackEngine
    @ObservationIgnored let youtubeMusicPlayer: YouTubeMusicWebPlayer
    @ObservationIgnored private var queueBeforeShuffle: [MediaItem]?

    var isPlaying: Bool { status == .playing }
    var hasPrevious: Bool { (currentIndex ?? 0) > 0 || elapsedSeconds > 3 }
    var hasNext: Bool {
        guard let currentIndex else { return !queue.isEmpty }
        return currentIndex + 1 < queue.count || repeatMode == .all || autoplayRadioEnabled
    }

    var isWebsitePlayback: Bool {
        currentItem.map { usesWebsitePlayer(for: $0) } ?? false
    }

    var durationSeconds: Double {
        guard let currentItem else { return 0 }
        if usesWebsitePlayer(for: currentItem) {
            return websiteDurationSeconds > 0
                ? websiteDurationSeconds
                : Double(currentItem.durationSeconds ?? 0)
        }
        if engineDurationSeconds > 0 { return engineDurationSeconds }
        let fullDuration = Double(currentItem.durationSeconds ?? 0)
        // iTunes preview endpoints are excerpts; use the asset duration when
        // AVPlayer reports it, otherwise cap catalog metadata at 30 seconds.
        return currentItem.previewURL == nil ? fullDuration : min(fullDuration == 0 ? 30 : fullDuration, 30)
    }

    var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(elapsedSeconds / durationSeconds, 0), 1)
    }

    var elapsedText: String { Self.timeText(elapsedSeconds) }
    var durationText: String { Self.timeText(durationSeconds) }
    var remainingText: String { Self.timeText(max(0, durationSeconds - elapsedSeconds)) }

    init(
        engine: AudioPlaybackEngine? = nil,
        youtubeMusicPlayer: YouTubeMusicWebPlayer? = nil
    ) {
        let engine = engine ?? AudioPlaybackEngine()
        let youtubeMusicPlayer = youtubeMusicPlayer ?? YouTubeMusicWebPlayer()
        self.engine = engine
        self.youtubeMusicPlayer = youtubeMusicPlayer
        engine.onTimeUpdate = { [weak self] seconds in
            guard let self, let item = self.currentItem,
                  !self.usesWebsitePlayer(for: item) else { return }
            self.elapsedSeconds = seconds
        }
        engine.onDurationUpdate = { [weak self] seconds in
            guard let self, let item = self.currentItem,
                  !self.usesWebsitePlayer(for: item) else { return }
            self.engineDurationSeconds = seconds
        }
        engine.onEnded = { [weak self] in
            guard let self, let item = self.currentItem,
                  !self.usesWebsitePlayer(for: item) else { return }
            self.advanceAfterEnd()
        }
        engine.onFailure = { [weak self] message in
            guard let self, let item = self.currentItem,
                  !self.usesWebsitePlayer(for: item) else { return }
            self.playbackError = message
            self.status = .paused
        }
        youtubeMusicPlayer.onTimeUpdate = { [weak self] current, duration, playing in
            guard let self, let item = self.currentItem,
                  self.usesWebsitePlayer(for: item) else { return }
            self.elapsedSeconds = current
            self.websiteDurationSeconds = duration
            self.status = playing ? .playing : .paused
        }
        youtubeMusicPlayer.onEnded = { [weak self] in
            guard let self, let item = self.currentItem,
                  self.usesWebsitePlayer(for: item) else { return }
            self.advanceAfterEnd()
        }
        youtubeMusicPlayer.onFailure = { [weak self] message in
            guard let self, let item = self.currentItem,
                  self.usesWebsitePlayer(for: item) else { return }
            self.playbackError = message
            self.status = .paused
        }
    }

    func restoreQueue(_ restoredQueue: [MediaItem], currentIndex: Int?) {
        let savedCurrentID = currentIndex.flatMap { index in
            restoredQueue.indices.contains(index) ? restoredQueue[index].stableID : nil
        }
        queue = MixEngine.deduplicated(restoredQueue.filter(\.isPlayableTrack))
        guard !queue.isEmpty else { return }
        let index = savedCurrentID.flatMap { id in queue.firstIndex { $0.stableID == id } }
            ?? min(max(currentIndex ?? 0, 0), queue.count - 1)
        self.currentIndex = index
        currentItem = queue[index]
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        engineDurationSeconds = 0
        status = .paused
        if isShuffled {
            queueBeforeShuffle = queue
            shuffleUpcomingItems()
        }
    }

    func queueForPlayback(from item: MediaItem, fallback: [MediaItem]) -> [MediaItem] {
        guard !fallback.isEmpty else { return [item] }
        guard fallback.contains(where: { $0.stableID == item.stableID }) else { return [item] + fallback }
        return fallback
    }

    func play(_ item: MediaItem, in newQueue: [MediaItem]) {
        guard item.isPlayableTrack else { return }
        queue = MixEngine.deduplicated(newQueue.filter(\.isPlayableTrack))
        if let selectedIndex = queue.firstIndex(where: { $0.stableID == item.stableID }) {
            queue[selectedIndex] = item
        } else {
            queue.insert(item, at: 0)
        }
        currentIndex = queue.firstIndex(where: { $0.stableID == item.stableID }) ?? 0
        currentItem = queue[currentIndex ?? 0]
        if isShuffled {
            queueBeforeShuffle = queue
            shuffleUpcomingItems()
        }
        elapsedSeconds = 0
        websiteDurationSeconds = 0
        engineDurationSeconds = 0
        playbackError = nil
        beginCurrentItem()
    }

    func signOutYouTubeMusic() async {
        await youtubeMusicPlayer.signOutAndStop()
        if let currentItem, usesWebsitePlayer(for: currentItem) {
            status = .paused
            elapsedSeconds = 0
            websiteDurationSeconds = 0
            engineDurationSeconds = 0
        }
    }

    func togglePlayback() {
        guard let currentItem else { return }
        if isPlaying {
            if usesWebsitePlayer(for: currentItem) { youtubeMusicPlayer.pause() } else { engine.pause() }
            status = .paused
        } else if usesWebsitePlayer(for: currentItem), let videoID = currentItem.videoId {
            youtubeMusicPlayer.play(videoID: videoID, volume: volume)
            status = .playing
            playbackError = nil
        } else if let url = playableURL(for: currentItem) {
            if engine.hasCurrentItem {
                engine.resume()
            } else {
                engine.play(url: url, volume: volume)
            }
            status = .playing
            playbackError = nil
        } else {
            playbackError = "This item has no playable YouTube Music ID or local audio file."
            status = .paused
        }
    }

    func seek(to progress: Double, isUserInitiated: Bool = true) {
        let bounded = progress.isFinite ? min(max(progress, 0), 1) : 0
        elapsedSeconds = durationSeconds * bounded
        if let currentItem, usesWebsitePlayer(for: currentItem) {
            youtubeMusicPlayer.seek(to: elapsedSeconds)
        } else {
            engine.seek(to: elapsedSeconds)
        }
        if isUserInitiated, let currentItem {
            onUserSeek?(currentItem, elapsedSeconds)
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
        } else if autoplayRadioEnabled, let onQueueEnded, onQueueEnded() {
            // Radio queue supplied by AppModel; playback continues.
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
        guard item.isPlayableTrack,
              !queue.contains(where: { $0.stableID == item.stableID }) else { return }
        queue.append(item)
        if isShuffled { queueBeforeShuffle?.append(item) }
    }

    /// Inserts after the current item so it plays next.
    func playNext(_ item: MediaItem) {
        guard item.isPlayableTrack,
              !queue.contains(where: { $0.stableID == item.stableID }) else { return }
        if queue.isEmpty {
            play(item, in: [item])
            return
        }
        let insertAt = min((currentIndex ?? -1) + 1, queue.count)
        queue.insert(item, at: insertAt)
        if isShuffled, var beforeShuffle = queueBeforeShuffle {
            beforeShuffle.insert(item, at: min(insertAt, beforeShuffle.count))
            queueBeforeShuffle = beforeShuffle
        }
    }

    /// Inserts two positions after current ("play soon").
    func playSoon(_ item: MediaItem) {
        guard item.isPlayableTrack,
              !queue.contains(where: { $0.stableID == item.stableID }) else { return }
        if queue.isEmpty {
            play(item, in: [item])
            return
        }
        let insertAt = min((currentIndex ?? -1) + 2, queue.count)
        queue.insert(item, at: insertAt)
        if isShuffled, var beforeShuffle = queueBeforeShuffle {
            beforeShuffle.insert(item, at: min(insertAt, beforeShuffle.count))
            queueBeforeShuffle = beforeShuffle
        }
    }

    /// Applies smart shuffle (interleaved favorites/recent/discovery) to
    /// upcoming items, keeping the current item in place.
    func applySmartShuffle(favorites: Set<String>, recent: Set<String>) {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return }
        let upcoming = Array(queue.dropFirst(currentIndex + 1))
        let shuffled = MixEngine.smartShuffle(tracks: upcoming, favorites: favorites, recent: recent)
        queue = Array(queue[...currentIndex]) + shuffled
        self.currentIndex = currentIndex
        if isShuffled { queueBeforeShuffle = queue }
    }

    // MARK: - Sleep timer

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerOption = option
        sleepTask?.cancel()
        sleepTask = nil
        sleepEndOfTrackArmed = false
        sleepTimerFiresAt = nil
        guard let minutes = option.minutes else {
            if option == .endOfTrack { sleepEndOfTrackArmed = true }
            return
        }
        let interval = TimeInterval(minutes * 60)
        sleepTimerFiresAt = Date().addingTimeInterval(interval)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.pauseForSleepTimer()
        }
    }

    private func pauseForSleepTimer() {
        guard currentItem != nil else { return }
        if let currentItem, usesWebsitePlayer(for: currentItem) { youtubeMusicPlayer.pause() } else { engine.pause() }
        status = .paused
        sleepTimerOption = .off
        sleepTimerFiresAt = nil
        sleepEndOfTrackArmed = false
    }

    /// Remaining sleep-timer text for UI, e.g. "24 min".
    var sleepTimerText: String? {
        guard let firesAt = sleepTimerFiresAt else {
            return sleepEndOfTrackArmed ? "End of track" : nil
        }
        let remaining = max(0, Int(firesAt.timeIntervalSinceNow / 60))
        return "\(remaining) min"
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
        engineDurationSeconds = 0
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

    private func usesWebsitePlayer(for item: MediaItem) -> Bool {
        existingLocalFileURL(for: item) == nil
            && item.previewURL == nil
            && item.videoId != nil
    }

    private func existingLocalFileURL(for item: MediaItem) -> URL? {
        guard let url = item.localFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func playableURL(for item: MediaItem) -> URL? {
        if let localFileURL = existingLocalFileURL(for: item) { return localFileURL }
        return item.previewURL
    }

    private func advanceAfterEnd() {
        guard let endedItem = currentItem else { return }
        onItemEnded?(endedItem)
        if sleepEndOfTrackArmed {
            pauseForSleepTimer()
            return
        }
        if repeatMode == .one {
            elapsedSeconds = 0
            if usesWebsitePlayer(for: endedItem) {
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
        engineDurationSeconds = 0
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
