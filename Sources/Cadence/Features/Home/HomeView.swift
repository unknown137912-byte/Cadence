import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var appModel

    private var heroItem: MediaItem? {
        // Featured hero comes from the first home section's artwork.
        appModel.homeSections.first?.items.first
            ?? appModel.homeSections.flatMap(\.items).first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                HomeHeroView(featuredItem: heroItem)

                switch appModel.homePhase {
                case .idle, .loading:
                    SkeletonShelf()
                    SkeletonShelf(count: 4)
                case .failed(let message):
                    EmptyState(
                        symbolName: "wifi.exclamationmark",
                        title: "Home could not load",
                        message: message,
                        actionTitle: "Try again",
                        action: appModel.reloadHome
                    )
                case .empty:
                    EmptyState(
                        symbolName: "sparkles",
                        title: "Your home is ready for music",
                        message: "Recommendations will appear here once the catalog is connected.",
                        actionTitle: "Refresh",
                        action: appModel.reloadHome
                    )
                case .loaded:
                    personalizedSections
                    ForEach(appModel.homeSections) { section in
                        HomeSectionView(section: section)
                    }
                    moodsSection
                }
            }
            .frame(maxWidth: CadenceTheme.contentMaxWidth, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Home")
        .task { appModel.refreshMixes() }
    }

    @ViewBuilder
    private var personalizedSections: some View {
        if !appModel.library.history.isEmpty {
            HomeShelf(
                title: "Recently Played",
                subtitle: "From your Cadence history",
                items: Array(appModel.library.history.prefix(12))
            )
        }
        if !appModel.library.continueListeningTracks.isEmpty {
            HomeShelf(
                title: "Continue Listening",
                subtitle: "Resume tracks with a saved position",
                items: Array(appModel.library.continueListeningTracks.prefix(12))
            )
        }
        ForEach(appModel.generatedMixes) { mix in
            HomeShelf(title: mix.title, subtitle: mix.subtitle, items: mix.tracks)
        }
        if !appModel.newReleases.isEmpty {
            HomeShelf(
                title: "New from artists you follow",
                subtitle: "Fresh albums from followed artists",
                items: appModel.newReleases
            )
        }
    }

    private var moodsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(title: "Moods & Genres", subtitle: "Browse by feeling")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(MoodGenre.all) { mood in
                    Button {
                        appModel.selectSection(.search)
                        appModel.searchQuery = mood.query
                        appModel.updateSearch(for: mood.query)
                    } label: {
                        Label(mood.title, systemImage: mood.symbolName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.cadenceInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.cadenceSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Browse \(mood.title)")
                }
            }
        }
    }
}

private struct HomeHeroView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heroPalette: AlbumPalette = .fallback
    let featuredItem: MediaItem?

    private var palette: AlbumPalette { heroPalette }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Palette wash from the featured artwork (no static purple).
            LinearGradient(
                colors: [
                    Color(palette: palette.dominant).opacity(0.85),
                    Color(palette: palette.muted).opacity(0.55),
                    Color.cadenceSurface
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .animation(CadenceMotion.paletteAnimation(reduceMotion: reduceMotion), value: palette)
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(Color(palette: palette.vibrant).opacity(0.25))
                    .frame(width: 260, height: 260)
                    .blur(radius: 2)
                    .offset(x: 72, y: -88)
            }

            HStack(alignment: .bottom, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    ServiceStatusPill()

                    Text("Find your\nnext feeling.")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(palette: palette.inkOnDominant))
                        .fixedSize(horizontal: false, vertical: true)

                    Text("A calmer, faster native space for the music that meets you where you are.")
                        .font(.body)
                        .foregroundStyle(Color(palette: palette.inkOnDominant).opacity(0.75))
                        .frame(maxWidth: 430, alignment: .leading)

                    HStack(spacing: 10) {
                        Button {
                            if let featuredItem {
                                if featuredItem.isPlayableTrack {
                                    appModel.play(featuredItem)
                                } else {
                                    appModel.showMedia(featuredItem)
                                }
                            }
                        } label: {
                            Label(featuredItem?.isPlayableTrack == true ? "Play featured" : "Open featured", systemImage: "play.fill")
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                        .disabled(featuredItem == nil)

                        Button {
                            appModel.selectSection(.search)
                        } label: {
                            Label("Explore", systemImage: "magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(palette: palette.inkOnDominant))
                                .padding(.horizontal, 15)
                                .padding(.vertical, 10)
                                .background(Color(palette: palette.inkOnDominant).opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)

                if let featuredItem {
                    // Artwork fully inside the card, no clipping.
                    ArtworkView(item: featuredItem, size: 190, cornerRadius: 24)
                        .shadow(color: .black.opacity(0.24), radius: 22, y: 12)
                        .accessibilityHidden(true)
                }
            }
            .padding(30)
        }
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.largeCornerRadius, style: .continuous))
        .frame(minHeight: 280)
        .task(id: featuredItem?.stableID) {
            guard let featuredItem else { return }
            heroPalette = await PaletteExtractor.palette(for: featuredItem)
        }
    }
}

private struct HomeSectionView: View {
    @Environment(AppModel.self) private var appModel
    let section: MediaSection

    var body: some View {
        HomeShelf(title: section.title, subtitle: section.subtitle, items: section.items) {
            appModel.selectSection(.search)
            appModel.searchQuery = section.title
            appModel.updateSearch(for: section.title)
        }
    }
}

struct HomeShelf: View {
    let title: String
    let subtitle: String?
    let items: [MediaItem]
    var onSeeAll: (() -> Void)? = nil

    @Environment(AppModel.self) private var appModel

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(title: title, subtitle: subtitle, actionTitle: onSeeAll == nil ? nil : "See All", action: onSeeAll)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(items) { item in
                            MediaCard(
                                item: item,
                                size: item.kind == .artist ? .artist : (item.kind == .playlist ? .editorial : .standard),
                                onOpen: { appModel.showMedia(item) },
                                onPlay: {
                                    let tracks = items.filter(\.isPlayableTrack)
                                    appModel.play(item, queue: tracks.contains(item) ? tracks : [item] + tracks)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .scrollIndicators(.hidden)
                // Edge fade so shelves feel inset rather than clipped.
                .mask(
                    LinearGradient(
                        colors: [.clear, .black, .black, .black, .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
            }
        }
    }
}
