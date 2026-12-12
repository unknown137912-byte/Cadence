import AppKit
import Foundation

/// Share URLs and clipboard helpers. YouTube Music links use the official
/// `music.youtube.com` watch/browse URLs; nothing here extracts audio.
enum Sharing {

    static func watchURL(for item: MediaItem) -> URL? {
        guard let videoId = item.videoId, !videoId.isEmpty else { return nil }
        var components = URLComponents(string: "https://music.youtube.com/watch")
        components?.queryItems = [URLQueryItem(name: "v", value: videoId)]
        return components?.url
    }

    static func browseURL(for item: MediaItem) -> URL? {
        guard let browseId = item.browseId, !browseId.isEmpty else { return nil }
        return URL(string: "https://music.youtube.com/browse/\(browseId)")
    }

    static func shareURL(for item: MediaItem) -> URL? {
        watchURL(for: item) ?? browseURL(for: item)
    }

    static func copyToClipboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func copyLink(for item: MediaItem) {
        if let url = shareURL(for: item) {
            copyToClipboard(url.absoluteString)
        }
    }

    /// Presents the native macOS share picker anchored to `view`.
    static func presentSharePicker(for item: MediaItem, from view: NSView) {
        let picker = NSSharingServicePicker(items: shareItems(for: item))
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    static func shareItems(for item: MediaItem) -> [Any] {
        var items: [Any] = []
        if let url = shareURL(for: item) { items.append(url) }
        items.append("\(item.title) — \(item.artist)")
        return items
    }

    /// First N non-empty lyric lines as a copyable snippet.
    static func lyricsSnippet(from document: LyricsDocument, maxLines: Int = 8) -> String {
        let lines = document.lines.map(\.text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return Array(lines.prefix(maxLines)).joined(separator: "\n")
    }
}
