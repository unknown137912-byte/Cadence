import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case liked = "Liked Songs"
        case playlists = "Playlists"
        case recentlyAdded = "Recently Added"
        case recent = "Recently Played"
        case mostPlayed = "Most Played"
        case topArtists = "Top Artists"
        case youtubeMusic = "YouTube Music"

        var id: Self { self }
    }

    @Environment(AppModel.self) private var appModel
    @State private var tab: Tab = .liked
    @State private var searchText = ""
    @State private var sort: LibrarySort = .title
    @State private var showImport = false
    @State private var showBackupImport = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your Library")
                            .font(CadenceTheme.pageTitle)
                            .foregroundStyle(Color.cadenceInk)
                        Text("The music you have made your own.")
                            .foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                    Menu {
                        Button { appModel.presentedSheet = .createPlaylist } label: { Label("New playlist", systemImage: "plus") }
                        Button { appModel.presentedSheet = .createSmartPlaylist } label: { Label("New smart playlist", systemImage: "sparkles") }
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                }

                Picker("Library section", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 640)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.cadenceMutedInk)
                    TextField("Search library", text: $searchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Search library")
                    Picker("Sort", selection: $sort) {
                        ForEach(LibrarySort.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityLabel("Sort library")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.cadenceSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                switch tab {
                case .liked:
                    TrackCollectionView(
                        items: sorted(appModel.library.likedTracks),
                        emptySymbol: "heart",
                        emptyTitle: "Save songs you love",
                        emptyMessage: "Use the heart action on any track and it will appear here."
                    )
                case .playlists:
                    PlaylistCollectionView()
                case .recentlyAdded:
                    TrackCollectionView(
                        items: sorted(appModel.library.recentlyAddedTracks),
                        emptySymbol: "clock.badge.plus",
                        emptyTitle: "Your library is ready to grow",
                        emptyMessage: "Songs added by liking or adding them to a playlist will appear here."
                    )
                case .recent:
                    TrackCollectionView(
                        items: sorted(appModel.library.history),
                        emptySymbol: "clock.arrow.circlepath",
                        emptyTitle: "Your listening history is empty",
                        emptyMessage: "Music you play in Cadence will appear here."
                    )
                case .mostPlayed:
                    TrackCollectionView(
                        items: sorted(appModel.library.mostPlayedTracks),
                        emptySymbol: "chart.bar.fill",
                        emptyTitle: "No play counts yet",
                        emptyMessage: "Play counts build up as you listen in Cadence."
                    )
                case .topArtists:
                    TopArtistsView()
                case .youtubeMusic:
                    YouTubeMusicLibraryCollectionView()
                }

                importExportSection
            }
            .frame(maxWidth: 980, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Library")
        .onChange(of: tab) { _, selectedTab in
            if selectedTab == .youtubeMusic { appModel.loadYouTubeMusicLibrary() }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.plainText], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer { if accessGranted { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                appModel.showMessage("This file could not be read as M3U text")
                return
            }
            Task { await appModel.importM3U(text) }
        }
        .fileImporter(isPresented: $showBackupImport, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            guard case .success(let url) = result else { return }
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer { if accessGranted { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                appModel.importBackup(data)
            } catch {
                appModel.showMessage("Could not read backup: \(error.localizedDescription)")
            }
        }
    }

    private func sorted(_ items: [MediaItem]) -> [MediaItem] {
        let filtered = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? items
            : items.filter { "\($0.title) \($0.artist) \($0.subtitle)".localizedCaseInsensitiveContains(searchText) }
        switch sort {
        case .title: return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist: return filtered.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .dateAdded:
            return filtered.sorted { (appModel.library.addedDates[$0.stableID] ?? .distantPast) > (appModel.library.addedDates[$1.stableID] ?? .distantPast) }
        case .plays: return filtered.sorted { (appModel.library.playCounts[$0.stableID] ?? 0) > (appModel.library.playCounts[$1.stableID] ?? 0) }
        }
    }

    private var importExportSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Import & export", systemImage: "arrow.up.right.and.arrow.down.left")
                    .font(.headline)
                    .foregroundStyle(Color.cadenceInk)
                Text("Export any playlist as M3U or CSV, import M3U (matched by title/artist search), or back up the full local library as JSON. Unmatched imports are listed for review.")
                    .font(.subheadline)
                    .foregroundStyle(Color.cadenceMutedInk)
                HStack(spacing: 10) {
                    Button {
                        showImport = true
                    } label: {
                        if appModel.isImporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Import M3U…")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(appModel.isImporting)
                    Button("Export backup…") {
                        if let data = appModel.exportBackup() {
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "Cadence-backup.json"
                            if panel.runModal() == .OK, let url = panel.url {
                                do {
                                    try data.write(to: url, options: .atomic)
                                    appModel.showMessage("Backup saved")
                                } catch {
                                    appModel.showMessage("Could not save backup: \(error.localizedDescription)")
                                }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    Button("Restore backup…") { showBackupImport = true }
                        .buttonStyle(.bordered)
                }
                if !appModel.importFailures.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Needs review (\(appModel.importFailures.count))", systemImage: "exclamationmark.triangle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        ForEach(Array(appModel.importFailures.enumerated()), id: \.offset) { _, failure in
                            Text("• \(failure)").font(.caption).foregroundStyle(Color.cadenceMutedInk)
                        }
                    }
                }
            }
        }
    }
}

private struct TopArtistsView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        if appModel.library.topArtists.isEmpty {
            EmptyState(symbolName: "music.mic", title: "No top artists yet", message: "Artists you play most will appear here.")
                .padding(.top, 22)
        } else {
            SurfaceCard {
                VStack(spacing: 0) {
                    ForEach(Array(appModel.library.topArtists.enumerated()), id: \.offset) { index, entry in
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.cadenceMutedInk)
                                .frame(width: 20, alignment: .trailing)
                            Image(systemName: "music.mic")
                                .foregroundStyle(Color.cadenceAccent)
                                .frame(width: 38, height: 38)
                                .background(Color.cadenceAccent.opacity(0.15), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).font(.body).foregroundStyle(Color.cadenceInk)
                                Text("\(entry.count) plays").font(.caption).foregroundStyle(Color.cadenceMutedInk)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        if entry.name != appModel.library.topArtists.last?.name {
                            Divider().overlay(Color.primary.opacity(0.08))
                        }
                    }
                }
            }
        }
    }
}

private struct YouTubeMusicLibraryCollectionView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Group {
            if appModel.authentication.state.session?.method != .cookies {
                EmptyState(
                    symbolName: "person.crop.circle.badge.checkmark",
                    title: "Connect YouTube Music",
                    message: "Sign in to browse your YouTube Music library alongside Cadence's local library.",
                    actionTitle: "Sign in",
                    action: { appModel.presentedSheet = .auth }
                )
                .padding(.top, 22)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Read-only provider view — changes here stay in Cadence only", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(Color.cadenceMutedInk)
                    switch appModel.youtubeLibraryPhase {
                    case .idle:
                        EmptyState(
                            symbolName: "music.note.list",
                            title: "Your YouTube Music library",
                            message: "Load saved songs and playlists from your account.",
                            actionTitle: "Load library",
                            action: { appModel.loadYouTubeMusicLibrary() }
                        )
                        .padding(.top, 22)
                    case .loading:
                        ProgressView("Loading your YouTube Music library…")
                            .frame(maxWidth: .infinity, minHeight: 150)
                    case .loaded:
                        TrackCollectionView(
                            items: appModel.youtubeLibraryItems,
                            emptySymbol: "music.note.list",
                            emptyTitle: "No saved items found",
                            emptyMessage: "Your YouTube Music library did not return any saved songs or playlists."
                        )
                    case .empty:
                        EmptyState(
                            symbolName: "music.note.list",
                            title: "Your YouTube Music library is empty",
                            message: "Save songs or playlists on YouTube Music and they will appear here.",
                            actionTitle: "Refresh",
                            action: {
                                appModel.youtubeLibraryPhase = .idle
                                appModel.loadYouTubeMusicLibrary()
                            }
                        )
                        .padding(.top, 22)
                    case .failed(let error):
                        EmptyState(
                            symbolName: "exclamationmark.triangle",
                            title: "Could not load YouTube Music library",
                            message: error,
                            actionTitle: "Try again",
                            action: {
                                appModel.youtubeLibraryPhase = .idle
                                appModel.loadYouTubeMusicLibrary()
                            }
                        )
                        .padding(.top, 22)
                    }
                }
            }
        }
        .onAppear { appModel.loadYouTubeMusicLibrary() }
    }
}

private struct TrackCollectionView: View {
    let items: [MediaItem]
    let emptySymbol: String
    let emptyTitle: String
    let emptyMessage: String

    var body: some View {
        if items.isEmpty {
            EmptyState(symbolName: emptySymbol, title: emptyTitle, message: emptyMessage)
                .padding(.top, 22)
        } else {
            SurfaceCard {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        TrackRow(item: item, index: index, queue: items)
                        if item.id != items.last?.id {
                            Divider().overlay(Color.primary.opacity(0.08))
                        }
                    }
                }
            }
        }
    }
}

private struct PlaylistCollectionView: View {
    @Environment(AppModel.self) private var appModel
    @State private var renamingID: LocalPlaylist.ID?
    @State private var renameText = ""
    @State private var showRenameSheet = false

    var body: some View {
        if appModel.library.playlists.isEmpty {
            EmptyState(
                symbolName: "music.note.list",
                title: "Make your first playlist",
                message: "Create a space for the songs you want to keep together.",
                actionTitle: "New playlist",
                action: { appModel.presentedSheet = .createPlaylist }
            )
            .padding(.top, 22)
        } else {
            let folders = Dictionary(grouping: appModel.library.playlists) { $0.folder ?? "Playlists" }
            ForEach(folders.keys.sorted(), id: \.self) { folder in
                VStack(alignment: .leading, spacing: 12) {
                    Text(folder)
                        .font(.headline)
                        .foregroundStyle(Color.cadenceInk)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                        ForEach(folders[folder] ?? []) { playlist in
                            NavigationLink(value: AppRoute.playlist(playlist.id)) {
                                SurfaceCard {
                                    VStack(alignment: .leading, spacing: 14) {
                                        PlaylistCoverView(playlist: playlist)
                                        Text(playlist.name)
                                            .font(.headline)
                                            .foregroundStyle(Color.cadenceInk)
                                            .lineLimit(1)
                                        Text(playlist.isSmart ? "Smart · \(playlist.tracks.count) songs" : "\(playlist.tracks.count) \(playlist.tracks.count == 1 ? "song" : "songs")")
                                            .font(.subheadline)
                                            .foregroundStyle(Color.cadenceMutedInk)
                                        if let description = playlist.playlistDescription, !description.isEmpty {
                                            Text(description)
                                                .font(.caption)
                                                .foregroundStyle(Color.cadenceMutedInk)
                                                .lineLimit(2)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    renamingID = playlist.id
                                    renameText = playlist.name
                                    showRenameSheet = true
                                } label: { Label("Rename", systemImage: "pencil") }
                                Button { appModel.library.duplicatePlaylist(id: playlist.id); appModel.showMessage("Playlist duplicated") } label: { Label("Duplicate", systemImage: "doc.on.doc") }
                                Button {
                                    let panel = NSOpenPanel()
                                    panel.canChooseFiles = false
                                    panel.canChooseDirectories = true
                                    panel.prompt = "Choose folder"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        appModel.library.setPlaylistFolder(url.lastPathComponent, for: playlist.id)
                                    }
                                } label: { Label("Set folder…", systemImage: "folder") }
                                Button(role: .destructive) { appModel.library.deletePlaylist(id: playlist.id) } label: { Label("Delete playlist", systemImage: "trash") }
                            }
                            .onDrop(of: [.plainText]) { providers in
                                for provider in providers {
                                    _ = provider.loadDataRepresentation(forTypeIdentifier: "public.plain-text") { data, _ in
                                        guard let string = String(data: data ?? Data(), encoding: .utf8),
                                              let item = appModel.knownItem(stableID: string) else { return }
                                        Task { @MainActor in
                                            appModel.library.add(item, to: playlist.id)
                                            appModel.showMessage("Added to \(playlist.name)")
                                        }
                                    }
                                }
                                return true
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showRenameSheet) {
                if let id = renamingID {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Rename playlist").font(.title2.bold()).foregroundStyle(Color.cadenceInk)
                        TextField("Playlist name", text: $renameText)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            Button("Cancel", role: .cancel) {
                                showRenameSheet = false
                                renamingID = nil
                            }
                            Button("Rename") {
                                appModel.library.renamePlaylist(id: id, to: renameText)
                                showRenameSheet = false
                                renamingID = nil
                            }
                            .buttonStyle(PrimaryActionButtonStyle())
                            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(26)
                    .frame(width: 390)
                    .background(Color.cadenceCanvas)
                }
            }
        }
    }
}

/// 4-tile collage cover from track artworks, or a single icon tile.
struct PlaylistCoverView: View {
    let playlist: LocalPlaylist

    var body: some View {
        if playlist.tracks.count >= 4 {
            LazyVGrid(columns: [GridItem(.fixed(24)), GridItem(.fixed(24))], spacing: 4) {
                ForEach(Array(playlist.tracks.prefix(4)), id: \.id) { track in
                    ArtworkView(item: track, size: 24, cornerRadius: 6)
                }
            }
            .frame(width: 52, height: 52)
        } else if let first = playlist.tracks.first {
            ArtworkView(item: first, size: 52, cornerRadius: 14)
        } else {
            Image(systemName: playlist.isSmart ? "sparkles" : "music.note.list")
                .font(.title2)
                .foregroundStyle(Color.cadenceAccent)
                .frame(width: 52, height: 52)
                .background(Color.cadenceAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

struct CreatePlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel
    @State private var name = ""
    @State private var description = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("New Playlist")
                .font(.title2.bold())
                .foregroundStyle(Color.cadenceInk)
            TextField("Playlist name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(createPlaylist)
            TextField("Description (optional)", text: $description)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create", action: createPlaylist)
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(26)
        .frame(width: 390)
        .background(Color.cadenceCanvas)
    }

    private func createPlaylist() {
        guard let playlist = appModel.library.createPlaylist(named: name) else { return }
        if !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appModel.library.setPlaylistDescription(description, for: playlist.id)
        }
        appModel.showMessage("Created \(playlist.name)")
        dismiss()
    }
}

struct CreateSmartPlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel
    @State private var name = ""
    @State private var artistContains = ""
    @State private var titleContains = ""
    @State private var moodContains = ""
    @State private var minimumPlays = "5"
    @State private var minimumRating = "4"
    @State private var addedWithinDays = "0"
    @State private var likedOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Smart Playlist")
                .font(.title2.bold())
                .foregroundStyle(Color.cadenceInk)
            Text("Rules are recomputed from your local library whenever it changes.")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
            TextField("Playlist name", text: $name).textFieldStyle(.roundedBorder)
            TextField("Artist contains (optional)", text: $artistContains).textFieldStyle(.roundedBorder)
            TextField("Title contains (optional)", text: $titleContains).textFieldStyle(.roundedBorder)
            TextField("Genre or mood text (optional)", text: $moodContains).textFieldStyle(.roundedBorder)
            Text("Genre/mood matching searches text returned with catalog items; normalized tags are not consistently available.")
                .font(.caption).foregroundStyle(Color.cadenceMutedInk)
            HStack {
                Text("Minimum plays").font(.subheadline).foregroundStyle(Color.cadenceInk)
                Spacer()
                Stepper(minimumPlays, value: Binding(
                    get: { Int(minimumPlays) ?? 0 },
                    set: { minimumPlays = String($0) }
                ), in: 0...100)
            }
            HStack {
                Text("Minimum rating (stars)").font(.subheadline).foregroundStyle(Color.cadenceInk)
                Spacer()
                Stepper(minimumRating, value: Binding(
                    get: { Int(minimumRating) ?? 0 },
                    set: { minimumRating = String($0) }
                ), in: 0...5)
            }
            HStack {
                Text("Added within days (0 = any time)").font(.subheadline).foregroundStyle(Color.cadenceInk)
                Spacer()
                Stepper(addedWithinDays, value: Binding(
                    get: { Int(addedWithinDays) ?? 0 },
                    set: { addedWithinDays = String($0) }
                ), in: 0...365)
            }
            Toggle("Liked songs only", isOn: $likedOnly).tint(Color.cadenceAccent)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create", action: create)
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(26)
        .frame(width: 420)
        .background(Color.cadenceCanvas)
    }

    private func create() {
        var rules: [SmartPlaylistRule] = []
        if !artistContains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rules.append(SmartPlaylistRule(field: .artistContains, value: artistContains))
        }
        if !titleContains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rules.append(SmartPlaylistRule(field: .titleContains, value: titleContains))
        }
        if !moodContains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rules.append(SmartPlaylistRule(field: .genreOrMoodContains, value: moodContains))
        }
        if (Int(minimumPlays) ?? 0) > 0 { rules.append(SmartPlaylistRule(field: .minimumPlays, value: minimumPlays)) }
        if (Int(minimumRating) ?? 0) > 0 { rules.append(SmartPlaylistRule(field: .minimumRating, value: minimumRating)) }
        if (Int(addedWithinDays) ?? 0) > 0 { rules.append(SmartPlaylistRule(field: .addedWithinDays, value: addedWithinDays)) }
        if likedOnly { rules.append(SmartPlaylistRule(field: .liked, value: "true")) }
        guard appModel.library.createSmartPlaylist(named: name, rules: rules) != nil else { return }
        appModel.showMessage("Created smart playlist \(name)")
        dismiss()
    }
}

struct LocalPlaylistDetailView: View {
    @Environment(AppModel.self) private var appModel
    @State private var trackSort: LibrarySort = .dateAdded
    let playlistID: LocalPlaylist.ID

    private var playlist: LocalPlaylist? {
        appModel.library.playlists.first { $0.id == playlistID }
    }

    private func sortedTracks(_ tracks: [MediaItem]) -> [MediaItem] {
        switch trackSort {
        case .title:
            tracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            tracks.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .dateAdded:
            tracks.sorted { (appModel.library.addedDates[$0.stableID] ?? .distantPast) > (appModel.library.addedDates[$1.stableID] ?? .distantPast) }
        case .plays:
            tracks.sorted { (appModel.library.playCounts[$0.stableID] ?? 0) > (appModel.library.playCounts[$1.stableID] ?? 0) }
        }
    }

    var body: some View {
        Group {
            if let playlist {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack(alignment: .bottom, spacing: 18) {
                            PlaylistCoverView(playlist: playlist)
                                .frame(width: 112, height: 112)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(playlist.isSmart ? "SMART PLAYLIST" : "PLAYLIST")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.cadenceAccent)
                                Text(playlist.name)
                                    .font(.largeTitle.bold())
                                    .foregroundStyle(Color.cadenceInk)
                                Text("\(playlist.tracks.count) \(playlist.tracks.count == 1 ? "song" : "songs")")
                                    .foregroundStyle(Color.cadenceMutedInk)
                                if let description = playlist.playlistDescription, !description.isEmpty {
                                    Text(description).font(.subheadline).foregroundStyle(Color.cadenceMutedInk)
                                }
                            }
                            Spacer()
                            Button {
                                if let first = playlist.tracks.first {
                                    appModel.play(first, queue: playlist.tracks)
                                }
                            } label: {
                                Label("Play", systemImage: "play.fill")
                            }
                            .buttonStyle(PrimaryActionButtonStyle())
                            .disabled(playlist.tracks.isEmpty)
                            Menu("Sort tracks") {
                                ForEach(LibrarySort.allCases, id: \.self) { option in
                                    Button(option.displayName) { trackSort = option }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .disabled(playlist.tracks.isEmpty)
                            Menu {
                                Button {
                                    let text = appModel.exportPlaylistM3U(playlist)
                                    let panel = NSSavePanel()
                                    panel.nameFieldStringValue = "\(playlist.name).m3u"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        do {
                                            try text.write(to: url, atomically: true, encoding: .utf8)
                                            appModel.showMessage("Playlist exported as M3U")
                                        } catch {
                                            appModel.showMessage("Could not export playlist: \(error.localizedDescription)")
                                        }
                                    }
                                } label: { Label("Export M3U…", systemImage: "arrow.up.right") }
                                Button {
                                    let text = appModel.exportPlaylistCSV(playlist)
                                    let panel = NSSavePanel()
                                    panel.nameFieldStringValue = "\(playlist.name).csv"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        do {
                                            try text.write(to: url, atomically: true, encoding: .utf8)
                                            appModel.showMessage("Playlist exported as CSV")
                                        } catch {
                                            appModel.showMessage("Could not export playlist: \(error.localizedDescription)")
                                        }
                                    }
                                } label: { Label("Export CSV…", systemImage: "tablecells") }
                            } label: {
                                Label("Export", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }

                        if playlist.tracks.isEmpty {
                            EmptyState(symbolName: "music.note", title: "This playlist is waiting for music", message: "Use a track's action menu to add it here.")
                        } else {
                            SurfaceCard {
                                VStack(spacing: 0) {
                                    let tracks = sortedTracks(playlist.tracks)
                                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                                        TrackRow(item: item, index: index, queue: tracks, playlistID: playlist.id)
                                        if item.id != tracks.last?.id {
                                            Divider().overlay(Color.primary.opacity(0.08))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 980, alignment: .leading)
                    .padding(34)
                }
                .navigationTitle(playlist.name)
            } else {
                EmptyState(symbolName: "music.note.list", title: "Playlist not found", message: "It may have been deleted in another window.")
                    .navigationTitle("Playlist")
            }
        }
        .background(Color.cadenceCanvas)
    }
}
