import XCTest
@testable import ClaudeSwitchCore

final class ProfileTests: XCTestCase {
    func testKeychainBackupServiceIsNamespaced() {
        let p = Profile(id: "abc", emailAddress: "a@b.com")
        XCTAssertEqual(p.keychainBackupService, "claude-switch:abc")
    }

    func testInitialsFromTwoWordDisplayName() {
        let p = Profile(id: "1", emailAddress: "x@y.com", displayName: "Jafar Albadarneh")
        XCTAssertEqual(p.initials, "JA")
    }

    func testInitialsFromSingleWordDisplayName() {
        let p = Profile(id: "1", emailAddress: "x@y.com", displayName: "Jafar")
        XCTAssertEqual(p.initials, "J")
    }

    func testInitialsFallBackToEmailWhenNoDisplayName() {
        let p = Profile(id: "1", emailAddress: "jafar@babilgames.com", displayName: nil)
        XCTAssertEqual(p.initials, "J")
    }

    func testCustomNameOverridesDisplayName() {
        var p = Profile(id: "1", emailAddress: "x@y.com", displayName: "Jane Doe")
        p.customName = "Work"
        XCTAssertEqual(p.shownName, "Work")
    }

    func testShownNameFallsBackThroughCustomDisplayThenEmail() {
        var p = Profile(id: "1", emailAddress: "x@y.com")
        XCTAssertEqual(p.shownName, "x@y.com")
        p.displayName = "Jane Doe"
        XCTAssertEqual(p.shownName, "Jane Doe")
        p.customName = "Personal"
        XCTAssertEqual(p.shownName, "Personal")
        p.customName = "   "   // whitespace should be ignored
        XCTAssertEqual(p.shownName, "Jane Doe")
    }

    func testCodableRoundTrip() throws {
        let p = Profile(
            id: "1",
            emailAddress: "a@b.com",
            displayName: "A B",
            organizationName: "Org",
            planLabel: "Max",
            accountUuid: "uuid-1",
            createdAt: Date(timeIntervalSince1970: 1000),
            avatarColorHex: "#FF0000"
        )
        let data = try JSONEncoder().encode(p)
        let decoded = try JSONDecoder().decode(Profile.self, from: data)
        XCTAssertEqual(decoded, p)
    }
}
