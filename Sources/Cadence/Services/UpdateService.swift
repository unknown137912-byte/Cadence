import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class UpdateService {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate(String)
        case available(version: String, releaseURL: URL)
        case failed(String)
    }

    private(set) var status: Status = .idle
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func check(repository: String, currentVersion: String) async {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil }),
              let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            status = .failed("Repository must be written as owner/name.")
            return
        }
        status = .checking
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Cadence/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
            guard http.statusCode != 404 else { throw UpdateError.noRelease }
            guard (200..<300).contains(http.statusCode) else { throw UpdateError.http(http.statusCode) }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            guard !release.draft, !release.prerelease else { throw UpdateError.noRelease }
            guard let releaseURL = URL(string: release.htmlURL),
                  releaseURL.scheme == "https",
                  releaseURL.host == "github.com" else { throw UpdateError.invalidResponse }
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            status = Self.isNewer(latest, than: currentVersion)
                ? .available(version: latest, releaseURL: releaseURL)
                : .upToDate(currentVersion)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func openLatestRelease() {
        guard case .available(_, let url) = status else { return }
        NSWorkspace.shared.open(url)
    }

    private static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ value: String) -> [Int] {
            value.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let lhs = parts(candidate)
        let rhs = parts(current)
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft
        case prerelease
    }
}

private enum UpdateError: LocalizedError {
    case invalidResponse
    case noRelease
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "The release service returned an invalid response."
        case .noRelease: "No published release was found for this repository."
        case .http(let status): "The release service returned HTTP \(status)."
        }
    }
}
