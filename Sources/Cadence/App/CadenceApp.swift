import AppKit
import SwiftUI

@main
struct CadenceApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup("Cadence", id: "main") {
            CadenceRootView()
                .environment(appModel)
        }
        .defaultSize(width: 1_280, height: 820)
        .commands {
            CommandMenu("Navigate") {
                Button("Home") { appModel.selectedSection = .home }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("Search") { appModel.selectedSection = .search }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("Library") { appModel.selectedSection = .library }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Downloads") { appModel.selectedSection = .downloads }
                    .keyboardShortcut("3", modifiers: [.command])
                Button("Settings") { appModel.selectedSection = .settings }
                    .keyboardShortcut(",", modifiers: [.command])
                Button("Lyrics") {
                    if let item = appModel.playback.currentItem { appModel.showLyrics(for: item) }
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(appModel.playback.currentItem == nil)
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
            }
        }

        MenuBarExtra("Cadence", systemImage: "waveform") {
            MenuBarControlsView()
                .environment(appModel)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarControlsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let item = appModel.playback.currentItem {
            Text(item.title)
            Text(item.artist)
            Divider()
            Button(appModel.playback.isPlaying ? "Pause" : "Play") {
                appModel.playback.togglePlayback()
                appModel.persistPlaybackState()
            }
            Button("Previous") { appModel.playback.skipPrevious() }
                .disabled(!appModel.playback.hasPrevious)
            Button("Next") { appModel.playback.skipNext() }
                .disabled(!appModel.playback.hasNext)
            Divider()
        } else {
            Text("Nothing is playing")
            Divider()
        }
        Button("Open Cadence") { openWindow(id: "main") }
        Button("Search") {
            appModel.selectedSection = .search
            openWindow(id: "main")
        }
        Button("Quit Cadence") { NSApplication.shared.terminate(nil) }
    }
}
