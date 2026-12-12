import SwiftUI
import WebKit

struct YouTubeMusicLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel
    @State private var message = "Sign in on Google's official page. Cadence never sees or stores your password."

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "music.note.list")
                    .font(.title2)
                    .foregroundStyle(Color.cadenceAccent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sign in to YouTube Music")
                        .font(.headline)
                        .foregroundStyle(Color.cadenceInk)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color.cadenceMutedInk)
                        .lineLimit(2)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(14)
            .background(Color.cadenceSurface)

            YouTubeMusicLoginWebView(
                authentication: appModel.authentication,
                onStatus: { message = $0 },
                onSignedIn: { dismiss() }
            )
            .frame(minWidth: 620, minHeight: 500)
        }
        .frame(minWidth: 620, minHeight: 540)
        .background(Color.cadenceCanvas)
        .accessibilityLabel("YouTube Music sign-in")
    }
}

private struct YouTubeMusicLoginWebView: NSViewRepresentable {
    let authentication: AuthenticationService
    let onStatus: (String) -> Void
    let onSignedIn: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(authentication: authentication, onStatus: onStatus, onSignedIn: onSignedIn)
    }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(
            frame: .zero,
            configuration: YouTubeMusicWebKitSession.shared.makeConfiguration()
        )
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = YouTubeMusicWebKitSession.userAgent
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
        webView.isInspectable = true
        #endif
        var components = URLComponents(string: "https://accounts.google.com/ServiceLogin")
        components?.queryItems = [
            URLQueryItem(name: "service", value: "youtube"),
            URLQueryItem(name: "uilel", value: "3"),
            URLQueryItem(name: "passive", value: "true"),
            URLQueryItem(name: "continue", value: "https://music.youtube.com/")
        ]
        if let url = components?.url {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onStatus = onStatus
        context.coordinator.onSignedIn = onSignedIn
        if webView.navigationDelegate !== context.coordinator {
            webView.navigationDelegate = context.coordinator
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let authentication: AuthenticationService
        var onStatus: (String) -> Void
        var onSignedIn: () -> Void
        private var isCheckingCookies = false
        private var didComplete = false

        init(
            authentication: AuthenticationService,
            onStatus: @escaping (String) -> Void,
            onSignedIn: @escaping () -> Void
        ) {
            self.authentication = authentication
            self.onStatus = onStatus
            self.onSignedIn = onSignedIn
        }

        func webView(_ webView: WKWebView, webContentProcessDidTerminate: WKWebView) {
            // Recover from a terminated WebKit process instead of a blank login page.
            if let url = webView.url { webView.load(URLRequest(url: url)) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !didComplete,
                  webView.url?.scheme == "https" else { return }
            if webView.url?.host?.lowercased() == "accounts.google.com" {
                reportGoogleBlockIfPresent(in: webView)
                return
            }
            guard webView.url?.host?.lowercased() == "music.youtube.com",
                  !isCheckingCookies else { return }
            isCheckingCookies = true
            onStatus("Checking the YouTube Music session…")
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isCheckingCookies = false }
                let cookies = await YouTubeMusicWebKitSession.shared.validYouTubeAuthCookies()
                do {
                    try self.authentication.completeYouTubeMusicLogin(cookies: cookies)
                    self.didComplete = true
                    self.onStatus("YouTube Music session connected.")
                    self.onSignedIn()
                } catch let error as AuthError where error == .invalidCookies {
                    self.onStatus("The page loaded, but Google sign-in was not detected. Finish signing in, then wait for YouTube Music to load.")
                } catch {
                    self.onStatus("YouTube Music loaded, but saving the sign-in session failed: \(error.localizedDescription)")
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportNavigationError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportNavigationError(error)
        }

        private func reportGoogleBlockIfPresent(in webView: WKWebView) {
            webView.evaluateJavaScript("document.body ? document.body.innerText.slice(0, 4000) : ''") { [weak self] result, _ in
                guard let text = result as? String else { return }
                let lower = text.lowercased()
                if lower.contains("may not be secure")
                    || lower.contains("couldn't sign you in")
                    || lower.contains("could not sign you in") {
                    self?.onStatus("Google blocked sign-in in this embedded page. Close this and try again.")
                }
            }
        }

        private func reportNavigationError(_ error: Error) {
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else { return }
            onStatus("Sign-in page failed to load: \(error.localizedDescription)")
        }
    }
}
