import XCTest
@testable import Cadence

final class YouTubeMusicIntegrationTests: XCTestCase {
    func testSearchParserExtractsYouTubeTrackAndAlbumIdentifiers() {
        let response: [String: Any] = [
            "contents": [
                "musicResponsiveListItemRenderer": [
                    "playlistItemData": ["videoId": "dQw4w9WgXcQ"],
                    "flexColumns": [[
                        "musicResponsiveListItemFlexColumnRenderer": [
                            "text": ["runs": [["text": "Never Gonna Give You Up"]]]
                        ]
                    ], [
                        "musicResponsiveListItemFlexColumnRenderer": [
                            "text": ["runs": [["text": "Rick Astley"], ["text": " • "], ["text": "3:33"]]]
                        ]
                    ]],
                    "thumbnail": ["musicThumbnailRenderer": [
                        "thumbnail": ["thumbnails": [["url": "https://lh3.googleusercontent.com/cover"]]]
                    ]]
                ],
                "musicTwoRowItemRenderer": [
                    "title": ["runs": [["text": "Whenever You Need Somebody"]]],
                    "navigationEndpoint": ["browseEndpoint": ["browseId": "MPREb_album"]],
                    "subtitle": ["runs": [["text": "Rick Astley · Album"]]],
                    "thumbnailRenderer": ["musicThumbnailRenderer": [
                        "thumbnail": ["thumbnails": [["url": "https://lh3.googleusercontent.com/album"]]]
                    ]]
                ]
            ]
        ]

        let items = YouTubeMusicResponseParser.searchItems(response)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].kind, .track)
        XCTAssertEqual(items[0].videoId, "dQw4w9WgXcQ")
        XCTAssertEqual(items[0].durationSeconds, 213)
        XCTAssertEqual(items[0].artist, "Rick Astley")
        XCTAssertEqual(items[1].kind, .album)
        XCTAssertEqual(items[1].browseId, "MPREb_album")
    }

    @MainActor
    func testYouTubeMusicTrackIsNotTreatedAsAnApplePreview() {
        let item = MediaItem(
            id: "yt-track",
            kind: .track,
            title: "YouTube song",
            subtitle: "Artist",
            artist: "Artist",
            durationSeconds: 240,
            artworkTone: .ocean,
            videoId: "abcdefghijk"
        )
        let playback = PlaybackController()

        playback.play(item, in: [item])

        XCTAssertEqual(playback.currentItem?.videoId, "abcdefghijk")
        XCTAssertEqual(playback.durationSeconds, 240)
        XCTAssertFalse(playback.isPlaying, "The website player reports the actual state asynchronously.")
        XCTAssertNil(playback.playbackError)
    }
}
