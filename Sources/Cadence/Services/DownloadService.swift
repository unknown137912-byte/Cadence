import AppKit
import Foundation
import Observation

/// Downloads provider-supplied public preview files to the user's Cadence
/// folder. Full catalog downloads are not offered: Apple Music DRM/terms do
/// not permit treating a preview endpoint as an offline subscription cache.
@MainActor
@Observable
final class DownloadService {
    private(set) var activeJobIDs: Set<UUID> = []
    private(set) var errorMessage: String?
    var onDownloadCompleted: ((MediaItem) -> Void)?

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let session: URLSession

    init(library: LibraryStore, settings: SettingsStore, session: URLSession = .shared) {
        self.library = library
        self.settings = settings
        self.session = session
    }

    @discardableResult
    func enqueue(_ item: MediaItem) -> DownloadJob? {
        guard item.kind == .track, item.previewURL != nil else {
            errorMessage = "This track does not have an offline-eligible preview file."
            return nil
        }
        if let existing = library.downloadJobs.first(where: { $0.item.stableID == item.stableID && $0.status != .failed && $0.status != .cancelled }) {
            errorMessage = existing.status == .completed
                ? "This preview is already downloaded."
                : "This preview is already in the download queue."
            return nil
        }
        let job = DownloadJob(item: item)
        library.saveDownloadJob(job)
        errorMessage = nil
        pumpQueue()
        return job
    }

    func retry(_ id: UUID) {
        guard var job = library.downloadJobs.first(where: { $0.id == id }) else { return }
        guard job.status == .failed || job.status == .cancelled else { return }
        job.status = .queued
        job.progress = 0
        job.bytesReceived = 0
        job.totalBytes = 0
        job.errorMessage = nil
        job.retryCount += 1
        job.updatedAt = .now
        library.saveDownloadJob(job)
        errorMessage = nil
        pumpQueue()
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        activeJobIDs.remove(id)
        guard var job = library.downloadJobs.first(where: { $0.id == id }) else { return }
        job.transition(to: .cancelled)
        library.saveDownloadJob(job)
        pumpQueue()
    }

    func remove(_ id: UUID, deleteFile: Bool = true) {
        tasks[id]?.cancel()
        tasks[id] = nil
        activeJobIDs.remove(id)
        if deleteFile, let job = library.downloadJobs.first(where: { $0.id == id }),
           let fileURL = job.fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        library.deleteDownloadJob(id: id)
        pumpQueue()
    }

    func reveal(_ job: DownloadJob) {
        guard let fileURL = job.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func pause(_ id: UUID) {
        guard let task = tasks[id] else { return }
        task.cancel()
        tasks[id] = nil
        activeJobIDs.remove(id)
        guard var job = library.downloadJobs.first(where: { $0.id == id }) else { return }
        job.transition(to: .paused)
        library.saveDownloadJob(job)
    }

    func resume(_ id: UUID) {
        guard var job = library.downloadJobs.first(where: { $0.id == id }), job.status == .paused else { return }
        job.status = .queued
        library.saveDownloadJob(job)
        pumpQueue()
    }

    private func pumpQueue() {
        let capacity = max(1, min(settings.settings.maxConcurrentDownloads, 4))
        while activeJobIDs.count < capacity,
              let next = library.downloadJobs.first(where: { $0.status == .queued }) {
            start(next)
        }
    }

    private func start(_ initialJob: DownloadJob) {
        guard let sourceURL = initialJob.item.previewURL else { return }
        activeJobIDs.insert(initialJob.id)
        var job = initialJob
        job.transition(to: .downloading)
        library.saveDownloadJob(job)

        tasks[job.id] = Task { [weak self] in
            guard let self else { return }
            var downloadedSourceURL: URL?
            var convertedOutputURL: URL?
            do {
                var request = URLRequest(url: sourceURL)
                request.timeoutInterval = 45
                request.setValue("Cadence/1.0", forHTTPHeaderField: "User-Agent")
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    throw DownloadError.network("The preview server did not return a downloadable file.")
                }
                let expected = response.expectedContentLength
                var data = Data()
                if expected > 0 { data.reserveCapacity(Int(min(expected, 100_000_000))) }
                var lastPublished = 0
                for try await byte in bytes {
                    try Task.checkCancellation()
                    data.append(byte)
                    if data.count - lastPublished >= 64 * 1024 {
                        lastPublished = data.count
                        self.updateProgress(id: initialJob.id, received: Int64(data.count), total: expected)
                    }
                }
                guard !data.isEmpty else { throw DownloadError.network("The preview file was empty.") }
                let destination = try self.destinationURL(for: initialJob, sourceURL: sourceURL)
                try data.write(to: destination, options: .atomic)
                downloadedSourceURL = destination
                var finalURL = destination
                if self.settings.settings.conversionEnabled {
                    var converting = self.library.downloadJobs.first(where: { $0.id == initialJob.id }) ?? initialJob
                    converting.transition(to: .converting)
                    self.library.saveDownloadJob(converting)
                    finalURL = try await AudioConverter.convert(
                        source: destination,
                        format: self.settings.settings.conversionFormat
                    )
                    if finalURL != destination {
                        convertedOutputURL = finalURL
                        try? FileManager.default.removeItem(at: destination)
                    }
                }
                try Task.checkCancellation()
                var completed = self.library.downloadJobs.first(where: { $0.id == initialJob.id }) ?? initialJob
                completed.transition(to: .completed)
                completed.progress = 1
                completed.bytesReceived = Int64(data.count)
                completed.totalBytes = expected > 0 ? expected : Int64(data.count)
                completed.fileURL = finalURL
                completed.item = completed.item.withLocalFile(finalURL)
                self.library.saveDownloadJob(completed)
                self.errorMessage = nil
                self.onDownloadCompleted?(completed.item)
                self.finish(initialJob.id)
            } catch is CancellationError {
                if let downloadedSourceURL { try? FileManager.default.removeItem(at: downloadedSourceURL) }
                if let convertedOutputURL { try? FileManager.default.removeItem(at: convertedOutputURL) }
                if var cancelled = self.library.downloadJobs.first(where: { $0.id == initialJob.id }), cancelled.status.isActive {
                    cancelled.transition(to: .cancelled)
                    self.library.saveDownloadJob(cancelled)
                }
                self.finish(initialJob.id)
            } catch {
                if let downloadedSourceURL { try? FileManager.default.removeItem(at: downloadedSourceURL) }
                if let convertedOutputURL { try? FileManager.default.removeItem(at: convertedOutputURL) }
                if var failed = self.library.downloadJobs.first(where: { $0.id == initialJob.id }) {
                    failed.transition(to: .failed, error: error.localizedDescription)
                    self.library.saveDownloadJob(failed)
                }
                self.errorMessage = error.localizedDescription
                self.finish(initialJob.id)
            }
        }
    }

    private func updateProgress(id: UUID, received: Int64, total: Int64) {
        guard var job = library.downloadJobs.first(where: { $0.id == id }) else { return }
        job.bytesReceived = received
        job.totalBytes = max(total, 0)
        job.progress = total > 0 ? min(Double(received) / Double(total), 0.99) : 0
        job.updatedAt = .now
        library.saveDownloadJob(job)
    }

    private func finish(_ id: UUID) {
        tasks[id] = nil
        activeJobIDs.remove(id)
        pumpQueue()
    }

    private func destinationURL(for job: DownloadJob, sourceURL: URL) throws -> URL {
        let folder = settings.settings.downloadFolderURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = job.item.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = ["m4a", "mp3", "aac", "mp4"].contains(sourceURL.pathExtension.lowercased())
            ? sourceURL.pathExtension.lowercased() : "m4a"
        return folder.appendingPathComponent("\(name)-\(job.item.stableID.suffix(8)).\(ext)")
    }
}
