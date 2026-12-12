import Foundation

/// M3U / CSV / JSON import-export for playlists and full library backup.
/// Pure functions (string in / string out) so they are unit-testable.
/// Import matching is by title/artist search done by the caller; this
/// layer only parses and generates text.
enum ImportExport {

    // MARK: - M3U

    /// Parses M3U/M3U8 text into (title, artist, location) entries.
    /// `#EXTINF` lines carry `artist - title`; plain lines are paths/URLs.
    static func parseM3U(_ text: String) -> [M3UEntry] {
        var entries: [M3UEntry] = []
        var pendingTitle: String?
        var pendingArtist: String?
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#EXTINF") {
                // Format: #EXTINF:123,Artist - Title  (or just Title)
                if let comma = line.firstIndex(of: ",") {
                    let meta = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                    if let dash = meta.range(of: " - ") {
                        pendingArtist = String(meta[..<dash.lowerBound])
                        pendingTitle = String(meta[dash.upperBound...])
                    } else {
                        pendingTitle = meta
                        pendingArtist = nil
                    }
                }
            } else if line.hasPrefix("#") {
                continue
            } else {
                entries.append(M3UEntry(title: pendingTitle ?? URL(fileURLWithPath: line).deletingPathExtension().lastPathComponent,
                                        artist: pendingArtist,
                                        location: line))
                pendingTitle = nil
                pendingArtist = nil
            }
        }
        return entries
    }

    static func generateM3U(tracks: [MediaItem], playlistName: String) -> String {
        var lines = ["#EXTM3U", "#PLAYLIST:\(playlistName)"]
        for track in tracks {
            let duration = track.durationSeconds ?? -1
            lines.append("#EXTINF:\(duration),\(track.artist) - \(track.title)")
            lines.append(track.localFileURL?.path ?? track.previewURL?.absoluteString ?? track.videoId.map { "https://music.youtube.com/watch?v=\($0)" } ?? track.title)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - CSV

    static func generateCSV(tracks: [MediaItem]) -> String {
        var lines = ["title,artist,album,duration_seconds,video_id"]
        for track in tracks {
            lines.append([
                csvField(track.title),
                csvField(track.artist),
                csvField(track.album ?? ""),
                track.durationSeconds.map(String.init) ?? "",
                csvField(track.videoId ?? "")
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Parses CSV produced by `generateCSV` (header row required).
    static func parseCSV(_ text: String) -> [CSVEntry] {
        let rows = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let header = rows.first else { return [] }
        let columns = splitCSVLine(header)
        var entries: [CSVEntry] = []
        for row in rows.dropFirst() {
            let fields = splitCSVLine(row)
            func value(_ name: String) -> String? {
                guard let index = columns.firstIndex(of: name), index < fields.count else { return nil }
                let v = fields[index]
                return v.isEmpty ? nil : v
            }
            guard let title = value("title") else { continue }
            entries.append(CSVEntry(title: title, artist: value("artist"), album: value("album"),
                                    durationSeconds: value("duration_seconds").flatMap(Int.init),
                                    videoId: value("video_id")))
        }
        return entries
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func splitCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var index = line.startIndex
        while index < line.endIndex {
            let char = line[index]
            if inQuotes {
                if char == "\"" {
                    let next = line.index(after: index)
                    if next < line.endIndex && line[next] == "\"" {
                        current.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else {
                    current.append(char)
                }
            } else if char == "\"" {
                inQuotes = true
            } else if char == "," {
                fields.append(current)
                current = ""
            } else {
                current.append(char)
            }
            index = line.index(after: index)
        }
        fields.append(current)
        return fields
    }

    // MARK: - Full library backup (JSON)

    struct LibraryBackup: Codable, Sendable {
        var likedTracks: [MediaItem]
        var history: [MediaItem]
        var playlists: [LocalPlaylist]
        var followedArtists: [FollowedArtist]
        var ratings: [TrackRating]
        var playCounts: [String: Int]
        var smartRules: [String: [SmartPlaylistRule]]
        var addedDates: [String: Date]
        var resumePositions: [String: Double]
        var exportedAt: Date

        init(
            likedTracks: [MediaItem],
            history: [MediaItem],
            playlists: [LocalPlaylist],
            followedArtists: [FollowedArtist] = [],
            ratings: [TrackRating] = [],
            playCounts: [String: Int] = [:],
            smartRules: [String: [SmartPlaylistRule]] = [:],
            addedDates: [String: Date] = [:],
            resumePositions: [String: Double] = [:],
            exportedAt: Date = .now
        ) {
            self.likedTracks = likedTracks
            self.history = history
            self.playlists = playlists
            self.followedArtists = followedArtists
            self.ratings = ratings
            self.playCounts = playCounts
            self.smartRules = smartRules
            self.addedDates = addedDates
            self.resumePositions = resumePositions
            self.exportedAt = exportedAt
        }

        private enum CodingKeys: String, CodingKey {
            case likedTracks, history, playlists, followedArtists, ratings
            case playCounts, smartRules, addedDates, resumePositions, exportedAt
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            likedTracks = try values.decodeIfPresent([MediaItem].self, forKey: .likedTracks) ?? []
            history = try values.decodeIfPresent([MediaItem].self, forKey: .history) ?? []
            playlists = try values.decodeIfPresent([LocalPlaylist].self, forKey: .playlists) ?? []
            followedArtists = try values.decodeIfPresent([FollowedArtist].self, forKey: .followedArtists) ?? []
            ratings = try values.decodeIfPresent([TrackRating].self, forKey: .ratings) ?? []
            playCounts = try values.decodeIfPresent([String: Int].self, forKey: .playCounts) ?? [:]
            smartRules = try values.decodeIfPresent([String: [SmartPlaylistRule]].self, forKey: .smartRules) ?? [:]
            addedDates = try values.decodeIfPresent([String: Date].self, forKey: .addedDates) ?? [:]
            resumePositions = try values.decodeIfPresent([String: Double].self, forKey: .resumePositions) ?? [:]
            exportedAt = try values.decodeIfPresent(Date.self, forKey: .exportedAt) ?? .now
        }
    }

    static func generateBackup(_ backup: LibraryBackup) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(backup)
    }

    static func parseBackup(_ data: Data) -> LibraryBackup? {
        try? JSONDecoder().decode(LibraryBackup.self, from: data)
    }
}

struct M3UEntry: Hashable, Sendable {
    var title: String
    var artist: String?
    var location: String
}

struct CSVEntry: Hashable, Sendable {
    var title: String
    var artist: String?
    var album: String?
    var durationSeconds: Int?
    var videoId: String?
}
