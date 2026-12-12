import SwiftUI

struct LyricsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem
    /// Embedded in the expanded Now Playing player (Apple Music style)
    /// instead of standing alone as a sheet/page.
    var isEmbedded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ArtworkView(item: item, size: 46, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline).foregroundStyle(Color.cadenceInk)
                    Text(item.artist).font(.caption).foregroundStyle(Color.cadenceMutedInk)
                }
                Spacer()
                Text(appModel.lyricsDocument.source.displayName)
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                Toggle("Auto-scroll", isOn: Binding(
                    get: { appModel.settings.settings.lyricsAutoScroll },
                    set: { value in appModel.settings.update { $0.lyricsAutoScroll = value } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("Auto-scroll lyrics")
                Button {
                    Sharing.copyToClipboard(Sharing.lyricsSnippet(from: appModel.lyricsDocument))
                    appModel.showMessage("Lyrics snippet copied")
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(appModel.lyricsDocument.lines.isEmpty)
                .accessibilityLabel("Copy lyrics snippet")
                Button(action: closeLyrics) {
                    Image(systemName: "xmark")
                        .font(.headline.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .help(isEmbedded ? "Hide lyrics" : "Close lyrics")
                .accessibilityLabel(isEmbedded ? "Hide lyrics" : "Close lyrics")
                .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider().overlay(Color.primary.opacity(0.08))
            content
        }
        .frame(minWidth: isEmbedded ? 0 : 420, minHeight: isEmbedded ? 0 : 520)
        .background(isEmbedded ? Color.clear : Color.cadenceCanvas)
        .navigationTitle("Lyrics")
        .task(id: item.stableID) { appModel.loadLyrics(for: item) }
    }

    private func closeLyrics() {
        if isEmbedded {
            appModel.closeLyrics()
        } else if case .lyrics = appModel.presentedSheet {
            appModel.presentedSheet = nil
        } else if case .lyrics = appModel.navigationPath.last {
            appModel.closeLyrics()
        } else {
            dismiss()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch appModel.lyricsPhase {
        case .idle, .loading:
            LoadingState()
        case .empty:
            EmptyState(symbolName: "text.quote", title: "No lyrics found", message: "LRCLIB does not have lyrics for this track yet.")
        case .failed(let message):
            EmptyState(symbolName: "wifi.exclamationmark", title: "Lyrics unavailable", message: message, actionTitle: "Try again", action: { appModel.loadLyrics(for: item) })
        case .loaded:
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(appModel.lyricsDocument.lines.enumerated()), id: \.offset) { index, line in
                            Button {
                                // Click a synced line to seek.
                                if let time = line.time,
                                   appModel.playback.currentItem?.stableID == item.stableID,
                                   appModel.playback.durationSeconds > 0 {
                                    appModel.playback.seek(to: time / appModel.playback.durationSeconds)
                                }
                            } label: {
                                Text(line.text.isEmpty ? "♪" : line.text)
                                    .font(.system(size: activeLineIndex == index ? 28 : 24, weight: .semibold, design: .rounded))
                                    .foregroundStyle(activeLineIndex == index ? Color.cadenceInk : Color.cadenceMutedInk.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .animation(.easeInOut(duration: 0.25), value: activeLineIndex)
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityAddTraits(activeLineIndex == index ? .isSelected : [])
                            .accessibilityLabel(activeLineIndex == index ? "Current lyric line: \(line.text)" : line.text)
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(28)
                }
                .onChange(of: activeLineIndex) { _, index in
                    guard appModel.settings.settings.lyricsAutoScroll, let index else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
    }

    private var activeLineIndex: Int? {
        guard appModel.playback.currentItem?.stableID == item.stableID else { return nil }
        return appModel.lyricsDocument.activeLineIndex(at: appModel.playback.elapsedSeconds)
    }
}
