import SwiftUI

struct AuthenticationView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var showYouTubeLogin = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("YouTube Music account", systemImage: "person.crop.circle.badge.checkmark")
                .font(.title2.bold())
                .foregroundStyle(Color.cadenceInk)

            Text("Sign in through Google's official page inside a secure WebKit session. The same session is used by YouTube Music's website player and personalized catalog. Cadence never asks for or reads your Google password.")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
                .fixedSize(horizontal: false, vertical: true)

            accountStatus

            Button { showYouTubeLogin = true } label: {
                Label(
                    appModel.authentication.state.session?.method == .cookies
                        ? "Switch YouTube account" : "Sign in to YouTube Music",
                    systemImage: "person.crop.circle.badge.checkmark"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryActionButtonStyle())

            Label("Playback runs on music.youtube.com in WebKit using your account's own access and subscription. Cadence does not extract audio streams or bypass YouTube restrictions.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(Color.cadenceMutedInk)
                .fixedSize(horizontal: false, vertical: true)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if appModel.authentication.state.isSignedIn {
                    Button("Sign out") {
                        Task { @MainActor in
                            await appModel.signOutYouTubeMusic()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 540)
        .background(Color.cadenceCanvas)
        .sheet(isPresented: $showYouTubeLogin) {
            YouTubeMusicLoginView()
                .environment(appModel)
                .onDisappear {
                    if case .failed(let message) = appModel.authentication.state {
                        errorMessage = message
                    } else {
                        errorMessage = nil
                    }
                }
        }
        .accessibilityLabel("YouTube Music account settings")
    }

    @ViewBuilder
    private var accountStatus: some View {
        switch appModel.authentication.state {
        case .signedOut:
            Label("Not signed in", systemImage: "person.crop.circle")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceMutedInk)
        case .signingIn:
            Label("Signing in with Google…", systemImage: "arrow.triangle.2.circlepath")
                .font(.subheadline)
                .foregroundStyle(Color.cadenceAccent)
        case .signedIn(let session):
            SurfaceCard {
                HStack(spacing: 10) {
                    Image(systemName: session.method == .cookies ? "checkmark.seal.fill" : "exclamationmark.circle")
                        .foregroundStyle(session.method == .cookies ? Color.cadenceAccent : .orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.method == .cookies
                            ? (session.email ?? "YouTube Music website session connected")
                            : "Google OAuth does not sign in to YouTube Music")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.cadenceInk)
                        Text(session.method == .cookies
                            ? "Website session available to catalog and player"
                            : "Use the YouTube Music sign-in button to create the shared website session")
                            .font(.caption)
                            .foregroundStyle(Color.cadenceMutedInk)
                    }
                    Spacer()
                }
            }
            if let statusMessage = appModel.authentication.statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(Color.cadenceMutedInk)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
