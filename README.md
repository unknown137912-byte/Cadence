# Cadence

Cadence is a native macOS SwiftUI music app. It combines a YouTube Music web-session/catalog integration with local library features and a small AVPlayer fallback for licensed preview/local audio.

## YouTube Music integration

- Google sign-in takes place on Google's official page in a persistent `WKWebView`; the same `WKWebsiteDataStore` is used by the music website player. Cadence never collects the Google password.
- Home, search, and album/artist/playlist browsing use YouTube Music's `WEB_REMIX` InnerTube web endpoints. The client configuration is read from the public music website at runtime.
- Catalog results with a YouTube video ID are queued and played by the official `music.youtube.com` site inside WebKit. Native queue, skip, seek, volume, and system media controls are connected to the website player.
- Playback availability, quality, Premium benefits, and personalized results are controlled by YouTube and the user's account, region, and current service requirements. A sign-in indicator is not a guarantee that every item is playable.
- iTunes preview URLs and downloaded local preview files can still play through AVPlayer. Cadence does not extract, decrypt, cache, or download YouTube subscription audio.

### Important compatibility and privacy notes

YouTube Music's web catalog endpoints are unofficial interfaces, not a stable public API. Google may change them, limit automated clients, or require additional verification; catalog requests can stop working without an app update. The embedded player remains the official website and is subject to its own sign-in, region, subscription, and playback rules. Sign-in uses WebKit-managed website cookies; selected authentication values are also stored in macOS Keychain for account-session persistence. InnerTube requests use the shared WebKit cookie store. Do not share diagnostic logs containing personal data. Signing out clears the shared YouTube/Google authentication cookies.

The older Google OAuth flow can verify a Google account, but it does **not** create the YouTube Music website session and is not used as proof of music playback access.

## Other app features

- SQLite-backed Cadence likes, listening history, local playlists, settings, downloads, and playback queue; a separate read-only view of YouTube Music saved songs and liked playlists.
- AVPlayer playback of explicitly supplied preview/local file URLs; preview downloads, retry/cancel, conversion, and local file management.
- LRCLIB lyric lookup, macOS Now Playing/media controls, keyboard shortcuts, menu-bar extra, and completion notifications.
- Appearance, music-region, download, and updater settings.
- Public GitHub release checks; the updater opens the release page and does not silently install updates.

## Requirements and validation

- macOS 14 or later
- Xcode 15.3 or later (recommended)

Open `Package.swift` in Xcode and select the `Cadence` executable scheme. Run tests on macOS with:

```sh
swift test --parallel
```

This workspace is developed in a Linux sandbox without Swift/Xcode, so a native build, WebKit sign-in, and end-to-end playback have not been verified here. Run the macOS CI workflow and test sign-in, catalog responses, playback, seeking, and sign-out on a supported Mac before treating the integration as production-ready.

Build a local `.app` bundle (ad-hoc signed; not for distribution):

```sh
Scripts/package-macos-app.sh
```

## Signed releases

The `Signed macOS release` workflow runs when a GitHub Release is published. It builds/tests, signs with Developer ID, notarizes, staples, and attaches `Cadence-macOS.zip`. Configure repository Actions secrets `APPLE_CERTIFICATE_BASE64` (Developer ID Application certificate in P12/base64), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, and `APPLE_TEAM_ID`. A trusted release requires those credentials and verification on a clean macOS machine.

See `Documentation/IMPLEMENTATION-STATUS.md` for current implementation boundaries and release gates.
