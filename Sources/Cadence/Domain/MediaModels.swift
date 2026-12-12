import Foundation

enum MediaKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case track
    case album
    case artist
    case playlist
    case station

    var id: Self { self }

    var displayName: String {
        rawValue.capitalized
    }

    var symbolName: String {
        switch self {
        case .track: "music.note"
        case .album: "square.stack"
        case .artist: "music.mic"
        case .playlist: "text.line.first.and.arrowtriangle.forward"
        case .station: "dot.radiowaves.left.and.right"
        }
    }
}

enum ArtworkTone: String, CaseIterable, Codable, Hashable, Sendable {
    case ember
    case violet
    case ocean
    case moss
    case rose
    case gold
    case midnight
    case cloud
}

struct MediaItem: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let kind: MediaKind
    let title: String
    let subtitle: String
    let artist: String
    let durationSeconds: Int?
    let artworkTone: ArtworkTone
    let isExplicit: Bool

    // Live catalog metadata. All optional so bundled/demo items and
    // previously persisted rows decode without migration.
    let artworkURL: URL?
    let videoId: String?
    let browseId: String?
    let channelId: String?
    let album: String?
    let albumId: String?
    let year: Int?
    let playCount: String?
    let likeCount: String?
    let description: String?
    let subscriberCount: String?
    let isVerified: Bool
    let localFileURL: URL?
    let previewURL: URL?

    init(
        id: String,
        kind: MediaKind,
        title: String,
        subtitle: String,
        artist: String,
        durationSeconds: Int? = nil,
        artworkTone: ArtworkTone,
        isExplicit: Bool = false,
        artworkURL: URL? = nil,
        videoId: String? = nil,
        browseId: String? = nil,
        channelId: String? = nil,
        album: String? = nil,
        albumId: String? = nil,
        year: Int? = nil,
        playCount: String? = nil,
        likeCount: String? = nil,
        description: String? = nil,
        subscriberCount: String? = nil,
        isVerified: Bool = false,
        localFileURL: URL? = nil,
        previewURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = Self.cleanedDisplayText(subtitle)
        let cleanedArtist = Self.cleanedDisplayText(artist)
        self.artist = cleanedArtist.isEmpty ? Self.cleanedDisplayText(subtitle) : cleanedArtist
        self.durationSeconds = durationSeconds
        self.artworkTone = artworkTone
        self.isExplicit = isExplicit
        self.artworkURL = artworkURL
        self.videoId = videoId
        self.browseId = browseId
        self.channelId = channelId
        self.album = album
        self.albumId = albumId
        self.year = year
        self.playCount = playCount
        self.likeCount = likeCount
        self.description = description
        self.subscriberCount = subscriberCount
        self.isVerified = isVerified
        self.localFileURL = localFileURL
        self.previewURL = previewURL
    }

    /// Drops renderer enum tokens (MUSIC_...) and lone bullet segments that
    /// leak into subtitle/artist text from catalog responses, including
    /// rows persisted before that filtering existed.
    private static func cleanedDisplayText(_ value: String) -> String {
        value.components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "•" && $0 != "·" && !$0.hasPrefix("MUSIC_") }
            .joined(separator: " · ")
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, subtitle, artist, durationSeconds, artworkTone, isExplicit
        case artworkURL, videoId, browseId, channelId, album, albumId, year
        case playCount, likeCount, description, subscriberCount, isVerified, localFileURL, previewURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(MediaKind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        let decodedSubtitle = try container.decode(String.self, forKey: .subtitle)
        subtitle = Self.cleanedDisplayText(decodedSubtitle)
        let decodedArtist = Self.cleanedDisplayText(try container.decode(String.self, forKey: .artist))
        artist = decodedArtist.isEmpty ? subtitle : decodedArtist
        durationSeconds = try container.decodeIfPresent(Int.self, forKey: .durationSeconds)
        artworkTone = try container.decodeIfPresent(ArtworkTone.self, forKey: .artworkTone) ?? .violet
        isExplicit = try container.decodeIfPresent(Bool.self, forKey: .isExplicit) ?? false
        artworkURL = try container.decodeIfPresent(URL.self, forKey: .artworkURL)
        videoId = try container.decodeIfPresent(String.self, forKey: .videoId)
        browseId = try container.decodeIfPresent(String.self, forKey: .browseId)
        channelId = try container.decodeIfPresent(String.self, forKey: .channelId)
        album = try container.decodeIfPresent(String.self, forKey: .album)
        albumId = try container.decodeIfPresent(String.self, forKey: .albumId)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        playCount = try container.decodeIfPresent(String.self, forKey: .playCount)
        likeCount = try container.decodeIfPresent(String.self, forKey: .likeCount)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        subscriberCount = try container.decodeIfPresent(String.self, forKey: .subscriberCount)
        isVerified = try container.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
        localFileURL = try container.decodeIfPresent(URL.self, forKey: .localFileURL)
        previewURL = try container.decodeIfPresent(URL.self, forKey: .previewURL)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(subtitle, forKey: .subtitle)
        try container.encode(artist, forKey: .artist)
        try container.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try container.encode(artworkTone, forKey: .artworkTone)
        try container.encode(isExplicit, forKey: .isExplicit)
        try container.encodeIfPresent(artworkURL, forKey: .artworkURL)
        try container.encodeIfPresent(videoId, forKey: .videoId)
        try container.encodeIfPresent(browseId, forKey: .browseId)
        try container.encodeIfPresent(channelId, forKey: .channelId)
        try container.encodeIfPresent(album, forKey: .album)
        try container.encodeIfPresent(albumId, forKey: .albumId)
        try container.encodeIfPresent(year, forKey: .year)
        try container.encodeIfPresent(playCount, forKey: .playCount)
        try container.encodeIfPresent(likeCount, forKey: .likeCount)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(subscriberCount, forKey: .subscriberCount)
        try container.encode(isVerified, forKey: .isVerified)
        try container.encodeIfPresent(localFileURL, forKey: .localFileURL)
        try container.encodeIfPresent(previewURL, forKey: .previewURL)
    }

    var durationText: String? {
        guard let durationSeconds else { return nil }
        let minutes = durationSeconds / 60
        let seconds = durationSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    var accessibilityLabel: String {
        var parts = [kind.displayName, title, subtitle]
        if let durationText { parts.append(durationText) }
        if isExplicit { parts.append("Explicit") }
        return parts.joined(separator: ", ")
    }

    /// Stable identity for downloads/history: prefer the YouTube video id.
    var stableID: String {
        videoId ?? id
    }

    var isPlayableTrack: Bool {
        kind == .track && (videoId != nil || localFileURL != nil || previewURL != nil)
    }

    func withLocalFile(_ url: URL?) -> MediaItem {
        MediaItem(
            id: id, kind: kind, title: title, subtitle: subtitle, artist: artist,
            durationSeconds: durationSeconds, artworkTone: artworkTone, isExplicit: isExplicit,
            artworkURL: artworkURL, videoId: videoId, browseId: browseId, channelId: channelId,
            album: album, albumId: albumId, year: year, playCount: playCount, likeCount: likeCount,
            description: description, subscriberCount: subscriberCount, isVerified: isVerified,
            localFileURL: url, previewURL: previewURL
        )
    }
}

struct MediaSection: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let items: [MediaItem]
}

struct MediaDetail: Hashable, Sendable {
    let item: MediaItem
    let tracks: [MediaItem]
    let description: String?
    let headerSubtitle: String?
    let relatedItems: [MediaItem]

    init(
        item: MediaItem,
        tracks: [MediaItem] = [],
        description: String? = nil,
        headerSubtitle: String? = nil,
        relatedItems: [MediaItem] = []
    ) {
        self.item = item
        self.tracks = tracks
        self.description = description
        self.headerSubtitle = headerSubtitle
        self.relatedItems = relatedItems
    }
}

enum SearchFilter: String, CaseIterable, Hashable, Identifiable, Sendable {
    case all
    case songs
    case albums
    case artists
    case playlists

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .songs: "Songs"
        case .albums: "Albums"
        case .artists: "Artists"
        case .playlists: "Playlists"
        }
    }
}

struct CatalogSearchResults: Hashable, Sendable {
    let query: String
    let tracks: [MediaItem]
    let albums: [MediaItem]
    let artists: [MediaItem]
    let playlists: [MediaItem]

    static let empty = CatalogSearchResults(
        query: "",
        tracks: [],
        albums: [],
        artists: [],
        playlists: []
    )

    var isEmpty: Bool {
        tracks.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
    }

    var allItems: [MediaItem] {
        tracks + albums + artists + playlists
    }
}

struct LocalPlaylist: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var name: String
    var tracks: [MediaItem]
    let createdAt: Date
    /// Optional user description (Cadence-local only).
    var playlistDescription: String?
    /// Optional folder/group name for grouping playlists in the library.
    var folder: String?
    /// Smart playlists are recomputed from rules instead of manual tracks.
    var isSmart: Bool

    init(
        id: UUID = UUID(),
        name: String,
        tracks: [MediaItem] = [],
        createdAt: Date = .now,
        playlistDescription: String? = nil,
        folder: String? = nil,
        isSmart: Bool = false
    ) {
        self.id = id
        self.name = name
        self.tracks = tracks
        self.createdAt = createdAt
        self.playlistDescription = playlistDescription
        self.folder = folder
        self.isSmart = isSmart
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, tracks, createdAt, playlistDescription, folder, isSmart
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        tracks = try container.decodeIfPresent([MediaItem].self, forKey: .tracks) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        playlistDescription = try container.decodeIfPresent(String.self, forKey: .playlistDescription)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        isSmart = try container.decodeIfPresent(Bool.self, forKey: .isSmart) ?? false
    }
}

enum PlaybackRepeatMode: String, CaseIterable, Codable, Hashable, Sendable {
    case off
    case all
    case one

    var symbolName: String {
        switch self {
        case .off, .all: "repeat"
        case .one: "repeat.1"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .off: "Repeat off"
        case .all: "Repeat all"
        case .one: "Repeat one"
        }
    }
}
