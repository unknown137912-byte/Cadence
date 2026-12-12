import AppKit
import XCTest
@testable import Cadence

final class CadenceRedesignTests: XCTestCase {
    func testPaletteInkKeepsContrastAboveWCAGThreshold() {
        let samples = [
            PaletteColor(red: 0, green: 0, blue: 0),
            PaletteColor(red: 1, green: 1, blue: 1),
            PaletteColor(red: 0.5, green: 0.5, blue: 0.5),
            PaletteColor(red: 0.93, green: 0.21, blue: 0.12),
            PaletteColor(red: 0.11, green: 0.48, blue: 0.25)
        ]

        for background in samples {
            XCTAssertGreaterThanOrEqual(
                PaletteColor.contrastRatio(background, background.bestInk),
                4.5,
                "Best ink should remain readable on \(background)"
            )
        }
    }

    func testPaletteFallbackUsesArtworkToneAndValidInk() {
        let palette = AlbumPalette.fallback(for: .ember)

        XCTAssertGreaterThanOrEqual(PaletteColor.contrastRatio(palette.dominant, palette.inkOnDominant), 4.5)
        XCTAssertGreaterThanOrEqual(PaletteColor.contrastRatio(palette.accent, palette.inkOnAccent), 4.5)
        XCTAssertGreaterThanOrEqual(palette.vibrant.saturation, 0)
        XCTAssertLessThanOrEqual(palette.vibrant.saturation, 1)
    }

    func testPaletteExtractorReadsArtworkBytes() {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 8,
            bitsPerPixel: 32
        )
        guard let bitmap else {
            XCTFail("Could not create a small artwork bitmap")
            return
        }
        // Write RGBA bytes directly: NSBitmapImageRep.setColor is a no-op for
        // this bitmap on newer macOS (the buffer stays all-zero/transparent).
        if let pointer = bitmap.bitmapData {
            let bytes = UnsafeMutableRawBufferPointer(start: pointer, count: 16)
            let pixels: [[UInt8]] = [
                [255, 0, 0, 255], [255, 0, 0, 255],      // red, red
                [255, 165, 0, 255], [0, 0, 0, 255]       // orange, black
            ]
            for index in 0..<16 { bytes[index] = pixels[index / 4][index % 4] }
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            XCTFail("Could not encode test artwork")
            return
        }

        let palette = PaletteExtractor.extract(from: data)
        XCTAssertNotNil(palette)
        if let palette {
            XCTAssertGreaterThanOrEqual(PaletteColor.contrastRatio(palette.dominant, palette.inkOnDominant), 4.5)
        }
    }

    func testGeneratedMixesOnlyContainInputTracksAndDeduplicate() {
        let liked = track(id: "liked", title: "Loved", artist: "North")
        let recent = track(id: "recent", title: "Recent", artist: "North")
        let discovery = track(id: "discovery", title: "New", artist: "Other")
        let mixes = MixEngine.generateMixes(
            history: [recent, liked],
            liked: [liked],
            candidates: [discovery, discovery, recent]
        )
        let knownIDs = Set([liked, recent, discovery].map(\.stableID))

        XCTAssertTrue(mixes.contains { $0.kind == .yourMix })
        XCTAssertTrue(mixes.contains { $0.kind == .artistMix })
        for mix in mixes {
            XCTAssertEqual(mix.tracks.count, Set(mix.tracks.map(\.stableID)).count)
            XCTAssertTrue(mix.tracks.allSatisfy { knownIDs.contains($0.stableID) })
        }
    }

    func testArtistMixRanksArtistsByStoredPlayCount() {
        let artistOneTrack = track(id: "artist-one", title: "First Artist Song", artist: "Artist One")
        let artistTwoTrack = track(id: "artist-two", title: "Second Artist Song", artist: "Artist Two")
        let additionalTrack = track(id: "artist-two-extra", title: "Another Song", artist: "Artist Two")
        let mixes = MixEngine.generateMixes(
            history: [artistOneTrack, artistTwoTrack],
            liked: [],
            candidates: [additionalTrack],
            playCounts: [artistOneTrack.stableID: 2, artistTwoTrack.stableID: 14]
        )

        XCTAssertEqual(mixes.first(where: { $0.kind == .artistMix })?.title, "Artist Two Mix")
        XCTAssertEqual(MixEngine.catalogSeeds(
            history: [artistOneTrack, artistTwoTrack],
            playCounts: [artistOneTrack.stableID: 2, artistTwoTrack.stableID: 14]
        ).first, "Artist Two")
    }

    func testSmartShuffleDeduplicatesStableIDs() {
        let first = track(id: "same-id", title: "First", artist: "A")
        let duplicate = track(id: "same-id", title: "Duplicate representation", artist: "A")
        let second = track(id: "second-id", title: "Second", artist: "B")

        let shuffled = MixEngine.smartShuffle(
            tracks: [first, duplicate, second],
            favorites: [],
            recent: [],
            seed: 7
        )

        XCTAssertEqual(shuffled.count, 2)
        XCTAssertEqual(Set(shuffled.map(\.stableID)), Set([first.stableID, second.stableID]))
    }

    func testRadioQueueKeepsSeedFirstAndRemovesDuplicates() {
        let seed = track(id: "seed", title: "Seed", artist: "A")
        let related = track(id: "related", title: "Related", artist: "B")
        let duplicate = track(id: "related", title: "Related", artist: "B")
        let nonTrack = MediaItem(id: "album", kind: .album, title: "Album", subtitle: "A", artist: "A", artworkTone: .ember)
        let extra = track(id: "extra", title: "Extra", artist: "A")

        let queue = MixEngine.radioQueue(seed: seed, related: [related, nonTrack], candidates: [duplicate, extra], limit: 2)

        XCTAssertEqual(queue.first?.stableID, seed.stableID)
        XCTAssertEqual(queue.map(\.stableID), [seed.stableID, related.stableID])
    }

    func testSmartPlaylistRulesMatchRatingPlaysAndAddedDate() {
        let item = track(id: "rule-track", title: "Night Song", artist: "Aster Vale")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let date = now.addingTimeInterval(-2 * 86_400)
        let rules = [
            SmartPlaylistRule(field: .artistContains, value: "aster"),
            SmartPlaylistRule(field: .titleContains, value: "night"),
            SmartPlaylistRule(field: .minimumPlays, value: "3"),
            SmartPlaylistRule(field: .minimumRating, value: "4"),
            SmartPlaylistRule(field: .addedWithinDays, value: "7"),
            SmartPlaylistRule(field: .liked, value: "true")
        ]

        XCTAssertTrue(rules.allSatisfy {
            $0.matches(item: item, isLiked: true, playCount: 4, rating: 5, addedAt: date, now: now)
        })
        XCTAssertFalse(SmartPlaylistRule(field: .addedWithinDays, value: "1")
            .matches(item: item, isLiked: true, playCount: 4, rating: 5, addedAt: date, now: now))
    }

    func testSmartPlaylistRejectsMalformedOrImpossibleThresholds() {
        let item = track(id: "threshold", title: "Song", artist: "Artist")
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertFalse(SmartPlaylistRule(field: .minimumPlays, value: "many")
            .matches(item: item, isLiked: false, playCount: 99, rating: nil, addedAt: now, now: now))
        XCTAssertFalse(SmartPlaylistRule(field: .minimumRating, value: "9")
            .matches(item: item, isLiked: false, playCount: 99, rating: 5, addedAt: now, now: now))
        XCTAssertFalse(SmartPlaylistRule(field: .addedWithinDays, value: "-1")
            .matches(item: item, isLiked: false, playCount: 0, rating: nil, addedAt: now, now: now))
    }

    func testBackupRatingDecodeClampsStarsToSupportedRange() throws {
        let json = #"{"ratings":[{"trackID":"track","stars":99}]}"#.data(using: .utf8)!
        let backup = try JSONDecoder().decode(ImportExport.LibraryBackup.self, from: json)

        XCTAssertEqual(backup.ratings.first?.stars, 5)
    }

    func testSleepTimerPresetsHaveExpectedDurations() {
        XCTAssertNil(SleepTimerOption.off.minutes)
        XCTAssertEqual(SleepTimerOption.ten.minutes, 10)
        XCTAssertEqual(SleepTimerOption.fifteen.minutes, 15)
        XCTAssertEqual(SleepTimerOption.thirty.minutes, 30)
        XCTAssertEqual(SleepTimerOption.fortyFive.minutes, 45)
        XCTAssertEqual(SleepTimerOption.sixty.minutes, 60)
        XCTAssertNil(SleepTimerOption.endOfTrack.minutes)
        XCTAssertEqual(SleepTimerOption.endOfTrack.displayName, "End of track")
    }

    func testM3UImportAndExportRoundTripMetadata() {
        let original = track(id: "m3u", title: "A Song", artist: "An Artist")
        let generated = ImportExport.generateM3U(tracks: [original], playlistName: "Evening")
        let entries = ImportExport.parseM3U(generated)

        XCTAssertTrue(generated.hasPrefix("#EXTM3U"))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.title, "A Song")
        XCTAssertEqual(entries.first?.artist, "An Artist")
    }

    func testCSVParserHandlesQuotedCommasAndQuotes() {
        let input = "title,artist,album,duration_seconds,video_id\n\"Blue, Blue\",\"The \"\"Band\"\"\",Album,180,id"
        let entries = ImportExport.parseCSV(input)

        XCTAssertEqual(entries.first?.title, "Blue, Blue")
        XCTAssertEqual(entries.first?.artist, "The \"Band\"")
        XCTAssertEqual(entries.first?.durationSeconds, 180)
    }

    func testOlderBackupDecodesWithoutResumePositions() throws {
        let json = #"{"likedTracks":[],"history":[],"playlists":[]}"#.data(using: .utf8)!
        let backup = try JSONDecoder().decode(ImportExport.LibraryBackup.self, from: json)

        XCTAssertTrue(backup.resumePositions.isEmpty)
        XCTAssertGreaterThan(backup.exportedAt.timeIntervalSince1970, 0)
    }

    func testBackupJSONRoundTripsLocalLibraryData() throws {
        let item = track(id: "backup-track", title: "Backup", artist: "Artist")
        let playlist = LocalPlaylist(name: "Saved", tracks: [item])
        let backup = ImportExport.LibraryBackup(
            likedTracks: [item],
            history: [item],
            playlists: [playlist],
            followedArtists: [FollowedArtist(artistID: "artist-id", name: "Artist")],
            ratings: [TrackRating(trackID: item.stableID, stars: 5)],
            playCounts: [item.stableID: 9],
            smartRules: [playlist.id.uuidString: [SmartPlaylistRule(field: .liked, value: "true")]],
            addedDates: [item.stableID: Date(timeIntervalSince1970: 100)],
            resumePositions: [item.stableID: 47.5],
            exportedAt: Date(timeIntervalSince1970: 200)
        )
        let data = try XCTUnwrap(ImportExport.generateBackup(backup))
        let restored = try XCTUnwrap(ImportExport.parseBackup(data))

        XCTAssertEqual(restored.likedTracks.map(\.stableID), [item.stableID])
        XCTAssertEqual(restored.followedArtists.first?.name, "Artist")
        XCTAssertEqual(restored.playCounts[item.stableID], 9)
        XCTAssertEqual(restored.smartRules[playlist.id.uuidString]?.first?.field, .liked)
        XCTAssertEqual(restored.addedDates[item.stableID], Date(timeIntervalSince1970: 100))
        XCTAssertEqual(restored.resumePositions[item.stableID], 47.5)
    }

    @MainActor
    func testPlayNextInsertsImmediatelyAfterCurrentTrack() {
        let first = track(id: "first", title: "First", artist: "A")
        let second = track(id: "second", title: "Second", artist: "A")
        let inserted = track(id: "inserted", title: "Inserted", artist: "B")
        let playback = PlaybackController()

        playback.play(first, in: [first, second])
        playback.playNext(inserted)

        XCTAssertEqual(playback.queue.map(\.stableID), [first.stableID, inserted.stableID, second.stableID])
        XCTAssertEqual(playback.currentItem?.stableID, first.stableID)
    }

    @MainActor
    func testLocalFileOrPreviewTakesPrecedenceOverWebsitePlayback() throws {
        let localFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence-local-playback-\(UUID().uuidString).m4a")
        try Data([0x01]).write(to: localFileURL)
        defer { try? FileManager.default.removeItem(at: localFileURL) }

        let item = MediaItem(
            id: "local-youtube-track",
            kind: .track,
            title: "Local copy",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean,
            videoId: "youtube-video",
            localFileURL: localFileURL
        )
        let playback = PlaybackController()
        playback.restoreQueue([item], currentIndex: 0)

        XCTAssertFalse(playback.isWebsitePlayback)

        let previewItem = MediaItem(
            id: "preview-youtube-track",
            kind: .track,
            title: "Explicit preview",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean,
            videoId: "youtube-preview-track",
            previewURL: URL(string: "https://example.com/preview.m4a")
        )
        playback.restoreQueue([previewItem], currentIndex: 0)
        XCTAssertFalse(playback.isWebsitePlayback)

        let missingFileItem = item.withLocalFile(localFileURL.appendingPathComponent("missing.m4a"))
        playback.restoreQueue([missingFileItem], currentIndex: 0)
        XCTAssertTrue(playback.isWebsitePlayback)
    }

    @MainActor
    func testInactivePlaybackBackendCannotAdvanceQueue() throws {
        let localFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadence-backend-test-\(UUID().uuidString).m4a")
        try Data([0x01]).write(to: localFileURL)
        defer { try? FileManager.default.removeItem(at: localFileURL) }

        let websiteTrack = track(id: "website-track", title: "Website", artist: "Artist")
        let nextTrack = track(id: "next-track", title: "Next", artist: "Artist")
        let localTrack = websiteTrack.withLocalFile(localFileURL)
        let engine = AudioPlaybackEngine()
        let websitePlayer = YouTubeMusicWebPlayer()
        let playback = PlaybackController(engine: engine, youtubeMusicPlayer: websitePlayer)

        playback.restoreQueue([websiteTrack, nextTrack], currentIndex: 0)
        engine.onEnded?()
        XCTAssertEqual(playback.currentItem?.stableID, websiteTrack.stableID)

        playback.restoreQueue([localTrack, nextTrack], currentIndex: 0)
        websitePlayer.onEnded?()
        XCTAssertEqual(playback.currentItem?.stableID, localTrack.stableID)
    }

    @MainActor
    func testPlaybackQueueDeduplicatesAndSelectsByStableID() {
        let duplicate = MediaItem(
            id: "duplicate-representation",
            kind: .track,
            title: "Older representation",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean,
            videoId: "shared-video"
        )
        let selected = MediaItem(
            id: "selected-representation",
            kind: .track,
            title: "Selected representation",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean,
            videoId: "shared-video"
        )
        let next = track(id: "next", title: "Next", artist: "Artist")
        let playback = PlaybackController()

        playback.play(selected, in: [duplicate, next, duplicate])

        XCTAssertEqual(playback.queue.map(\.stableID), ["shared-video", next.stableID])
        XCTAssertEqual(playback.currentItem?.title, "Selected representation")
    }

    @MainActor
    func testManualSeekToBeginningNotifiesResumePersistence() {
        let item = track(id: "seek", title: "Seek", artist: "Artist")
        let playback = PlaybackController()
        var observedUserSeek: Double?
        var seekCallbackCount = 0
        playback.onUserSeek = { _, seconds in
            observedUserSeek = seconds
            seekCallbackCount += 1
        }

        playback.play(item, in: [item])
        playback.seek(to: 0)
        XCTAssertEqual(observedUserSeek, 0)
        XCTAssertEqual(seekCallbackCount, 1)

        playback.seek(to: 0, isUserInitiated: false)
        XCTAssertEqual(seekCallbackCount, 1)
    }

    @MainActor
    func testQueueInsertionRejectsMetadataOnlyItems() {
        let metadataOnly = MediaItem(
            id: "metadata-only",
            kind: .track,
            title: "No audio location",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .cloud
        )
        let playback = PlaybackController()

        playback.enqueue(metadataOnly)
        playback.playNext(metadataOnly)
        playback.playSoon(metadataOnly)

        XCTAssertTrue(playback.queue.isEmpty)
    }

    @MainActor
    func testLibraryRecordsAddedDateRatingsAndPlayCounts() {
        let library = LibraryStore()
        let item = track(id: "library-track", title: "Library", artist: "Artist")

        library.toggleLike(item)
        library.recordPlayed(item)
        library.setRating(4, for: item)

        XCTAssertNotNil(library.addedDates[item.stableID])
        XCTAssertEqual(library.playCounts[item.stableID], 1)
        XCTAssertEqual(library.rating(for: item), 4)
    }

    @MainActor
    func testBackupRestoreMergesExistingLibraryAndResumeState() {
        let library = LibraryStore()
        let existing = track(id: "existing", title: "Existing", artist: "Artist")
        let imported = track(id: "imported", title: "Imported", artist: "Artist")
        library.toggleLike(existing)
        let backup = ImportExport.LibraryBackup(
            likedTracks: [imported],
            history: [imported],
            playlists: [],
            resumePositions: [imported.stableID: 61]
        )

        library.restoreBackup(backup)

        XCTAssertTrue(library.isLiked(existing))
        XCTAssertTrue(library.isLiked(imported))
        XCTAssertEqual(library.history.first?.stableID, imported.stableID)
        XCTAssertEqual(library.resumePosition(for: imported), 61)
    }

    @MainActor
    func testBackupRestoreFiltersNonTrackItemsAndMetadata() {
        let library = LibraryStore()
        let album = MediaItem(
            id: "backup-album",
            kind: .album,
            title: "Album",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean
        )
        let savedTrack = track(id: "backup-playlist-track", title: "Track", artist: "Artist")
        let playlist = LocalPlaylist(name: "Imported", tracks: [album, savedTrack])
        let backup = ImportExport.LibraryBackup(
            likedTracks: [album],
            history: [album],
            playlists: [playlist],
            ratings: [TrackRating(trackID: album.stableID, stars: 5)],
            playCounts: [album.stableID: 12],
            resumePositions: [album.stableID: 30]
        )

        library.restoreBackup(backup)

        XCTAssertFalse(library.isLiked(album))
        XCTAssertTrue(library.history.isEmpty)
        XCTAssertEqual(library.playlists.first?.tracks.map(\.stableID), [savedTrack.stableID])
        XCTAssertNil(library.rating(for: album))
        XCTAssertNil(library.resumePosition(for: album))
        XCTAssertNil(library.playCounts[album.stableID])
    }

    @MainActor
    func testContinueListeningUsesOnlyTracksWithSavedResumePositions() {
        let library = LibraryStore()
        let resumed = track(id: "resume", title: "Resumable", artist: "Artist")
        let completed = track(id: "completed", title: "Already finished", artist: "Artist")
        library.recordPlayed(resumed)
        library.recordPlayed(completed)
        library.saveResumePosition(45, for: resumed)
        library.saveResumePosition(0, for: completed)

        XCTAssertEqual(library.continueListeningTracks.map(\.stableID), [resumed.stableID])
        library.clearResumePosition(for: resumed)
        XCTAssertTrue(library.continueListeningTracks.isEmpty)
    }

    @MainActor
    func testLibraryDoesNotLikeOrPlaylistCollections() {
        let library = LibraryStore()
        let album = MediaItem(
            id: "album",
            kind: .album,
            title: "Album",
            subtitle: "Artist",
            artist: "Artist",
            artworkTone: .ocean
        )
        let playlist = library.createPlaylist(named: "Tracks only")

        library.toggleLike(album)
        if let playlist { library.add(album, to: playlist.id) }

        XCTAssertFalse(library.isLiked(album))
        XCTAssertTrue(library.playlists.first?.tracks.isEmpty ?? true)
    }

    private func track(id: String, title: String, artist: String) -> MediaItem {
        MediaItem(
            id: id,
            kind: .track,
            title: title,
            subtitle: "\(artist) · Album",
            artist: artist,
            durationSeconds: 200,
            artworkTone: .ocean,
            videoId: "video-\(id)"
        )
    }
}
