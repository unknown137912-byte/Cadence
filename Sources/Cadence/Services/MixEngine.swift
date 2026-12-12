import Foundation

/// Pure, testable logic for locally generated mixes, radio queues, and
/// smart shuffle. All functions are deterministic given their inputs
/// (randomness is injected as a seeded generator where needed).
enum MixEngine {

    // MARK: - Made For You mixes

    /// Builds "Your Mix" / "Artist Mix" / "Discovery Mix" shelves from listening
    /// history + liked songs + catalog candidates. De-duplicates by stable
    /// ID and never invents tracks: output is a subset of the inputs.
    static func generateMixes(
        history: [MediaItem],
        liked: [MediaItem],
        candidates: [MediaItem],
        playCounts: [String: Int] = [:],
        limit: Int = 12
    ) -> [GeneratedMix] {
        guard limit > 0 else { return [] }
        let playableHistory = deduplicated(history.filter(\.isPlayableTrack))
        let playableLiked = deduplicated(liked.filter(\.isPlayableTrack))
        let playableCandidates = deduplicated(candidates.filter(\.isPlayableTrack))
        guard !playableCandidates.isEmpty || !playableHistory.isEmpty || !playableLiked.isEmpty else { return [] }

        var mixes: [GeneratedMix] = []

        // Your Mix: liked + recent history first, then catalog fill.
        let yourMix = deduplicated(playableLiked + playableHistory + playableCandidates).prefix(limit).map { $0 }
        if !yourMix.isEmpty {
            mixes.append(GeneratedMix(
                id: "your-mix", title: "Your Mix",
                subtitle: "Built from your listening in Cadence",
                kind: .yourMix, tracks: yourMix
            ))
        }

        // Artist Mix: tracks by the most-played artist in history.
        if let topArtist = topArtist(in: playableHistory, playCounts: playCounts) {
            let artistTracks = deduplicated(
                (playableHistory + playableLiked + playableCandidates).filter { $0.artist == topArtist }
            ).prefix(limit).map { $0 }
            if !artistTracks.isEmpty {
                mixes.append(GeneratedMix(
                    id: "artist-mix-\(topArtist)", title: "\(topArtist) Mix",
                    subtitle: "More from an artist you play often",
                    kind: .artistMix, tracks: artistTracks
                ))
            }
        }

        // Discovery Mix: catalog candidates not already in Your Mix.
        let seen = Set(yourMix.map(\.stableID))
        let discoveryTracks = playableCandidates.filter { !seen.contains($0.stableID) }.prefix(limit).map { $0 }
        if !discoveryTracks.isEmpty {
            mixes.append(GeneratedMix(
                id: "discovery-mix", title: "Discovery Mix",
                subtitle: "Fresh tracks returned from the catalog",
                kind: .discoveryMix, tracks: discoveryTracks
            ))
        }
        return mixes
    }

    static func topArtist(in history: [MediaItem], playCounts: [String: Int] = [:]) -> String? {
        artistScores(in: history, playCounts: playCounts)
            .sorted { lhs, rhs in
                lhs.value == rhs.value
                    ? lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                    : lhs.value > rhs.value
            }
            .first?.key
    }

    /// Search seeds for refreshing mixes from the catalog, ranked by local
    /// play counts. Callers search the catalog with these and feed results
    /// back as candidates.
    static func catalogSeeds(
        history: [MediaItem],
        playCounts: [String: Int] = [:],
        limit: Int = 3
    ) -> [String] {
        guard limit > 0 else { return [] }
        return artistScores(in: history, playCounts: playCounts)
            .sorted { lhs, rhs in
                lhs.value == rhs.value
                    ? lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                    : lhs.value > rhs.value
            }
            .prefix(limit)
            .map(\.key)
    }

    private static func artistScores(in history: [MediaItem], playCounts: [String: Int]) -> [String: Int] {
        var scores: [String: Int] = [:]
        for item in deduplicated(history) where !item.artist.isEmpty {
            scores[item.artist, default: 0] += max(playCounts[item.stableID] ?? 1, 0)
        }
        return scores
    }

    // MARK: - Radio queue

    /// Builds a radio queue starting from `seed`. Prefers related/browse
    /// items when provided; otherwise falls back to same-artist candidates
    /// and then any candidates. The seed is always first. Honest labeling
    /// is the caller's job (see AppModel.startRadio).
    static func radioQueue(
        seed: MediaItem,
        related: [MediaItem],
        candidates: [MediaItem],
        limit: Int = 25
    ) -> [MediaItem] {
        var queue: [MediaItem] = [seed]
        var seen = Set([seed.stableID])
        let maximumCount = max(1, limit)
        func append(_ items: [MediaItem]) {
            guard queue.count < maximumCount else { return }
            for item in items where item.isPlayableTrack && !seen.contains(item.stableID) {
                seen.insert(item.stableID)
                queue.append(item)
                if queue.count >= maximumCount { return }
            }
        }
        append(related)
        append(candidates.filter { $0.artist == seed.artist })
        append(candidates)
        return queue
    }

    // MARK: - Smart shuffle

    /// Interleaves favorites, recent plays, and discovery tracks instead of
    /// pure random. `seed` makes the result reproducible for tests.
    static func smartShuffle(
        tracks: [MediaItem],
        favorites: Set<String>,
        recent: Set<String>,
        seed: UInt64 = 42
    ) -> [MediaItem] {
        let uniqueTracks = deduplicated(tracks)
        var rng = SeededRNG(seed: seed)
        let favoritesList = uniqueTracks.filter { favorites.contains($0.stableID) }.shuffled(using: &rng)
        let recentList = uniqueTracks.filter { recent.contains($0.stableID) && !favorites.contains($0.stableID) }.shuffled(using: &rng)
        let discoveryList = uniqueTracks.filter { !favorites.contains($0.stableID) && !recent.contains($0.stableID) }.shuffled(using: &rng)

        var result: [MediaItem] = []
        var fi = 0, ri = 0, di = 0
        // Pattern: favorite, discovery, recent, discovery, repeat.
        let pattern: [Int] = [0, 2, 1, 2]
        var step = 0
        while result.count < uniqueTracks.count {
            let bucket = pattern[step % pattern.count]
            step += 1
            switch bucket {
            case 0 where fi < favoritesList.count: result.append(favoritesList[fi]); fi += 1
            case 1 where ri < recentList.count: result.append(recentList[ri]); ri += 1
            case 2 where di < discoveryList.count: result.append(discoveryList[di]); di += 1
            default:
                // Drain remaining buckets in order.
                if fi < favoritesList.count { result.append(favoritesList[fi]); fi += 1 }
                else if ri < recentList.count { result.append(recentList[ri]); ri += 1 }
                else if di < discoveryList.count { result.append(discoveryList[di]); di += 1 }
                else { break }
            }
        }
        return result
    }

    // MARK: - Helpers

    static func deduplicated(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        var output: [MediaItem] = []
        for item in items where seen.insert(item.stableID).inserted {
            output.append(item)
        }
        return output
    }
}

/// Small deterministic RNG for reproducible shuffles in tests.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        // SplitMix64.
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
