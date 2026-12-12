import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @State private var showAccountSheet = false
    @State private var showClearHistoryAlert = false
    @State private var showShortcuts = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Settings")
                        .font(CadenceTheme.pageTitle)
                        .foregroundStyle(Color.cadenceInk)
                    Text("Fine-tune how Cadence looks, sounds and works.")
                        .font(.subheadline)
                        .foregroundStyle(Color.cadenceMutedInk)
                }

                accountCard
                playbackCard
                appearanceCard
                catalogCard
                downloadsCard
                privacyCard
                updatesCard
                storageCard
                shortcutsCard
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showAccountSheet) { AuthenticationView() }
        .sheet(isPresented: $showShortcuts) { ShortcutsReferenceView() }
        .alert("Clear listening history?", isPresented: $showClearHistoryAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Clear", role: .destructive) { appModel.library.clearHistory() }
        } message: {
            Text("This removes the local history stored in Cadence. Your playlists and liked songs are not affected.")
        }
        .onChange(of: appModel.settings.settings.region) { _, region in
            appModel.updateCatalogRegion(region)
        }
        .onChange(of: appModel.settings.settings.mediaKeysEnabled) { _, enabled in
            appModel.systemMediaControls.setEnabled(enabled)
        }
        // NOTE(local macOS 27 SDK): accessibilityReduceMotion/Transparency are
        // get-only EnvironmentValues, so they cannot be overridden via
        // .environment(_:_:). System values still apply; app toggles are read
        // directly via appModel.settings where needed.
    }

    private var accountCard: some View {
        SettingsGroup(title: "Account", symbol: "person.crop.circle") {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: appModel.authentication.state.isSignedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(Color.cadenceAccent)
                    .frame(width: 54, height: 54)
                    .background(Color.cadenceAccent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(accountStatus)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.cadenceInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(accountFootnote)
                        .font(.caption)
                        .foregroundStyle(Color.cadenceMutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(appModel.authentication.state.isSignedIn ? "Manage" : "Sign in") {
                    showAccountSheet = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.cadenceAccent)
            }
        }
    }

    private var playbackCard: some View {
        SettingsGroup(title: "Playback", symbol: "speaker.wave.2") {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Volume").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Slider(value: Binding(
                        get: { appModel.playback.volume },
                        set: { value in
                            appModel.playback.volume = value
                            appModel.settings.update { $0.volume = value }
                        }
                    ), in: 0...1)
                    .frame(width: 190)
                    .accessibilityLabel("Playback volume")
                    Text("\(Int(appModel.playback.volume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.cadenceMutedInk)
                        .frame(width: 40, alignment: .trailing)
                }

                settingDivider
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Repeat mode").foregroundStyle(Color.cadenceInk)
                        Text(appModel.playback.repeatMode.accessibilityLabel)
                            .font(.caption).foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                    Button("Change") {
                        appModel.playback.cycleRepeatMode()
                        appModel.settings.update { $0.repeatMode = appModel.playback.repeatMode }
                    }
                    .buttonStyle(.bordered)
                }

                Toggle("Shuffle queue", isOn: Binding(
                    get: { appModel.playback.isShuffled },
                    set: { value in
                        appModel.playback.isShuffled = value
                        appModel.settings.update { $0.isShuffled = value }
                    }
                ))
                .tint(Color.cadenceAccent)

                Toggle("Smart Shuffle by default", isOn: Binding(
                    get: { appModel.settings.settings.smartShuffleDefault },
                    set: { value in
                        appModel.settings.update { $0.smartShuffleDefault = value }
                        appModel.playback.smartShuffleEnabled = value
                        if value { appModel.applySmartShuffle() }
                    }
                ))
                .tint(Color.cadenceAccent)

                Toggle("Autoplay radio when the queue ends", isOn: Binding(
                    get: { appModel.settings.settings.autoplayRadio },
                    set: { value in
                        appModel.settings.update { $0.autoplayRadio = value }
                        appModel.playback.autoplayRadioEnabled = value
                    }
                ))
                .tint(Color.cadenceAccent)

                settingDivider
                HStack {
                    Text("Preview playback speed").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Playback speed", selection: Binding(
                        get: { appModel.settings.settings.playbackSpeed },
                        set: { value in
                            appModel.settings.update { $0.playbackSpeed = value }
                            appModel.playback.playbackSpeed = value
                        }
                    )) {
                        ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { speed in
                            Text(String(format: "%.2g×", speed)).tag(speed)
                        }
                    }
                    .frame(width: 130)
                }
                Text("Playback speed applies to local and catalog preview audio. YouTube Music website playback keeps its own controls and is not changed by this setting.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)

                HStack {
                    Text("Sleep timer").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Sleep timer", selection: setting(\.sleepTimer)) {
                        ForEach(SleepTimerOption.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .frame(width: 160)
                    Button("Start") { appModel.setSleepTimer(appModel.settings.settings.sleepTimer) }
                        .buttonStyle(.bordered)
                    if let timerText = appModel.playback.sleepTimerText {
                        Text(timerText).font(.caption.monospacedDigit()).foregroundStyle(Color.cadenceMutedInk)
                    }
                }

                settingDivider
                Toggle("Restore queue on launch", isOn: setting(\.restoreQueueOnLaunch))
                    .tint(Color.cadenceAccent)

                Text("Crossfade and gapless playback are not advertised here because the current preview and website playback engines do not expose reliable transition hooks. Web playback is controlled by music.youtube.com.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var appearanceCard: some View {
        SettingsGroup(title: "Appearance & accessibility", symbol: "circle.lefthalf.filled") {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Appearance").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Appearance", selection: setting(\.appearance)) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(width: 150)
                }
                HStack {
                    Text("Accent color").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Accent mode", selection: setting(\.accentMode)) {
                        ForEach(AccentMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(width: 150)
                }
                if appModel.settings.settings.accentMode == .fixed {
                    ColorPicker("Fixed accent", selection: fixedAccentBinding, supportsOpacity: false)
                        .accessibilityLabel("Choose fixed accent color")
                } else {
                    Text("Automatic accent follows the current artwork palette.")
                        .font(.caption)
                        .foregroundStyle(Color.cadenceMutedInk)
                }
                settingDivider
                Toggle("Reduce Motion", isOn: setting(\.reduceMotion)).tint(Color.cadenceAccent)
                Toggle("Reduce Transparency", isOn: setting(\.reduceTransparency)).tint(Color.cadenceAccent)
            }
        }
    }

    private var catalogCard: some View {
        SettingsGroup(title: "Catalog", symbol: "music.note.list") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Music region").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Region", selection: setting(\.region)) {
                        ForEach(["US", "GB", "CA", "AU", "IN", "NP"], id: \.self) { region in
                            Text(region).tag(region)
                        }
                    }
                    .frame(width: 120)
                    .accessibilityLabel("Catalog region")
                }
                Text("Catalog browsing uses YouTube Music's unofficial WEB_REMIX endpoints. Search and browse may change or be unavailable if YouTube changes its website interfaces. Full-length playback stays in the official website player.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var downloadsCard: some View {
        SettingsGroup(title: "Downloads & system integration", symbol: "arrow.down.circle") {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Download folder").foregroundStyle(Color.cadenceInk)
                        Text(appModel.settings.settings.downloadFolderURL.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.cadenceMutedInk)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Choose…", action: chooseDownloadFolder).buttonStyle(.bordered)
                }
                HStack {
                    Text("Concurrent downloads").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Stepper("\(appModel.settings.settings.maxConcurrentDownloads)", value: setting(\.maxConcurrentDownloads), in: 1...4)
                        .frame(width: 130)
                }
                Toggle("Completion notifications", isOn: Binding(
                    get: { appModel.settings.settings.notificationsEnabled },
                    set: { enabled in
                        if enabled {
                            Task {
                                let allowed = await appModel.notifications.requestAuthorization()
                                appModel.settings.update { $0.notificationsEnabled = allowed }
                            }
                        } else {
                            appModel.settings.update { $0.notificationsEnabled = false }
                        }
                    }
                ))
                .tint(Color.cadenceAccent)
                Toggle("Use system media keys and Now Playing", isOn: setting(\.mediaKeysEnabled))
                    .tint(Color.cadenceAccent)
                Toggle("Convert downloaded previews", isOn: setting(\.conversionEnabled))
                    .tint(Color.cadenceAccent)
                if appModel.settings.settings.conversionEnabled {
                    Picker("Output format", selection: setting(\.conversionFormat)) {
                        ForEach(ConversionFormat.allCases, id: \.self) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .frame(maxWidth: 220)
                    Text("M4A uses Apple's media frameworks. MP3/Opus conversion requires FFmpeg in a standard Homebrew or system path.")
                        .font(.caption)
                        .foregroundStyle(Color.cadenceMutedInk)
                }
                Text("Cadence downloads only explicit preview URLs. It does not download full subscription audio, bypass DRM, or cache YouTube streams.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privacyCard: some View {
        SettingsGroup(title: "Privacy", symbol: "lock.shield") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Likes, playlists, history, ratings, follows, and queue state are stored locally in Cadence's SQLite library. YouTube Music's account library is read-only; local changes are not synced back to the provider.")
                    .font(.subheadline)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Sign-in uses Google's official page in the shared WebKit session. OAuth verification alone does not create a YouTube Music playback session.")
                    .font(.subheadline)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var updatesCard: some View {
        SettingsGroup(title: "Updates", symbol: "arrow.triangle.2.circlepath") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(updateStatusText)
                        .font(.subheadline)
                        .foregroundStyle(Color.cadenceMutedInk)
                    Spacer()
                    if case .available = appModel.updates.status {
                        Button("View release") { appModel.updates.openLatestRelease() }
                            .buttonStyle(.bordered)
                    }
                    Button {
                        Task {
                            await appModel.updates.check(
                                repository: appModel.settings.settings.updaterRepository,
                                currentVersion: appVersion
                            )
                            appModel.settings.update { $0.lastUpdateCheck = .now }
                        }
                    } label: {
                        if case .checking = appModel.updates.status {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Check")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isCheckingForUpdates)
                }
                Text("Checks read public GitHub release metadata. Installation and signing follow the downloaded release instructions.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
            }
        }
    }

    private var storageCard: some View {
        SettingsGroup(title: "Local data", symbol: "externaldrive") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Listening history").foregroundStyle(Color.cadenceInk)
                        Text("\(appModel.library.history.count) recently played items")
                            .font(.caption).foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                    Button("Clear history", role: .destructive) { showClearHistoryAlert = true }
                        .buttonStyle(.bordered)
                        .disabled(appModel.library.history.isEmpty)
                }
                HStack {
                    Text("Downloaded preview storage").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: appModel.downloadStorageBytes, countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.cadenceMutedInk)
                }
                if let error = appModel.library.lastPersistenceError {
                    Label("Storage warning: \(error)", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Toggle("Smart downloads for Loved preview tracks", isOn: Binding(
                    get: { appModel.settings.settings.smartDownloads },
                    set: { value in
                        appModel.settings.update { $0.smartDownloads = value }
                        if value { appModel.refreshSmartDownloads() }
                    }
                ))
                .tint(Color.cadenceAccent)
                HStack {
                    Text("Smart-download storage cap").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Stepper("\(appModel.settings.settings.downloadStorageCapMB) MB", value: Binding(
                        get: { appModel.settings.settings.downloadStorageCapMB },
                        set: { value in
                            appModel.settings.update { $0.downloadStorageCapMB = value }
                            appModel.refreshSmartDownloads()
                        }
                    ), in: 50...5000, step: 50)
                }
                Text("Smart downloads are local preview files only. The cap is best-effort and does not limit normal manual downloads.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
            }
        }
    }

    private var shortcutsCard: some View {
        SettingsGroup(title: "Keyboard shortcuts", symbol: "keyboard") {
            HStack {
                Text("Show the complete keyboard shortcut reference")
                    .font(.subheadline)
                    .foregroundStyle(Color.cadenceInk)
                Spacer()
                Button("View shortcuts…") { showShortcuts = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var settingDivider: some View {
        Divider().overlay(Color.primary.opacity(0.08))
    }

    private var accountStatus: String {
        guard let session = appModel.authentication.state.session else { return "Sign in to YouTube Music" }
        if session.method == .oauth { return "Google account verified — YouTube Music is not connected" }
        return session.email ?? "YouTube Music website session connected"
    }

    private var accountFootnote: String {
        if let message = appModel.authentication.statusMessage { return message }
        if appModel.authentication.state.session?.method == .oauth {
            return "OAuth verifies Google only; sign in through the YouTube Music WebKit flow to use the shared website session."
        }
        return "The account library is read-only. Likes and playlists in Cadence are stored locally."
    }

    private var updateStatusText: String {
        switch appModel.updates.status {
        case .idle: "Current version: \(appVersion)"
        case .checking: "Checking GitHub…"
        case .upToDate(let version): "Cadence \(version) is up to date."
        case .available(let version, _): "Cadence \(version) is available."
        case .failed(let error): error
        }
    }

    private var isCheckingForUpdates: Bool {
        if case .checking = appModel.updates.status { return true }
        return false
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    private var fixedAccentBinding: Binding<Color> {
        Binding(
            get: { Color(palette: appModel.settings.settings.fixedAccentColor ?? AlbumPalette.fallback.accent) },
            set: { color in
                let ns = NSColor(color).usingColorSpace(.deviceRGB) ?? NSColor(color)
                let hex = String(
                    format: "#%02X%02X%02X",
                    Int((ns.redComponent * 255).rounded()),
                    Int((ns.greenComponent * 255).rounded()),
                    Int((ns.blueComponent * 255).rounded())
                )
                appModel.settings.update { $0.fixedAccentHex = hex }
            }
        )
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { appModel.settings.settings[keyPath: keyPath] },
            set: { value in appModel.settings.update { $0[keyPath: keyPath] = value } }
        )
    }

    private func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a download folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            appModel.settings.update { $0.downloadFolderPath = url.path }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.headline.weight(.semibold))
                .foregroundStyle(Color.cadenceAccent)
                .padding(.leading, 5)
            SurfaceCard { content }
        }
    }
}

private struct ShortcutEntry: Identifiable {
    var id: String { keys }
    let keys: String
    let action: String
}

private struct ShortcutsReferenceView: View {
    @Environment(\.dismiss) private var dismiss

    private let shortcuts: [ShortcutEntry] = [
        ShortcutEntry(keys: "⌘1", action: "Home"),
        ShortcutEntry(keys: "⌘2", action: "Search"),
        ShortcutEntry(keys: "⌘3", action: "Library"),
        ShortcutEntry(keys: "⌘4", action: "Downloads"),
        ShortcutEntry(keys: "⌘5", action: "Settings"),
        ShortcutEntry(keys: "Space", action: "Play / pause"),
        ShortcutEntry(keys: "⌘→", action: "Next track"),
        ShortcutEntry(keys: "⌘←", action: "Previous track"),
        ShortcutEntry(keys: "⌘⇧L", action: "Lyrics"),
        ShortcutEntry(keys: "⌘⇧P", action: "Show Now Playing"),
        ShortcutEntry(keys: "⌘⇧Q", action: "Show Queue"),
        ShortcutEntry(keys: "⌘L", action: "Love current track"),
        ShortcutEntry(keys: "⌘⇧R", action: "Start radio from current track"),
        ShortcutEntry(keys: "⌘F", action: "Search")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Keyboard Shortcuts").font(.title2.bold()).foregroundStyle(Color.cadenceInk)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            SurfaceCard {
                VStack(spacing: 0) {
                    ForEach(shortcuts) { entry in
                        HStack {
                            Text(entry.action).foregroundStyle(Color.cadenceInk)
                            Spacer()
                            Text(entry.keys)
                                .font(.system(.body, design: .monospaced).weight(.medium))
                                .foregroundStyle(Color.cadenceMutedInk)
                        }
                        .padding(.vertical, 8)
                        if entry.id != shortcuts.last?.id { Divider().overlay(Color.primary.opacity(0.08)) }
                    }
                }
            }
            Text("Keyboard playback commands work when Cadence is active. Media key support depends on macOS system media controls.")
                .font(.caption)
                .foregroundStyle(Color.cadenceMutedInk)
        }
        .padding(24)
        .frame(minWidth: 440, minHeight: 480)
        .background(Color.cadenceCanvas)
    }
}
