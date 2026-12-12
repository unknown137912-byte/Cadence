import SwiftUI
import UniformTypeIdentifiers

struct CadenceRootView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var colorScheme: ColorScheme? {
        switch appModel.settings.settings.appearance {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    private var radioSeed: MediaItem? {
        appModel.playback.currentItem
            ?? appModel.library.history.first
            ?? appModel.homeSections.flatMap(\.items).first(where: \.isPlayableTrack)
    }

    var body: some View {
        @Bindable var appModel = appModel
        let palette = appModel.effectivePalette

        ZStack {
            Color.cadenceCanvas.ignoresSafeArea()
            LinearGradient(
                colors: [Color(palette: palette.dominant).opacity(0.12), .clear, Color(palette: palette.muted).opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(CadenceMotion.paletteAnimation(reduceMotion: systemReduceMotion || appModel.settings.settings.reduceMotion), value: palette)

            NavigationSplitView(columnVisibility: $columnVisibility) {
                SidebarView(selection: Binding(
                    get: { appModel.selectedSection },
                    set: { section in
                        appModel.navigationPath.removeAll()
                        appModel.selectedSection = section
                    }
                ))
                .navigationSplitViewColumnWidth(min: CadenceTheme.sidebarWidth, ideal: CadenceTheme.sidebarWidth, max: CadenceTheme.sidebarWidth)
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
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        withAnimation(CadenceMotion.hoverAnimation(reduceMotion: systemReduceMotion || appModel.settings.settings.reduceMotion)) {
                            columnVisibility = columnVisibility == .all ? .detailOnly : .all
                        }
                    } label: {
                        Image(systemName: columnVisibility == .all ? "sidebar.left" : "sidebar.right")
                    }
                    .help(columnVisibility == .all ? "Hide sidebar" : "Show sidebar")
                    .accessibilityLabel(columnVisibility == .all ? "Collapse sidebar" : "Expand sidebar")
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        appModel.selectSection(.search)
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .help("Search music")
                    .accessibilityLabel("Search music")
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        if let radioSeed { appModel.startRadio(from: radioSeed) }
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    .disabled(radioSeed == nil)
                    .help("Start radio from the current track")
                    .accessibilityLabel("Start radio")
                }
            }
            .tint(Color(palette: palette.accent))

            // Expanded Now Playing lives inline in this window (Apple Music
            // style): it covers the content area, and collapses back to the
            // mini-player instead of opening a separate window.
            if appModel.isNowPlayingExpanded {
                NowPlayingView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }

            // One hidden root WebKit host owns the YouTube Music session.
            // Do not embed the live website in Now Playing or another cropped view.
            if appModel.playback.isWebsitePlayback {
                YouTubeMusicPlayerHost(player: appModel.playback.youtubeMusicPlayer)
                    .frame(width: 2, height: 2)
                    .opacity(0.01)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }

            if let message = appModel.transientMessage {
                VStack {
                    Spacer()
                    ToastBanner(message: message)
                        .padding(.bottom, appModel.playback.currentItem == nil ? 20 : 100)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(.easeInOut(duration: 0.22), value: message)
                .zIndex(2)
            }
        }
        .environment(\.cadencePalette, palette)
        // accessibilityReduceMotion/Transparency are get-only in the macOS 27 SDK
        // and cannot be overridden via .environment(_:_:); see SettingsView.
        .preferredColorScheme(colorScheme)
        .animation(.easeInOut(duration: 0.28), value: appModel.isNowPlayingExpanded)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The expanded player has its own controls, so the mini-player
            // bar is hidden (not duplicated) while it is open.
            if !appModel.isNowPlayingExpanded {
                MiniPlayerView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $appModel.presentedSheet) { sheet in
            switch sheet {
            case .queue:
                QueueView()
            case .createPlaylist:
                CreatePlaylistView()
            case .createSmartPlaylist:
                CreateSmartPlaylistView()
            case .lyrics(let item):
                LyricsView(item: item)
            case .auth:
                AuthenticationView()
            case .downloadOptions(let item):
                DownloadOptionsView(item: item)
            }
        }
        .onChange(of: appModel.playback.currentItem) { _, item in
            if let item {
                appModel.updatePalette(for: item)
                if appModel.playback.isPlaying, appModel.library.history.first?.stableID != item.stableID {
                    appModel.library.recordPlayed(item)
                    appModel.refreshMixes()
                }
            }
            appModel.persistPlaybackState()
            appModel.systemMediaControls.update()
        }
        .onChange(of: appModel.playback.queue) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.currentIndex) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.durationSeconds) { _, _ in appModel.applyPendingResumePosition() }
        .onChange(of: appModel.playback.engineDurationSeconds) { _, _ in appModel.applyPendingResumePosition() }
        .onChange(of: appModel.playback.websiteDurationSeconds) { _, _ in appModel.applyPendingResumePosition() }
        .onChange(of: appModel.playback.elapsedSeconds) { _, _ in appModel.persistResumePositionIfNeeded() }
        .onChange(of: appModel.playback.isPlaying) { _, isPlaying in
            if isPlaying, let item = appModel.playback.currentItem,
               appModel.library.history.first?.stableID != item.stableID {
                appModel.library.recordPlayed(item)
                appModel.library.recomputeSmartPlaylists()
                appModel.refreshMixes()
            }
            appModel.systemMediaControls.update()
        }
        .onChange(of: appModel.playback.playbackError) { _, error in
            if let error { appModel.showMessage(error) }
        }
        .onChange(of: appModel.playback.volume) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.repeatMode) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.playback.isShuffled) { _, _ in appModel.persistPlaybackState() }
        .onChange(of: appModel.settings.settings.autoplayRadio) { _, value in appModel.playback.autoplayRadioEnabled = value }
        .onChange(of: appModel.settings.settings.smartShuffleDefault) { _, value in appModel.playback.smartShuffleEnabled = value }
        .onChange(of: appModel.settings.settings.playbackSpeed) { _, value in appModel.playback.playbackSpeed = value }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in appModel.addLocalFiles([url]) }
                }
            }
            return true
        }
        .task {
            await appModel.authentication.refreshYouTubeMusicSession()
            appModel.loadHomeIfNeeded()
            appModel.systemMediaControls.update()
        }
    }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.cadencePalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Binding var selection: AppSection?

    private let listenSections: [AppSection] = [.home, .search]
    private let librarySections: [AppSection] = [.library, .downloads]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color(palette: palette.accent))
                Text("Cadence")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.cadenceInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    sidebarGroup(title: "Listen", sections: listenSections)
                    sidebarGroup(title: "Library", sections: librarySections)
                    if !appModel.library.playlists.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("PLAYLISTS")
                                .font(.caption2.weight(.bold))
                                .tracking(1)
                                .foregroundStyle(Color.cadenceMutedInk)
                                .padding(.leading, 12)
                                .padding(.bottom, 4)
                            ForEach(appModel.library.playlists.prefix(5)) { playlist in
                                sidebarPlaylistRow(playlist)
                            }
                        }
                    }
                    Button { selection = .settings } label: {
                        sidebarRow(for: .settings)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)

            accountCard
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
        }
        .frame(minWidth: CadenceTheme.sidebarWidth, maxWidth: CadenceTheme.sidebarWidth)
        .background {
            if reduceTransparency {
                Color.cadenceSurface
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .background(Color(palette: palette.dominant).opacity(0.09))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 1)
        }
        .navigationTitle("Cadence")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button { selection = .search } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search music")
            }
        }
    }

    private func sidebarGroup(title: String, sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1)
                .foregroundStyle(Color.cadenceMutedInk)
                .padding(.leading, 12)
                .padding(.bottom, 4)
            ForEach(sections) { section in
                Button { selection = section } label: { sidebarRow(for: section) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func sidebarRow(for section: AppSection) -> some View {
        let isSelected = selection == section
        return HStack(spacing: 11) {
            Image(systemName: section.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 20)
                .foregroundStyle(isSelected ? Color(palette: palette.accent) : Color.cadenceMutedInk)
            Text(section.title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.cadenceInk : Color.cadenceMutedInk)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(palette: palette.accent).opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color(palette: palette.accent)).frame(width: 3).padding(.vertical, 7)
                    }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sidebar-\(section.rawValue)")
        .accessibilityLabel("\(section.title)\(isSelected ? ", selected" : "")")
    }

    private func sidebarPlaylistRow(_ playlist: LocalPlaylist) -> some View {
        let isSelected: Bool
        if case .playlist(let selectedID)? = appModel.navigationPath.last {
            isSelected = selectedID == playlist.id
        } else {
            isSelected = false
        }
        return Button {
            selection = .library
            appModel.navigationPath = [.playlist(playlist.id)]
        } label: {
            HStack(spacing: 11) {
                Image(systemName: playlist.isSmart ? "sparkles" : "music.note.list")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? Color(palette: palette.accent) : Color.cadenceMutedInk)
                Text(playlist.name)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.cadenceInk : Color.cadenceMutedInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(isSelected ? Color(palette: palette.accent).opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open playlist \(playlist.name)")
        .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
                    guard let stableID = String(data: data ?? Data(), encoding: .utf8),
                          let item = appModel.knownItem(stableID: stableID) else { return }
                    Task { @MainActor in
                        appModel.library.add(item, to: playlist.id)
                        appModel.showMessage("Added to \(playlist.name)")
                    }
                }
            }
            return true
        }
    }

    private var accountCard: some View {
        let session = appModel.authentication.state.session
        let connected = session?.method == .cookies
        return Button { appModel.presentedSheet = .auth } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: connected ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Color(palette: palette.accent))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connected ? (session?.email ?? "Connected to YouTube Music") : "Sign in to YouTube Music")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.cadenceInk)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Text(connected ? "Provider library is read-only" : "Connect your account")
                        .font(.caption2)
                        .foregroundStyle(Color.cadenceMutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cadenceSurface.opacity(0.86), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar-sign-in")
        .accessibilityLabel(connected ? "Manage YouTube Music account, \(session?.email ?? "connected")" : "Sign in to YouTube Music")
    }
}

private struct AppContentView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Group {
            switch appModel.selectedSection ?? .home {
            case .home: HomeView()
            case .search: SearchView()
            case .library: LibraryView()
            case .downloads: DownloadsView()
            case .settings: SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.cadenceCanvas)
    }
}
