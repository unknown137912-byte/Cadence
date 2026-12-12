import SwiftUI

struct LyricsView: View {
    @Environment(AppModel.self) private var appModel
    let item: MediaItem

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
            }
            .padding(20)
            Divider().overlay(.white.opacity(0.08))
            content
        }
        .frame(minWidth: 420, minHeight: 520)
        .background(Color.cadenceCanvas)
        .navigationTitle("Lyrics")
        .task(id: item.stableID) { appModel.loadLyrics(for: item) }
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
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                                .foregroundStyle(activeLineIndex == index ? Color.cadenceInk : Color.cadenceMutedInk.opacity(0.75))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                                .accessibilityAddTraits(activeLineIndex == index ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(28)
                }
                .onChange(of: activeLineIndex) { _, index in
                    if let index { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(index, anchor: .center) } }
                }
            }
        }
    }

    private var activeLineIndex: Int? {
        guard appModel.playback.currentItem?.stableID == item.stableID else { return nil }
        return appModel.lyricsDocument.activeLineIndex(at: appModel.playback.elapsedSeconds)
    }
}
