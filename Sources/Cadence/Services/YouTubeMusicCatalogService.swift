import CryptoKit
import Foundation

/// YouTube Music's WEB_REMIX client adapter. Public site pages and InnerTube
/// responses are parsed for discovery; authenticated requests use cookies from
/// the official, persistent WebKit sign-in session. Audio is never extracted
/// here: playback remains on music.youtube.com in WKWebView.
@MainActor
final class YouTubeMusicCatalogService: CatalogProviding {
    private struct ClientConfig {
        let apiKey: String
        let clientVersion: String
    }

    private let session: URLSession
    private let webKitSession: YouTubeMusicWebKitSession
    private let region: String
    private var configTask: Task<ClientConfig, Error>?

    init(
        session: URLSession = .shared,
        webKitSession: YouTubeMusicWebKitSession = .shared,
        region: String = "US"
    ) {
        self.session = session
        self.webKitSession = webKitSession
        self.region = region
    }

    func homeSections() async throws -> [MediaSection] {
        let json = try await request(endpoint: "browse", body: ["browseId": "FEmusic_home"])
        let sections = YouTubeMusicResponseParser.homeSections(json)
        guard !sections.isEmpty else { throw CatalogServiceError.malformedResponse }
        return sections
    }

    func search(for query: String) async throws -> CatalogSearchResults {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else { return .empty }
        let json = try await request(endpoint: "search", body: ["query": cleanQuery])
        let items = YouTubeMusicResponseParser.searchItems(json)
        return CatalogSearchResults(
            query: cleanQuery,
            tracks: items.filter { $0.kind == .track },
            albums: items.filter { $0.kind == .album },
            artists: items.filter { $0.kind == .artist },
            playlists: items.filter { $0.kind == .playlist }
        )
    }

    func browse(browseID: String) async throws -> [MediaItem] {
        let cleanID = browseID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.count <= 128,
              cleanID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw CatalogServiceError.malformedResponse
        }
        let json = try await request(endpoint: "browse", body: ["browseId": cleanID])
        return YouTubeMusicResponseParser.searchItems(json)
    }

    private func request(endpoint: String, body: [String: Any]) async throws -> Any {
        try Task.checkCancellation()
        let config = try await clientConfig()
        let origin = YouTubeMusicWebKitSession.musicOrigin
        var components = URLComponents(string: "\(origin)/youtubei/v1/\(endpoint)")
        components?.queryItems = [
            URLQueryItem(name: "key", value: config.apiKey),
            URLQueryItem(name: "prettyPrint", value: "false")
        ]
        guard let url = components?.url else { throw CatalogServiceError.unavailable }

        let context: [String: Any] = [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": config.clientVersion,
                "hl": "en",
                "gl": region,
                "browserName": "Safari",
                "browserVersion": "17.0",
                "osName": "Macintosh",
                "osVersion": "10_15_7",
                "platform": "DESKTOP"
            ],
            "user": ["lockedSafetyMode": false]
        ]
        var requestBody = body
        requestBody["context"] = context
        // Keep the encoded request compact and deterministic.
        let data = try JSONSerialization.data(withJSONObject: requestBody, options: [.sortedKeys])
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        request.setValue(YouTubeMusicWebKitSession.userAgent, forHTTPHeaderField: "User-Agent")

        if let cookie = await webKitSession.cookieHeader() {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let sapisid = await webKitSession.sapisid() {
                let timestamp = Int(Date().timeIntervalSince1970)
                let input = "\(timestamp) \(sapisid) \(origin)"
                let hash = Insecure.SHA1.hash(data: Data(input.utf8))
                    .map { String(format: "%02x", $0) }.joined()
                request.setValue("SAPISIDHASH \(timestamp)_\(hash)", forHTTPHeaderField: "Authorization")
                request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
                request.setValue(origin, forHTTPHeaderField: "X-Origin")
            }
        }

        do {
            let (responseData, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw CatalogServiceError.unavailable }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw CatalogServiceError.unavailable
                }
                throw CatalogServiceError.unavailable
            }
            return try JSONSerialization.jsonObject(with: responseData)
        } catch let error as CatalogServiceError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CatalogServiceError.unavailable
        }
    }

    private func clientConfig() async throws -> ClientConfig {
        if let configTask {
            return try await configTask.value
        }
        guard let webClientURL = URL(string: YouTubeMusicWebKitSession.musicOrigin) else {
            throw CatalogServiceError.unavailable
        }
        let task = Task { [session, webClientURL] in
            var request = URLRequest(url: webClientURL)
            request.timeoutInterval = 20
            request.httpShouldHandleCookies = false
            request.setValue(YouTubeMusicWebKitSession.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8),
                  let apiKey = Self.capture(#""INNERTUBE_API_KEY"\s*:\s*"([^"]+)""#, in: html) else {
                throw CatalogServiceError.unavailable
            }
            let version = Self.capture(#""INNERTUBE_CONTEXT_CLIENT_VERSION"\s*:\s*"([^"]+)""#, in: html)
                ?? Self.capture(#""INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)""#, in: html)
                ?? "1.20250101.01.00"
            return ClientConfig(apiKey: apiKey, clientVersion: version)
        }
        configTask = task
        do {
            return try await task.value
        } catch {
            configTask = nil
            throw error
        }
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

enum YouTubeMusicResponseParser {
    private static let rendererKeys = [
        "musicResponsiveListItemRenderer",
        "musicTwoRowItemRenderer",
        "musicMultiRowListItemRenderer"
    ]

    static func homeSections(_ response: Any) -> [MediaSection] {
        let shelves = findDictionaries(response) { dictionary in
            dictionary["musicCarouselShelfRenderer"] != nil || dictionary["musicShelfRenderer"] != nil
        }
        var sections = shelves.enumerated().compactMap { index, wrapper -> MediaSection? in
            let shelf = (wrapper["musicCarouselShelfRenderer"] as? [String: Any])
                ?? (wrapper["musicShelfRenderer"] as? [String: Any])
                ?? wrapper
            let title = text(shelf["header"]) ?? text(shelf["title"]) ?? "YouTube Music"
            let contents = shelf["contents"] ?? shelf["continuationItems"]
            let items = uniqueItems(parseItems(contents))
            guard !items.isEmpty else { return nil }
            return MediaSection(
                id: "youtube-home-\(index)",
                title: title,
                subtitle: "From your YouTube Music home",
                items: Array(items.prefix(30))
            )
        }
        if sections.isEmpty {
            let items = uniqueItems(parseItems(response))
            if !items.isEmpty {
                sections = [MediaSection(
                    id: "youtube-home-recommendations",
                    title: "Made for you",
                    subtitle: "From your YouTube Music home",
                    items: Array(items.prefix(30))
                )]
            }
        }
        return sections
    }

    static func searchItems(_ response: Any) -> [MediaItem] {
        uniqueItems(parseItems(response))
    }

    private static func parseItems(_ value: Any?) -> [MediaItem] {
        guard let value else { return [] }
        let renderers = findDictionaries(value) { dictionary in
            rendererKeys.contains { dictionary[$0] != nil }
        }
        return renderers.flatMap { wrapper in
            rendererKeys.compactMap { key in
                guard let renderer = wrapper[key] as? [String: Any] else { return nil }
                return parse(renderer, key: key)
            }
        }
    }

    private static func parse(_ renderer: [String: Any], key: String) -> MediaItem? {
        let title: String? = {
            if key == "musicResponsiveListItemRenderer" {
                let columns = renderer["flexColumns"] as? [[String: Any]] ?? []
                if let first = columns.first, let value = text(first) { return value }
            }
            return text(renderer["title"])
        }()
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }

        let videoID = firstString(renderer, keys: ["playlistItemData", "videoId"])
            ?? firstString(renderer, keys: ["watchEndpoint", "videoId"])
            ?? firstString(renderer, keys: ["videoId"])
        let browseID = firstString(renderer, keys: ["browseEndpoint", "browseId"])
        let pageType = firstString(renderer, keys: ["pageType"])
        let kind: MediaKind
        if videoID != nil {
            kind = .track
        } else if let browseID, browseID.hasPrefix("UC") || pageType?.contains("ARTIST") == true {
            kind = .artist
        } else if let browseID, browseID.hasPrefix("MPRE") || browseID.hasPrefix("OLAK") || pageType?.contains("ALBUM") == true {
            kind = .album
        } else if let browseID, browseID.hasPrefix("VL") || browseID.hasPrefix("PL") || browseID.hasPrefix("RD") || pageType?.contains("PLAYLIST") == true {
            kind = .playlist
        } else {
            return nil
        }

        let allTexts = collectText(renderer)
        let subtitle = subtitleText(renderer: renderer, key: key, title: title, values: allTexts)
        let artist = artistName(renderer: renderer, key: key, values: allTexts) ?? (kind == .artist ? title : subtitle)
        let duration = allTexts.reversed().compactMap(parseDuration).first
        let artwork = firstThumbnail(renderer).flatMap(safeArtworkURL)
        let stableID = videoID ?? browseID ?? "yt-\(stableHash(title))"
        return MediaItem(
            id: stableID,
            kind: kind,
            title: title,
            subtitle: subtitle.isEmpty ? artist : subtitle,
            artist: artist,
            durationSeconds: duration,
            artworkTone: tone(for: title),
            isExplicit: allTexts.contains { $0.localizedCaseInsensitiveContains("explicit") },
            artworkURL: artwork,
            videoId: videoID,
            browseId: browseID,
            album: albumName(renderer: renderer, values: allTexts),
            isVerified: false
        )
    }

    private static func subtitleText(renderer: [String: Any], key: String, title: String, values: [String]) -> String {
        let metadata: [String]
        if key == "musicResponsiveListItemRenderer" {
            let columns = renderer["flexColumns"] as? [[String: Any]] ?? []
            metadata = columns.dropFirst().flatMap(collectText)
        } else {
            metadata = collectText(renderer["subtitle"])
        }
        let cleaned = metadata
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != title && !isDuration($0) && !isRendererToken($0) && !$0.localizedCaseInsensitiveContains("explicit") }
        return uniqueStrings(cleaned).prefix(4).joined(separator: " · ")
    }

    private static func artistName(renderer: [String: Any], key: String, values: [String]) -> String? {
        if let artistRun = findDictionaries(renderer, where: { dictionary in
            guard let browse = dictionary["navigationEndpoint"] as? [String: Any],
                  let endpoint = browse["browseEndpoint"] as? [String: Any],
                  let id = endpoint["browseId"] as? String else { return false }
            return id.hasPrefix("UC")
        }).first, let name = text(artistRun["text"]) {
            return name
        }
        let metadata = key == "musicResponsiveListItemRenderer"
            ? ((renderer["flexColumns"] as? [[String: Any]] ?? []).dropFirst().flatMap(collectText))
            : collectText(renderer["subtitle"])
        return metadata.first { !$0.isEmpty && !isDuration($0) && !isMetadataLabel($0) && !isRendererToken($0) }
    }

    private static func albumName(renderer: [String: Any], values: [String]) -> String? {
        if let endpoint = findDictionaries(renderer, where: { dictionary in
            guard let browse = dictionary["navigationEndpoint"] as? [String: Any],
                  let value = browse["browseEndpoint"] as? [String: Any],
                  let id = value["browseId"] as? String else { return false }
            return id.hasPrefix("MPRE") || id.hasPrefix("OLAK")
        }).first {
            return text(endpoint["text"])
        }
        return nil
    }

    private static func firstThumbnail(_ renderer: [String: Any]) -> String? {
        let dictionaries = findDictionaries(renderer) { $0["thumbnails"] is [[String: Any]] }
        for dictionary in dictionaries {
            guard let thumbnails = dictionary["thumbnails"] as? [[String: Any]] else { continue }
            if let url = thumbnails.last?["url"] as? String { return url }
        }
        return nil
    }

    private static func safeArtworkURL(_ string: String) -> URL? {
        guard let components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = components.host?.lowercased(),
              host == "ytimg.com" || host.hasSuffix(".ytimg.com")
                || host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com") else { return nil }
        var secure = components
        secure.scheme = "https"
        return secure.url
    }

    private static func firstString(_ value: Any, keys: [String]) -> String? {
        func pathValue(atPath path: ArraySlice<String>, in node: Any) -> String? {
            guard let key = path.first, let dictionary = node as? [String: Any],
                  let child = dictionary[key] else { return nil }
            if path.count == 1 { return child as? String }
            return pathValue(atPath: path.dropFirst(), in: child)
        }
        func search(_ node: Any) -> String? {
            if let dictionary = node as? [String: Any] {
                if let found = pathValue(atPath: keys[...], in: dictionary), !found.isEmpty { return found }
                for key in dictionary.keys.sorted() {
                    if let child = dictionary[key], let found = search(child) { return found }
                }
            } else if let array = node as? [Any] {
                for child in array {
                    if let found = search(child) { return found }
                }
            }
            return nil
        }
        return search(value)
    }

    private static func findDictionaries(_ value: Any, where predicate: ([String: Any]) -> Bool) -> [[String: Any]] {
        var found: [[String: Any]] = []
        func visit(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if predicate(dictionary) { found.append(dictionary) }
                for key in dictionary.keys.sorted() {
                    if let child = dictionary[key] { visit(child) }
                }
            } else if let array = node as? [Any] {
                for child in array { visit(child) }
            }
        }
        visit(value)
        return found
    }

    private static func text(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String { return string }
        guard let dictionary = value as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String { return simple }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        if let flex = dictionary["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
            return text(flex["text"])
        }
        return nil
    }

    private static func collectText(_ value: Any?) -> [String] {
        guard let value else { return [] }
        var output: [String] = []
        func visit(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let string = dictionary["text"] as? String, !string.isEmpty { output.append(string) }
                if let simple = dictionary["simpleText"] as? String, !simple.isEmpty { output.append(simple) }
                for key in dictionary.keys.sorted() where key != "simpleText" {
                    // A plain-string "text" was already appended above; a
                    // structured "text" (runs) still needs to be visited.
                    if key == "text", dictionary[key] is String { continue }
                    if let child = dictionary[key] { visit(child) }
                }
            } else if let array = node as? [Any] {
                for child in array { visit(child) }
            } else if let string = node as? String, string.count < 160 {
                output.append(string)
            }
        }
        visit(value)
        return uniqueStrings(output)
    }

    private static func parseDuration(_ value: String) -> Int? {
        let pattern = #"(?<!\d)(\d{1,2}:\d{2}(?::\d{2})?)(?!\d)"#
        guard let range = value.range(of: pattern, options: .regularExpression) else { return nil }
        let parts = value[range].split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private static func isDuration(_ value: String) -> Bool { parseDuration(value) != nil }

    /// Renderer/page-type enum tokens (e.g. MUSIC_PAGE_TYPE_ARTIST) leak into
    /// text runs on some browse responses; they are not display text.
    private static func isRendererToken(_ value: String) -> Bool {
        value.hasPrefix("MUSIC_")
    }

    private static func isMetadataLabel(_ value: String) -> Bool {
        let lower = value.lowercased()
        return ["song", "video", "album", "artist", "playlist", "explicit", "single", "ep"].contains(lower)
            || lower.contains("views") || lower.contains("plays")
    }

    private static func uniqueItems(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.stableID).inserted }
    }

    private static func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func stableHash(_ value: String) -> UInt64 {
        value.unicodeScalars.reduce(UInt64(2_166_136_261)) { ($0 ^ UInt64($1.value)) &* 16_777_619 }
    }

    private static func tone(for value: String) -> ArtworkTone {
        let tones = ArtworkTone.allCases
        return tones[Int(stableHash(value) % UInt64(tones.count))]
    }
}
