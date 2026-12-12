import Foundation
import Observation

@MainActor
enum ContentPhase: Equatable {
    case idle
    case loading
    case loaded
    case empty
    case failed(String)
}

@MainActor
@Observable
final class AppModel {
    var selectedSection: AppSection? = .home
    var navigationPath = [AppRoute]()
    var presentedSheet: AppSheet?
    /// Now Playing expands inline inside the main window (like Apple Music),
    /// it never opens a separate window.
    var isNowPlayingExpanded: Bool = false
    /// Lyrics shown as a pane inside the expanded Now Playing player.
    var isLyricsInNowPlayingVisible: Bool = false
    /// Track whose lyrics are loaded/shown (may differ from the playing track
    /// when opened from a track's context menu).
    var lyricsItem: MediaItem?

    var homeSections: [MediaSection] = []
    var homePhase: ContentPhase = .idle
    var searchQuery = ""
    var searchResults = CatalogSearchResults.empty
    var searchPhase: ContentPhase = .idle
    var catalogBrowseItems: [String: [MediaItem]] = [:]
    var catalogBrowseLoadingIDs: Set<String> = []
    var youtubeLibraryItems: [MediaItem] = []
    var youtubeLibraryPhase: ContentPhase = .idle
    var transientMessage: String?
    var lyricsDocument: LyricsDocument = .empty
    var lyricsPhase: ContentPhase = .idle

    // Redesign state: dynamic palette, mixes, radio, followed-artist news.
    var currentPalette: AlbumPalette = .fallback
    var generatedMixes: [GeneratedMix] = []
    var newReleases: [MediaItem] = []
    var radioLabel: String?
    var importFailures: [String] = []
    var isImporting = false

    let library: LibraryStore
    let playback: PlaybackController
    let settings: SettingsStore
    let downloads: DownloadService
    let authentication: AuthenticationService
    let systemMediaControls: SystemMediaControls
    let notifications: NotificationService
    let updates: UpdateService

    private var catalog: any CatalogProviding
    private let lyricsService: any LyricsProviding
    private var homeTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var browseTasks: [String: Task<Void, Never>] = [:]
    private var youtubeLibraryTask: Task<Void, Never>?
    private var mixTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?
    private var paletteTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var lastResumeWriteAt: [String: Int] = [:]
    private var resumeTrackAwaitingDuration: String?

    init(
        catalog: (any CatalogProviding)? = nil,
        database: Database? = nil,
        lyricsService: any LyricsProviding = LRCLIBService(),
        authentication: AuthenticationService? = nil
    ) {
        let database = database ?? Self.openDatabase()
        let library = LibraryStore(database: database)
        let settings = SettingsStore(library: library)
        let playback = PlaybackController()
        playback.volume = settings.settings.volume
        playback.repeatMode = settings.settings.repeatMode
        playback.isShuffled = settings.settings.isShuffled
        self.library = library
        self.settings = settings
        self.playback = playback
        let downloads = DownloadService(library: library, settings: settings)
        self.downloads = downloads
        let account = authentication ?? AuthenticationService()
        self.authentication = account
        self.systemMediaControls = SystemMediaControls(playback: playback)
        self.notifications = NotificationService()
        self.updates = UpdateService()
        self.catalog = catalog ?? YouTubeMusicCatalogService(region: settings.settings.region)
        self.lyricsService = lyricsService
        playback.autoplayRadioEnabled = settings.settings.autoplayRadio
        playback.smartShuffleEnabled = settings.settings.smartShuffleDefault
        playback.playbackSpeed = settings.settings.playbackSpeed
        playback.onQueueEnded = { [weak self] in self?.continueWithRadio() ?? false }
        playback.onItemEnded = { [weak self] item in self?.library.clearResumePosition(for: item) }
        playback.onUserSeek = { [weak self] item, seconds in
            guard let self else { return }
            if self.resumeTrackAwaitingDuration == item.stableID {
                self.resumeTrackAwaitingDuration = nil
            }
            if seconds <= 5 {
                self.library.clearResumePosition(for: item)
                self.lastResumeWriteAt.removeValue(forKey: item.stableID)
            }
        }
        restorePlaybackState()
        refreshMixes()
        if let current = playback.currentItem {
            updatePalette(for: current)
        }
        downloads.onDownloadCompleted = { [weak self] item in
            guard let self else { return }
            if self.settings.settings.smartDownloads { self.refreshSmartDownloads() }
            guard self.settings.settings.notificationsEnabled else { return }
            Task { await self.notifications.notifyDownloadCompleted(item) }
        }
        systemMediaControls.setEnabled(settings.settings.mediaKeysEnabled)
    }

    private static func openDatabase() -> Database {
        do {
            return try Database()
        } catch {
            NSLog("Cadence database unavailable, using a temporary store: %@", error.localizedDescription)
            do {
                return try Database(inMemory: true)
            } catch {
                // SQLite's in-memory database is a required runtime capability;
                // surface a clear startup error rather than corrupting state.
                fatalError("Could not initialize Cadence storage: \(error.localizedDescription)")
            }
        }
    }

    func updateCatalogRegion(_ region: String) {
        catalog = YouTubeMusicCatalogService(region: region)
        homePhase = .idle
        mixTask?.cancel()
        releaseTask?.cancel()
        searchTask?.cancel()
        searchResults = .empty
        searchPhase = .idle
        browseTasks.values.forEach { $0.cancel() }
        browseTasks.removeAll()
        catalogBrowseItems.removeAll()
        catalogBrowseLoadingIDs.removeAll()
        youtubeLibraryTask?.cancel()
        youtubeLibraryItems = []
        youtubeLibraryPhase = .idle
        reloadHome()
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateSearch(for: searchQuery)
        }
    }

    func selectSection(_ section: AppSection) {
        navigationPath.removeAll()
        selectedSection = section
    }

    func loadHomeIfNeeded() {
        guard homePhase == .idle else { return }
        reloadHome()
    }

    func reloadHome() {
        homeTask?.cancel()
        homePhase = .loading
        homeTask = Task { [weak self, catalog] in
            do {
                let sections = try await catalog.homeSections()
                guard !Task.isCancelled else { return }
                self?.homeSections = sections
                self?.homePhase = sections.isEmpty ? .empty : .loaded
                self?.refreshMixes()
                self?.refreshNewReleases()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.homePhase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Palette

    /// Effective palette honoring the accent override setting.
    var effectivePalette: AlbumPalette {
        if settings.settings.accentMode == .fixed, let fixed = settings.settings.fixedAccentColor {
            return AlbumPalette(dominant: fixed, vibrant: fixed, muted: fixed)
        }
        return currentPalette
    }

    func updatePalette(for item: MediaItem) {
        paletteTask?.cancel()
        let stableID = item.stableID
        paletteTask = Task { [weak self] in
            let palette = await PaletteExtractor.palette(for: item)
            guard !Task.isCancelled,
                  let self,
                  self.playback.currentItem?.stableID == stableID else { return }
            self.currentPalette = palette
        }
    }

    // MARK: - Mixes & followed-artist releases

    func refreshMixes() {
        mixTask?.cancel()
        let history = library.history
        let liked = library.likedTracks
        let playCounts = library.playCounts
        let localCandidates = homeSections.flatMap(\.items) + searchResults.allItems
        generatedMixes = MixEngine.generateMixes(
            history: history,
            liked: liked,
            candidates: localCandidates,
            playCounts: playCounts
        )
        let seeds = MixEngine.catalogSeeds(history: history, playCounts: playCounts)
        guard !seeds.isEmpty else { return }
        let catalog = self.catalog
        mixTask = Task { [weak self] in
            var catalogCandidates: [MediaItem] = []
            for seed in seeds {
                guard !Task.isCancelled else { return }
                if let results = try? await catalog.search(for: seed) {
                    catalogCandidates.append(contentsOf: results.tracks)
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.generatedMixes = MixEngine.generateMixes(
                history: history,
                liked: liked,
                candidates: localCandidates + catalogCandidates,
                playCounts: playCounts
            )
        }
    }

    /// Checks followed artists' browse pages for albums not seen before.
    /// Best-effort: failures leave the shelf unchanged.
    func refreshNewReleases() {
        releaseTask?.cancel()
        guard !library.followedArtists.isEmpty else { newReleases = []; return }
        let catalog = self.catalog
        let followed = library.followedArtists
        let seen = Set(settings.settings.seenAlbumIDs)
        releaseTask = Task { [weak self] in
            var found: [MediaItem] = []
            var owners: [String: String] = [:]
            for artist in followed {
                guard !Task.isCancelled else { return }
                guard let items = try? await catalog.browse(browseID: artist.artistID) else { continue }
                for item in items where item.kind == .album && !seen.contains(item.stableID) {
                    found.append(item)
                    owners[item.stableID] = artist.name
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.newReleases = MixEngine.deduplicated(found)
            if self.settings.settings.notificationsEnabled {
                for album in self.newReleases {
                    await self.notifications.notifyNewRelease(album, artistName: owners[album.stableID] ?? album.artist)
                }
            }
            if !found.isEmpty {
                var orderedSeenIDs = self.settings.settings.seenAlbumIDs
                var seenIDs = Set(orderedSeenIDs)
                for id in found.map(\.stableID) where seenIDs.insert(id).inserted {
                    orderedSeenIDs.append(id)
                }
                self.settings.update { $0.seenAlbumIDs = Array(orderedSeenIDs.suffix(500)) }
            }
        }
    }

    // MARK: - Radio

    /// Starts a radio station from a song/artist/album. Uses browse/related
    /// data when available; otherwise builds the queue from catalog
    /// searches and labels it honestly via `radioLabel`.
    func startRadio(from seed: MediaItem) {
        let catalog = self.catalog
        Task { [weak self] in
            var related: [MediaItem] = []
            if let browseID = seed.browseId, !browseID.isEmpty {
                related = (try? await catalog.browse(browseID: browseID)) ?? []
            }
            var candidates = related.filter(\.isPlayableTrack)
            let query = seed.kind == .artist ? seed.title : seed.artist
            if candidates.isEmpty {
                // Honest fallback: this is a locally assembled queue from
                // catalog search, not a provider-hosted radio station.
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let results = try? await catalog.search(for: query) {
                    candidates = results.tracks.filter(\.isPlayableTrack)
                }
            }
            guard !Task.isCancelled, let self else { return }
            let playableSeed = seed.isPlayableTrack ? seed : candidates.first(where: \.isPlayableTrack)
            guard let playableSeed else {
                self.showMessage("No playable tracks were returned for this radio seed")
                return
            }
            let queue = MixEngine.radioQueue(seed: playableSeed, related: related, candidates: candidates)
            let label = related.contains(where: \.isPlayableTrack)
                ? "Radio queue from related catalog results for \(seed.title)"
                : "Radio queue assembled from catalog search for \(query)"
            self.play(playableSeed, queue: queue)
            self.radioLabel = label
            self.showMessage("Playing radio queue")
        }
    }

    /// Autoplay continuation: builds a radio queue from the current track.
    /// Returns true when a queue was provided.
    func continueWithRadio() -> Bool {
        guard let current = playback.currentItem else { return false }
        let catalog = self.catalog
        // Synchronous return is required by PlaybackController; kick off an
        // async build and enqueue when ready. To keep the contract honest,
        // only claim success when we already have candidates locally.
        let localCandidates = homeSections.flatMap(\.items).filter(\.isPlayableTrack)
        let queue = MixEngine.radioQueue(seed: current, related: [], candidates: localCandidates)
        let queuedIDs = Set(playback.queue.map(\.stableID))
        let localAdditions = queue.dropFirst().filter { !queuedIDs.contains($0.stableID) }
        if !localAdditions.isEmpty {
            radioLabel = "Autoplay radio assembled from catalog tracks already loaded"
            for item in localAdditions { playback.enqueue(item) }
            playback.skipNext()
            return true
        }

        Task { [weak self] in
            var candidates: [MediaItem] = []
            if let browseID = current.browseId, !browseID.isEmpty {
                candidates = (try? await catalog.browse(browseID: browseID)) ?? []
            }
            if candidates.isEmpty,
               !current.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let results = try? await catalog.search(for: current.artist) {
                candidates = results.tracks
            }
            let extended = MixEngine.radioQueue(seed: current, related: [], candidates: candidates)
            guard let self, !Task.isCancelled,
                  self.playback.currentItem?.stableID == current.stableID,
                  !self.playback.isPlaying else { return }
            let currentQueuedIDs = Set(self.playback.queue.map(\.stableID))
            let additions = extended.dropFirst().filter { !currentQueuedIDs.contains($0.stableID) }
            guard !additions.isEmpty else { return }
            self.radioLabel = "Autoplay radio assembled from catalog search for \(current.artist)"
            for item in additions { self.playback.enqueue(item) }
            self.playback.skipNext()
        }
        return false
    }

    func searchAndPlay(_ query: String) async {
        let cleanedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedQuery.isEmpty else { return }
        searchTask?.cancel()
        do {
            let results = try await catalog.search(for: cleanedQuery)
            searchResults = results
            searchQuery = cleanedQuery
            searchPhase = results.isEmpty ? .empty : .loaded
            recordRecentSearch(cleanedQuery)
            guard let track = results.tracks.first(where: \.isPlayableTrack) else {
                showMessage("No playable track found for \(cleanedQuery)")
                return
            }
            selectSection(.search)
            play(track, queue: results.tracks)
        } catch {
            searchPhase = .failed(error.localizedDescription)
            showMessage("Search failed: \(error.localizedDescription)")
        }
    }

    func updateSearch(for query: String) {
        searchTask?.cancel()
        let cleanedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedQuery.isEmpty else {
            searchResults = .empty
            searchPhase = .idle
            return
        }
        searchPhase = .loading
        searchTask = Task { [weak self, catalog] in
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                try Task.checkCancellation()
                let results = try await catalog.search(for: cleanedQuery)
                guard !Task.isCancelled else { return }
                self?.searchResults = results
                self?.searchPhase = results.isEmpty ? .empty : .loaded
                self?.recordRecentSearch(cleanedQuery)
                self?.refreshMixes()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.searchPhase = .failed(error.localizedDescription)
            }
        }
    }

    func showMedia(_ item: MediaItem) {
        navigationPath.append(.media(item))
        loadCatalogBrowseContent(for: item)
    }

    func loadCatalogBrowseContent(for item: MediaItem) {
        guard let browseID = item.browseId, !browseID.isEmpty,
              catalogBrowseItems[browseID] == nil,
              browseTasks[browseID] == nil else { return }
        catalogBrowseLoadingIDs.insert(browseID)
        let catalog = self.catalog
        browseTasks[browseID] = Task { [weak self] in
            defer {
                self?.catalogBrowseLoadingIDs.remove(browseID)
                self?.browseTasks[browseID] = nil
            }
            do {
                let items = try await catalog.browse(browseID: browseID)
                guard !Task.isCancelled else { return }
                self?.catalogBrowseItems[browseID] = items
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.catalogBrowseItems[browseID] = []
                self?.showMessage(error.localizedDescription)
            }
        }
    }

    func signOutYouTubeMusic() async {
        await playback.signOutYouTubeMusic()
        authentication.signOut()
        youtubeLibraryTask?.cancel()
        youtubeLibraryItems = []
        youtubeLibraryPhase = .idle
    }

    func loadYouTubeMusicLibrary() {
        guard authentication.state.session?.method == .cookies else { return }
        switch youtubeLibraryPhase {
        case .loading, .loaded, .empty: return
        case .idle, .failed: break
        }
        youtubeLibraryTask?.cancel()
        youtubeLibraryPhase = .loading
        let catalog = self.catalog
        youtubeLibraryTask = Task { [weak self] in
            do {
                async let tracks = catalog.browse(browseID: "FEmusic_library_songs")
                async let playlists = catalog.browse(browseID: "FEmusic_liked_playlists")
                let (trackItems, playlistItems) = try await (tracks, playlists)
                guard !Task.isCancelled else { return }
                let combined = trackItems.filter { $0.kind == .track }
                    + playlistItems.filter { $0.kind == .playlist }
                self?.youtubeLibraryItems = combined
                self?.youtubeLibraryPhase = combined.isEmpty ? .empty : .loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.youtubeLibraryItems = []
                self?.youtubeLibraryPhase = .failed(error.localizedDescription)
            }
        }
    }

    func play(_ item: MediaItem, queue: [MediaItem]? = nil) {
        radioLabel = nil
        var playbackQueue = MixEngine.deduplicated(
            (queue ?? playback.queueForPlayback(from: item, fallback: allKnownTracks))
                .filter(\.isPlayableTrack)
        )
        let selected: MediaItem? = item.isPlayableTrack ? item : playbackQueue.first
        guard let selected else {
            showMessage("No playable tracks are available in this collection")
            return
        }
        if !playbackQueue.contains(where: { $0.stableID == selected.stableID }) {
            playbackQueue.insert(selected, at: 0)
        }

        if playback.smartShuffleEnabled {
            let selectedIndex = playbackQueue.firstIndex(where: { $0.stableID == selected.stableID }) ?? 0
            let current = playbackQueue[selectedIndex]
            let before = Array(playbackQueue[..<selectedIndex])
            let upcoming = Array(playbackQueue.dropFirst(selectedIndex + 1))
            let favorites = Set(library.likedTracks.map(\.stableID))
            let recent = Set(library.history.prefix(20).map(\.stableID))
            playbackQueue = before + [current] + MixEngine.smartShuffle(tracks: upcoming, favorites: favorites, recent: recent)
        }

        playback.play(selected, in: playbackQueue)
        if playback.isPlaying {
            library.recordPlayed(selected)
            refreshMixes()
        }
        resumeTrackAwaitingDuration = library.resumePosition(for: selected) == nil ? nil : selected.stableID
        applyPendingResumePosition()
        updatePalette(for: selected)
        persistPlaybackState()
        if let error = playback.playbackError { showMessage(error) }
    }

    func playNext(_ item: MediaItem) {
        guard item.isPlayableTrack else {
            showMessage("This item has no playable track to queue")
            return
        }
        guard !playback.queue.contains(where: { $0.stableID == item.stableID }) else {
            showMessage("This track is already in the queue")
            return
        }
        playback.playNext(item)
        persistPlaybackState()
        showMessage("Will play next")
    }

    func playSoon(_ item: MediaItem) {
        guard item.isPlayableTrack else {
            showMessage("This item has no playable track to queue")
            return
        }
        guard !playback.queue.contains(where: { $0.stableID == item.stableID }) else {
            showMessage("This track is already in the queue")
            return
        }
        playback.playSoon(item)
        persistPlaybackState()
        showMessage("Added to play soon")
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        playback.setSleepTimer(option)
        settings.update { $0.sleepTimer = option }
        showMessage(option == .off ? "Sleep timer off" : "Sleep timer: \(option.displayName)")
    }

    func applySmartShuffle() {
        let favorites = Set(library.likedTracks.map(\.stableID))
        let recent = Set(library.history.prefix(20).map(\.stableID))
        playback.applySmartShuffle(favorites: favorites, recent: recent)
        persistPlaybackState()
        showMessage("Smart shuffle applied")
    }

    func recordRecentSearch(_ query: String) {
        var recents = settings.settings.recentSearches.filter { $0.lowercased() != query.lowercased() }
        recents.insert(query, at: 0)
        recents = Array(recents.prefix(10))
        settings.update { $0.recentSearches = recents }
    }

    func clearRecentSearches() {
        settings.update { $0.recentSearches = [] }
    }

    // MARK: - Import / export

    func exportPlaylistM3U(_ playlist: LocalPlaylist) -> String {
        ImportExport.generateM3U(tracks: playlist.tracks, playlistName: playlist.name)
    }

    func exportPlaylistCSV(_ playlist: LocalPlaylist) -> String {
        ImportExport.generateCSV(tracks: playlist.tracks)
    }

    /// Imports M3U text: each entry is matched by catalog search
    /// (title + artist). Unmatched entries are queued in `importFailures`
    /// for review instead of being silently dropped.
    func importM3U(_ text: String) async {
        isImporting = true
        defer { isImporting = false }
        importFailures = []
        let entries = ImportExport.parseM3U(text)
        var matched: [MediaItem] = []
        for entry in entries {
            guard !Task.isCancelled else { return }
            let query = [entry.artist, entry.title].compactMap { $0 }.joined(separator: " ")
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let results = try? await catalog.search(for: query),
               let best = results.tracks.first(where: \.isPlayableTrack) {
                matched.append(best)
            } else {
                importFailures.append("\(entry.artist.map { "\($0) — " } ?? "")\(entry.title)")
            }
        }
        let uniqueMatches = MixEngine.deduplicated(matched)
        if !uniqueMatches.isEmpty {
            if let playlist = library.createPlaylist(named: "Imported \(uniqueMatches.count) songs") {
                for item in uniqueMatches { library.add(item, to: playlist.id) }
            }
            showMessage("Imported \(uniqueMatches.count) songs")
        } else {
            showMessage("No songs matched — see review list")
        }
    }

    func exportBackup() -> Data? {
        ImportExport.generateBackup(library.makeBackup())
    }

    func importBackup(_ data: Data) {
        guard let backup = ImportExport.parseBackup(data) else {
            showMessage("That backup file could not be read")
            return
        }
        library.restoreBackup(backup)
        refreshMixes()
        refreshNewReleases()
        if settings.settings.smartDownloads { refreshSmartDownloads() }
        showMessage("Library restored from backup")
    }

    /// Total bytes used by completed downloads (for storage view).
    var downloadStorageBytes: Int64 {
        library.downloadJobs.filter { $0.status == .completed }.reduce(0) { $0 + $1.totalBytes }
    }

    /// Adds dropped local audio files as playable local items.
    func addLocalFiles(_ urls: [URL]) {
        let audioExtensions = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff"]
        let audioURLs = urls.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        guard !audioURLs.isEmpty else {
            showMessage("No audio files found in the drop")
            return
        }
        let items = audioURLs.map { url in
            MediaItem(
                id: "local-\(url.standardizedFileURL.path)",
                kind: .track,
                title: url.deletingPathExtension().lastPathComponent,
                subtitle: "Local file",
                artist: "Local file",
                durationSeconds: nil,
                artworkTone: .cloud,
                localFileURL: url
            )
        }
        play(items[0], queue: items)
        showMessage("Added \(items.count) local file\(items.count == 1 ? "" : "s")")
    }

    func toggleLike(_ item: MediaItem) {
        guard item.kind == .track else {
            showMessage("Only tracks can be saved to Liked Songs")
            return
        }
        library.toggleLike(item)
        library.recomputeSmartPlaylists()
        refreshMixes()
        if library.isLiked(item), settings.settings.smartDownloads {
            refreshSmartDownloads()
        }
        let message = library.isLiked(item) ? "Saved to Liked Songs" : "Removed from Liked Songs"
        showMessage(message)
    }

    /// Queues loved preview tracks until the configured storage cap is
    /// reached. This is a best-effort cap because remote size is unknown
    /// until a preview starts downloading.
    func refreshSmartDownloads() {
        guard settings.settings.smartDownloads else { return }
        let cap = Int64(settings.settings.downloadStorageCapMB) * 1_024 * 1_024
        // Preview response sizes are unknown until requested. Reserve a
        // conservative 8 MiB per queued/in-flight preview so a zero-byte
        // placeholder cannot accidentally fill the entire queue.
        let estimatedPreviewBytes: Int64 = 8 * 1_024 * 1_024
        let pendingReservation = library.downloadJobs.reduce(Int64.zero) { total, job in
            switch job.status {
            case .queued, .resolving, .downloading, .paused, .converting:
                return total + max(job.totalBytes, max(job.bytesReceived, estimatedPreviewBytes))
            case .completed, .failed, .cancelled:
                return total
            }
        }
        var used = downloadStorageBytes + pendingReservation
        for item in library.likedTracks where item.previewURL != nil {
            let alreadyQueued = library.downloadJobs.contains {
                $0.item.stableID == item.stableID
                    && $0.status != .failed
                    && $0.status != .cancelled
            }
            guard !alreadyQueued else { continue }
            guard used + estimatedPreviewBytes <= cap else { break }
            if downloads.enqueue(item) != nil {
                used += estimatedPreviewBytes
            }
        }
    }

    func addToQueue(_ item: MediaItem) {
        guard item.isPlayableTrack else {
            showMessage("This item has no playable track to queue")
            return
        }
        guard !playback.queue.contains(where: { $0.stableID == item.stableID }) else {
            showMessage("This track is already in the queue")
            return
        }
        playback.enqueue(item)
        persistPlaybackState()
        showMessage("Added to queue")
    }

    func addToPlaylist(_ item: MediaItem, playlistID: LocalPlaylist.ID) {
        guard item.kind == .track else {
            showMessage("Only tracks can be added to a playlist")
            return
        }
        library.add(item, to: playlistID)
        showMessage("Added to playlist")
    }

    func download(_ item: MediaItem) {
        if downloads.enqueue(item) != nil {
            selectSection(.downloads)
            showMessage("Added to downloads")
        } else if let error = downloads.errorMessage {
            showMessage(error)
        }
    }

    func loadLyrics(for item: MediaItem) {
        lyricsTask?.cancel()
        lyricsPhase = .loading
        lyricsDocument = .empty
        lyricsTask = Task { [weak self, lyricsService] in
            do {
                let result = try await lyricsService.lyrics(for: item)
                guard !Task.isCancelled else { return }
                self?.lyricsDocument = result
                self?.lyricsPhase = result.lines.isEmpty ? .empty : .loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.lyricsPhase = .failed(error.localizedDescription)
            }
        }
    }

    func showNowPlaying() {
        isNowPlayingExpanded = true
    }

    func hideNowPlaying() {
        isNowPlayingExpanded = false
        isLyricsInNowPlayingVisible = false
    }

    func toggleNowPlaying() {
        if isNowPlayingExpanded { hideNowPlaying() } else { showNowPlaying() }
    }

    /// Lyrics open inline in the expanded Now Playing player (Apple Music
    /// style), never as a modal sheet/window without a close affordance.
    func showLyrics(for item: MediaItem) {
        lyricsItem = item
        loadLyrics(for: item)
        if case .lyrics = presentedSheet { presentedSheet = nil }
        isNowPlayingExpanded = true
        isLyricsInNowPlayingVisible = true
    }

    func toggleLyrics(for item: MediaItem) {
        if isLyricsInNowPlayingVisible, lyricsItem?.stableID == item.stableID {
            closeLyrics()
        } else {
            showLyrics(for: item)
        }
    }

    /// Closes the lyrics pane (inline player first, then legacy sheet/route).
    func closeLyrics() {
        if isLyricsInNowPlayingVisible {
            isLyricsInNowPlayingVisible = false
            return
        }
        if case .lyrics = presentedSheet {
            presentedSheet = nil
            return
        }
        if let last = navigationPath.last, case .lyrics = last {
            _ = navigationPath.popLast()
        }
    }

    func persistPlaybackState() {
        library.savePlaybackState(
            queue: playback.queue,
            currentIndex: playback.currentIndex,
            volume: playback.volume,
            repeatMode: playback.repeatMode,
            isShuffled: playback.isShuffled
        )
    }

    func applyPendingResumePosition() {
        guard let targetID = resumeTrackAwaitingDuration,
              let item = playback.currentItem,
              item.stableID == targetID,
              let seconds = library.resumePosition(for: item) else { return }
        if playback.isWebsitePlayback, playback.websiteDurationSeconds <= 0 { return }
        if !playback.isWebsitePlayback,
           (item.localFileURL != nil || item.previewURL != nil),
           playback.engineDurationSeconds <= 0 { return }
        let duration = playback.durationSeconds
        guard duration > 0 else { return }
        guard seconds < duration - 5 else {
            library.clearResumePosition(for: item)
            resumeTrackAwaitingDuration = nil
            return
        }
        playback.seek(to: seconds / duration, isUserInitiated: false)
        resumeTrackAwaitingDuration = nil
    }

    /// Persist long-track positions at most once every five seconds.
    func persistResumePositionIfNeeded() {
        guard let item = playback.currentItem,
              item.videoId != nil || item.localFileURL != nil,
              playback.durationSeconds.isFinite,
              playback.elapsedSeconds.isFinite,
              playback.durationSeconds > 90,
              playback.elapsedSeconds > 5 else { return }
        let bucket = Int(playback.elapsedSeconds / 5)
        guard lastResumeWriteAt[item.stableID] != bucket else { return }
        lastResumeWriteAt[item.stableID] = bucket
        library.saveResumePosition(playback.elapsedSeconds, for: item)
    }

    func restorePlaybackState() {
        playback.autoplayRadioEnabled = settings.settings.autoplayRadio
        playback.smartShuffleEnabled = settings.settings.smartShuffleDefault
        playback.playbackSpeed = settings.settings.playbackSpeed
        guard settings.settings.restoreQueueOnLaunch,
              let saved = library.loadPlaybackState() else { return }
        playback.volume = saved.volume
        playback.repeatMode = saved.repeatMode
        playback.isShuffled = saved.isShuffled
        let savedCurrentID = saved.currentIndex.flatMap { index in
            saved.queue.indices.contains(index) ? saved.queue[index].stableID : nil
        }
        let restoredQueue = MixEngine.deduplicated(saved.queue.filter(\.isPlayableTrack))
        let restoredIndex = savedCurrentID.flatMap { id in
            restoredQueue.firstIndex { $0.stableID == id }
        }
        playback.restoreQueue(restoredQueue, currentIndex: restoredIndex)
        if let current = playback.currentItem,
           library.resumePosition(for: current) != nil {
            resumeTrackAwaitingDuration = current.stableID
        }
    }

    func showMessage(_ message: String) {
        messageTask?.cancel()
        transientMessage = message
        messageTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            self?.transientMessage = nil
        }
    }

    func knownItem(stableID: String) -> MediaItem? {
        MixEngine.deduplicated(
            playback.queue
                + library.likedTracks
                + library.history
                + library.playlists.flatMap(\.tracks)
                + homeSections.flatMap(\.items)
                + searchResults.allItems
                + catalogBrowseItems.values.flatMap { $0 }
                + generatedMixes.flatMap(\.tracks)
                + newReleases
                + youtubeLibraryItems
        ).first { $0.stableID == stableID }
    }

    private var allKnownTracks: [MediaItem] {
        MixEngine.deduplicated(
            homeSections.flatMap(\.items)
                + searchResults.allItems
                + catalogBrowseItems.values.flatMap { $0 }
                + generatedMixes.flatMap(\.tracks)
                + youtubeLibraryItems
                + library.likedTracks
                + library.history
                + library.playlists.flatMap(\.tracks)
                + playback.queue
        ).filter(\.isPlayableTrack)
    }
}
