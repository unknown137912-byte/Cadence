import AppIntents
import Foundation

/// Bridge to the active application model. App Intents run on the main actor
/// and are no-ops until the Cadence window has initialized the model.
@MainActor
final class CadenceIntentBridge {
    static let shared = CadenceIntentBridge()
    weak var appModel: AppModel?
    private init() {}
}

struct CadencePlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause in Cadence"
    static var description = IntentDescription("Toggles Cadence playback.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CadenceIntentBridge.shared.appModel?.playback.togglePlayback()
        return .result()
    }
}

struct CadenceNextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track in Cadence"
    static var description = IntentDescription("Skips to the next track in Cadence.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CadenceIntentBridge.shared.appModel?.playback.skipNext()
        return .result()
    }
}

struct CadencePreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Track in Cadence"
    static var description = IntentDescription("Returns to the previous track in Cadence.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        CadenceIntentBridge.shared.appModel?.playback.skipPrevious()
        return .result()
    }
}

struct CadenceLikeCurrentTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Love Current Track in Cadence"
    static var description = IntentDescription("Saves or removes the current track from Cadence Liked Songs.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let appModel = CadenceIntentBridge.shared.appModel,
              let item = appModel.playback.currentItem else { return .result() }
        appModel.toggleLike(item)
        return .result()
    }
}

struct CadencePlayPlaylistIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Cadence Playlist"
    static var description = IntentDescription("Plays a local Cadence playlist by name.")
    static var openAppWhenRun = true

    @Parameter(title: "Playlist name")
    var playlistName: String

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let appModel = CadenceIntentBridge.shared.appModel,
              let playlist = appModel.library.playlists.first(where: {
                  $0.name.localizedCaseInsensitiveCompare(playlistName) == .orderedSame
              }),
              let first = playlist.tracks.first else { return .result() }
        appModel.play(first, queue: playlist.tracks)
        return .result()
    }
}

struct CadenceSearchAndPlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Search and Play in Cadence"
    static var description = IntentDescription("Searches the connected catalog and plays the first playable track.")
    static var openAppWhenRun = true

    @Parameter(title: "Search query")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        await CadenceIntentBridge.shared.appModel?.searchAndPlay(query)
        return .result()
    }
}

struct CadenceAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(
                intent: CadencePlayPauseIntent(),
                phrases: ["Play or pause in \(.applicationName)"],
                shortTitle: "Play or Pause",
                systemImageName: "playpause"
            ),
            AppShortcut(
                intent: CadenceNextTrackIntent(),
                phrases: ["Skip to the next track in \(.applicationName)"],
                shortTitle: "Next Track",
                systemImageName: "forward.fill"
            ),
            AppShortcut(
                intent: CadencePreviousTrackIntent(),
                phrases: ["Go to the previous track in \(.applicationName)"],
                shortTitle: "Previous Track",
                systemImageName: "backward.fill"
            ),
            AppShortcut(
                intent: CadenceLikeCurrentTrackIntent(),
                phrases: ["Love the current track in \(.applicationName)"],
                shortTitle: "Love Track",
                systemImageName: "heart"
            ),
            AppShortcut(
                intent: CadencePlayPlaylistIntent(),
                phrases: ["Play \(\.$playlistName) in \(.applicationName)"],
                shortTitle: "Play Playlist",
                systemImageName: "music.note.list"
            ),
            AppShortcut(
                intent: CadenceSearchAndPlayIntent(),
                phrases: ["Search for \(\.$query) in \(.applicationName)"],
                shortTitle: "Search and Play",
                systemImageName: "magnifyingglass"
            )
        ]
    }
}
