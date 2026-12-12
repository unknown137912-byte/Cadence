import Foundation

enum AppSection: String, CaseIterable, Hashable, Identifiable {
    case home
    case search
    case library
    case downloads
    case settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .library: "Library"
        case .downloads: "Downloads"
        case .settings: "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .library: "rectangle.stack"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
        }
    }
}

enum AppRoute: Hashable {
    case media(MediaItem)
    case playlist(LocalPlaylist.ID)
    case lyrics(MediaItem)
    case auth
}

enum AppSheet: Identifiable {
    case nowPlaying
    case queue
    case createPlaylist
    case createSmartPlaylist
    case lyrics(MediaItem)
    case auth
    case downloadOptions(MediaItem)

    var id: String {
        switch self {
        case .nowPlaying: "now-playing"
        case .queue: "queue"
        case .createPlaylist: "create-playlist"
        case .createSmartPlaylist: "create-smart-playlist"
        case .lyrics(let item): "lyrics-\(item.stableID)"
        case .auth: "auth"
        case .downloadOptions(let item): "download-\(item.stableID)"
        }
    }
}
