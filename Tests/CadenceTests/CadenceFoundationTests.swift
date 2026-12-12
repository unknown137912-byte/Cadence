import XCTest
@testable import Cadence

final class CadenceFoundationTests: XCTestCase {
    func testBundledCatalogSearchFindsTrackByArtist() async throws {
        let catalog = BundledCatalogService()

        let results = try await catalog.search(for: "Mira")

        XCTAssertEqual(results.tracks.map(\.title), ["Afterglow"])
        XCTAssertEqual(results.albums.map(\.title), ["Open Water"])
        XCTAssertEqual(results.artists.map(\.title), ["Mira Sol"])
    }

    func testEmptySearchDoesNotReturnEveryCatalogItem() async throws {
        let catalog = BundledCatalogService()

        let results = try await catalog.search(for: "   ")

        XCTAssertTrue(results.isEmpty)
    }

    @MainActor
    func testLibraryDoesNotAddDuplicateTrackToPlaylist() {
        let store = LibraryStore()
        let item = sampleTrack
        let playlist = store.createPlaylist(named: "Evening")

        XCTAssertNotNil(playlist)
        guard let playlist else { return }

        store.add(item, to: playlist.id)
        store.add(item, to: playlist.id)

        XCTAssertEqual(store.playlists.first?.tracks, [item])
    }

    @MainActor
    func testPlaybackQueueMovesToNextItem() {
        let first = sampleTrack
        let second = MediaItem(
            id: "second",
            kind: .track,
            title: "Second",
            subtitle: "Cadence",
            artist: "Cadence",
            durationSeconds: 180,
            artworkTone: .ocean,
            videoId: "second-video"
        )
        let player = PlaybackController()

        player.play(first, in: [first, second])
        player.skipNext()

        XCTAssertEqual(player.currentItem, second)
        XCTAssertEqual(player.currentIndex, 1)
        XCTAssertFalse(player.isPlaying, "The WebKit player is not attached in this unit test.")
        XCTAssertNil(player.playbackError)
    }

    @MainActor
    func testLibraryPersistsLikesHistoryAndPlaylists() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence-test-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }

        let item = sampleTrack
        let store = LibraryStore(database: try Database(path: databaseURL.path))
        let playlist = store.createPlaylist(named: "Persistent")
        XCTAssertNotNil(playlist)
        store.toggleLike(item)
        store.recordPlayed(item)
        if let playlist { store.add(item, to: playlist.id) }

        let reopened = LibraryStore(database: try Database(path: databaseURL.path))
        XCTAssertTrue(reopened.isLiked(item))
        XCTAssertEqual(reopened.history.first?.stableID, item.stableID)
        XCTAssertEqual(reopened.playlists.first?.tracks.first?.stableID, item.stableID)
    }

    func testLRCParserSupportsMultipleTimestampsOnOneLine() {
        let lines = LRCParser.parse("[00:01.00][00:02.50]Hello\n[00:05.00]World")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].time, 1.0)
        XCTAssertEqual(lines[1].time, 2.5)
        XCTAssertEqual(lines[2].text, "World")
    }

    func testSettingsDecodeUsesDefaultsForNewKeys() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.volume, 0.8)
        XCTAssertEqual(settings.repeatMode, .off)
        XCTAssertEqual(settings.region, "US")
    }

    func testDatabaseRunsVersionedMigration() throws {
        let database = try Database(inMemory: true)
        XCTAssertEqual(database.userVersion, Database.currentVersion)
        let rows = try database.query("SELECT name FROM sqlite_master WHERE type = 'table'")
        XCTAssertTrue(rows.contains { $0["name"]?.stringValue == "playlist_tracks" })
    }

    private var sampleTrack: MediaItem {
        MediaItem(
            id: "sample",
            kind: .track,
            title: "Sample Track",
            subtitle: "Cadence",
            artist: "Cadence",
            durationSeconds: 200,
            artworkTone: .violet,
            videoId: "sample-video"
        )
    }
}
