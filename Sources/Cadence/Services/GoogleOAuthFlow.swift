import AppKit
import CryptoKit
import Foundation
import Network
import Security

struct GoogleOAuthTokens: Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
    let email: String
}

/// Google OAuth authorization-code flow for a native macOS app.
/// Opens the user's default browser (never an embedded web view), uses PKCE,
/// binds a one-shot callback listener to IPv4 loopback, validates `state`, and
/// exchanges the code without a client secret (Desktop OAuth client type).
@MainActor
final class GoogleOAuthFlow {
    private let session: URLSession
    private let timeout: Duration = .seconds(180)

    init(session: URLSession = .shared) { self.session = session }

    func authorize(clientID: String) async throws -> GoogleOAuthTokens {
        let cleanedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanedClientID.contains(".apps.googleusercontent.com") else {
            throw AuthError.missingClientID
        }

        let verifier = try Self.randomURLSafeString(byteCount: 32)
        let challenge = Self.base64URL(Array(SHA256.hash(data: Data(verifier.utf8))))
        let state = try Self.randomURLSafeString(byteCount: 24)
        let listener = try LoopbackOAuthListener()
        let redirectURI = try await listener.start()

        guard var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth") else {
            listener.stop()
            throw AuthError.network("Could not create Google's authorization URL.")
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: cleanedClientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email https://www.googleapis.com/auth/youtube.readonly"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        guard let authorizationURL = components.url else {
            listener.stop()
            throw AuthError.network("Could not create Google's authorization URL.")
        }
        guard NSWorkspace.shared.open(authorizationURL) else {
            listener.stop()
            throw AuthError.network("Could not open your default browser.")
        }

        let callback: [String: String]
        do {
            let timeout = self.timeout
            callback = try await withThrowingTaskGroup(of: [String: String].self) { group in
                group.addTask { try await listener.waitForCallback() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw AuthError.network("Sign-in timed out. Try again.")
                }
                guard let first = try await group.next() else {
                    throw AuthError.network("The sign-in callback did not return.")
                }
                group.cancelAll()
                return first
            }
        } catch {
            listener.stop()
            throw error
        }
        listener.stop()

        guard callback["state"] == state else {
            throw AuthError.network("Google sign-in state did not match. Please try again.")
        }
        if let providerError = callback["error"] {
            if providerError == "access_denied" { throw AuthError.cancelled }
            throw AuthError.network("Google sign-in returned: \(providerError)")
        }
        guard let code = callback["code"], !code.isEmpty else {
            throw AuthError.network("Google did not return an authorization code.")
        }

        let tokenResponse = try await exchange(
            code: code,
            clientID: cleanedClientID,
            redirectURI: redirectURI,
            verifier: verifier
        )
        let profile = try await fetchProfile(accessToken: tokenResponse.accessToken)
        return GoogleOAuthTokens(
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken,
            expiresAt: tokenResponse.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) },
            email: profile.email
        )
    }

    private func exchange(
        code: String,
        clientID: String,
        redirectURI: URL,
        verifier: String
    ) async throws -> GoogleTokenResponse {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw AuthError.tokenExchangeFailed("Could not create Google's token URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded([
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI.absoluteString
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(GoogleOAuthErrorResponse.self, from: data).errorDescription)
                ?? "Google's token exchange failed. Check that this is a Desktop OAuth client ID."
            throw AuthError.tokenExchangeFailed(detail)
        }
        do {
            return try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
        } catch {
            throw AuthError.tokenExchangeFailed("Google returned an incomplete token response.")
        }
    }

    func refresh(refreshToken: String, clientID: String) async throws -> GoogleOAuthTokens {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw AuthError.tokenExchangeFailed("Could not create Google's token URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded([
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AuthError.network("Google returned an invalid token refresh response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let googleError = try? JSONDecoder().decode(GoogleOAuthErrorResponse.self, from: data)
            if googleError?.error == "invalid_grant" {
                throw AuthError.sessionExpired
            }
            throw AuthError.network(googleError?.errorDescription ?? "Google token refresh failed (HTTP \(http.statusCode)).")
        }
        guard let tokenResponse = try? JSONDecoder().decode(GoogleTokenResponse.self, from: data) else {
            throw AuthError.tokenExchangeFailed("Google returned an incomplete refresh response.")
        }
        let profile = try await fetchProfile(accessToken: tokenResponse.accessToken)
        return GoogleOAuthTokens(
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken ?? refreshToken,
            expiresAt: tokenResponse.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) },
            email: profile.email
        )
    }

    private func fetchProfile(accessToken: String) async throws -> GoogleProfile {
        guard let url = URL(string: "https://openidconnect.googleapis.com/v1/userinfo") else {
            throw AuthError.network("Could not create Google's profile URL.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let profile = try? JSONDecoder().decode(GoogleProfile.self, from: data),
              profile.emailVerified else {
            throw AuthError.network("Google authorized the token but did not verify an account email.")
        }
        return profile
    }

    private static func randomURLSafeString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            throw AuthError.network("Could not generate secure OAuth state. Try again.")
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL<D: DataProtocol>(_ data: D) -> String {
        Data(data).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncoded(_ values: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = values.keys.sorted().map { URLQueryItem(name: $0, value: values[$0]) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }
}

private struct GoogleTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

private struct GoogleProfile: Decodable {
    let email: String
    let emailVerified: Bool

    private enum CodingKeys: String, CodingKey {
        case email
        case emailVerified = "email_verified"
    }
}

private struct GoogleOAuthErrorResponse: Decodable {
    let error: String?
    let errorDescription: String?

    private enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}

/// One-shot HTTP callback server. The listener is bound only to loopback and
/// always returns a small confirmation page instead of forwarding credentials.
private final class LoopbackOAuthListener: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.cadence.google-oauth-loopback")
    private let lock = NSLock()
    private var callbackContinuation: CheckedContinuation<[String: String], Error>?
    private var callbackResult: Result<[String: String], Error>?
    private var readyContinuation: CheckedContinuation<URL, Error>?
    private var didFinish = false

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            readyContinuation = continuation
            lock.unlock()

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    guard let port = self.listener.port,
                          let redirect = URL(string: "http://127.0.0.1:\(port.rawValue)/oauth2redirect") else {
                        self.finishReady(.failure(AuthError.network("Could not bind the local sign-in callback.")))
                        return
                    }
                    self.finishReady(.success(redirect))
                case .failed(let error):
                    self.finishReady(.failure(AuthError.network("Could not start the local sign-in callback: \(error.localizedDescription)")))
                    self.finishCallback(.failure(AuthError.network("The local sign-in callback stopped.")))
                case .cancelled:
                    self.finishCallback(.failure(AuthError.cancelled))
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.handle(connection)
            }
            listener.start(queue: queue)
        }
    }

    func waitForCallback() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let callbackResult {
                    lock.unlock()
                    continuation.resume(with: callbackResult)
                    return
                }
                callbackContinuation = continuation
                lock.unlock()
            }
        } onCancel: {
            self.finishCallback(.failure(AuthError.cancelled))
        }
    }

    func stop() { listener.cancel() }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            guard let self else { connection.cancel(); return }
            var combined = buffer
            if let data { combined.append(data) }
            if let headerEnd = combined.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(decoding: combined[..<headerEnd.lowerBound], as: UTF8.self)
                self.respond(to: connection, requestHeader: header)
            } else if complete || error != nil || combined.count > 32_768 {
                self.send(connection, status: "400 Bad Request", message: "Sign-in callback was invalid. You can close this browser tab.")
                self.finishCallback(.failure(AuthError.network("The local sign-in callback was malformed.")))
            } else {
                self.receive(connection, buffer: combined)
            }
        }
    }

    private func respond(to connection: NWConnection, requestHeader: String) {
        guard let requestLine = requestHeader.components(separatedBy: "\r\n").first,
              let path = requestLine.split(separator: " ").dropFirst().first,
              let components = URLComponents(string: "http://127.0.0.1\(path)"),
              components.path == "/oauth2redirect" else {
            send(connection, status: "404 Not Found", message: "This is not a Cadence sign-in callback. You can close this tab.")
            return
        }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { values[item.name] = value }
        }
        send(connection, status: "200 OK", message: "Google sign-in returned to Cadence. You can close this tab.")
        finishCallback(.success(values))
    }

    private func send(_ connection: NWConnection, status: String, message: String) {
        let body = "<!doctype html><html><meta charset=\"utf-8\"><title>Cadence</title><body style=\"font:16px system-ui;max-width:38rem;margin:4rem auto;padding:0 1rem\"><h2>Cadence</h2><p>\(message)</p></body></html>"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func finishReady(_ result: Result<URL, Error>) {
        lock.lock()
        let continuation = readyContinuation
        readyContinuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    private func finishCallback(_ result: Result<[String: String], Error>) {
        lock.lock()
        guard !didFinish else { lock.unlock(); return }
        didFinish = true
        callbackResult = result
        let continuation = callbackContinuation
        callbackContinuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
