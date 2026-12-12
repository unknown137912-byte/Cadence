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

    init() {}

    private enum CodingKeys: String, CodingKey {
        case volume, repeatMode, isShuffled, streamQuality, allowExplicit, appearance
        case notificationsEnabled, mediaKeysEnabled, globalHotkeysEnabled
        case downloadFolderPath, conversionEnabled, conversionFormat, maxConcurrentDownloads
        case region, language, oauthClientID, updaterRepository, skippedVersion, lastUpdateCheck
        case restoreQueueOnLaunch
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
    }

    var downloadFolderURL: URL {
        if let path = downloadFolderPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return music.appendingPathComponent("Cadence", isDirectory: true)
    }
}
