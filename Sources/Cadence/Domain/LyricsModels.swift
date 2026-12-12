import Foundation

struct LyricLine: Hashable, Codable, Sendable {
    /// Seconds from track start. Nil for untimed (plain) lines.
    let time: Double?
    let text: String

    init(time: Double?, text: String) {
        self.time = time
        self.text = text
    }
}

enum LyricsSource: String, Codable, Hashable, Sendable {
    case lrclibSynced
    case lrclibPlain
    case none

    var displayName: String {
        switch self {
        case .lrclibSynced: "LRCLIB (synced)"
        case .lrclibPlain: "LRCLIB"
        case .none: "No lyrics"
        }
    }
}

struct LyricsDocument: Hashable, Sendable {
    let lines: [LyricLine]
    let plainText: String
    let source: LyricsSource

    var isSynced: Bool { source == .lrclibSynced && lines.contains { $0.time != nil } }

    /// Index of the line active at `seconds`, or nil when untimed.
    func activeLineIndex(at seconds: Double) -> Int? {
        guard isSynced else { return nil }
        var active: Int?
        for (index, line) in lines.enumerated() {
            guard let time = line.time else { continue }
            if time <= seconds { active = index } else { break }
        }
        return active
    }

    static let empty = LyricsDocument(lines: [], plainText: "", source: .none)
}

enum LyricsError: LocalizedError, Equatable, Sendable {
    case notFound
    case network(String)
    case malformed

    var errorDescription: String? {
        switch self {
        case .notFound: "No lyrics found for this track."
        case .network(let message): message
        case .malformed: "The lyrics response could not be understood."
        }
    }
}

/// Parses standard LRC timestamp tags, including multiple timestamps attached
/// to the same lyric line and ignores metadata tags.
enum LRCParser {
    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            var remainder = line[...]
            var timestamps: [Double] = []
            while remainder.first == "[", let close = remainder.firstIndex(of: "]") {
                let stamp = remainder[remainder.index(after: remainder.startIndex)..<close]
                guard let time = parseTimestamp(String(stamp)) else { break }
                timestamps.append(time)
                remainder = remainder[remainder.index(after: close)...]
            }
            if !timestamps.isEmpty {
                let text = remainder.trimmingCharacters(in: .whitespaces)
                lines.append(contentsOf: timestamps.map { LyricLine(time: $0, text: text) })
            } else if !line.hasPrefix("[") {
                lines.append(LyricLine(time: nil, text: line))
            }
        }
        return lines.sorted { ($0.time ?? -1) < ($1.time ?? -1) }
    }

    private static func parseTimestamp(_ stamp: String) -> Double? {
        let parts = stamp.split(separator: ":")
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0, seconds < 60 else { return nil }
        return minutes * 60 + seconds
    }
}
