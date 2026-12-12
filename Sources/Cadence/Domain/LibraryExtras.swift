import Foundation

// MARK: - Smart playlist rules

/// A single rule in a smart playlist. Rules are ANDed together.
struct SmartPlaylistRule: Hashable, Codable, Sendable {
    enum Field: String, Codable, Hashable, Sendable, CaseIterable {
        case artistContains
        case titleContains
        case genreOrMoodContains
        case liked
        case minimumPlays
        case minimumRating
        case addedWithinDays

        var displayName: String {
            switch self {
            case .artistContains: "Artist contains"
            case .titleContains: "Title contains"
            case .genreOrMoodContains: "Genre or mood contains"
            case .liked: "Liked"
            case .minimumPlays: "Minimum plays"
            case .minimumRating: "Minimum rating"
            case .addedWithinDays: "Added within (days)"
            }
        }
    }

    var field: Field
    var value: String

    init(field: Field, value: String) {
        self.field = field
        self.value = value
    }

    /// Evaluates the rule against a candidate track plus library context.
    func matches(
        item: MediaItem,
        isLiked: Bool,
        playCount: Int,
        rating: Int?,
        addedAt: Date?,
        now: Date = Date()
    ) -> Bool {
        switch field {
        case .artistContains:
            let needle = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return true }
            return item.artist.lowercased().contains(needle) || item.subtitle.lowercased().contains(needle)
        case .titleContains:
            let needle = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return true }
            return item.title.lowercased().contains(needle)
        case .genreOrMoodContains:
            let needle = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return true }
            // WEB_REMIX responses don't consistently expose normalized genre
            // tags. Match only text actually returned with this catalog item.
            return [item.title, item.subtitle, item.album ?? "", item.description ?? ""]
                .joined(separator: " ")
                .lowercased()
                .contains(needle)
        case .liked:
            guard let expected = Bool(value) else { return false }
            return isLiked == expected
        case .minimumPlays:
            guard let minimum = Int(value), minimum >= 0 else { return false }
            return playCount >= minimum
        case .minimumRating:
            guard let minimum = Int(value), (0...5).contains(minimum) else { return false }
            return (rating ?? 0) >= minimum
        case .addedWithinDays:
            guard let addedAt, let days = Int(value), days >= 0 else { return false }
            let age = now.timeIntervalSince(addedAt)
            return age >= 0 && age <= Double(days) * 86_400
        }
    }
}

// MARK: - Followed artists

struct FollowedArtist: Hashable, Codable, Sendable, Identifiable {
    var id: String { artistID }
    var artistID: String
    var name: String
    var followedAt: Date

    init(artistID: String, name: String, followedAt: Date = Date()) {
        self.artistID = artistID
        self.name = name
        self.followedAt = followedAt
    }
}

// MARK: - Track ratings

/// Star rating (1...5) stored locally per track. Nil means unrated.
struct TrackRating: Hashable, Codable, Sendable {
    var trackID: String
    var stars: Int

    init(trackID: String, stars: Int) {
        self.trackID = trackID
        self.stars = min(max(stars, 1), 5)
    }

    private enum CodingKeys: String, CodingKey {
        case trackID, stars
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        trackID = try values.decode(String.self, forKey: .trackID)
        stars = min(max(try values.decode(Int.self, forKey: .stars), 1), 5)
    }
}

// MARK: - Mixes

enum MixKind: String, Hashable, Sendable, CaseIterable {
    case yourMix
    case artistMix
    case discoveryMix

    var displayName: String {
        switch self {
        case .yourMix: "Your Mix"
        case .artistMix: "Artist Mix"
        case .discoveryMix: "Discovery Mix"
        }
    }
}

struct GeneratedMix: Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var subtitle: String
    var kind: MixKind
    var tracks: [MediaItem]
}

// MARK: - Library sorting

enum LibrarySort: String, CaseIterable, Hashable, Sendable {
    case title
    case artist
    case dateAdded
    case plays

    var displayName: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .dateAdded: "Date added"
        case .plays: "Plays"
        }
    }
}

// MARK: - Moods & genres

/// Static mood/genre browse entries. Each opens a catalog search for the
/// query, so results always come from the live catalog (no fake data).
struct MoodGenre: Hashable, Sendable, Identifiable {
    var id: String { query }
    var title: String
    var query: String
    var symbolName: String

    static let all: [MoodGenre] = [
        MoodGenre(title: "Chill", query: "chill relax", symbolName: "leaf"),
        MoodGenre(title: "Focus", query: "focus concentration", symbolName: "crosshair"),
        MoodGenre(title: "Workout", query: "workout energy", symbolName: "bolt.fill"),
        MoodGenre(title: "Party", query: "party dance", symbolName: "party.popper"),
        MoodGenre(title: "Romance", query: "romance love", symbolName: "heart.fill"),
        MoodGenre(title: "Sad", query: "sad emotional", symbolName: "cloud.rain"),
        MoodGenre(title: "Rock", query: "rock", symbolName: "guitar"),
        MoodGenre(title: "Hip-Hop", query: "hip hop", symbolName: "mic.fill"),
        MoodGenre(title: "Electronic", query: "electronic dance", symbolName: "waveform"),
        MoodGenre(title: "Jazz", query: "jazz", symbolName: "music.note"),
        MoodGenre(title: "Classical", query: "classical piano", symbolName: "piano"),
        MoodGenre(title: "Indie", query: "indie alternative", symbolName: "sparkles")
    ]
}
