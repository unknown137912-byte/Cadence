# Cadence implementation status

**Status: source changes present, macOS verification pending.** This redesign has not been compiled, tested, packaged, launched, or visually inspected in this workspace. The environment is Linux and has no Swift/Xcode toolchain or macOS WebKit. Do not infer production readiness from the presence of the implementation or tests.

## Redesign implementation map (unverified)

The following work is present in source and must be validated on macOS:

- **Design system and shell:** shared spacing/type/corner tokens; artwork-derived, cached color palettes with black/white contrast selection; adaptive shell, sidebar playlist shortcuts and item drag/drop; system appearance, fixed accent, Reduce Motion and Reduce Transparency handling.
- **Home and catalog:** home shelves, search and catalog-backed details; local listening-history mixes, an artist mix ranked from local play counts, a catalog-backed Discovery Mix, mood/genre search shortcuts, and a followed-artist release shelf. These are local catalog/library compositions, not a remote recommendation engine.
- **Playback:** queue insertion and reordering, play-next/play-soon, shuffle and smart shuffle, autoplay radio, sleep timer, long-track resume state, AVPlayer preview-speed retention, menu-bar controls, system media controls, keyboard commands, a Now Playing window, and App Intents/App Shortcuts. An existing local file or explicit preview URL takes precedence over website playback; otherwise YouTube items use the official WebKit player. Callbacks from an inactive playback backend are ignored.
- **Library:** local likes, history, play counts, ratings, followed artists, smart playlists, Recently Added, sorting, local playlists, M3U import, M3U/CSV export, and JSON backup/restore including saved resume positions. SQLite schema version 3 adds playlist metadata, rules, ratings, play counts, resume positions, and added dates. Older settings/backups use decode defaults where defined; backup restore merges rather than wipes existing local data.
- **Import, sharing and notifications:** M3U entries are matched against catalog search by title/artist; unmatched entries are surfaced for review. Share/copy-link actions use available item identifiers. Download-complete and newly found release notifications require notification permission.
- **Accessibility:** accessible labels/traits, keyboard paths, non-color playback indication, contrast-aware palette ink, and app/system Reduce Motion and Reduce Transparency handling are implemented in source. VoiceOver and visual contrast still require human testing.
- **Tests:** `CadenceRedesignTests.swift` covers palette contrast/extraction, mix/radio/shuffle logic, smart-playlist rules, sleep timer presets, M3U/CSV/backup helpers, queue insertion, resume-list behavior, local library metadata, local-file-versus-website routing, and ignored callbacks from inactive playback backends. These tests have not been compiled or run.

## Honest behavior boundaries

| Area | Current behavior and limitation |
| --- | --- |
| Catalog | Home/search/browse use YouTube Music's unofficial `WEB_REMIX` InnerTube web endpoints. They are not a stable public API; schemas, authentication, client versions, rate limits, and regional behavior can change. Live success is not verified here. |
| Full-length playback | YouTube items without an existing local file or explicit preview URL are played only inside the official `music.youtube.com` WebKit player. An attached local file or explicit preview URL uses AVPlayer. Cadence does not resolve, extract, decrypt, cache, or download YouTube streams. Website playback eligibility, quality, Premium benefits, and controls are subject to YouTube, account, item, and region restrictions. |
| Account library | The YouTube Music saved-songs/liked-playlists view is read-only. Cadence likes, playlists, ratings, follows, history, and smart rules are local SQLite data; provider playlist/like mutations and continuation pagination are not implemented. |
| Radio and mixes | Radio is a finite local queue assembled from real related/browse/search results or already loaded catalog tracks. It is not a provider-hosted radio station or an endless stream. Mixes contain only real input/catalog tracks and use local history/likes/play counts. |
| Smart playlists | Rules evaluate local likes, ratings, play counts, dates, artist/title, and text returned with catalog items. Genre/mood uses returned text; no normalized provider genre tags are available. |
| Lyrics | LRCLIB is the lyrics provider. Cadence does not claim lyrics availability for every track and does not synthesize or invent lyrics. |
| Downloads | Downloads accept explicit preview URLs only. YouTube subscription audio is never downloaded or cached. Smart downloads queue liked preview tracks and reserve an estimated 8 MiB per pending item; actual response sizes are unknown until transfer, so the configured cap is best-effort. Manual downloads are not capped by that setting. |
| Playback speed | The speed setting applies to AVPlayer local/preview audio only. The official YouTube Music website player retains its own controls. Crossfade/gapless transitions are not implemented and are not exposed as working settings. |
| M3U/CSV | M3U import searches the catalog for each title/artist and does not import a referenced local path as a file. M3U and CSV are export formats; CSV import is not exposed. Local-file drag/drop queues selected file URLs; files are not copied into a managed Cadence audio library. |
| Backup | JSON backup restore merges local rows and is not a destructive replace/rollback operation. Provider sign-in cookies and Keychain values are not exported. |
| Updates/conversion | Update checks open a public GitHub release page; automatic installation is not implemented. M4A conversion uses AVFoundation; MP3/Opus conversion requires FFmpeg at a supported standard path and FFmpeg is not bundled. |

## Provider and privacy notes

- Google sign-in uses Google's official page in a shared persistent WebKit data store. Cadence does not collect the Google password. Selected authentication values are stored in macOS Keychain for session-state persistence; catalog requests use the shared WebKit cookies.
- A Google OAuth verification is not the same as a YouTube Music website session and is not used as proof of playback eligibility.
- Signing out clears the shared authentication cookies and stored session values. Do not share diagnostic logs containing personal data.
- YouTube's web interfaces may change or require additional verification without notice.

## Verification performed in this workspace

- `git diff --check` passed at the latest recorded check; rerun it after further edits.
- `swift`, `swiftc`, and `xcodebuild` are not installed. No Swift build, test, package, launch, screenshot, live provider smoke test, VoiceOver inspection, or Instruments run has been completed.
- A syntax parser is not available in this sandbox either. All recent SwiftUI, App Intents, persistence, provider, and test changes remain uncompiled.

## Required macOS release gate

On macOS 14+ with Xcode 15.3+:

```sh
swift build --configuration release --product Cadence
swift test --parallel
Scripts/package-macos-app.sh
```

Then launch the packaged app and capture Home, Search, catalog details, Library, Downloads, Settings, queue, and Now Playing in idle and playing states. Inspect compact and full window sizes for clipping, and test both light/dark appearance, keyboard navigation, VoiceOver, Reduce Motion/Transparency, and contrast. Resolve all compiler/test issues and screenshot defects before release.

Provider smoke tests on a supported Mac should cover official sign-in, session persistence/expiry/sign-out, live catalog browse/search, eligible and ineligible website playback, seek/transport/queue, local preview download/conversion, M3U matching/review, backup merge, notification permission, and media keys. Provider-dependent success must be recorded as an observed result rather than inferred from static code.

For trusted distribution, configure the Developer ID/notarization secrets described in `README.md` and verify the signed/notarized artifact on a clean Mac. The local packaging script is ad-hoc signed and is not a distribution release.

## Architecture notes

- `CatalogProviding` separates live YouTube Music catalog access from test/bundled sources.
- `YouTubeMusicWebKitSession` owns the shared first-party website data store; `YouTubeMusicWebPlayer` embeds the official player; `YouTubeMusicCatalogService` handles catalog JSON only.
- `PlaybackController` owns queue/state and delegates YouTube items without an existing local file or explicit preview URL to WebKit; existing local files and explicit preview URLs use AVPlayer.
- `Database` owns forward-only schema migrations; `LibraryStore` and `SettingsStore` own Cadence-local persistent data.
- No third-party Swift package was added for the redesign.
