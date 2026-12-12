import AppKit
import SwiftUI

// MARK: - Artwork

struct ArtworkView: View {
    let item: MediaItem
    var size: CGFloat
    var cornerRadius: CGFloat = CadenceTheme.compactCornerRadius
    var showSymbol = true

    private var placeholderSymbol: some View {
        Image(systemName: item.kind.symbolName)
            .font(.system(size: size * 0.30, weight: .medium))
            .foregroundStyle(.white.opacity(0.86))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .frame(width: size, height: size)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LinearGradient(colors: item.artworkTone.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if let artworkURL = item.artworkURL {
                    AsyncImage(url: artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                                .transition(.opacity)
                        } else if showSymbol {
                            placeholderSymbol
                        }
                    }
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                } else if showSymbol {
                    placeholderSymbol
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.isExplicit {
                    Text("E")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(5)
                        .background(.black.opacity(0.28), in: Capsule())
                        .padding(7)
                        .accessibilityLabel("Explicit")
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Animated equalizer (playing state, never color-only)

struct EqualizerBars: View {
    var isPlaying: Bool
    var color: Color = .primary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Double = 0

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: 3, height: barHeight(index: index))
            }
        }
        .frame(height: 16)
        .accessibilityLabel(isPlaying ? "Now playing" : "Paused")
        .onAppear { startAnimation() }
        .onChange(of: isPlaying) { _, _ in startAnimation() }
    }

    private func barHeight(index: Int) -> CGFloat {
        guard isPlaying, !reduceMotion else { return 6 }
        let wave = sin(phase + Double(index) * 1.1)
        return 6 + CGFloat(abs(wave)) * 9
    }

    private func startAnimation() {
        guard isPlaying, !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) {
            phase += Double.pi * 2
        }
    }
}

// MARK: - Media cards (mixed sizes, hover-reveal play)

enum MediaCardSize: Equatable {
    case editorial
    case standard
    case artist
}

struct MediaCard: View {
    let item: MediaItem
    var size: MediaCardSize = .standard
    let onOpen: () -> Void
    let onPlay: () -> Void

    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private var artworkSize: CGFloat {
        switch size {
        case .editorial: 220
        case .standard: 168
        case .artist: 168
        }
    }

    private var isCurrent: Bool { appModel.playback.currentItem?.stableID == item.stableID }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                ArtworkView(
                    item: item,
                    size: artworkSize,
                    cornerRadius: size == .artist ? artworkSize / 2 : CadenceTheme.cornerRadius
                )
                .shadow(color: .black.opacity(isHovering ? 0.28 : 0.14), radius: isHovering ? 20 : 12, y: isHovering ? 10 : 6)
                .scaleEffect(isHovering && !reduceMotion ? 1.03 : 1.0)

                if isCurrent {
                    EqualizerBars(isPlaying: appModel.playback.isPlaying)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(8)
                } else if isHovering || isFocused {
                    Button(action: item.isPlayableTrack ? onPlay : onOpen) {
                        Image(systemName: item.isPlayableTrack ? "play.fill" : "arrow.up.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.cadenceCanvas)
                            .frame(width: 38, height: 38)
                            .background(.white, in: Circle())
                            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(item.isPlayableTrack ? "Play \(item.title)" : "Open \(item.title)")
                }
            }
            .frame(width: artworkSize, height: artworkSize)

            Text(item.title)
                .font(CadenceTheme.cardTitle)
                .foregroundStyle(isCurrent ? Color.cadenceAccent : Color.cadenceInk)
                .lineLimit(1)
            Text(item.subtitle)
                .font(.caption)
                .foregroundStyle(Color.cadenceMutedInk)
                .lineLimit(1)
        }
        .frame(width: artworkSize, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .focusable()
        .focused($isFocused)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onOpen)
        .accessibilityLabel(item.accessibilityLabel + (isCurrent ? ", currently playing" : ""))
        .onHover { hovering in
            withAnimation(CadenceMotion.hoverAnimation(reduceMotion: reduceMotion)) { isHovering = hovering }
        }
        .contextMenu { MediaItemContextMenu(item: item, onOpen: onOpen, onPlay: onPlay) }
        .draggable(item.stableID)
    }
}

// MARK: - Context menu (every row/card)

struct MediaItemContextMenu: View {
    let item: MediaItem
    let onOpen: () -> Void
    let onPlay: () -> Void
    var playlistID: LocalPlaylist.ID? = nil

    @Environment(AppModel.self) private var appModel

    var body: some View {
        Button {
            if item.kind == .track { onPlay() } else { onOpen() }
        } label: {
            Label(item.kind == .track ? "Play now" : "Open details", systemImage: item.kind == .track ? "play.fill" : "info.circle")
        }
        .disabled(item.kind == .track && !item.isPlayableTrack)

        if item.kind == .track {
            Button { appModel.playNext(item) } label: { Label("Play next", systemImage: "arrow.down.to.line") }
                .disabled(!item.isPlayableTrack)
            Button { appModel.playSoon(item) } label: { Label("Play soon", systemImage: "clock") }
                .disabled(!item.isPlayableTrack)
            Button { appModel.startRadio(from: item) } label: { Label("Start radio", systemImage: "dot.radiowaves.left.and.right") }
            Button { appModel.addToQueue(item) } label: { Label("Add to queue", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .disabled(!item.isPlayableTrack)
            Button { appModel.toggleLike(item) } label: {
                Label(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Save to Liked Songs",
                      systemImage: appModel.library.isLiked(item) ? "heart.slash" : "heart")
            }
        } else {
            Button { appModel.startRadio(from: item) } label: { Label("Start radio", systemImage: "dot.radiowaves.left.and.right") }
        }

        if item.kind == .artist, let artistID = item.browseId ?? item.channelId, !artistID.isEmpty {
            Button {
                appModel.library.toggleFollow(item)
                appModel.refreshNewReleases()
            } label: {
                let following = appModel.library.isFollowing(artistID: artistID)
                Label(following ? "Unfollow artist" : "Follow artist", systemImage: following ? "person.badge.minus" : "person.badge.plus")
            }
        }

        if item.previewURL != nil {
            Button { appModel.presentedSheet = .downloadOptions(item) } label: { Label("Download preview", systemImage: "arrow.down.circle") }
        }
        if item.kind == .track {
            Button { appModel.showLyrics(for: item) } label: { Label("View lyrics", systemImage: "text.quote") }
        }
        if item.kind == .track {
            Menu("Star rating") {
                ForEach(1...5, id: \.self) { stars in
                    Button {
                        appModel.library.setRating(stars, for: item)
                        appModel.showMessage("Rated \(stars) of 5 stars")
                    } label: {
                        Label("\(stars) star\(stars == 1 ? "" : "s")", systemImage: stars <= (appModel.library.rating(for: item) ?? 0) ? "star.fill" : "star")
                    }
                }
                if appModel.library.rating(for: item) != nil {
                    Button("Clear rating", systemImage: "xmark.circle") {
                        appModel.library.setRating(nil, for: item)
                    }
                }
            }
        }
        let manualPlaylists = appModel.library.playlists.filter { !$0.isSmart }
        if item.kind == .track, !manualPlaylists.isEmpty {
            Menu("Add to playlist") {
                ForEach(manualPlaylists) { playlist in
                    Button(playlist.name) { appModel.addToPlaylist(item, playlistID: playlist.id) }
                }
            }
        }
        if item.kind == .track, let playlistID {
            Button(role: .destructive) {
                appModel.library.remove(item, from: playlistID)
            } label: {
                Label("Remove from this playlist", systemImage: "minus.circle")
            }
        }
        Divider()
        Button {
            if let view = NSApp.keyWindow?.contentView {
                Sharing.presentSharePicker(for: item, from: view)
            } else {
                Sharing.copyLink(for: item)
            }
        } label: { Label("Share…", systemImage: "square.and.arrow.up") }
        Button { Sharing.copyLink(for: item) } label: { Label("Copy link", systemImage: "link") }
            .disabled(Sharing.shareURL(for: item) == nil)
        Button { Sharing.copyToClipboard("\(item.title) — \(item.artist)") } label: { Label("Copy title", systemImage: "doc.on.doc") }
    }
}

// MARK: - Track row

struct TrackRow: View {
    @Environment(AppModel.self) private var appModel

    let item: MediaItem
    var index: Int?
    var showsArtwork = true
    var compact = false
    var queue: [MediaItem]? = nil
    var playlistID: LocalPlaylist.ID? = nil

    private var isCurrentItem: Bool {
        appModel.playback.currentItem?.stableID == item.stableID
    }

    var body: some View {
        HStack(spacing: 12) {
            if let index {
                if isCurrentItem {
                    EqualizerBars(isPlaying: appModel.playback.isPlaying, color: Color.cadenceAccent)
                        .frame(width: 20)
                        .accessibilityLabel("Currently playing")
                } else {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.cadenceMutedInk)
                        .frame(width: 20, alignment: .trailing)
                }
            }

            if showsArtwork {
                ArtworkView(item: item, size: compact ? 38 : 48, cornerRadius: 10)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(compact ? .subheadline : .body)
                    .fontWeight(isCurrentItem ? .semibold : .regular)
                    .foregroundStyle(isCurrentItem ? Color.cadenceAccent : Color.cadenceInk)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let rating = appModel.library.rating(for: item) {
                HStack(spacing: 1) {
                    ForEach(1...5, id: \.self) { star in
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .font(.caption2)
                            .foregroundStyle(star <= rating ? .yellow : Color.cadenceMutedInk)
                    }
                }
                .accessibilityLabel("Rated \(rating) of 5 stars")
            }

            if item.isExplicit {
                Text("E")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.cadenceMutedInk)
                    .accessibilityLabel("Explicit")
            }

            if let durationText = item.durationText {
                Text(durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.cadenceMutedInk)
            }

            Menu {
                MediaItemContextMenu(item: item, onOpen: { appModel.showMedia(item) }, onPlay: { appModel.play(item, queue: queue) }, playlistID: playlistID)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.cadenceMutedInk)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Actions for \(item.title)")
        }
        .padding(.vertical, compact ? 5 : 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.isPlayableTrack {
                appModel.play(item, queue: queue)
            } else {
                appModel.showMedia(item)
            }
        }
        .contextMenu {
            MediaItemContextMenu(item: item, onOpen: { appModel.showMedia(item) }, onPlay: { appModel.play(item, queue: queue) }, playlistID: playlistID)
        }
        .draggable(item.stableID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.accessibilityLabel + (isCurrentItem ? ", currently playing" : ""))
    }
}

// MARK: - Headings, empty/loading, pills, toasts

struct SectionHeading: View {
    let title: String
    let subtitle: String?
    var actionTitle: String? = nil
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(CadenceTheme.sectionTitle)
                    .foregroundStyle(Color.cadenceInk)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color.cadenceMutedInk)
                }
            }
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.cadenceAccent)
                    .buttonStyle(.plain)
            }
        }
    }
}

struct EmptyState: View {
    let symbolName: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbolName)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.cadenceMutedInk)
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.cadenceInk)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryActionButtonStyle())
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity)
    }
}

struct LoadingState: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Loading music…")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

/// Shimmering skeleton rows/cards while catalog data loads.
struct SkeletonShelf: View {
    var count: Int = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(0..<count, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                            .fill(Color.cadenceSurfaceRaised.opacity(shimmer ? 0.55 : 0.9))
                            .frame(width: 168, height: 168)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.cadenceSurfaceRaised.opacity(0.8))
                            .frame(width: 120, height: 12)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.cadenceSurfaceRaised.opacity(0.6))
                            .frame(width: 90, height: 10)
                    }
                }
            }
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { shimmer = true }
            }
        }
        .accessibilityLabel("Loading")
    }
}

struct ServiceStatusPill: View {
    var body: some View {
        Label("YouTube Music · official web player", systemImage: "waveform")
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.cadenceMutedInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.white.opacity(0.07), in: Capsule())
            .accessibilityLabel("YouTube Music catalog with the official website player.")
    }
}

struct ToastBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.cadenceInk)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
