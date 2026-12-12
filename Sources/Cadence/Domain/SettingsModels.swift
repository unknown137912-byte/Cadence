import Foundation

enum AppearanceMode: String, CaseIterable, Codable, Hashable, Sendable {
    case system
    case dark
    case light

    var displayName: String { rawValue.capitalized }
}

enum StreamQuality: String, CaseIterable, Codable, Hashable, Sendable {
    case auto
    case high
    case medium
    case low

    var displayName: String { rawValue.capitalized }
}

/// Accent source: automatic (from artwork palette) or a fixed color.
enum AccentMode: String, CaseIterable, Codable, Hashable, Sendable {
    case automatic
    case fixed

    var displayName: String { rawValue.capitalized }
}

/// Sleep timer presets in minutes. `.endOfTrack` stops after the current
/// track finishes instead of on a clock.
enum SleepTimerOption: String, CaseIterable, Codable, Hashable, Sendable {
    case off
    case ten
    case fifteen
    case thirty
    case fortyFive
    case sixty
    case endOfTrack

    var displayName: String {
        switch self {
        case .off: "Off"
        case .ten: "10 minutes"
        case .fifteen: "15 minutes"
        case .thirty: "30 minutes"
        case .fortyFive: "45 minutes"
        case .sixty: "60 minutes"
        case .endOfTrack: "End of track"
        }
    }

    /// Clock duration, or nil for off / end-of-track.
    var minutes: Int? {
        switch self {
        case .off, .endOfTrack: nil
        case .ten: 10
        case .fifteen: 15
        case .thirty: 30
        case .fortyFive: 45
        case .sixty: 60
        }
    }
}

struct AppSettings: Codable, Hashable, Sendable {
    var volume: Double = 0.8
    var repeatMode: PlaybackRepeatMode = .off
    var isShuffled: Bool = false
    var streamQuality: StreamQuality = .auto
    var allowExplicit: Bool = true
    var appearance: AppearanceMode = .dark
    var notificationsEnabled: Bool = false
    var mediaKeysEnabled: Bool = true
    var globalHotkeysEnabled: Bool = false
    var downloadFolderPath: String? = nil
    var conversionEnabled: Bool = false
    var conversionFormat: ConversionFormat = .mp3
    var maxConcurrentDownloads: Int = 2
    var region: String = "US"
    var language: String = "en"
    var oauthClientID: String = ""
    var updaterRepository: String = "unknown137912-byte/Cadence"
    var skippedVersion: String? = nil
    var lastUpdateCheck: Date? = nil
    var restoreQueueOnLaunch: Bool = true

    // Redesign additions (all defaulted so old settings decode cleanly).
    var accentMode: AccentMode = .automatic
    /// Fixed accent as "#RRGGBB" when accentMode == .fixed.
    var fixedAccentHex: String = "#3C6EF3"
    var reduceMotion: Bool = false
    var reduceTransparency: Bool = false
    var autoplayRadio: Bool = false
    var smartShuffleDefault: Bool = false
    var playbackSpeed: Double = 1.0
    var sleepTimer: SleepTimerOption = .off
    var lyricsAutoScroll: Bool = true
    var smartDownloads: Bool = false
    var downloadStorageCapMB: Int = 500
    var recentSearches: [String] = []
    var seenAlbumIDs: [String] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case volume, repeatMode, isShuffled, streamQuality, allowExplicit, appearance
        case notificationsEnabled, mediaKeysEnabled, globalHotkeysEnabled
        case downloadFolderPath, conversionEnabled, conversionFormat, maxConcurrentDownloads
        case region, language, oauthClientID, updaterRepository, skippedVersion, lastUpdateCheck
        case restoreQueueOnLaunch
        case accentMode, fixedAccentHex, reduceMotion, reduceTransparency
        case autoplayRadio, smartShuffleDefault, playbackSpeed
        case sleepTimer, lyricsAutoScroll, smartDownloads, downloadStorageCapMB
        case recentSearches, seenAlbumIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        volume = try container.decodeIfPresent(Double.self, forKey: .volume) ?? 0.8
        repeatMode = try container.decodeIfPresent(PlaybackRepeatMode.self, forKey: .repeatMode) ?? .off
        isShuffled = try container.decodeIfPresent(Bool.self, forKey: .isShuffled) ?? false
        streamQuality = try container.decodeIfPresent(StreamQuality.self, forKey: .streamQuality) ?? .auto
        allowExplicit = try container.decodeIfPresent(Bool.self, forKey: .allowExplicit) ?? true
        appearance = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? .dark
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
        mediaKeysEnabled = try container.decodeIfPresent(Bool.self, forKey: .mediaKeysEnabled) ?? true
        globalHotkeysEnabled = try container.decodeIfPresent(Bool.self, forKey: .globalHotkeysEnabled) ?? false
        downloadFolderPath = try container.decodeIfPresent(String.self, forKey: .downloadFolderPath)
        conversionEnabled = try container.decodeIfPresent(Bool.self, forKey: .conversionEnabled) ?? false
        conversionFormat = try container.decodeIfPresent(ConversionFormat.self, forKey: .conversionFormat) ?? .mp3
        maxConcurrentDownloads = try container.decodeIfPresent(Int.self, forKey: .maxConcurrentDownloads) ?? 2
        region = try container.decodeIfPresent(String.self, forKey: .region) ?? "US"
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        oauthClientID = try container.decodeIfPresent(String.self, forKey: .oauthClientID) ?? ""
        updaterRepository = try container.decodeIfPresent(String.self, forKey: .updaterRepository) ?? "unknown137912-byte/Cadence"
        skippedVersion = try container.decodeIfPresent(String.self, forKey: .skippedVersion)
        lastUpdateCheck = try container.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)
        restoreQueueOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .restoreQueueOnLaunch) ?? true
        accentMode = try container.decodeIfPresent(AccentMode.self, forKey: .accentMode) ?? .automatic
        fixedAccentHex = try container.decodeIfPresent(String.self, forKey: .fixedAccentHex) ?? "#3C6EF3"
        reduceMotion = try container.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? false
        reduceTransparency = try container.decodeIfPresent(Bool.self, forKey: .reduceTransparency) ?? false
        autoplayRadio = try container.decodeIfPresent(Bool.self, forKey: .autoplayRadio) ?? false
        smartShuffleDefault = try container.decodeIfPresent(Bool.self, forKey: .smartShuffleDefault) ?? false
        playbackSpeed = try container.decodeIfPresent(Double.self, forKey: .playbackSpeed) ?? 1.0
        sleepTimer = try container.decodeIfPresent(SleepTimerOption.self, forKey: .sleepTimer) ?? .off
        lyricsAutoScroll = try container.decodeIfPresent(Bool.self, forKey: .lyricsAutoScroll) ?? true
        smartDownloads = try container.decodeIfPresent(Bool.self, forKey: .smartDownloads) ?? false
        downloadStorageCapMB = try container.decodeIfPresent(Int.self, forKey: .downloadStorageCapMB) ?? 500
        recentSearches = try container.decodeIfPresent([String].self, forKey: .recentSearches) ?? []
        seenAlbumIDs = try container.decodeIfPresent([String].self, forKey: .seenAlbumIDs) ?? []
    }

    var downloadFolderURL: URL {
        if let path = downloadFolderPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return music.appendingPathComponent("Cadence", isDirectory: true)
    }

    /// Parses "#RRGGBB" into a palette color; nil when malformed.
    var fixedAccentColor: PaletteColor? {
        let hex = fixedAccentHex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return PaletteColor(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
}
