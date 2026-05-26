import Foundation

/// Fetches the live quota snapshot from
/// `https://api.anthropic.com/api/oauth/usage` for a given profile's saved
/// OAuth token. The HTTP call is delegated to an injectable `fetcher` so
/// tests run without touching the network.
public final class RemoteUsageService {
    public typealias Fetcher = (URL, [String: String]) async throws -> Data

    public static let defaultEndpoint = URL(
        string: "https://api.anthropic.com/api/oauth/usage")!

    private let keychain: KeychainStore
    private let account: String
    private let endpoint: URL
    private let fetcher: Fetcher

    public init(
        keychain: KeychainStore,
        account: String,
        endpoint: URL = RemoteUsageService.defaultEndpoint,
        fetcher: @escaping Fetcher = RemoteUsageService.urlSessionFetcher
    ) {
        self.keychain = keychain
        self.account = account
        self.endpoint = endpoint
        self.fetcher = fetcher
    }

    /// Returns the live quota for the profile whose token is stored under
    /// `keychainService`. Returns nil when the token is missing, the request
    /// fails, or the response isn't a parseable usage payload.
    public func quota(forKeychainService keychainService: String) async throws
        -> UsageQuota? {
        guard let blob = try keychain.read(service: keychainService, account: account),
              let accessToken = Self.extractAccessToken(from: blob) else {
            return nil
        }
        let headers = [
            "Authorization": "Bearer \(accessToken)",
            "anthropic-beta": "oauth-2025-04-20",
        ]
        let data: Data
        do {
            data = try await fetcher(endpoint, headers)
        } catch {
            return nil
        }
        return UsageQuotaParser.parse(data)
    }

    private static func extractAccessToken(from blob: Data) -> String? {
        guard let top = (try? JSONSerialization.jsonObject(with: blob))
            as? [String: Any],
              let oauth = top["claudeAiOauth"] as? [String: Any] else { return nil }
        return oauth["accessToken"] as? String
    }

    @Sendable
    public static func urlSessionFetcher(_ url: URL, _ headers: [String: String])
        async throws -> Data {
        var request = URLRequest(url: url)
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: request)
        return data
    }
}
