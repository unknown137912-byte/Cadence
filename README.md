# Cadence

Cadence is a native macOS SwiftUI music app. It combines a YouTube Music web-session/catalog integration with local library features and a small AVPlayer fallback for licensed preview/local audio.

## YouTube Music integration

- Google sign-in takes place on Google's official page in a persistent `WKWebView`; the same `WKWebsiteDataStore` is used by the music website player. Cadence never collects the Google password.
- Home, search, and album/artist/playlist browsing use YouTube Music's `WEB_REMIX` InnerTube web endpoints. The client configuration is read from the public music website at runtime.
- Catalog results with a YouTube video ID are played by the official `music.youtube.com` site inside WebKit unless an existing local file or explicit preview URL is attached to that item; those AVPlayer sources take precedence. Native queue, skip, seek, volume, and system media controls are connected to the website player.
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

## Redesign features

The redesigned native shell includes Home, Search, catalog detail, Now Playing, queue, Library, Downloads, and Settings views. Artwork palettes are sampled and cached locally to tint the interface; fixed accent, light/dark/system appearance, Reduce Motion, and Reduce Transparency options are available. The UI also has keyboard navigation, accessibility labels, menu-bar transport controls, a separate Now Playing window, and App Shortcuts/App Intents.

Cadence-owned features are local and do not synchronize mutations back to YouTube Music:

- Recently played, Continue Listening for saved long-track positions, play counts, ratings, followed-artist release checks, local playlists, smart playlists, and locally assembled mixes/radio/smart shuffle.
- Queue insertion, playlist shortcuts and drag/drop, M3U import (catalog title/artist matching), M3U/CSV playlist export, and merge-based JSON backup/restore.
- Sleep timer and resume positions for long local/Web playback. Playback speed applies to AVPlayer local/preview audio; the website player keeps its own controls.
- Sharing/copy-link actions, completion/release notifications, macOS media controls, and explicit preview downloads. Smart downloads only queue liked tracks with preview URLs and use an approximate storage reservation.

Radio is an honest local queue built from returned related/search results, not a provider-hosted station. Mixes use library history, likes, and real catalog results; they are not a remote recommendation service. Smart playlist genre/mood matching searches item text actually returned by the provider. Crossfade/gapless transitions are not implemented or exposed.

## Requirements and validation

- macOS 14 or later
- Xcode 15.3 or later (recommended)
- No added third-party packages

Open `Package.swift` in Xcode and select the `Cadence` executable scheme. On macOS, run the release build, tests, and local bundle packaging:

```sh
swift build --configuration release --product Cadence
swift test --parallel
Scripts/package-macos-app.sh
```

Launch the packaged app and inspect screenshots of Home, Search, catalog details, Library, Downloads, Settings, queue, and Now Playing in idle and playing states at compact and full window sizes. Check for clipping, keyboard navigation, VoiceOver, Reduce Motion/Transparency, and both light and dark appearance. Then smoke-test Google/YouTube Music sign-in, catalog browsing, eligible/ineligible playback, seek/queue controls, downloads, sign-out, and the backup/import paths on a supported Mac.

This workspace is developed in a Linux sandbox without Swift/Xcode or macOS WebKit, so build, tests, packaging, launch, screenshots, sign-in, and end-to-end playback have not been verified here. Do not treat the redesign or provider integration as production-ready until the macOS checklist has passed.

The local bundle is ad-hoc signed and is not suitable for distribution.

## Signed releases

The `Signed macOS release` workflow runs when a GitHub Release is published. It builds/tests, signs with Developer ID, notarizes, staples, and attaches `Cadence-macOS.zip`. Configure repository Actions secrets `APPLE_CERTIFICATE_BASE64` (Developer ID Application certificate in P12/base64), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, and `APPLE_TEAM_ID`. A trusted release requires those credentials and verification on a clean macOS machine.

See `Documentation/IMPLEMENTATION-STATUS.md` for current implementation boundaries and release gates.
