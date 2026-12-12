import Foundation
import Observation

/// Google account/session coordinator. OAuth runs in the system browser with
/// PKCE and a temporary localhost callback; secrets live only in Keychain.
@MainActor
@Observable
final class AuthenticationService {
    private(set) var state: AuthState = .signedOut
    private(set) var statusMessage: String?

    @ObservationIgnored private let keychain: KeychainStore
    @ObservationIgnored private let googleOAuth: GoogleOAuthFlow
    private let credentialKey = "provider_session"

    init(
        keychain: KeychainStore? = nil,
        googleOAuth: GoogleOAuthFlow? = nil
    ) {
        self.keychain = keychain ?? KeychainStore()
        self.googleOAuth = googleOAuth ?? GoogleOAuthFlow()
        restoreSession()
    }

    func signInWithGoogle(clientID: String) async throws {
        let previousState = state
        state = .signingIn
        statusMessage = "Opening Google sign-in in your browser…"
        do {
            let tokens = try await googleOAuth.authorize(clientID: clientID)
            try saveOAuthSession(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                expiresAt: tokens.expiresAt,
                email: tokens.email
            )
            statusMessage = "Google verified \(tokens.email). Credentials are stored securely in Keychain."
        } catch {
            if let authError = error as? AuthError, authError == .cancelled {
                state = previousState
                statusMessage = "Google sign-in was cancelled."
                throw authError
            }
            if previousState.isSignedIn {
                state = previousState
                statusMessage = "Google sign-in failed: \(error.localizedDescription)"
            } else {
                state = .failed(error.localizedDescription)
                statusMessage = nil
            }
            throw error
        }
    }

    func refreshGoogleSession(clientID: String) async throws {
        guard let current = state.session, current.method == .oauth else { return }
        guard let refreshToken = keychain.load(key: "oauth_refresh_token") else {
            signOut()
            state = .failed(AuthError.sessionExpired.localizedDescription)
            throw AuthError.sessionExpired
        }
        do {
            let tokens = try await googleOAuth.refresh(refreshToken: refreshToken, clientID: clientID)
            try saveOAuthSession(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                expiresAt: tokens.expiresAt,
                email: tokens.email
            )
            statusMessage = "Google account verified \(tokens.email)."
        } catch let error as AuthError where error == .sessionExpired {
            signOut()
            state = .failed(AuthError.sessionExpired.localizedDescription)
            throw error
        } catch {
            state = .signedIn(current)
            statusMessage = "Could not refresh the Google session: \(error.localizedDescription)"
            throw error
        }
    }

    /// Store user-provided provider cookies in the Keychain. They are never
    /// written to logs, preferences, SQLite, or the network by this method.
    func saveCookieSession(sapisid: String, secure3PSID: String, email: String? = nil) throws {
        let first = sapisid.trimmingCharacters(in: .whitespacesAndNewlines)
        let second = secure3PSID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard first.count >= 8, second.count >= 8 else { throw AuthError.invalidCookies }
        state = .signingIn
        do {
            try keychain.save(key: "cookie_sapisid", value: first)
            try keychain.save(key: "cookie_secure_3psid", value: second)
            try? keychain.delete(key: "oauth_access_token")
            try? keychain.delete(key: "oauth_refresh_token")
            let session = AccountSession(method: .cookies, email: email)
            try keychain.saveJSON(key: credentialKey, value: session)
            state = .signedIn(session)
            statusMessage = "Session credentials saved securely in Keychain. Cadence has not verified them with the provider."
        } catch {
            try? keychain.delete(key: "cookie_sapisid")
            try? keychain.delete(key: "cookie_secure_3psid")
            try? keychain.delete(key: credentialKey)
            state = .failed(error.localizedDescription)
            throw AuthError.keychain(error.localizedDescription)
        }
    }

    /// Stores OAuth tokens issued by a configured external OAuth flow. The
    /// token values are written only to Keychain.
    func saveOAuthSession(
        accessToken: String,
        refreshToken: String?,
        expiresAt: Date?,
        email: String? = nil
    ) throws {
        let access = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty else { throw AuthError.tokenExchangeFailed("Access token is empty.") }
        let session = AccountSession(
            method: .oauth, email: email, accessToken: nil,
            refreshToken: nil, expiresAt: expiresAt
        )
        do {
            try keychain.save(key: "oauth_access_token", value: access)
            if let refreshToken {
                try keychain.save(key: "oauth_refresh_token", value: refreshToken)
            } else {
                try? keychain.delete(key: "oauth_refresh_token")
            }
            try? keychain.delete(key: "cookie_sapisid")
            try? keychain.delete(key: "cookie_secure_3psid")
            try keychain.saveJSON(key: credentialKey, value: session)
            state = .signedIn(session)
            statusMessage = "OAuth credentials saved securely in Keychain."
        } catch {
            try? keychain.delete(key: "oauth_access_token")
            try? keychain.delete(key: "oauth_refresh_token")
            try? keychain.delete(key: credentialKey)
            state = .failed(error.localizedDescription)
            throw AuthError.keychain(error.localizedDescription)
        }
    }

    func completeYouTubeMusicLogin(cookies: [HTTPCookie]) throws {
        let now = Date()
        let valid = cookies.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let isGoogleDomain = domain == "google.com" || domain.hasSuffix(".google.com")
                || domain == "youtube.com" || domain.hasSuffix(".youtube.com")
            let isAuthCookie = ["SAPISID", "__Secure-3PAPISID"].contains(cookie.name)
                || ["SID", "__Secure-3PSID"].contains(cookie.name)
            return isGoogleDomain && isAuthCookie && (cookie.expiresDate.map { $0 > now } ?? true)
        }
        let names = Set(valid.map(\.name))
        guard names.contains("SAPISID") || names.contains("__Secure-3PAPISID"),
              names.contains("SID") || names.contains("__Secure-3PSID"),
              let sapisid = valid.first(where: { $0.name == "__Secure-3PAPISID" })?.value
                ?? valid.first(where: { $0.name == "SAPISID" })?.value,
              let secureSession = valid.first(where: { $0.name == "__Secure-3PSID" })?.value
                ?? valid.first(where: { $0.name == "SID" })?.value else {
            throw AuthError.invalidCookies
        }
        try saveCookieSession(sapisid: sapisid, secure3PSID: secureSession)
        statusMessage = "YouTube Music is connected through the shared WebKit data store. Selected authentication values are stored in Keychain."
    }

    func refreshYouTubeMusicSession() async {
        let cookies = await YouTubeMusicWebKitSession.shared.validYouTubeAuthCookies()
        let names = Set(cookies.map(\.name))
        let hasSapisid = names.contains("SAPISID") || names.contains("__Secure-3PAPISID")
        let hasSession = names.contains("SID") || names.contains("__Secure-3PSID")
        guard hasSapisid && hasSession else {
            if state.session?.method == .cookies {
                signOut()
                statusMessage = "Your YouTube Music website session has expired. Sign in again."
            }
            return
        }
        do {
            try completeYouTubeMusicLogin(cookies: cookies)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func signOut() {
        for key in [credentialKey, "cookie_sapisid", "cookie_secure_3psid", "oauth_access_token", "oauth_refresh_token"] {
            try? keychain.delete(key: key)
        }
        state = .signedOut
        statusMessage = "Signed out."
    }

    private func restoreSession() {
        guard let session = keychain.loadJSON(key: credentialKey, type: AccountSession.self) else {
            state = .signedOut
            return
        }
        if session.isExpired, session.method == .cookies {
            signOut()
            state = .failed(AuthError.sessionExpired.localizedDescription)
        } else {
            // OAuth sessions may have a refresh token; preserve the account
            // summary until the caller refreshes through Google's token API.
            state = .signedIn(session)
            if session.isExpired {
                statusMessage = "Google access token needs refresh. Reconnect or refresh your account."
            }
        }
    }
}
