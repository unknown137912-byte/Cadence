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
    private var messageTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?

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
        restorePlaybackState()
        downloads.onDownloadCompleted = { [weak self] item in
            guard let self, self.settings.settings.notificationsEnabled else { return }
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
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.homePhase = .failed(error.localizedDescription)
            }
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
        let playbackQueue = queue ?? playback.queueForPlayback(from: item, fallback: allKnownTracks)
        playback.play(item, in: playbackQueue)
        if playback.isPlaying { library.recordPlayed(item) }
        persistPlaybackState()
        if let error = playback.playbackError { showMessage(error) }
    }

    func toggleLike(_ item: MediaItem) {
        library.toggleLike(item)
        let message = library.isLiked(item) ? "Saved to Liked Songs" : "Removed from Liked Songs"
        showMessage(message)
    }

    func addToQueue(_ item: MediaItem) {
        playback.enqueue(item)
        persistPlaybackState()
        showMessage("Added to queue")
    }

    func addToPlaylist(_ item: MediaItem, playlistID: LocalPlaylist.ID) {
        library.add(item, to: playlistID)
        showMessage("Added to playlist")
    }

    func download(_ item: MediaItem) {
        if downloads.enqueue(item) != nil {
            selectedSection = .downloads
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

    func showLyrics(for item: MediaItem) {
        presentedSheet = .lyrics(item)
        loadLyrics(for: item)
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

    func restorePlaybackState() {
        guard settings.settings.restoreQueueOnLaunch,
              let saved = library.loadPlaybackState() else { return }
        playback.volume = saved.volume
        playback.repeatMode = saved.repeatMode
        playback.isShuffled = saved.isShuffled
        playback.restoreQueue(saved.queue, currentIndex: saved.currentIndex)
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

    private var allKnownTracks: [MediaItem] {
        homeSections.flatMap(\.items).filter(\.isPlayableTrack)
    }
}
