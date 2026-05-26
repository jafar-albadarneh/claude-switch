import XCTest
@testable import ClaudeSwitchCore

final class RemoteUsageServiceTests: XCTestCase {
    private let tokenJSON = #"{"claudeAiOauth":{"accessToken":"test-token","refreshToken":"r","expiresAt":1,"scopes":[],"subscriptionType":"pro"}}"#

    func testFetchesQuotaUsingTokenStoredAtService() async throws {
        let kc = InMemoryKeychain()
        try kc.write(Data(tokenJSON.utf8), service: "claude-switch:A", account: "me")

        var lastURL: URL?
        var lastHeaders: [String: String] = [:]
        let service = RemoteUsageService(
            keychain: kc, account: "me",
            endpoint: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
            fetcher: { url, headers in
                lastURL = url
                lastHeaders = headers
                return Data(#"{"five_hour":{"utilization":3.0},"seven_day":{"utilization":1.0}}"#.utf8)
            })

        let result = try await service.quota(forKeychainService: "claude-switch:A")
        let quota = try XCTUnwrap(result)

        XCTAssertEqual(lastURL?.absoluteString,
                       "https://api.anthropic.com/api/oauth/usage")
        XCTAssertEqual(lastHeaders["Authorization"], "Bearer test-token")
        XCTAssertEqual(lastHeaders["anthropic-beta"], "oauth-2025-04-20")
        XCTAssertEqual(quota.fiveHourUtilization, 3.0, accuracy: 0.01)
        XCTAssertEqual(quota.sevenDayUtilization, 1.0, accuracy: 0.01)
    }

    func testReturnsNilWhenNoTokenStored() async throws {
        let kc = InMemoryKeychain()
        let service = RemoteUsageService(
            keychain: kc, account: "me",
            fetcher: { _, _ in XCTFail("should not call fetcher"); return Data() })
        let quota = try await service.quota(forKeychainService: "claude-switch:missing")
        XCTAssertNil(quota)
    }

    func testReturnsNilWhenFetcherThrows() async throws {
        let kc = InMemoryKeychain()
        try kc.write(Data(tokenJSON.utf8), service: "claude-switch:A", account: "me")
        struct Boom: Error {}
        let service = RemoteUsageService(
            keychain: kc, account: "me",
            fetcher: { _, _ in throw Boom() })
        let quota = try await service.quota(forKeychainService: "claude-switch:A")
        XCTAssertNil(quota)
    }

    func testReturnsNilWhenResponseIsGarbage() async throws {
        let kc = InMemoryKeychain()
        try kc.write(Data(tokenJSON.utf8), service: "claude-switch:A", account: "me")
        let service = RemoteUsageService(
            keychain: kc, account: "me",
            fetcher: { _, _ in Data("nope".utf8) })
        let quota = try await service.quota(forKeychainService: "claude-switch:A")
        XCTAssertNil(quota)
    }
}
