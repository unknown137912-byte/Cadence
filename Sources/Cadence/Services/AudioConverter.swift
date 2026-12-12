import AVFoundation
import Foundation

/// Converts already-downloaded public audio files. M4A uses Apple's media
/// framework; MP3/Opus are optional and require a local FFmpeg installation.
enum AudioConverter {
    static func convert(source: URL, format: ConversionFormat) async throws -> URL {
        let destination = source.deletingPathExtension().appendingPathExtension(format.fileExtension)
        guard source.pathExtension.lowercased() != format.fileExtension else { return source }
        try? FileManager.default.removeItem(at: destination)

        if format == .m4a {
            guard let exporter = AVAssetExportSession(
                asset: AVURLAsset(url: source),
                presetName: AVAssetExportPresetAppleM4A
            ) else { throw DownloadError.conversionUnavailable }
            exporter.outputURL = destination
            exporter.outputFileType = .m4a
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    exporter.exportAsynchronously {
                        switch exporter.status {
                        case .completed:
                            continuation.resume()
                        case .cancelled:
                            continuation.resume(throwing: DownloadError.cancelled)
                        case .failed:
                            continuation.resume(throwing: DownloadError.network(
                                exporter.error?.localizedDescription ?? "Audio conversion failed."
                            ))
                        default:
                            continuation.resume(throwing: DownloadError.network("Audio conversion did not finish."))
                        }
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            return destination
        }

        guard let ffmpeg = ffmpegURL else { throw DownloadError.conversionUnavailable }
        let codec = format == .mp3 ? "libmp3lame" : "libopus"
        do {
            try await Task.detached(priority: .utility) {
                let process = Process()
                process.executableURL = ffmpeg
                process.arguments = ["-nostdin", "-y", "-i", source.path, "-vn", "-codec:a", codec, destination.path]
                let errors = Pipe()
                process.standardError = errors
                try process.run()
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let detail = message.flatMap { $0.isEmpty ? nil : String($0.suffix(500)) } ?? "FFmpeg conversion failed."
                    throw DownloadError.network(detail)
                }
            }.value
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    private static var ffmpegURL: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
