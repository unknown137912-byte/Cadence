import AppKit
import SwiftUI

@main
@MainActor
struct CadenceApp: App {
    @State private var appModel: AppModel

    init() {
        let model = AppModel()
        _appModel = State(initialValue: model)
        CadenceIntentBridge.shared.appModel = model
    }

    var body: some Scene {
        WindowGroup("Cadence", id: "main") {
            CadenceRootView()
                .environment(appModel)
        }
        .defaultSize(width: 1_280, height: 820)
        .commands {
            CommandMenu("Navigate") {
                Button("Home") { appModel.selectSection(.home) }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("Search") { appModel.selectSection(.search) }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Library") { appModel.selectSection(.library) }
                    .keyboardShortcut("3", modifiers: [.command])
                Button("Downloads") { appModel.selectSection(.downloads) }
                    .keyboardShortcut("4", modifiers: [.command])
                Button("Settings") { appModel.selectSection(.settings) }
                    .keyboardShortcut("5", modifiers: [.command])
                Divider()
                Button("Search") { appModel.selectSection(.search) }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("Lyrics") {
                    if let item = appModel.playback.currentItem { appModel.showLyrics(for: item) }
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(appModel.playback.currentItem == nil)
                Button("Show Now Playing") { appModel.presentedSheet = .nowPlaying }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(appModel.playback.currentItem == nil)
                Button("Show Queue") { appModel.presentedSheet = .queue }
                    .keyboardShortcut("q", modifiers: [.command, .shift])
            }

            CommandMenu("Playback") {
                Button(appModel.playback.isPlaying ? "Pause" : "Play") {
                    appModel.playback.togglePlayback()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(appModel.playback.currentItem == nil)

                Button("Next") {
                    appModel.playback.skipNext()
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(!appModel.playback.hasNext)

                Button("Previous") {
                    appModel.playback.skipPrevious()
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(!appModel.playback.hasPrevious)

                if let current = appModel.playback.currentItem {
                    Button(appModel.library.isLiked(current) ? "Remove from Liked Songs" : "Love Current Track") {
                        appModel.toggleLike(current)
                    }
                    .keyboardShortcut("l", modifiers: [.command])
                    Button("Start Radio from Current Track") {
                        appModel.startRadio(from: current)
                    }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                }
            }
        }

        WindowGroup("Now Playing", id: "nowPlaying") {
            NowPlayingView()
                .environment(appModel)
        }
        .defaultSize(width: 1_000, height: 860)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra("Cadence", systemImage: "waveform") {
            MenuBarControlsView()
                .environment(appModel)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarControlsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let item = appModel.playback.currentItem {
                HStack(spacing: 12) {
                    ArtworkView(item: item, size: 54, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.cadenceInk)
                            .lineLimit(2)
                        Text(item.artist)
                            .font(.caption)
                            .foregroundStyle(Color.cadenceMutedInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { appModel.toggleLike(item) } label: {
                        Image(systemName: appModel.library.isLiked(item) ? "heart.fill" : "heart")
                            .foregroundStyle(appModel.library.isLiked(item) ? Color.cadenceAccentWarm : Color.cadenceInk)
                    }
                    .buttonStyle(.plain)
                    .help(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Love this track")
                    .accessibilityLabel(appModel.library.isLiked(item) ? "Remove from Liked Songs" : "Love current track")
                }

                HStack(spacing: 10) {
                    Button { appModel.playback.skipPrevious() } label: { Image(systemName: "backward.fill") }
                        .disabled(!appModel.playback.hasPrevious)
                        .accessibilityLabel("Previous track")
                    Button { appModel.playback.togglePlayback() } label: {
                        Image(systemName: appModel.playback.isPlaying ? "pause.fill" : "play.fill")
                    }
                    .accessibilityLabel(appModel.playback.isPlaying ? "Pause" : "Play")
                    Button { appModel.playback.skipNext() } label: { Image(systemName: "forward.fill") }
                        .disabled(!appModel.playback.hasNext)
                        .accessibilityLabel("Next track")
                    Spacer()
                    Button("Now Playing") { openWindow(id: "nowPlaying") }
                }

                ProgressView(value: appModel.playback.progress)
                    .tint(Color(appModel: appModel))
                    .accessibilityLabel("Playback progress")

                Menu("Up Next") {
                    ForEach(Array(appModel.playback.queue.dropFirst((appModel.playback.currentIndex ?? -1) + 1).prefix(10))) { track in
                        Button(track.title) { appModel.play(track, queue: appModel.playback.queue) }
                    }
                    if appModel.playback.queue.count > 1 {
                        Divider()
                        Button("Open full queue…") {
                            appModel.presentedSheet = .queue
                            openWindow(id: "main")
                        }
                    }
                }
            } else {
                ContentUnavailableView("Nothing is playing", systemImage: "music.note")
                    .frame(minWidth: 250, minHeight: 130)
            }

            Divider()
            HStack {
                Button("Open Cadence") { openWindow(id: "main") }
                Spacer()
                Button("Search") {
                    appModel.selectSection(.search)
                    openWindow(id: "main")
                }
            }
        }
        .padding(18)
        .frame(width: 350)
        .background(Color.cadenceCanvas)
    }
}

private extension Color {
    init(appModel: AppModel) {
        self.init(palette: appModel.effectivePalette.accent)
    }
}
