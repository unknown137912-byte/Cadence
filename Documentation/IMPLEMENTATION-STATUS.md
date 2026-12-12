# Cadence implementation status

## YouTube Music work in this branch

- Persistent shared WebKit website data store for Google/YouTube sign-in and `music.youtube.com` playback. Sign-in is hosted on Google's official page; password entry does not occur in Cadence UI.
- Account-cookie presence validation and Keychain storage of selected authentication values for session-state persistence. Catalog requests obtain cookies from the shared WebKit store. Sign-out clears stored credentials, shared authentication cookies, and reloads the music site.
- Runtime retrieval of the public `WEB_REMIX` API key/client version and catalog requests for home, search, and browse-by-ID. Parsed results include common tracks, albums, artists, and playlists, artwork, durations, video IDs, and browse IDs.
- Shared WebKit music player connected to the native queue and transport controls. It navigates to the official YouTube Music track page and reads player state from the page; it does not resolve or download media streams.
- Read-only account-library view for saved songs and liked playlists, requested when a WebKit session is connected.
- AVPlayer remains available for explicit preview/local URLs. YouTube catalog entries are not marked as Apple/iTunes previews.
- Parser and playback-state tests have been added. Swift syntax parsing and whitespace checks can run in this Linux workspace, but no macOS compiler or WebKit runtime is available here.

## Important limits and risks

1. **Unofficial catalog interface:** InnerTube/`WEB_REMIX` is not a stable public API. Schemas, client versions, login requirements, rate limits, and regional behavior can change. Error handling is conservative, but live success has not been confirmed in this environment.
2. **Playback eligibility:** audio stays in the official website player and obeys its account, region, subscription, and item restrictions. A successful Google sign-in or a parsed video ID is not a guarantee of full-length playback.
3. **Account identity:** this UI verifies the shared WebKit session using expected authentication cookies. It does not derive a verified account email. The legacy Google OAuth flow is a separate Google-account check, not the music login.
4. **Library mutations and sync:** the current local liked-items, playlists, and history are Cadence-owned SQLite data. Provider-library synchronization, creating/editing YouTube Music playlists, liking/unliking provider items, and continuation pagination are not implemented yet.
5. **Downloads:** downloads/conversion are limited to explicit preview/local files. No YouTube subscription stream extraction, DRM bypass, or offline caching is implemented.
6. **Conversion:** M4A conversion uses AVFoundation. MP3 and Opus require FFmpeg at `/opt/homebrew/bin/ffmpeg`, `/usr/local/bin/ffmpeg`, or `/usr/bin/ffmpeg`; it is not bundled.
7. **Updates and distribution:** update checks open a GitHub release page; automatic installation is not implemented. Trusted signing/notarization require the Apple Developer credentials described in README.
8. **Verification:** this Linux sandbox has no Swift/Xcode toolchain or macOS WebKit. `swift build`, `swift test`, real Google login, InnerTube smoke tests, playback, accessibility/VoiceOver inspection, Instruments profiling, and signing/notarization remain unverified.

## macOS validation checklist

- Build and run `swift test --parallel` on macOS 14+ with Xcode 15.3+; resolve SDK/concurrency issues.
- Sign into a test account; confirm the cookie session survives relaunch, session expiry behaves cleanly, and sign-out removes shared cookies.
- Exercise home, search, album/artist/playlist browse, region settings, and empty/error states against the current YouTube Music website.
- Test supported and unsupported playback items, play/pause/seek/volume/next/previous/repeat, app backgrounding, media keys, and region/subscription restrictions.
- Check accessibility, keyboard navigation, VoiceOver, privacy behavior, and memory/energy with Instruments.
- Configure Developer ID/notarization secrets and verify a signed release on a clean Mac before distribution.

## Architecture notes

- `CatalogProviding` separates the live YouTube Music adapter from the bundled test catalog and legacy iTunes preview adapter.
- `YouTubeMusicWebKitSession` owns the persistent first-party website data store; `YouTubeMusicWebPlayer` embeds the official site player; `YouTubeMusicCatalogService` handles catalog JSON only.
- `PlaybackController` owns queue/state and delegates YouTube items to WebKit or explicit local/preview files to AVPlayer.
- `Database` owns schema migrations; `LibraryStore` and `SettingsStore` own Cadence-local persistent data.
- Provider website cookies and OAuth tokens are not stored in app settings or SQLite.
