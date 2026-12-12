import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Search")
                        .font(CadenceTheme.pageTitle)
                        .foregroundStyle(Color.cadenceInk)
                    Text("Search YouTube Music for tracks, albums, artists and playlists.")
                        .foregroundStyle(Color.cadenceMutedInk)

                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Color.cadenceMutedInk)
                        TextField("Try an artist, track or mood", text: $appModel.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.title3)
                            .onChange(of: appModel.searchQuery) { _, newValue in
                                appModel.updateSearch(for: newValue)
                            }
                            .accessibilityLabel("Search music")
                        if !appModel.searchQuery.isEmpty {
                            Button {
                                appModel.searchQuery = ""
                                appModel.updateSearch(for: "")
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.cadenceMutedInk)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.cadenceSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                }

                searchContent
            }
            .frame(maxWidth: 920, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Search")
    }

    @ViewBuilder
    private var searchContent: some View {
        switch appModel.searchPhase {
        case .idle:
            SearchSuggestionView()
        case .loading:
            SkeletonShelf(count: 4)
        case .failed(let message):
            EmptyState(
                symbolName: "magnifyingglass",
                title: "Search is unavailable",
                message: message,
                actionTitle: "Try again",
                action: { appModel.updateSearch(for: appModel.searchQuery) }
            )
        case .empty:
            EmptyState(
                symbolName: "music.note.list",
                title: "No matches for \(appModel.searchResults.query)",
                message: "Try a different spelling, artist, album or playlist.",
                actionTitle: "Clear search",
                action: {
                    appModel.searchQuery = ""
                    appModel.updateSearch(for: "")
                }
            )
        case .loaded:
            SearchResultsView(results: appModel.searchResults)
        }
    }
}

private struct SearchSuggestionView: View {
    @Environment(AppModel.self) private var appModel
    private let suggestions = ["Chill", "Focus", "Workout", "Party", "Romance", "Indie"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !appModel.settings.settings.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Recent searches", systemImage: "clock.arrow.circlepath")
                            .font(.headline)
                            .foregroundStyle(Color.cadenceInk)
                        Spacer()
                        Button("Clear") { appModel.clearRecentSearches() }
                            .font(.subheadline)
                            .foregroundStyle(Color.cadenceAccent)
                            .buttonStyle(.plain)
                    }
                    HStack(spacing: 8) {
                        ForEach(appModel.settings.settings.recentSearches, id: \.self) { recent in
                            Button(recent) {
                                appModel.searchQuery = recent
                                appModel.updateSearch(for: recent)
                            }
                            .buttonStyle(.bordered)
                            .tint(Color.cadenceAccent)
                        }
                    }
                }
            }

            SurfaceCard {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Explore in a few words", systemImage: "sparkles")
                        .font(.headline)
                        .foregroundStyle(Color.cadenceInk)
                    Text("Search is debounced and cancellable so only the result you asked for is allowed to update the screen.")
                        .font(.subheadline)
                        .foregroundStyle(Color.cadenceMutedInk)
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                appModel.searchQuery = suggestion
                                appModel.updateSearch(for: suggestion)
                            }
                            .buttonStyle(.bordered)
                            .tint(Color.cadenceAccent)
                        }
                    }
                }
            }
        }
    }
}

private struct SearchResultsView: View {
    let results: CatalogSearchResults

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SearchGroup(title: "Songs", items: results.tracks, style: .rows)
            SearchGroup(title: "Albums", items: results.albums, style: .cards)
            SearchGroup(title: "Artists", items: results.artists, style: .cards)
            SearchGroup(title: "Playlists", items: results.playlists, style: .cards)
        }
    }
}

private struct SearchGroup: View {
    enum Style { case rows, cards }

    @Environment(AppModel.self) private var appModel
    let title: String
    let items: [MediaItem]
    let style: Style

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading(title: title, subtitle: nil)
                if style == .rows {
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
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(items) { item in
                                MediaCard(
                                    item: item,
                                    size: item.kind == .artist ? .artist : .standard,
                                    onOpen: { appModel.showMedia(item) },
                                    onPlay: {
                                        let tracks = items.filter(\.isPlayableTrack)
                                        appModel.play(item, queue: tracks.contains(item) ? tracks : [item] + tracks)
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
