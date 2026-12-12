import Foundation
import Observation

/// SQLite-backed library: liked songs, listening history, local playlists,
/// download records, settings and queue restoration. Mutations are written
/// through synchronously; failures are retained in `lastPersistenceError`
/// and surfaced in Settings rather than being silently discarded.
@MainActor
@Observable
final class LibraryStore {
    private(set) var likedTracks: [MediaItem] = []
    private(set) var history: [MediaItem] = []
    private(set) var playlists: [LocalPlaylist] = []
    private(set) var downloadJobs: [DownloadJob] = []
    private(set) var lastPersistenceError: String?
    private(set) var followedArtists: [FollowedArtist] = []
    private(set) var ratings: [String: Int] = [:]
    private(set) var playCounts: [String: Int] = [:]
    private(set) var smartRules: [LocalPlaylist.ID: [SmartPlaylistRule]] = [:]
    private(set) var resumePositions: [String: Double] = [:]
    private(set) var addedDates: [String: Date] = [:]

    private let database: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(database: Database) {
        self.database = database
        loadAll()
    }

    /// In-memory database by default (tests, previews). The app passes a
    /// file-backed database explicitly.
    convenience init() {
        do {
            try self.init(database: Database(inMemory: true))
        } catch {
            fatalError("Could not create an in-memory Cadence database: \(error.localizedDescription)")
        }
    }

    // MARK: - Likes

    func isLiked(_ item: MediaItem) -> Bool {
        likedTracks.contains { $0.stableID == item.stableID }
    }

    func toggleLike(_ item: MediaItem) {
        guard item.kind == .track else { return }
        if isLiked(item) {
            removeLike(item)
        } else {
            likedTracks.insert(item, at: 0)
            markAdded(item)
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO liked_tracks (id, item_json, liked_at) VALUES (?, ?, ?)",
                    bindings: [.text(item.stableID), .text(json(item)), .int(Int(Date().timeIntervalSince1970))]
                )
            }
        }
        recomputeSmartPlaylists()
    }

    func removeLike(_ item: MediaItem) {
        likedTracks.removeAll { $0.stableID == item.stableID }
        persist {
            try database.execute("DELETE FROM liked_tracks WHERE id = ?", bindings: [.text(item.stableID)])
        }
        recomputeSmartPlaylists()
    }

    func setLiked(_ item: MediaItem, liked: Bool) {
        if liked != isLiked(item) { toggleLike(item) }
    }

    // MARK: - History

    func recordPlayed(_ item: MediaItem) {
        guard item.kind == .track else { return }
        history.removeAll { $0.stableID == item.stableID }
        history.insert(item, at: 0)
        if history.count > 500 { history = Array(history.prefix(500)) }
        markAdded(item)
        playCounts[item.stableID, default: 0] += 1
        let count = playCounts[item.stableID] ?? 1
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO history (id, item_json, played_at) VALUES (?, ?, ?)",
                bindings: [.text(item.stableID), .text(json(item)), .int(Int(Date().timeIntervalSince1970))]
            )
            try database.execute(
                "INSERT OR REPLACE INTO play_counts (track_id, item_json, play_count, last_played) VALUES (?, ?, ?, ?)",
                bindings: [.text(item.stableID), .text(json(item)), .int(count), .int(Int(Date().timeIntervalSince1970))]
            )
        }
        recomputeSmartPlaylists()
    }

    func removeFromHistory(_ item: MediaItem) {
        history.removeAll { $0.stableID == item.stableID }
        persist {
            try database.execute("DELETE FROM history WHERE id = ?", bindings: [.text(item.stableID)])
        }
        recomputeSmartPlaylists()
    }

    func clearHistory() {
        history = []
        persist { try database.execute("DELETE FROM history") }
        recomputeSmartPlaylists()
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(named name: String) -> LocalPlaylist? {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return nil }
        let playlist = LocalPlaylist(name: cleanedName)
        playlists.insert(playlist, at: 0)
        persist {
            try database.execute(
                "INSERT INTO playlists (id, name, created_at, is_smart) VALUES (?, ?, ?, 0)",
                bindings: [.text(playlist.id.uuidString), .text(playlist.name), .int(Int(playlist.createdAt.timeIntervalSince1970))]
            )
        }
        return playlist
    }

    @discardableResult
    func createSmartPlaylist(named name: String, rules: [SmartPlaylistRule]) -> LocalPlaylist? {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return nil }
        let playlist = LocalPlaylist(name: cleanedName, isSmart: true)
        playlists.insert(playlist, at: 0)
        smartRules[playlist.id] = rules
        persist {
            try database.execute(
                "INSERT INTO playlists (id, name, created_at, is_smart) VALUES (?, ?, ?, 1)",
                bindings: [.text(playlist.id.uuidString), .text(playlist.name), .int(Int(playlist.createdAt.timeIntervalSince1970))]
            )
            try database.execute(
                "INSERT OR REPLACE INTO smart_rules (playlist_id, rules_json) VALUES (?, ?)",
                bindings: [.text(playlist.id.uuidString), .text(json(rules))]
            )
        }
        recomputeSmartPlaylists()
        return playlist
    }

    func updateSmartRules(for playlistID: LocalPlaylist.ID, rules: [SmartPlaylistRule]) {
        smartRules[playlistID] = rules
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO smart_rules (playlist_id, rules_json) VALUES (?, ?)",
                bindings: [.text(playlistID.uuidString), .text(json(rules))]
            )
        }
        recomputeSmartPlaylists()
    }

    /// Recomputes every smart playlist from the current library.
    func recomputeSmartPlaylists() {
        let candidates = MixEngine.deduplicated(likedTracks + history + playlists.flatMap(\.tracks))
            .filter { $0.kind == .track }
        for index in playlists.indices where playlists[index].isSmart {
            guard let rules = smartRules[playlists[index].id] else { continue }
            playlists[index].tracks = candidates.filter { item in
                rules.allSatisfy { rule in
                    rule.matches(
                        item: item,
                        isLiked: isLiked(item),
                        playCount: playCounts[item.stableID] ?? 0,
                        rating: ratings[item.stableID],
                        addedAt: addedDates[item.stableID]
                    )
                }
            }
        }
    }

    func setPlaylistDescription(_ description: String?, for playlistID: LocalPlaylist.ID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let cleaned = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists[index].playlistDescription = (cleaned?.isEmpty == false) ? cleaned : nil
        persist {
            try database.execute(
                "UPDATE playlists SET description = ? WHERE id = ?",
                bindings: [playlists[index].playlistDescription.map { .text($0) } ?? .null, .text(playlistID.uuidString)]
            )
        }
    }

    func setPlaylistFolder(_ folder: String?, for playlistID: LocalPlaylist.ID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let cleaned = folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        playlists[index].folder = (cleaned?.isEmpty == false) ? cleaned : nil
        persist {
            try database.execute(
                "UPDATE playlists SET folder = ? WHERE id = ?",
                bindings: [playlists[index].folder.map { .text($0) } ?? .null, .text(playlistID.uuidString)]
            )
        }
    }

    @discardableResult
    func duplicatePlaylist(id: LocalPlaylist.ID) -> LocalPlaylist? {
        guard let source = playlists.first(where: { $0.id == id }) else { return nil }
        let copy = LocalPlaylist(
            name: "\(source.name) copy",
            tracks: source.tracks,
            playlistDescription: source.playlistDescription,
            folder: source.folder,
            isSmart: false
        )
        playlists.insert(copy, at: 0)
        persist {
            try database.execute(
                "INSERT INTO playlists (id, name, created_at, description, folder, is_smart) VALUES (?, ?, ?, ?, ?, 0)",
                bindings: [
                    .text(copy.id.uuidString), .text(copy.name),
                    .int(Int(copy.createdAt.timeIntervalSince1970)),
                    copy.playlistDescription.map { .text($0) } ?? .null,
                    copy.folder.map { .text($0) } ?? .null
                ]
            )
            for (position, track) in copy.tracks.enumerated() {
                try database.execute(
                    "INSERT OR REPLACE INTO playlist_tracks (playlist_id, track_id, position, item_json) VALUES (?, ?, ?, ?)",
                    bindings: [.text(copy.id.uuidString), .text(track.stableID), .int(position), .text(json(track))]
                )
            }
        }
        return copy
    }

    func renamePlaylist(id: LocalPlaylist.ID, to name: String) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty,
              let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = cleanedName
        persist {
            try database.execute(
                "UPDATE playlists SET name = ? WHERE id = ?",
                bindings: [.text(cleanedName), .text(id.uuidString)]
            )
        }
    }

    func add(_ item: MediaItem, to playlistID: LocalPlaylist.ID) {
        guard item.kind == .track,
              let index = playlists.firstIndex(where: { $0.id == playlistID }),
              !playlists[index].isSmart else { return }
        guard !playlists[index].tracks.contains(where: { $0.stableID == item.stableID }) else { return }
        playlists[index].tracks.append(item)
        markAdded(item)
        let position = playlists[index].tracks.count - 1
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO playlist_tracks (playlist_id, track_id, position, item_json) VALUES (?, ?, ?, ?)",
                bindings: [.text(playlistID.uuidString), .text(item.stableID), .int(position), .text(json(item))]
            )
        }
        recomputeSmartPlaylists()
    }

    func remove(_ item: MediaItem, from playlistID: LocalPlaylist.ID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].tracks.removeAll { $0.stableID == item.stableID }
        persist {
            try database.execute(
                "DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?",
                bindings: [.text(playlistID.uuidString), .text(item.stableID)]
            )
            // Re-normalize positions so ordering survives relaunch.
            for (position, track) in playlists[index].tracks.enumerated() {
                try database.execute(
                    "UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?",
                    bindings: [.int(position), .text(playlistID.uuidString), .text(track.stableID)]
                )
            }
        }
        recomputeSmartPlaylists()
    }

    func moveTrack(in playlistID: LocalPlaylist.ID, fromOffsets: IndexSet, toOffset: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let moving = fromOffsets.sorted().map { playlists[index].tracks[$0] }
        for offset in fromOffsets.sorted(by: >) { playlists[index].tracks.remove(at: offset) }
        let insertion = max(0, min(toOffset - fromOffsets.filter { $0 < toOffset }.count, playlists[index].tracks.count))
        playlists[index].tracks.insert(contentsOf: moving, at: insertion)
        persist {
            for (position, track) in playlists[index].tracks.enumerated() {
                try database.execute(
                    "UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?",
                    bindings: [.int(position), .text(playlistID.uuidString), .text(track.stableID)]
                )
            }
        }
    }

    func deletePlaylist(id: LocalPlaylist.ID) {
        playlists.removeAll { $0.id == id }
        smartRules.removeValue(forKey: id)
        persist {
            try database.execute("DELETE FROM playlist_tracks WHERE playlist_id = ?", bindings: [.text(id.uuidString)])
            try database.execute("DELETE FROM smart_rules WHERE playlist_id = ?", bindings: [.text(id.uuidString)])
            try database.execute("DELETE FROM playlists WHERE id = ?", bindings: [.text(id.uuidString)])
        }
        recomputeSmartPlaylists()
    }

    // MARK: - Downloads

    func saveDownloadJob(_ job: DownloadJob) {
        if let index = downloadJobs.firstIndex(where: { $0.id == job.id }) {
            downloadJobs[index] = job
        } else {
            downloadJobs.insert(job, at: 0)
        }
        persist {
            try database.execute(
                """
                INSERT OR REPLACE INTO downloads
                (id, item_json, status, progress, bytes_received, total_bytes, file_path, error, created_at, updated_at, retry_count)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                bindings: [
                    .text(job.id.uuidString), .text(json(job.item)), .text(job.status.rawValue),
                    .double(job.progress), .int(Int(job.bytesReceived)), .int(Int(job.totalBytes)),
                    job.fileURL.map { .text($0.path) } ?? .null,
                    job.errorMessage.map { .text($0) } ?? .null,
                    .int(Int(job.createdAt.timeIntervalSince1970)),
                    .int(Int(job.updatedAt.timeIntervalSince1970)),
                    .int(job.retryCount)
                ]
            )
        }
    }

    func deleteDownloadJob(id: UUID) {
        downloadJobs.removeAll { $0.id == id }
        persist {
            try database.execute("DELETE FROM downloads WHERE id = ?", bindings: [.text(id.uuidString)])
        }
    }

    // MARK: - Settings & queue state

    func saveSetting(key: String, value: String) {
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)",
                bindings: [.text(key), .text(value)]
            )
        }
    }

    func loadSetting(key: String) -> String? {
        (try? database.query("SELECT value FROM settings WHERE key = ?", bindings: [.text(key)]).first?["value"]?.stringValue)
    }

    func savePlaybackState(
        queue: [MediaItem],
        currentIndex: Int?,
        volume: Double,
        repeatMode: PlaybackRepeatMode,
        isShuffled: Bool
    ) {
        guard let data = try? encoder.encode(queue), let jsonString = String(data: data, encoding: .utf8) else { return }
        persist {
            try database.execute(
                """
                INSERT OR REPLACE INTO queue_state (id, queue_json, current_index, volume, repeat_mode, is_shuffled)
                VALUES (1, ?, ?, ?, ?, ?)
                """,
                bindings: [
                    .text(jsonString),
                    currentIndex.map { .int($0) } ?? .null,
                    .double(volume),
                    .text(repeatMode.rawValue),
                    .int(isShuffled ? 1 : 0)
                ]
            )
        }
    }

    func loadPlaybackState() -> (queue: [MediaItem], currentIndex: Int?, volume: Double, repeatMode: PlaybackRepeatMode, isShuffled: Bool)? {
        guard let row = try? database.query("SELECT * FROM queue_state WHERE id = 1").first,
              let jsonString = row["queue_json"]?.stringValue,
              let data = jsonString.data(using: .utf8),
              let queue = try? decoder.decode([MediaItem].self, from: data) else { return nil }
        return (
            queue: queue,
            currentIndex: row["current_index"]?.intValue,
            volume: row["volume"]?.doubleValue ?? 0.8,
            repeatMode: PlaybackRepeatMode(rawValue: row["repeat_mode"]?.stringValue ?? "") ?? .off,
            isShuffled: (row["is_shuffled"]?.intValue ?? 0) == 1
        )
    }

    // MARK: - Loading

    private func loadAll() {
        do {
            likedTracks = try database.query("SELECT item_json FROM liked_tracks ORDER BY liked_at DESC")
                .compactMap { $0["item_json"]?.stringValue.flatMap(decodeItem) }
                .filter { $0.kind == .track }
            history = try database.query("SELECT item_json FROM history ORDER BY played_at DESC LIMIT 500")
                .compactMap { $0["item_json"]?.stringValue.flatMap(decodeItem) }
                .filter { $0.kind == .track }
            let playlistRows = try database.query("SELECT * FROM playlists ORDER BY created_at DESC")
            playlists = try playlistRows.map { row in
                let id = UUID(uuidString: row["id"]?.stringValue ?? "") ?? UUID()
                let name = row["name"]?.stringValue ?? "Playlist"
                let createdAt = Date(timeIntervalSince1970: TimeInterval(row["created_at"]?.intValue ?? 0))
                let trackRows = try database.query(
                    "SELECT item_json FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC",
                    bindings: [.text(id.uuidString)]
                )
                let tracks = trackRows.compactMap { $0["item_json"]?.stringValue.flatMap(decodeItem) }
                    .filter { $0.kind == .track }
                return LocalPlaylist(
                    id: id, name: name, tracks: tracks, createdAt: createdAt,
                    playlistDescription: row["description"]?.stringValue,
                    folder: row["folder"]?.stringValue,
                    isSmart: (row["is_smart"]?.intValue ?? 0) == 1
                )
            }
            followedArtists = (try? database.query("SELECT * FROM followed_artists ORDER BY followed_at DESC"))?.compactMap { row -> FollowedArtist? in
                guard let artistID = row["artist_id"]?.stringValue, let name = row["name"]?.stringValue else { return nil }
                return FollowedArtist(artistID: artistID, name: name, followedAt: Date(timeIntervalSince1970: TimeInterval(row["followed_at"]?.intValue ?? 0)))
            } ?? []
            ratings = Dictionary(uniqueKeysWithValues: ((try? database.query("SELECT * FROM track_ratings")) ?? []).compactMap { row -> (String, Int)? in
                guard let trackID = row["track_id"]?.stringValue, let stars = row["stars"]?.intValue else { return nil }
                return (trackID, stars)
            })
            playCounts = Dictionary(uniqueKeysWithValues: ((try? database.query("SELECT * FROM play_counts")) ?? []).compactMap { row -> (String, Int)? in
                guard let trackID = row["track_id"]?.stringValue, let count = row["play_count"]?.intValue else { return nil }
                return (trackID, count)
            })
            smartRules = Dictionary(uniqueKeysWithValues: ((try? database.query("SELECT * FROM smart_rules")) ?? []).compactMap { row -> (LocalPlaylist.ID, [SmartPlaylistRule])? in
                guard let idString = row["playlist_id"]?.stringValue, let id = UUID(uuidString: idString),
                      let jsonString = row["rules_json"]?.stringValue, let data = jsonString.data(using: .utf8),
                      let rules = try? decoder.decode([SmartPlaylistRule].self, from: data) else { return nil }
                return (id, rules)
            })
            resumePositions = Dictionary(uniqueKeysWithValues: ((try? database.query("SELECT * FROM resume_positions")) ?? []).compactMap { row -> (String, Double)? in
                guard let trackID = row["track_id"]?.stringValue, let seconds = row["seconds"]?.doubleValue else { return nil }
                return (trackID, seconds)
            })
            addedDates = Dictionary(uniqueKeysWithValues: ((try? database.query("SELECT * FROM track_added_dates")) ?? []).compactMap { row -> (String, Date)? in
                guard let trackID = row["track_id"]?.stringValue, let seconds = row["added_at"]?.intValue else { return nil }
                return (trackID, Date(timeIntervalSince1970: TimeInterval(seconds)))
            })
            let downloadRows = try database.query("SELECT * FROM downloads ORDER BY created_at DESC")
            downloadJobs = downloadRows.compactMap { row -> DownloadJob? in
                guard let itemJSON = row["item_json"]?.stringValue, let item = decodeItem(itemJSON),
                      let idString = row["id"]?.stringValue, let id = UUID(uuidString: idString) else { return nil }
                var job = DownloadJob(
                    id: id,
                    item: item,
                    status: DownloadStatus(rawValue: row["status"]?.stringValue ?? "") ?? .failed,
                    progress: row["progress"]?.doubleValue ?? 0,
                    bytesReceived: Int64(row["bytes_received"]?.intValue ?? 0),
                    totalBytes: Int64(row["total_bytes"]?.intValue ?? 0),
                    fileURL: row["file_path"]?.stringValue.map { URL(fileURLWithPath: $0) },
                    errorMessage: row["error"]?.stringValue,
                    createdAt: Date(timeIntervalSince1970: TimeInterval(row["created_at"]?.intValue ?? 0)),
                    updatedAt: Date(timeIntervalSince1970: TimeInterval(row["updated_at"]?.intValue ?? 0)),
                    retryCount: row["retry_count"]?.intValue ?? 0
                )
                // Interrupted jobs cannot resume across relaunch without a
                // resume token; surface them as failed with a retry action.
                if job.status.isActive {
                    job.status = .failed
                    job.errorMessage = "Interrupted. Tap retry to continue."
                } else if job.status == .completed,
                          job.fileURL.map({ !FileManager.default.fileExists(atPath: $0.path) }) ?? true {
                    job.status = .failed
                    job.errorMessage = "Downloaded file is missing. Tap retry to download it again."
                }
                return job
            }
            recomputeSmartPlaylists()
        } catch {
            lastPersistenceError = error.localizedDescription
        }
    }

    // MARK: - Ratings, follows, resume, backup

    func rating(for item: MediaItem) -> Int? { ratings[item.stableID] }

    func setRating(_ stars: Int?, for item: MediaItem) {
        guard item.kind == .track else { return }
        if let stars {
            ratings[item.stableID] = min(max(stars, 1), 5)
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO track_ratings (track_id, stars) VALUES (?, ?)",
                    bindings: [.text(item.stableID), .int(ratings[item.stableID] ?? stars)]
                )
            }
        } else {
            ratings.removeValue(forKey: item.stableID)
            persist { try database.execute("DELETE FROM track_ratings WHERE track_id = ?", bindings: [.text(item.stableID)]) }
        }
        recomputeSmartPlaylists()
    }

    func isFollowing(artistID: String) -> Bool {
        followedArtists.contains { $0.artistID == artistID }
    }

    func toggleFollow(_ item: MediaItem) {
        guard let artistID = item.browseId ?? item.channelId, !artistID.isEmpty else { return }
        if isFollowing(artistID: artistID) {
            followedArtists.removeAll { $0.artistID == artistID }
            persist { try database.execute("DELETE FROM followed_artists WHERE artist_id = ?", bindings: [.text(artistID)]) }
        } else {
            let followed = FollowedArtist(artistID: artistID, name: item.title)
            followedArtists.insert(followed, at: 0)
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO followed_artists (artist_id, name, followed_at) VALUES (?, ?, ?)",
                    bindings: [.text(artistID), .text(item.title), .int(Int(followed.followedAt.timeIntervalSince1970))]
                )
            }
        }
    }

    func resumePosition(for item: MediaItem) -> Double? { resumePositions[item.stableID] }

    func saveResumePosition(_ seconds: Double, for item: MediaItem) {
        guard item.kind == .track, seconds.isFinite, seconds >= 0 else { return }
        resumePositions[item.stableID] = seconds
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO resume_positions (track_id, seconds) VALUES (?, ?)",
                bindings: [.text(item.stableID), .double(seconds)]
            )
        }
    }

    func clearResumePosition(for item: MediaItem) {
        guard resumePositions.removeValue(forKey: item.stableID) != nil else { return }
        persist {
            try database.execute("DELETE FROM resume_positions WHERE track_id = ?", bindings: [.text(item.stableID)])
        }
    }

    /// Tracks with a saved nonzero position, ordered by recent local history.
    var continueListeningTracks: [MediaItem] {
        history.filter { $0.kind == .track && (resumePositions[$0.stableID] ?? 0) > 5 }
    }

    /// Recently added local tracks derived from likes, history and playlists.
    var recentlyAddedTracks: [MediaItem] {
        var byID: [String: MediaItem] = [:]
        for item in likedTracks + history + playlists.flatMap(\.tracks)
        where item.kind == .track && byID[item.stableID] == nil {
            byID[item.stableID] = item
        }
        return addedDates.sorted { $0.value > $1.value }.compactMap { byID[$0.key] }
    }

    /// Most-played tracks derived from play counts.
    var mostPlayedTracks: [MediaItem] {
        var byID: [String: MediaItem] = [:]
        for item in likedTracks + history + playlists.flatMap(\.tracks)
        where item.kind == .track && byID[item.stableID] == nil {
            byID[item.stableID] = item
        }
        return playCounts.sorted { $0.value > $1.value }.compactMap { byID[$0.key] }
    }

    /// Top artists by play count.
    var topArtists: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in history where item.kind == .track {
            counts[item.artist, default: 0] += playCounts[item.stableID] ?? 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(10).map { (name: $0.key, count: $0.value) }
    }

    func makeBackup() -> ImportExport.LibraryBackup {
        ImportExport.LibraryBackup(
            likedTracks: likedTracks,
            history: history,
            playlists: playlists,
            followedArtists: followedArtists,
            ratings: ratings.map { TrackRating(trackID: $0.key, stars: $0.value) },
            playCounts: playCounts,
            smartRules: Dictionary(uniqueKeysWithValues: smartRules.map { ($0.key.uuidString, $0.value) }),
            addedDates: addedDates,
            resumePositions: resumePositions,
            exportedAt: Date()
        )
    }

    /// Restores a backup by merging; existing local rows are never wiped.
    func restoreBackup(_ backup: ImportExport.LibraryBackup) {
        let backupLikes = backup.likedTracks.filter { $0.kind == .track }
        let backupHistory = backup.history.filter { $0.kind == .track }
        let backupPlaylistTracks = backup.playlists.flatMap(\.tracks).filter { $0.kind == .track }
        let backupItems = MixEngine.deduplicated(backupLikes + backupHistory + backupPlaylistTracks)
        for item in backupItems {
            markAdded(item, at: backup.addedDates[item.stableID] ?? backup.exportedAt)
        }
        for item in backupLikes where !isLiked(item) { toggleLike(item) }
        for item in backupHistory.reversed() {
            history.removeAll { $0.stableID == item.stableID }
            history.insert(item, at: 0)
        }
        if history.count > 500 { history = Array(history.prefix(500)) }
        persist {
            for (index, item) in backupHistory.enumerated() {
                try database.execute(
                    "INSERT OR REPLACE INTO history (id, item_json, played_at) VALUES (?, ?, ?)",
                    bindings: [
                        .text(item.stableID), .text(json(item)),
                        .int(Int(backup.exportedAt.timeIntervalSince1970) - index)
                    ]
                )
            }
        }

        for importedPlaylist in backup.playlists where !playlists.contains(where: { $0.id == importedPlaylist.id }) {
            let playlist = LocalPlaylist(
                id: importedPlaylist.id,
                name: importedPlaylist.name.trimmingCharacters(in: .whitespacesAndNewlines),
                tracks: MixEngine.deduplicated(importedPlaylist.tracks.filter { $0.kind == .track }),
                createdAt: importedPlaylist.createdAt,
                playlistDescription: importedPlaylist.playlistDescription,
                folder: importedPlaylist.folder,
                isSmart: importedPlaylist.isSmart
            )
            guard !playlist.name.isEmpty else { continue }
            playlists.append(playlist)
            let rules = backup.smartRules[playlist.id.uuidString]
            if playlist.isSmart, let rules { smartRules[playlist.id] = rules }
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO playlists (id, name, created_at, description, folder, is_smart) VALUES (?, ?, ?, ?, ?, ?)",
                    bindings: [
                        .text(playlist.id.uuidString), .text(playlist.name),
                        .int(Int(playlist.createdAt.timeIntervalSince1970)),
                        playlist.playlistDescription.map { .text($0) } ?? .null,
                        playlist.folder.map { .text($0) } ?? .null,
                        .int(playlist.isSmart ? 1 : 0)
                    ]
                )
                for (position, track) in playlist.tracks.enumerated() {
                    try database.execute(
                        "INSERT OR REPLACE INTO playlist_tracks (playlist_id, track_id, position, item_json) VALUES (?, ?, ?, ?)",
                        bindings: [.text(playlist.id.uuidString), .text(track.stableID), .int(position), .text(json(track))]
                    )
                }
                if let rules {
                    try database.execute(
                        "INSERT OR REPLACE INTO smart_rules (playlist_id, rules_json) VALUES (?, ?)",
                        bindings: [.text(playlist.id.uuidString), .text(json(rules))]
                    )
                }
            }
            for track in playlist.tracks { markAdded(track, at: backup.addedDates[track.stableID] ?? playlist.createdAt) }
        }

        for artist in backup.followedArtists where !isFollowing(artistID: artist.artistID) {
            followedArtists.append(artist)
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO followed_artists (artist_id, name, followed_at) VALUES (?, ?, ?)",
                    bindings: [.text(artist.artistID), .text(artist.name), .int(Int(artist.followedAt.timeIntervalSince1970))]
                )
            }
        }

        let knownItems = MixEngine.deduplicated(likedTracks + history + playlists.flatMap(\.tracks))
        let itemByID = Dictionary(uniqueKeysWithValues: knownItems.map { ($0.stableID, $0) })
        let knownTrackIDs = Set(knownItems.filter { $0.kind == .track }.map(\.stableID))
        let importedRatings = backup.ratings.filter { knownTrackIDs.contains($0.trackID) }
        for rating in importedRatings { ratings[rating.trackID] = rating.stars }
        persist {
            for rating in importedRatings {
                try database.execute(
                    "INSERT OR REPLACE INTO track_ratings (track_id, stars) VALUES (?, ?)",
                    bindings: [.text(rating.trackID), .int(rating.stars)]
                )
            }
        }
        for (trackID, date) in backup.addedDates where addedDates[trackID] == nil {
            if let item = itemByID[trackID], item.kind == .track { markAdded(item, at: date) }
        }
        for (trackID, seconds) in backup.resumePositions where resumePositions[trackID] == nil {
            guard let item = itemByID[trackID], item.kind == .track,
                  seconds.isFinite, seconds >= 0 else { continue }
            resumePositions[trackID] = seconds
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO resume_positions (track_id, seconds) VALUES (?, ?)",
                    bindings: [.text(trackID), .double(seconds)]
                )
            }
        }
        for (trackID, importedCount) in backup.playCounts where importedCount > (playCounts[trackID] ?? 0) {
            guard let item = itemByID[trackID], item.kind == .track else { continue }
            playCounts[trackID] = importedCount
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO play_counts (track_id, item_json, play_count, last_played) VALUES (?, ?, ?, ?)",
                    bindings: [
                        .text(trackID), .text(json(item)), .int(importedCount),
                        .int(Int(backup.exportedAt.timeIntervalSince1970))
                    ]
                )
            }
        }
        recomputeSmartPlaylists()
    }

    // MARK: - Helpers

    private func markAdded(_ item: MediaItem, at date: Date = .now) {
        guard addedDates[item.stableID] == nil else { return }
        addedDates[item.stableID] = date
        persist {
            try database.execute(
                "INSERT OR IGNORE INTO track_added_dates (track_id, added_at) VALUES (?, ?)",
                bindings: [.text(item.stableID), .int(Int(date.timeIntervalSince1970))]
            )
        }
    }

    private func json<T: Encodable>(_ value: T) -> String {
        guard let data = try? encoder.encode(value), let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }

    private func decodeItem(_ jsonString: String) -> MediaItem? {
        guard let data = jsonString.data(using: .utf8) else { return nil }
        return try? decoder.decode(MediaItem.self, from: data)
    }

    private func persist(_ work: () throws -> Void) {
        do {
            try work()
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = error.localizedDescription
        }
    }
}
