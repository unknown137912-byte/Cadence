import Foundation

/// Live catalog backed by Apple's public iTunes Search API. The service
/// returns licensed 30-second song previews where Apple supplies them; full
/// Apple Music catalog access requires a developer token/subscription and is
/// intentionally not misrepresented as available without those credentials.
actor LiveCatalogService: CatalogProviding {
    private let session: URLSession
    private let country: String

    init(country: String = "US", session: URLSession = .shared) {
        self.country = country
        self.session = session
    }

    func homeSections() async throws -> [MediaSection] {
        async let popular = searchSongs("top songs")
        async let indie = searchSongs("indie alternative")
        async let electronic = searchSongs("electronic new music")
        let popularTracks = try await popular
        let indieTracks = try await indie
        let electronicTracks = try await electronic
        let results = [popularTracks, indieTracks, electronicTracks]
        let titles = ["Popular right now", "Indie discoveries", "Electronic focus"]
        let subtitles = ["Live from the iTunes catalog", "Find your next favorite", "A little momentum"]
        let sections = results.enumerated().map { index, tracks in
            MediaSection(
                id: "live-\(index)", title: titles[index], subtitle: subtitles[index],
                items: Array(tracks.prefix(12))
            )
        }.filter { !$0.items.isEmpty }
        guard !sections.isEmpty else { throw CatalogServiceError.unavailable }
        return sections
    }

    func search(for query: String) async throws -> CatalogSearchResults {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return .empty }
        async let songs = searchEntity(term: term, entity: "song", limit: 25)
        async let albums = searchEntity(term: term, entity: "album", limit: 12)
        async let artists = searchEntity(term: term, entity: "musicArtist", limit: 12)
        let (songItems, albumItems, artistItems) = try await (songs, albums, artists)
        return CatalogSearchResults(
            query: term,
            tracks: songItems,
            albums: albumItems,
            artists: artistItems,
            playlists: []
        )
    }

    private func searchSongs(_ term: String) async throws -> [MediaItem] {
        try await searchEntity(term: term, entity: "song", limit: 20)
    }

    private func searchEntity(term: String, entity: String, limit: Int) async throws -> [MediaItem] {
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
            throw CatalogServiceError.unavailable
        }
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "media", value: "music")
        ]
        guard let url = components.url else { throw CatalogServiceError.unavailable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Cadence/1.0 (macOS; music discovery)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                throw CatalogServiceError.unavailable
            }
            let decoded = try JSONDecoder().decode(ITunesResponse.self, from: data)
            return decoded.results.compactMap { $0.mediaItem }
        } catch let error as CatalogServiceError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CatalogServiceError.unavailable
        }
    }
}

private struct ITunesResponse: Decodable {
    let results: [ITunesResult]
}

private struct ITunesResult: Decodable {
    let wrapperType: String?
    let kind: String?
    let trackId: Int?
    let artistId: Int?
    let collectionId: Int?
    let trackName: String?
    let collectionName: String?
    let artistName: String?
    let trackTimeMillis: Int?
    let artworkUrl100: URL?
    let previewUrl: URL?
    let releaseDate: String?
    let primaryGenreName: String?
    let longDescription: String?

    private func trustedAppleMediaURL(_ url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "apple.com" || host.hasSuffix(".apple.com") || host == "mzstatic.com" || host.hasSuffix(".mzstatic.com") else {
            return nil
        }
        return url
    }

    var mediaItem: MediaItem? {
        let isArtist = wrapperType == "artist"
        let isAlbum = wrapperType == "collection"
        let isTrack = wrapperType == "track" || kind == "song"
        guard isArtist || isAlbum || isTrack else { return nil }
        let name = isArtist ? artistName : (isAlbum ? collectionName : trackName)
        guard let name, !name.isEmpty else { return nil }
        let artist = artistName ?? name
        let mediaKind: MediaKind = isArtist ? .artist : (isAlbum ? .album : .track)
        let identifier = isArtist ? artistId : (isAlbum ? collectionId : trackId)
        guard let identifier else { return nil }
        let subtitle: String
        if isArtist {
            subtitle = "Artist · \(primaryGenreName ?? "Music")"
        } else if isAlbum {
            let year = releaseDate.flatMap { Int($0.prefix(4)) }
            subtitle = [artist, year.map { String($0) }].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = [artist, collectionName].compactMap { $0 }.joined(separator: " · ")
        }
        let tone: ArtworkTone = {
            let values = ArtworkTone.allCases
            let stableHash = name.unicodeScalars.reduce(UInt64(2_166_136_261)) { ($0 ^ UInt64($1.value)) &* 16_777_619 }
            return values[Int(stableHash % UInt64(values.count))]
        }()
        return MediaItem(
            id: "itunes-\(mediaKind.rawValue)-\(identifier)",
            kind: mediaKind,
            title: name,
            subtitle: subtitle,
            artist: artist,
            durationSeconds: trackTimeMillis.map { $0 / 1_000 },
            artworkTone: tone,
            artworkURL: trustedAppleMediaURL(artworkUrl100).flatMap { url in
                URL(string: url.absoluteString.replacingOccurrences(of: "100x100bb", with: "600x600bb")) ?? url
            },
            videoId: nil,
            browseId: nil,
            album: collectionName,
            albumId: collectionId.map { String($0) },
            year: releaseDate.flatMap { Int($0.prefix(4)) },
            description: longDescription,
            previewURL: trustedAppleMediaURL(previewUrl)
        )
    }
}
