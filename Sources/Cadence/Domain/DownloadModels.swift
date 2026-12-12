import Foundation

enum DownloadStatus: String, Codable, Hashable, Sendable {
    case queued
    case resolving
    case downloading
    case paused
    case converting
    case completed
    case failed
    case cancelled

    var displayName: String {
        switch self {
        case .queued: "Queued"
        case .resolving: "Resolving stream"
        case .downloading: "Downloading"
        case .paused: "Paused"
        case .converting: "Converting"
        case .completed: "Downloaded"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }

    var isActive: Bool {
        switch self {
        case .queued, .resolving, .downloading, .converting: true
        case .paused, .completed, .failed, .cancelled: false
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: true
        case .queued, .resolving, .downloading, .paused, .converting: false
        }
    }
}

struct DownloadJob: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var item: MediaItem
    var status: DownloadStatus
    /// 0...1 while downloading.
    var progress: Double
    var bytesReceived: Int64
    var totalBytes: Int64
    var fileURL: URL?
    var errorMessage: String?
    var createdAt: Date
    var updatedAt: Date
    var retryCount: Int

    init(
        id: UUID = UUID(),
        item: MediaItem,
        status: DownloadStatus = .queued,
        progress: Double = 0,
        bytesReceived: Int64 = 0,
        totalBytes: Int64 = 0,
        fileURL: URL? = nil,
        errorMessage: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        retryCount: Int = 0
    ) {
        self.id = id
        self.item = item
        self.status = status
        self.progress = progress
        self.bytesReceived = bytesReceived
        self.totalBytes = totalBytes
        self.fileURL = fileURL
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.retryCount = retryCount
    }

    var progressText: String {
        let received = ByteCountFormatter.string(fromByteCount: bytesReceived, countStyle: .file)
        guard totalBytes > 0 else { return received }
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(received) of \(total)"
    }

    mutating func transition(to newStatus: DownloadStatus, error: String? = nil) {
        status = newStatus
        updatedAt = .now
        if newStatus != .failed { errorMessage = error }
        if let error { errorMessage = error }
    }
}

enum DownloadError: LocalizedError, Equatable, Sendable {
    case noStream
    case network(String)
    case fileSystem(String)
    case cancelled
    case conversionUnavailable

    var errorDescription: String? {
        switch self {
        case .noStream: "A stream URL could not be resolved for this track."
        case .network(let message): message
        case .fileSystem(let message): message
        case .cancelled: "Download cancelled."
        case .conversionUnavailable: "FFmpeg is not installed, so conversion was skipped."
        }
    }
}

enum ConversionFormat: String, CaseIterable, Codable, Hashable, Sendable {
    case mp3
    case m4a
    case opus

    var fileExtension: String { rawValue }

    var displayName: String { rawValue.uppercased() }
}
