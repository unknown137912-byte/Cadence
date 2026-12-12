import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var appModel
    @State private var showAccountSheet = false
    @State private var showClearHistoryAlert = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Settings")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Color.cadenceInk)
                    Text("Your listening, your controls.")
                        .foregroundStyle(Color.cadenceMutedInk)
                }

                accountCard
                playbackCard
                catalogCard
                downloadsCard
                privacyCard
                updatesCard
                storageCard
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 42)
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showAccountSheet) { AuthenticationView() }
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
    }

    private var accountCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("YouTube Music account", systemImage: "person.crop.circle")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(accountStatus).font(.subheadline.weight(.semibold)).foregroundStyle(Color.cadenceInk)
                        Text(accountFootnote).font(.caption).foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                    Button(appModel.authentication.state.isSignedIn ? "Manage" : "Sign in to YouTube Music") {
                        showAccountSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var playbackCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                Label("Playback", systemImage: "speaker.wave.2")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                HStack {
                    Text("Default volume").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Slider(value: Binding(
                        get: { appModel.playback.volume },
                        set: { value in
                            appModel.playback.volume = value
                            appModel.settings.update { $0.volume = value }
                        }
                    ), in: 0...1)
                    .frame(width: 180)
                    .accessibilityLabel("Default playback volume")
                    Text("\(Int(appModel.playback.volume * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.cadenceMutedInk)
                        .frame(width: 36, alignment: .trailing)
                }
                Divider().overlay(.white.opacity(0.08))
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
                )).tint(Color.cadenceAccent)
                Toggle("Restore queue on launch", isOn: setting(\.restoreQueueOnLaunch)).tint(Color.cadenceAccent)
            }
        }
    }

    private var catalogCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("YouTube Music & appearance", systemImage: "music.note.list")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                HStack {
                    Text("Music region").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Storefront", selection: setting(\.region)) {
                        ForEach(["US", "GB", "CA", "AU", "IN", "NP"], id: \.self) { region in
                            Text(region).tag(region)
                        }
                    }
                    .frame(width: 120)
                    .accessibilityLabel("Catalog storefront country")
                }
                HStack {
                    Text("Appearance").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Picker("Appearance", selection: setting(\.appearance)) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .frame(width: 140)
                }
                Text("Home, search, and collection browsing use YouTube Music's unofficial WEB_REMIX catalog endpoints. Full-length audio is played only by the official music.youtube.com website in WebKit. YouTube may change these web interfaces or require an eligible account/region.")
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var downloadsCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Downloads & notifications", systemImage: "arrow.down.circle")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Download folder").foregroundStyle(Color.cadenceInk)
                        Text(appModel.settings.settings.downloadFolderURL.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.cadenceMutedInk)
                            .lineLimit(1)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Choose…", action: chooseDownloadFolder).buttonStyle(.bordered)
                }
                HStack {
                    Text("Concurrent downloads").foregroundStyle(Color.cadenceInk)
                    Spacer()
                    Stepper("\(appModel.settings.settings.maxConcurrentDownloads)", value: setting(\.maxConcurrentDownloads), in: 1...4)
                        .frame(width: 125)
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
                )).tint(Color.cadenceAccent)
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
                    Text("M4A uses Apple media frameworks. MP3/Opus conversion needs FFmpeg installed in /opt/homebrew/bin, /usr/local/bin, or /usr/bin.")
                        .font(.caption).foregroundStyle(Color.cadenceMutedInk)
                }
                Text("Downloads save public preview files only. Cadence does not bypass DRM or cache subscription streams.")
                    .font(.caption).foregroundStyle(Color.cadenceMutedInk)
            }
        }
    }

    private var privacyCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Privacy & credentials", systemImage: "lock.shield")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                Text("Account secrets are stored in macOS Keychain. Cadence does not collect passwords. Session credentials are not verified until a provider sign-in flow is configured.")
                    .font(.subheadline).foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Likes, playlists, history, settings, download records, and queue state are stored locally in a versioned SQLite database in Application Support.")
                    .font(.subheadline).foregroundStyle(Color.cadenceMutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var updatesCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Updates", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
                HStack {
                    Text(updateStatusText).font(.subheadline).foregroundStyle(Color.cadenceMutedInk)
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
                Text("Update checks read public GitHub release metadata. Installation and signing are handled by the downloaded release instructions.")
                    .font(.caption).foregroundStyle(Color.cadenceMutedInk)
            }
        }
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

    private var storageCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Local data", systemImage: "externaldrive")
                    .font(.headline).foregroundStyle(Color.cadenceInk)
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
                if let error = appModel.library.lastPersistenceError {
                    Label("Storage warning: \(error)", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var accountStatus: String {
        guard let session = appModel.authentication.state.session else { return "Not connected" }
        if session.method == .oauth { return "Google OAuth only — YouTube Music session not connected" }
        return session.email ?? "YouTube Music website session connected"
    }

    private var accountFootnote: String {
        if let message = appModel.authentication.statusMessage { return message }
        if appModel.authentication.state.session?.method == .oauth {
            return "OAuth tokens verify Google only; they are not used for YouTube Music catalog or playback. Sign in through the YouTube Music WebKit flow instead."
        }
        return "Sign in on Google's official page inside the shared YouTube Music WebKit session."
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
