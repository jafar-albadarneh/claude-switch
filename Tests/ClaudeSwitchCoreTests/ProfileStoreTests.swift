import XCTest
@testable import ClaudeSwitchCore

final class ProfileStoreTests: XCTestCase {
    func testSaveThenLoadRoundTrips() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        let p = Profile(id: "a", emailAddress: "a@b.com", displayName: "A")
        try store.save(p)
        XCTAssertEqual(try store.load(id: "a"), p)
    }

    func testSaveCreatesProfileDirectory() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "a", emailAddress: "a@b.com"))
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: paths.profileDir("a").path, isDirectory: &isDir)
        XCTAssertTrue(exists)
        XCTAssertTrue(isDir.boolValue)
    }

    func testLoadMissingThrows() {
        let store = ProfileStore(paths: makeTempHome(self))
        XCTAssertThrowsError(try store.load(id: "nope"))
    }

    func testAllProfilesSortedByCreatedAt() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        let older = Profile(id: "old", emailAddress: "o@b.com",
                            createdAt: Date(timeIntervalSince1970: 100))
        let newer = Profile(id: "new", emailAddress: "n@b.com",
                            createdAt: Date(timeIntervalSince1970: 200))
        try store.save(newer)
        try store.save(older)
        XCTAssertEqual(try store.allProfiles().map(\.id), ["old", "new"])
    }

    func testActiveProfileIDNilByDefault() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        XCTAssertNil(try store.activeProfileID())
    }

    func testSetAndGetActiveProfileID() throws {
        let store = ProfileStore(paths: makeTempHome(self))
        try store.setActiveProfileID("a")
        XCTAssertEqual(try store.activeProfileID(), "a")
    }

    func testDeleteProfileRemovesDirectory() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "a", emailAddress: "a@b.com"))
        try store.deleteProfile(id: "a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("a").path))
    }

    // MARK: - refreshMetadata

    private func writeClaudeJSON(_ object: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: url)
    }

    func testRefreshMetadataPopulatesMissingPlanLabel() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        // Profile captured before the parser knew about organizationType.
        try store.save(Profile(
            id: "a", emailAddress: "a@b.com",
            displayName: "old", organizationName: "Old Org",
            planLabel: nil))
        // Its stored snapshot does carry the data needed to fix it.
        try writeClaudeJSON([
            "oauthAccount": [
                "emailAddress": "a@b.com",
                "displayName": "A New",
                "organizationName": "A Org",
                "organizationRateLimitTier": "default_claude_max_20x",
            ]
        ], to: paths.profileClaudeJSON("a"))

        let refreshed = try store.refreshMetadata(
            profileID: "a", fromClaudeJSON: paths.profileClaudeJSON("a"))

        XCTAssertEqual(refreshed.planLabel, "Max 20x")
        XCTAssertEqual(refreshed.displayName, "A New")
        XCTAssertEqual(refreshed.organizationName, "A Org")
        // Persisted, not just in memory.
        XCTAssertEqual(try store.load(id: "a").planLabel, "Max 20x")
    }

    func testRefreshMetadataPreservesCustomNameAndAvatar() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(
            id: "a", emailAddress: "a@b.com",
            displayName: "ignored",
            avatarColorHex: "#FF00FF",
            customName: "My Rename"))
        try writeClaudeJSON([
            "oauthAccount": [
                "emailAddress": "a@b.com",
                "displayName": "Claude Default",
                "organizationType": "claude_pro",
            ]
        ], to: paths.profileClaudeJSON("a"))

        let refreshed = try store.refreshMetadata(
            profileID: "a", fromClaudeJSON: paths.profileClaudeJSON("a"))

        XCTAssertEqual(refreshed.planLabel, "Pro")
        XCTAssertEqual(refreshed.displayName, "Claude Default")
        XCTAssertEqual(refreshed.customName, "My Rename")
        XCTAssertEqual(refreshed.avatarColorHex, "#FF00FF")
    }

    func testRefreshMetadataNoOpWhenJSONMissing() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let original = Profile(id: "a", emailAddress: "a@b.com",
                               displayName: "keep me", planLabel: "Max")
        try store.save(original)

        let refreshed = try store.refreshMetadata(
            profileID: "a",
            fromClaudeJSON: paths.profileClaudeJSON("a"))   // doesn't exist

        XCTAssertEqual(refreshed, original)
    }

    func testRefreshAllMetadataFromStoredSnapshots() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "a", emailAddress: "a@b.com", planLabel: nil))
        try store.save(Profile(id: "b", emailAddress: "b@b.com", planLabel: nil))
        try writeClaudeJSON([
            "oauthAccount": [
                "emailAddress": "a@b.com",
                "organizationRateLimitTier": "default_claude_max_5x",
            ]
        ], to: paths.profileClaudeJSON("a"))
        try writeClaudeJSON([
            "oauthAccount": [
                "emailAddress": "b@b.com",
                "organizationType": "claude_pro",
            ]
        ], to: paths.profileClaudeJSON("b"))

        try store.refreshAllMetadataFromStoredSnapshots()

        XCTAssertEqual(try store.load(id: "a").planLabel, "Max 5x")
        XCTAssertEqual(try store.load(id: "b").planLabel, "Pro")
    }
}
