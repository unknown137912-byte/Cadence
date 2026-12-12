import Foundation

enum AuthMethod: String, Codable, Hashable, Sendable {
    case cookies
    case oauth
}

struct AccountSession: Hashable, Codable, Sendable {
    let method: AuthMethod
    let email: String?
    let accessToken: String?
    let refreshToken: String?
    let expiresAt: Date?
    let createdAt: Date

    init(
        method: AuthMethod,
        email: String? = nil,
        accessToken: String? = nil,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        createdAt: Date = .now
    ) {
        self.method = method
        self.email = email
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.createdAt = createdAt
    }

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= Date().addingTimeInterval(60)
    }
}

enum AuthState: Equatable, Sendable {
    case signedOut
    case signingIn
    case signedIn(AccountSession)
    case failed(String)

    var session: AccountSession? {
        if case .signedIn(let session) = self { return session }
        return nil
    }

    var isSignedIn: Bool { session != nil }
}

enum AuthError: LocalizedError, Equatable, Sendable {
    case invalidCookies
    case sessionExpired
    case network(String)
    case cancelled
    case missingClientID
    case tokenExchangeFailed(String)
    case keychain(String)

    var errorDescription: String? {
        switch self {
        case .invalidCookies:
            "A valid YouTube Music website session was not detected. Complete Google sign-in and try again."
        case .sessionExpired:
            "Your session expired. Please sign in again."
        case .network(let message): message
        case .cancelled: "Sign-in was cancelled."
        case .missingClientID:
            "Enter your Google OAuth client ID in Settings to enable OAuth sign-in."
        case .tokenExchangeFailed(let message): message
        case .keychain(let message): message
        }
    }
}
