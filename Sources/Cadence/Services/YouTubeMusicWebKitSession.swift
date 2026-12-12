import Foundation
import WebKit

/// Shared persistent WebKit data store for Google sign-in and music.youtube.com
/// playback. Keeping login and playback on the same store lets Google's own
/// site manage the user's session; Cadence never reads passwords.
@MainActor
final class YouTubeMusicWebKitSession {
    static let shared = YouTubeMusicWebKitSession()
    static let musicOrigin = "https://music.youtube.com"
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    let dataStore: WKWebsiteDataStore
    private let authCookieNames: Set<String> = [
        "SAPISID", "__Secure-3PAPISID", "SID", "__Secure-3PSID", "HSID", "SSID",
        "APISID", "LOGIN_INFO", "SIDCC", "__Secure-3PSIDCC", "__Secure-3PSIDTS"
    ]

    init(dataStore: WKWebsiteDataStore = .default()) {
        self.dataStore = dataStore
    }

    func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    func validYouTubeAuthCookies() async -> [HTTPCookie] {
        let now = Date()
        return await allCookies().filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let isGoogleDomain = domain == "google.com" || domain.hasSuffix(".google.com")
                || domain == "youtube.com" || domain.hasSuffix(".youtube.com")
            return isGoogleDomain && authCookieNames.contains(cookie.name)
                && (cookie.expiresDate.map { $0 > now } ?? true)
        }
    }

    func isSignedIn() async -> Bool {
        let cookies = await validYouTubeAuthCookies()
        let names = Set(cookies.map(\.name))
        let hasSAPISID = names.contains("SAPISID") || names.contains("__Secure-3PAPISID")
        let hasSID = names.contains("SID") || names.contains("__Secure-3PSID")
        return hasSAPISID && hasSID
    }

    func cookieHeader(for host: String = "music.youtube.com") async -> String? {
        let host = host.lowercased()
        let cookies = await allCookies().filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let matches = host == domain || host.hasSuffix(".\(domain)")
            let isExpired = cookie.expiresDate.map { $0 <= Date() } ?? false
            return matches && !isExpired
        }
        return cookies.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
    }

    func sapisid() async -> String? {
        let cookies = await validYouTubeAuthCookies()
        return cookies.first(where: { $0.name == "__Secure-3PAPISID" })?.value
            ?? cookies.first(where: { $0.name == "SAPISID" })?.value
    }

    func clearAuthenticationCookies() async {
        for cookie in await allCookies() where authCookieNames.contains(cookie.name) {
            await dataStore.httpCookieStore.deleteCookie(cookie)
        }
    }

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        return configuration
    }
}
