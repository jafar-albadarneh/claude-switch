import XCTest
@testable import ClaudeSwitchCore

final class ClaudeJSONTests: XCTestCase {
    private func writeJSON(_ object: [String: Any], to: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: to)
    }

    func testReadsAllOAuthFieldsFromValidJSON() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "numStartups": 5,
            "oauthAccount": [
                "emailAddress": "jafar@babilgames.com",
                "displayName": "Jafar Albadarneh",
                "organizationName": "Babil Games",
                "accountUuid": "u-1",
                "seatTier": "max_subscription",
                "billingType": "claudeai_subscription"
            ]
        ], to: url)

        let info = try XCTUnwrap(ClaudeJSON.readOAuthAccount(from: url))
        XCTAssertEqual(info.emailAddress, "jafar@babilgames.com")
        XCTAssertEqual(info.displayName, "Jafar Albadarneh")
        XCTAssertEqual(info.organizationName, "Babil Games")
        XCTAssertEqual(info.accountUuid, "u-1")
        XCTAssertEqual(info.planLabel, "Max")
    }

    func testReturnsNilWhenOAuthAccountAbsent() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON(["numStartups": 5], to: url)
        XCTAssertNil(try ClaudeJSON.readOAuthAccount(from: url))
    }

    func testReturnsNilWhenEmailAbsent() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON(["oauthAccount": ["displayName": "Foo"]], to: url)
        XCTAssertNil(try ClaudeJSON.readOAuthAccount(from: url))
    }

    func testDerivesProPlanLabel() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "seatTier": "pro_subscription"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Pro")
    }

    func testFallsBackToBillingTypeWhenNoSeatTier() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "billingType": "team"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Team")
    }

    func testReturnsNilPlanLabelWhenNoTierFields() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "displayName": "X"
            ]
        ], to: url)
        XCTAssertNil(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel)
    }

    // Real-world Max account shape: seatTier=null, billingType=stripe_subscription
    // (neither carries a plan name), but organizationRateLimitTier holds the variant.
    func testReadsMax20xFromOrganizationRateLimitTier() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "billingType": "stripe_subscription",
                "organizationType": "claude_max",
                "organizationRateLimitTier": "default_claude_max_20x"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Max 20x")
    }

    func testReadsMax5xFromOrganizationRateLimitTier() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "organizationRateLimitTier": "default_claude_max_5x"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Max 5x")
    }

    func testReadsProFromOrganizationType() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "billingType": "stripe_subscription",
                "organizationType": "claude_pro"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Pro")
    }

    func testReadsMaxWithoutVariantFromOrganizationType() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "organizationType": "claude_max"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Max")
    }

    // Precedence: rate-limit tier (most detailed) beats organizationType which
    // beats seatTier which beats billingType.
    func testOrganizationRateLimitTierWinsOverOrganizationType() throws {
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "organizationType": "claude_max",
                "organizationRateLimitTier": "default_claude_max_20x"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Max 20x")
    }

    func testIgnoresNullStringValues() throws {
        // JSONSerialization renders NSNull as null; both seatTier and
        // userRateLimitTier come through as NSNull on real Max accounts. The
        // parser must not blow up or accept "null" as a plan name.
        let url = makeTempHome(self).liveClaudeJSON
        try writeJSON([
            "oauthAccount": [
                "emailAddress": "x@y.com",
                "seatTier": NSNull(),
                "userRateLimitTier": NSNull(),
                "organizationType": "claude_pro"
            ]
        ], to: url)
        XCTAssertEqual(try ClaudeJSON.readOAuthAccount(from: url)?.planLabel, "Pro")
    }
}
