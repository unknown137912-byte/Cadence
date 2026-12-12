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
        if isLiked(item) {
            removeLike(item)
        } else {
            likedTracks.insert(item, at: 0)
            persist {
                try database.execute(
                    "INSERT OR REPLACE INTO liked_tracks (id, item_json, liked_at) VALUES (?, ?, ?)",
                    bindings: [.text(item.stableID), .text(json(item)), .int(Int(Date().timeIntervalSince1970))]
                )
            }
        }
    }

    func removeLike(_ item: MediaItem) {
        likedTracks.removeAll { $0.stableID == item.stableID }
        persist {
            try database.execute("DELETE FROM liked_tracks WHERE id = ?", bindings: [.text(item.stableID)])
        }
    }

    func setLiked(_ item: MediaItem, liked: Bool) {
        if liked != isLiked(item) { toggleLike(item) }
    }

    // MARK: - History

    func recordPlayed(_ item: MediaItem) {
        history.removeAll { $0.stableID == item.stableID }
        history.insert(item, at: 0)
        if history.count > 500 { history = Array(history.prefix(500)) }
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO history (id, item_json, played_at) VALUES (?, ?, ?)",
                bindings: [.text(item.stableID), .text(json(item)), .int(Int(Date().timeIntervalSince1970))]
            )
        }
    }

    func removeFromHistory(_ item: MediaItem) {
        history.removeAll { $0.stableID == item.stableID }
        persist {
            try database.execute("DELETE FROM history WHERE id = ?", bindings: [.text(item.stableID)])
        }
    }

    func clearHistory() {
        history = []
        persist { try database.execute("DELETE FROM history") }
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
                "INSERT INTO playlists (id, name, created_at) VALUES (?, ?, ?)",
                bindings: [.text(playlist.id.uuidString), .text(playlist.name), .int(Int(playlist.createdAt.timeIntervalSince1970))]
            )
        }
        return playlist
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
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        guard !playlists[index].tracks.contains(where: { $0.stableID == item.stableID }) else { return }
        playlists[index].tracks.append(item)
        let position = playlists[index].tracks.count - 1
        persist {
            try database.execute(
                "INSERT OR REPLACE INTO playlist_tracks (playlist_id, track_id, position, item_json) VALUES (?, ?, ?, ?)",
                bindings: [.text(playlistID.uuidString), .text(item.stableID), .int(position), .text(json(item))]
            )
        }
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
        persist {
            try database.execute("DELETE FROM playlist_tracks WHERE playlist_id = ?", bindings: [.text(id.uuidString)])
            try database.execute("DELETE FROM playlists WHERE id = ?", bindings: [.text(id.uuidString)])
        }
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
            history = try database.query("SELECT item_json FROM history ORDER BY played_at DESC LIMIT 500")
                .compactMap { $0["item_json"]?.stringValue.flatMap(decodeItem) }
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
                return LocalPlaylist(id: id, name: name, tracks: tracks, createdAt: createdAt)
            }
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
        } catch {
            lastPersistenceError = error.localizedDescription
        }
    }

    // MARK: - Helpers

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
