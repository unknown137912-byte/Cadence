import SwiftUI

struct CadenceRootView: View {
    @Environment(AppModel.self) private var appModel

    private var colorScheme: ColorScheme? {
        switch appModel.settings.settings.appearance {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    var body: some View {
        @Bindable var appModel = appModel

        ZStack(alignment: .bottom) {
            Color.cadenceCanvas
                .ignoresSafeArea()

            NavigationSplitView {
                SidebarView(selection: $appModel.selectedSection)
            } detail: {
                NavigationStack(path: $appModel.navigationPath) {
                    AppContentView()
                        .navigationDestination(for: AppRoute.self) { route in
                            switch route {
                            case .media(let item):
                                MediaDetailView(item: item)
                            case .playlist(let playlistID):
                                LocalPlaylistDetailView(playlistID: playlistID)
                            case .lyrics(let item):
                                LyricsView(item: item)
                            case .auth:
                                AuthenticationView()
                            }
                        }
                }
            }
            .navigationSplitViewStyle(.balanced)
            .tint(Color.cadenceAccent)

            if appModel.playback.currentItem?.videoId != nil {
                YouTubeMusicPlayerHost(player: appModel.playback.youtubeMusicPlayer)
                    .frame(width: 2, height: 2)
                    .opacity(0.01)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }

            if let message = appModel.transientMessage {
                ToastBanner(message: message)
                    .padding(.bottom, appModel.playback.currentItem == nil ? 24 : 98)
                    .animation(.easeInOut(duration: 0.22), value: message)
                    .zIndex(2)
            }
        }
        .preferredColorScheme(colorScheme)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerView()
        }
        .sheet(item: $appModel.presentedSheet) { sheet in
            switch sheet {
            case .nowPlaying:
                NowPlayingView()
            case .queue:
                QueueView()
            case .createPlaylist:
                CreatePlaylistView()
            case .lyrics(let item):
                LyricsView(item: item)
            case .auth:
                AuthenticationView()
            case .downloadOptions(let item):
                DownloadOptionsView(item: item)
            }
        }
        .onChange(of: appModel.playback.currentItem) { _, item in
            if let item, appModel.playback.isPlaying,
               appModel.library.history.first?.stableID != item.stableID {
                appModel.library.recordPlayed(item)
            }
            appModel.persistPlaybackState()
            appModel.systemMediaControls.update()
        }
        .onChange(of: appModel.playback.queue) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.currentIndex) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.elapsedSeconds) { _, _ in appModel.systemMediaControls.update() }
        .onChange(of: appModel.playback.isPlaying) { _, isPlaying in
            if isPlaying, let item = appModel.playback.currentItem,
               appModel.library.history.first?.stableID != item.stableID {
                appModel.library.recordPlayed(item)
            }
            appModel.systemMediaControls.update()
        }
        .onChange(of: appModel.playback.playbackError) { _, error in
            if let error { appModel.showMessage(error) }
        }
        .onChange(of: appModel.playback.volume) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.repeatMode) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.isShuffled) { _, _ in appModel.persistPlaybackState() }
        .task {
            await appModel.authentication.refreshYouTubeMusicSession()
            appModel.loadHomeIfNeeded()
            appModel.systemMediaControls.update()
        }
    }
}

private struct SidebarView: View {
    @Binding var selection: AppSection?

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach([AppSection.home, .search]) { section in
                    sidebarRow(for: section)
                }
            }

            Section("Your music") {
                ForEach([AppSection.library, .downloads]) { section in
                    sidebarRow(for: section)
                }
            }

            Section {
                sidebarRow(for: .settings)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Color.cadenceCanvas)
        .navigationTitle("Cadence")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    selection = .search
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Search music")
            }
        }
    }

    @ViewBuilder
    private func sidebarRow(for section: AppSection) -> some View {
        Label(section.title, systemImage: section.symbolName)
            .tag(Optional(section))
            .accessibilityIdentifier("sidebar-\(section.rawValue)")
    }
}

private struct AppContentView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Group {
            switch appModel.selectedSection ?? .home {
            case .home:
                HomeView()
            case .search:
                SearchView()
            case .library:
                LibraryView()
            case .downloads:
                DownloadsView()
            case .settings:
                SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.cadenceCanvas)
    }
}
