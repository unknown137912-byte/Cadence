import SwiftUI

// MARK: - Mini player (floating glass bar)

struct MiniPlayerView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.cadencePalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if let item = appModel.playback.currentItem {
            VStack(spacing: 0) {
                // Integrated progress.
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 3)
                        Rectangle()
                            .fill(Color(palette: palette.accent))
                            .frame(width: geometry.size.width * appModel.playback.progress, height: 3)
                    }
                }
                .frame(height: 3)

                HStack(spacing: 14) {
                    Button {
                        appModel.showNowPlaying()
                    } label: {
                        HStack(spacing: 11) {
                            ArtworkView(item: item, size: 46, cornerRadius: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.cadenceInk)
                                    .lineLimit(1)
                                Text(item.artist)
                                    .font(.caption)
                                    .foregroundStyle(Color.cadenceMutedInk)
                                    .lineLimit(1)
                            }
                        }
                        .frame(minWidth: 205, maxWidth: 330, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Expand Now Playing for \(item.title)")

                    if appModel.playback.isPlaying {
                        EqualizerBars(isPlaying: true, color: Color(palette: palette.accent))
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button { appModel.playback.skipPrevious() } label: { Image(systemName: "backward.fill") }
                            .buttonStyle(CircularControlStyle())
                            .disabled(!appModel.playback.hasPrevious && appModel.playback.elapsedSeconds <= 3)
                            .accessibilityLabel("Previous track")

                        Button { appModel.playback.togglePlayback() } label: {
                            Image(systemName: appModel.playback.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(CircularControlStyle(prominent: true))
                        .accessibilityLabel(appModel.playback.isPlaying ? "Pause" : "Play")

                        Button { appModel.playback.skipNext() } label: { Image(systemName: "forward.fill") }
                            .buttonStyle(CircularControlStyle())
                            .disabled(!appModel.playback.hasNext)
                            .accessibilityLabel("Next track")
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill")
                            .font(.caption)
                            .foregroundStyle(Color.cadenceMutedInk)
                        Slider(value: Binding(
                            get: { appModel.playback.volume },
                            set: { appModel.playback.volume = $0 }
                        ), in: 0...1)
                        .frame(width: 100)
                        .accessibilityLabel("Volume")
                    }

                    Button { appModel.presentedSheet = .queue } label: {
                        Label("Queue", systemImage: "text.line.first.and.arrowtriangle.forward")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Color.cadenceInk)
                            .frame(width: 36, height: 36)
                            .background(Color.primary.opacity(0.09), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open queue")

                    Button {
                        if let current = appModel.playback.currentItem { appModel.showLyrics(for: current) }
                    } label: {
                        Label("Lyrics", systemImage: "text.quote")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Color.cadenceInk)
                            .frame(width: 36, height: 36)
                            .background(Color.primary.opacity(0.09), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open lyrics")

                    Button {
                        appModel.showNowPlaying()
                    } label: {
                        Label("Expand", systemImage: "chevron.up")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Color.cadenceInk)
                            .frame(width: 36, height: 36)
                            .background(Color.primary.opacity(0.09), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Expand Now Playing")
                    .accessibilityLabel("Expand Now Playing in this window")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
            }
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(reduceTransparency ? Color.cadenceSurface : Color.clear)
                if !reduceTransparency {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(palette: palette.dominant).opacity(0.18), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color(palette: palette.accent).opacity(0.25), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            .frame(maxWidth: 1_160)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 14)
            .onDrop(of: [.plainText], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadDataRepresentation(forTypeIdentifier: "public.plain-text") { data, _ in
                        guard let string = String(data: data ?? Data(), encoding: .utf8),
                              let item = appModel.knownItem(stableID: string) else { return }
                        Task { @MainActor in appModel.playNext(item) }
                    }
                }
                return true
            }
            .accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Now Playing (full-window gradient, one set of controls)

struct NowPlayingView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var palette: AlbumPalette { appModel.effectivePalette }
    private var reduceMotion: Bool { systemReduceMotion || appModel.settings.settings.reduceMotion }
    private var item: MediaItem? { appModel.playback.currentItem }

    var body: some View {
        ZStack {
            // Opaque backing: this view now expands inline inside the main
            // window, so the semi-transparent gradient below must not let
            // the page behind it bleed through.
            Color.cadenceCanvas.ignoresSafeArea()
            // Animated gradient from artwork palette.
            LinearGradient(
                colors: [
                    Color(palette: palette.dominant).opacity(0.55),
                    Color(palette: palette.muted).opacity(0.35),
                    Color.cadenceCanvas
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .animation(CadenceMotion.paletteAnimation(reduceMotion: reduceMotion), value: palette)

            if let item {
                ScrollView {
                    VStack(spacing: 22) {
                        HStack {
                            Button { appModel.hideNowPlaying() } label: {
                                Image(systemName: "chevron.down")
                                    .font(.headline.weight(.semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color.primary.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Collapse to mini-player")
                            .accessibilityLabel("Collapse Now Playing to mini-player")
                            Text("NOW PLAYING")
                                .font(.caption.weight(.bold))
                                .tracking(1.2)
                                .foregroundStyle(Color.cadenceMutedInk)
                            Spacer()
                            Button { appModel.hideNowPlaying() } label: {
                                Image(systemName: "xmark")
                                    .font(.headline)
                                    .frame(width: 34, height: 34)
                                    .background(Color.primary.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Close Now Playing")
                            .accessibilityLabel("Close Now Playing")
                        }

                        // The live music.youtube.com page is hosted once in the
                        // hidden root player; this view never shows the web page
                        // in a cropped frame. One set of Cadence controls only.
                        if appModel.isLyricsInNowPlayingVisible {
                            LyricsView(item: appModel.lyricsItem ?? item, isEmbedded: true)
                                .frame(maxWidth: 680)
                                .frame(height: 340)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        } else {
                            ArtworkView(item: item, size: 300, cornerRadius: 24)
                                .shadow(color: .black.opacity(0.30), radius: 30, y: 18)
                                .scaleEffect(appModel.playback.isPlaying && !reduceMotion ? 1.02 : 1.0)
                                .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: appModel.playback.isPlaying)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }

                        if appModel.playback.isWebsitePlayback {
                            Label("Playing via the official YouTube Music player", systemImage: "play.rectangle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.cadenceMutedInk)
                        }
                        if let radioLabel = appModel.radioLabel {
                            Label(radioLabel, systemImage: "dot.radiowaves.left.and.right")
                                .font(.caption)
                                .foregroundStyle(Color.cadenceMutedInk)
                                .frame(maxWidth: 580, alignment: .leading)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 10) {
                                Text(item.title)
                                    .font(.title.bold())
                                    .foregroundStyle(Color.cadenceInk)
                                    .lineLimit(2)
                                Button { appModel.toggleLike(item) } label: {
                                    Image(systemName: appModel.library.isLiked(item) ? "heart.fill" : "heart")
                                        .foregroundStyle(appModel.library.isLiked(item) ? Color.cadenceAccentWarm : Color.cadenceInk)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Love this song")
                            }
                            Text(item.subtitle)
                                .font(.title3)
                                .foregroundStyle(Color.cadenceMutedInk)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: 580, alignment: .leading)

                        VStack(spacing: 8) {
                            Slider(value: Binding(
                                get: { appModel.playback.progress },
                                set: { appModel.playback.seek(to: $0) }
                            ), in: 0...1)
                            .tint(Color(palette: palette.accent))
                            .accessibilityLabel("Playback position")

                            HStack {
                                Text(appModel.playback.elapsedText)
                                Spacer()
                                Text("-\(appModel.playback.remainingText)")
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.cadenceMutedInk)
                        }
                        .frame(maxWidth: 580)

                        HStack(spacing: 20) {
                            Button { appModel.playback.isShuffled.toggle() } label: { Image(systemName: "shuffle") }
                                .buttonStyle(CircularControlStyle())
                                .tint(appModel.playback.isShuffled ? Color(palette: palette.accent) : Color.cadenceInk)
                                .accessibilityLabel("Shuffle \(appModel.playback.isShuffled ? "on" : "off")")

                            Button { appModel.playback.skipPrevious() } label: { Image(systemName: "backward.fill") }
                                .buttonStyle(CircularControlStyle())
                                .disabled(!appModel.playback.hasPrevious && appModel.playback.elapsedSeconds <= 3)
                                .accessibilityLabel("Previous track")

                            Button { appModel.playback.togglePlayback() } label: {
                                Image(systemName: appModel.playback.isPlaying ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(CircularControlStyle(prominent: true))
                            .accessibilityLabel(appModel.playback.isPlaying ? "Pause" : "Play")

                            Button { appModel.playback.skipNext() } label: { Image(systemName: "forward.fill") }
                                .buttonStyle(CircularControlStyle())
                                .disabled(!appModel.playback.hasNext)
                                .accessibilityLabel("Next track")

                            Button { appModel.playback.cycleRepeatMode() } label: {
                                Image(systemName: appModel.playback.repeatMode.symbolName)
                            }
                            .buttonStyle(CircularControlStyle())
                            .tint(appModel.playback.repeatMode == .off ? Color.cadenceInk : Color(palette: palette.accent))
                            .accessibilityLabel(appModel.playback.repeatMode.accessibilityLabel)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "speaker.fill")
                                .font(.caption)
                                .foregroundStyle(Color.cadenceMutedInk)
                            Slider(value: Binding(
                                get: { appModel.playback.volume },
                                set: { appModel.playback.volume = $0 }
                            ), in: 0...1)
                            .frame(width: 140)
                            .accessibilityLabel("Volume")
                        }

                        HStack(spacing: 10) {
                            Button { appModel.toggleLyrics(for: item) } label: {
                                Label(appModel.isLyricsInNowPlayingVisible ? "Hide lyrics" : "Lyrics", systemImage: "text.quote")
                            }
                            .buttonStyle(.bordered)
                            .tint(appModel.isLyricsInNowPlayingVisible ? Color(palette: palette.accent) : Color.cadenceInk)
                            .accessibilityLabel(appModel.isLyricsInNowPlayingVisible ? "Hide lyrics" : "Show lyrics")
                            Button { appModel.presentedSheet = .queue } label: { Label("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                                .buttonStyle(.bordered)
                            Menu {
                                ForEach(SleepTimerOption.allCases, id: \.self) { option in
                                    Button(option.displayName) { appModel.setSleepTimer(option) }
                                }
                            } label: {
                                Label(appModel.playback.sleepTimerText.map { "Sleep · \($0)" } ?? "Sleep timer", systemImage: "moon.zzz")
                            }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("Sleep timer")
                            if item.previewURL != nil {
                                Button { appModel.presentedSheet = .downloadOptions(item) } label: {
                                    Label("Download preview", systemImage: "arrow.down.circle")
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        SurfaceCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(
                                    appModel.playback.playbackError == nil
                                        ? (appModel.playback.isWebsitePlayback ? "YouTube Music playback" : "Local or preview playback")
                                        : "Playback issue",
                                    systemImage: appModel.playback.playbackError == nil ? "waveform" : "exclamationmark.triangle"
                                )
                                .font(.headline)
                                .foregroundStyle(appModel.playback.playbackError == nil ? Color(palette: palette.accent) : .orange)
                                Text(appModel.playback.playbackError ?? (appModel.playback.isWebsitePlayback
                                    ? "Full playback is provided by music.youtube.com in the shared WebKit session, subject to your account, region, and YouTube's playback requirements."
                                    : "This track is playing as a short catalog preview or local audio file."))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.cadenceMutedInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: 580)
                    }
                    .frame(maxWidth: 680)
                    .padding(30)
                }
            } else if appModel.isLyricsInNowPlayingVisible, let lyricsItem = appModel.lyricsItem {
                ScrollView {
                    LyricsView(item: lyricsItem, isEmbedded: true)
                        .frame(maxWidth: 680)
                        .frame(height: 420)
                        .padding(30)
                }
            } else {
                EmptyState(symbolName: "music.note", title: "Nothing is playing", message: "Choose a track from Home or Search to begin.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: appModel.isLyricsInNowPlayingVisible)
    }
}

// MARK: - Queue sheet

struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel

    var body: some View {
        NavigationStack {
            Group {
                if appModel.playback.queue.isEmpty {
                    EmptyState(symbolName: "text.line.first.and.arrowtriangle.forward", title: "Your queue is empty", message: "Add a track from any menu or play something from Home.")
                } else {
                    List {
                        Section("Up Next") {
                            ForEach(Array(appModel.playback.queue.enumerated()), id: \.offset) { index, item in
                                HStack(spacing: 8) {
                                    if appModel.playback.currentIndex == index {
                                        EqualizerBars(isPlaying: appModel.playback.isPlaying)
                                    }
                                    TrackRow(item: item, index: index, compact: true, queue: appModel.playback.queue)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        appModel.playback.removeFromQueue(at: IndexSet(integer: index))
                                    } label: { Label("Remove", systemImage: "trash") }
                                }
                            }
                            .onDelete(perform: appModel.playback.removeFromQueue)
                            .onMove(perform: appModel.playback.moveQueueItems)
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color.cadenceCanvas)
            .navigationTitle("Queue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .automatic) {
                    if !appModel.playback.queue.isEmpty {
                        Button("Clear") { appModel.playback.clearQueue() }
                    }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 520)
    }
}
