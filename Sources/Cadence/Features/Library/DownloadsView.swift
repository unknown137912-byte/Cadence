import SwiftUI

struct DownloadsView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloads")
                        .font(CadenceTheme.pageTitle)
                        .foregroundStyle(Color.cadenceInk)
                    Text("Offline-ready previews saved on this Mac.")
                        .foregroundStyle(Color.cadenceMutedInk)
                }

                storageCard

                if let message = appModel.downloads.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }

                if appModel.library.downloadJobs.isEmpty {
                    EmptyState(
                        symbolName: "arrow.down.to.line.compact",
                        title: "No downloads yet",
                        message: "Choose Download preview from a track's actions. Full-length subscription downloads are not supported by this catalog adapter."
                    )
                    .padding(.top, 22)
                } else {
                    SurfaceCard {
                        VStack(spacing: 0) {
                            ForEach(appModel.library.downloadJobs) { job in
                                DownloadRow(job: job)
                                if job.id != appModel.library.downloadJobs.last?.id {
                                    Divider().overlay(Color.primary.opacity(0.08))
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Downloads")
    }

    private var storageCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Storage", systemImage: "externaldrive")
                    .font(.headline)
                    .foregroundStyle(Color.cadenceInk)
                HStack {
                    Text("Used by completed downloads")
                        .foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: appModel.downloadStorageBytes, countStyle: .file))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.cadenceMutedInk)
                }
                HStack {
                    Text("Smart downloads (auto-download Loved previews)")
                        .foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Toggle("Smart downloads", isOn: Binding(
                        get: { appModel.settings.settings.smartDownloads },
                        set: { value in
                            appModel.settings.update { $0.smartDownloads = value }
                            if value { appModel.refreshSmartDownloads() }
                        }
                    ))
                    .labelsHidden()
                    .tint(Color.cadenceAccent)
                    .accessibilityLabel("Smart downloads")
                }
                HStack {
                    Text("Storage cap")
                        .foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Stepper("\(appModel.settings.settings.downloadStorageCapMB) MB", value: Binding(
                        get: { appModel.settings.settings.downloadStorageCapMB },
                        set: { value in
                            appModel.settings.update { $0.downloadStorageCapMB = value }
                            appModel.refreshSmartDownloads()
                        }
                    ), in: 50...5000, step: 50)
                }
                Text("Smart downloads are best-effort: Loved tracks with a preview URL are queued when storage is under the cap. Cadence never downloads subscription audio.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
            }
        }
    }
}

private struct DownloadRow: View {
    @Environment(AppModel.self) private var appModel
    let job: DownloadJob

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(item: job.item, size: 48, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.cadenceInk)
                    .lineLimit(1)
                HStack(spacing: 7) {
                    Text(job.status.displayName)
                    if job.status == .downloading || job.status == .queued {
                        Text("· \(job.progressText)")
                    }
                }
                .font(.caption)
                .foregroundStyle(job.status == .failed ? .orange : Color.cadenceMutedInk)
                if job.status == .downloading || job.status == .converting {
                    if job.totalBytes > 0 && job.status == .downloading {
                        ProgressView(value: job.progress).tint(Color.cadenceAccent)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let error = job.errorMessage {
                    Text(error).font(.caption2).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actions: some View {
        switch job.status {
        case .queued, .resolving, .downloading, .converting:
            Button { appModel.downloads.cancel(job.id) } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Color.cadenceMutedInk)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel download for \(job.item.title)")
        case .paused:
            Button { appModel.downloads.resume(job.id) } label: {
                Image(systemName: "play.circle.fill").foregroundStyle(Color.cadenceAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Resume download for \(job.item.title)")
        case .failed, .cancelled:
            Button { appModel.downloads.retry(job.id) } label: {
                Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(Color.cadenceAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retry download for \(job.item.title)")
        case .completed:
            Menu {
                if job.item.localFileURL != nil {
                    Button { appModel.play(job.item, queue: [job.item]) } label: {
                        Label("Play offline", systemImage: "play.fill")
                    }
                }
                Button { appModel.downloads.reveal(job) } label: { Label("Show in Finder", systemImage: "folder") }
                Button(role: .destructive) { appModel.downloads.remove(job.id) } label: { Label("Remove download", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Color.cadenceMutedInk)
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Actions for downloaded \(job.item.title)")
        }
    }
}
