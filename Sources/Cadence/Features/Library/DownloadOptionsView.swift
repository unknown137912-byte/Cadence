import SwiftUI

struct DownloadOptionsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Download preview", systemImage: "arrow.down.circle")
                .font(.title2.bold())
                .foregroundStyle(Color.cadenceInk)
            HStack(spacing: 14) {
                ArtworkView(item: item, size: 72, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline).foregroundStyle(Color.cadenceInk)
                    Text(item.subtitle).font(.subheadline).foregroundStyle(Color.cadenceMutedInk)
                }
            }
            Text("This saves the provider's public 30-second preview file for offline listening. Full-length Apple Music downloads require a subscription and are not supported by this open catalog adapter.")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Text("Saved to: \(appModel.settings.settings.downloadFolderURL.path)")
                .font(.caption.monospaced())
                .foregroundStyle(Color.cadenceMutedInk)
                .textSelection(.enabled)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Button("Download preview") {
                    appModel.download(item)
                    dismiss()
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(item.previewURL == nil)
            }
        }
        .padding(28)
        .frame(width: 520)
        .background(Color.cadenceCanvas)
    }
}
