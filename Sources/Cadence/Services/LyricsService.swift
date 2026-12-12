import Foundation

protocol LyricsProviding: Sendable {
    func lyrics(for item: MediaItem) async throws -> LyricsDocument
}

/// LRCLIB public API adapter; requests are attributed with a product user agent.
actor LRCLIBService: LyricsProviding {
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func lyrics(for item: MediaItem) async throws -> LyricsDocument {
        guard item.kind == .track else { throw LyricsError.notFound }
        guard var components = URLComponents(string: "https://lrclib.net/api/get") else {
            throw LyricsError.malformed
        }
        components.queryItems = [
            URLQueryItem(name: "track_name", value: item.title),
            URLQueryItem(name: "artist_name", value: item.artist)
        ]
        if let duration = item.durationSeconds {
            components.queryItems?.append(URLQueryItem(name: "duration", value: String(duration)))
        }
        guard let url = components.url else { throw LyricsError.malformed }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Cadence/1.0 (https://github.com/unknown137912-byte/Cadence)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LyricsError.malformed }
            guard http.statusCode != 404 else { throw LyricsError.notFound }
            guard (200..<300).contains(http.statusCode) else {
                throw LyricsError.network("Lyrics service returned HTTP \(http.statusCode).")
            }
            let result = try JSONDecoder().decode(LRCLIBResponse.self, from: data)
            if let synced = result.syncedLyrics, !synced.isEmpty {
                return LyricsDocument(
                    lines: LRCParser.parse(synced), plainText: result.plainLyrics ?? synced,
                    source: .lrclibSynced
                )
            }
            guard let plain = result.plainLyrics, !plain.isEmpty else { throw LyricsError.notFound }
            return LyricsDocument(
                lines: plain.components(separatedBy: .newlines)
                    .filter { !$0.isEmpty }
                    .map { LyricLine(time: nil, text: $0) },
                plainText: plain,
                source: .lrclibPlain
            )
        } catch let error as LyricsError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LyricsError.network(error.localizedDescription)
        }
    }
}

private struct LRCLIBResponse: Decodable {
    let plainLyrics: String?
    let syncedLyrics: String?
}
