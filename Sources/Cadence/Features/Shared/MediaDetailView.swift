import SwiftUI

struct MediaDetailView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailPalette: AlbumPalette = .fallback
    @State private var showsCompactHeader = false
    let item: MediaItem

    private var palette: AlbumPalette { detailPalette }

    private var browseItems: [MediaItem] {
        item.browseId.flatMap { appModel.catalogBrowseItems[$0] } ?? []
    }

    private var tracks: [MediaItem] {
        let fromBrowse = browseItems.filter { $0.kind == .track }
        if !fromBrowse.isEmpty { return fromBrowse }
        return browseItems.filter(\.isPlayableTrack)
    }

    private var relatedAlbums: [MediaItem] { browseItems.filter { $0.kind == .album } }
    private var relatedArtists: [MediaItem] { browseItems.filter { $0.kind == .artist } }
    private var relatedPlaylists: [MediaItem] { browseItems.filter { $0.kind == .playlist } }

    var body: some View {
        ScrollView {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: DetailScrollOffsetKey.self,
                    value: geometry.frame(in: .named("media-detail-scroll")).minY
                )
            }
            .frame(height: 0)

            VStack(alignment: .leading, spacing: 28) {
                header
                actions
                if item.kind == .track { lyricsCard }
                if let browseID = item.browseId, appModel.catalogBrowseLoadingIDs.contains(browseID) {
                    ProgressView("Loading YouTube Music collection…")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeading(
                            title: item.kind == .track ? "More like this" : (item.kind == .artist ? "Top songs" : "Tracks"),
                            subtitle: browseItems.isEmpty ? "From the catalog" : "From YouTube Music"
                        )
                        SurfaceCard {
                            VStack(spacing: 0) {
                                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                    TrackRow(item: track, index: index, queue: tracks)
                                    if track.id != tracks.last?.id {
                                        Divider().overlay(Color.primary.opacity(0.08))
                                    }
                                }
                            }
                        }
                    }
                }
                if !relatedAlbums.isEmpty {
                    HomeShelf(title: "Albums", subtitle: nil, items: relatedAlbums)
                }
                if !relatedArtists.isEmpty {
                    HomeShelf(title: "Related artists", subtitle: nil, items: relatedArtists)
                }
                if !relatedPlaylists.isEmpty {
                    HomeShelf(title: "Related playlists", subtitle: nil, items: relatedPlaylists)
                }
            }
            .frame(maxWidth: 980, alignment: .leading)
            .padding(34)
        }
        .coordinateSpace(name: "media-detail-scroll")
        .overlay(alignment: .top) {
            if showsCompactHeader {
                compactHeader
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onPreferenceChange(DetailScrollOffsetKey.self) { offset in
            let shouldShow = offset < -210
            guard shouldShow != showsCompactHeader else { return }
            withAnimation(CadenceMotion.hoverAnimation(reduceMotion: reduceMotion)) {
                showsCompactHeader = shouldShow
            }
        }
        .navigationTitle(item.title)
        .background(Color.cadenceCanvas)
        .onAppear { appModel.loadCatalogBrowseContent(for: item) }
        .task(id: item.stableID) {
            detailPalette = await PaletteExtractor.palette(for: item)
        }
    }

    private var compactHeader: some View {
        HStack(spacing: 10) {
            ArtworkView(item: item, size: 34, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.cadenceInk)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                appModel.play(item, queue: item.kind == .track ? [item] + tracks : tracks)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(item.kind == .track ? !item.isPlayableTrack : tracks.isEmpty)
            if item.kind == .track {
                Button {
                    appModel.toggleLike(item)
                } label: {
                    Image(systemName: appModel.library.isLiked(item) ? "heart.fill" : "heart")
                        .foregroundStyle(appModel.library.isLiked(item) ? Color.cadenceAccentWarm : Color.cadenceInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Save to Liked Songs")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed blurred artwork fading into the canvas.
            if let artworkURL = item.artworkURL {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                            .blur(radius: 40)
                            .opacity(0.45)
                    }
                }
                .frame(height: 320)
                .clipped()
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            } else {
                LinearGradient(colors: item.artworkTone.colors.map { $0.opacity(0.35) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 320)
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            }

            HStack(alignment: .bottom, spacing: 24) {
                ArtworkView(item: item, size: 196, cornerRadius: 26)
                    .shadow(color: .black.opacity(0.24), radius: 22, y: 12)

                VStack(alignment: .leading, spacing: 9) {
                    Text(item.kind.displayName.uppercased())
                        .font(.caption.weight(.bold))
                        .tracking(1)
                        .foregroundStyle(Color(palette: palette.accent))
                    Text(item.title)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.cadenceInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle)
                        .font(.title3)
                        .foregroundStyle(Color.cadenceMutedInk)
                    if let durationText = item.durationText {
                        Text(durationText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.cadenceMutedInk)
                    }
                    if let description = item.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(Color.cadenceMutedInk)
                            .lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 40)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                appModel.play(item, queue: item.kind == .track ? [item] + tracks : tracks)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(item.kind == .track ? !item.isPlayableTrack : tracks.isEmpty)

            if !tracks.isEmpty {
                Button {
                    let shuffled = tracks.shuffled()
                    appModel.play(shuffled.first ?? item, queue: shuffled)
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(palette: palette.accent))
                .accessibilityLabel("Shuffle play \(item.title)")
            }

            if item.kind == .track {
                Button {
                    appModel.toggleLike(item)
                } label: {
                    Image(systemName: appModel.library.isLiked(item) ? "heart.fill" : "heart")
                        .foregroundStyle(appModel.library.isLiked(item) ? Color.cadenceAccentWarm : Color.cadenceInk)
                        .frame(width: 38, height: 38)
                        .background(Color.primary.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Save to Liked Songs")
            }

            if item.kind == .artist, let artistID = item.browseId ?? item.channelId {
                let following = appModel.library.isFollowing(artistID: artistID)
                Button {
                    appModel.library.toggleFollow(item)
                    appModel.refreshNewReleases()
                    appModel.showMessage(following ? "Unfollowed \(item.title)" : "Following \(item.title)")
                } label: {
                    Label(following ? "Following" : "Follow", systemImage: following ? "person.badge.checkmark" : "person.badge.plus")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(following ? "Unfollow \(item.title)" : "Follow \(item.title)")
            }

            Menu {
                MediaItemContextMenu(item: item, onOpen: {}, onPlay: {
                    appModel.play(item, queue: item.kind == .track ? [item] + tracks : tracks)
                })
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.cadenceInk)
                    .frame(width: 38, height: 38)
                    .background(Color.primary.opacity(0.09), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("More actions for \(item.title)")
        }
    }

    private var lyricsCard: some View {
        Button { appModel.showLyrics(for: item) } label: {
            SurfaceCard {
                HStack(spacing: 12) {
                    Image(systemName: "text.quote")
                        .foregroundStyle(Color.cadenceAccent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Lyrics")
                            .font(.headline)
                            .foregroundStyle(Color.cadenceInk)
                        Text("Search LRCLIB for synced or plain lyrics")
                            .font(.subheadline)
                            .foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.cadenceMutedInk)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show lyrics for \(item.title)")
    }
}

private struct DetailScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
