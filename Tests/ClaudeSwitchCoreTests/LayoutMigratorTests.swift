import XCTest
@testable import ClaudeSwitchCore

final class LayoutMigratorTests: XCTestCase {
    private func makePaths() -> Paths { makeTempHome(self) }

    /// Seeds the v1-shape claude.json and dot-claude/ at the profile root.
    /// Caller is responsible for creating the profile via `store.save(...)`
    /// first (which writes profile.json).
    private func seedV1Profile(
        _ paths: Paths, id: String, claudeJSON: String, claudeFile: String? = nil
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.profileDir(id), withIntermediateDirectories: true)
        try Data(claudeJSON.utf8).write(to: paths.legacyProfileClaudeJSON(id))
        try fm.createDirectory(
            at: paths.legacyProfileDotClaude(id), withIntermediateDirectories: true)
        if let body = claudeFile {
            try Data(body.utf8).write(
                to: paths.legacyProfileDotClaude(id).appendingPathComponent("settings.json"))
        }
    }

    // MARK: - Happy path

    func testMigratesV1ProfileToV2Layout() throws {
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try seedV1Profile(paths, id: "p1",
                          claudeJSON: #"{"oauthAccount":{"emailAddress":"a@b.com"}}"#,
                          claudeFile: #"{"theme":"dark"}"#)

        let migrator = LayoutMigrator(paths: paths, store: store)
        let result = try migrator.migrateIfNeeded()

        XCTAssertEqual(result, .migrated(profileIDs: ["p1"]))
        XCTAssertEqual(try store.schemaVersion(), 2)

        // v2 paths now resolve to the new locations.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileClaudeJSON("p1").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileDotClaude("p1").appendingPathComponent("settings.json").path))

        // Legacy paths are gone.
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: paths.legacyProfileClaudeJSON("p1").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: paths.legacyProfileDotClaude("p1").path))
    }

    func testIdempotentSkipsWhenAlreadyAtV2() throws {
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.setSchemaVersion(2)
        let migrator = LayoutMigrator(paths: paths, store: store)

        XCTAssertEqual(try migrator.migrateIfNeeded(), .alreadyMigrated)
        // Running it again is also a no-op, even on dirty v1 data we ignore.
        XCTAssertEqual(try migrator.migrateIfNeeded(), .alreadyMigrated)
    }

    func testFreshInstallMarksV2WithoutMoving() throws {
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        let migrator = LayoutMigrator(paths: paths, store: store)

        XCTAssertEqual(try migrator.migrateIfNeeded(), .noOp)
        XCTAssertEqual(try store.schemaVersion(), 2)
    }

    func testMigratesMultipleProfilesAtomically() throws {
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try store.save(Profile(id: "p2", emailAddress: "b@b.com"))
        try seedV1Profile(paths, id: "p1", claudeJSON: "{}", claudeFile: "a")
        try seedV1Profile(paths, id: "p2", claudeJSON: "{}", claudeFile: "b")

        let migrator = LayoutMigrator(paths: paths, store: store)
        let result = try migrator.migrateIfNeeded()

        if case let .migrated(ids) = result {
            XCTAssertEqual(Set(ids), Set(["p1", "p2"]))
        } else {
            XCTFail("expected .migrated, got \(result)")
        }

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileClaudeJSON("p1").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileClaudeJSON("p2").path))
    }

    // MARK: - Live symlink repoint

    func testRepointsLiveSymlinkWhenMigratingActiveProfile() throws {
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try seedV1Profile(paths, id: "p1", claudeJSON: "{}", claudeFile: "x")
        try store.setActiveProfileID("p1")

        // Simulate the live symlink today pointing at the legacy location.
        let oldTarget = paths.legacyProfileDotClaude("p1").path
        try? FileManager.default.removeItem(at: paths.liveClaudeDir)
        try FileManager.default.createSymbolicLink(
            atPath: paths.liveClaudeDir.path, withDestinationPath: oldTarget)

        let migrator = LayoutMigrator(paths: paths, store: store)
        _ = try migrator.migrateIfNeeded()

        let destination = try FileManager.default.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path)
        XCTAssertEqual(destination, paths.profileDotClaude("p1").path)
    }

    func testLeavesNonSymlinkLiveDirAlone() throws {
        // If ~/.claude is a real directory (not yet adopted), don't touch it.
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try seedV1Profile(paths, id: "p1", claudeJSON: "{}", claudeFile: "x")
        try store.setActiveProfileID("p1")

        try FileManager.default.createDirectory(
            at: paths.liveClaudeDir, withIntermediateDirectories: true)
        try Data("real".utf8).write(
            to: paths.liveClaudeDir.appendingPathComponent("a-file"))

        let migrator = LayoutMigrator(paths: paths, store: store)
        _ = try migrator.migrateIfNeeded()

        // Still a directory, still has the file.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.liveClaudeDir.appendingPathComponent("a-file").path))
    }

    // MARK: - Edge cases

    func testHandlesProfileWithOnlyClaudeJSONNotDotClaude() throws {
        // Some profiles may have one but not the other.
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try FileManager.default.createDirectory(
            at: paths.profileDir("p1"), withIntermediateDirectories: true)
        try Data(#"{"k":1}"#.utf8).write(to: paths.legacyProfileClaudeJSON("p1"))

        let migrator = LayoutMigrator(paths: paths, store: store)
        _ = try migrator.migrateIfNeeded()

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: paths.profileClaudeJSON("p1").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: paths.profileDotClaude("p1").path))
    }

    func testProfileWithNoLegacyDataIsSkipped() throws {
        // Profile already at v2 layout (e.g. created via a newer SetupMigrator).
        let paths = makePaths()
        let store = ProfileStore(paths: paths)
        try store.save(Profile(id: "p1", emailAddress: "a@b.com"))
        try FileManager.default.createDirectory(
            at: paths.profileConfigDir("p1"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: paths.profileClaudeJSON("p1"))

        let migrator = LayoutMigrator(paths: paths, store: store)
        XCTAssertEqual(try migrator.migrateIfNeeded(), .alreadyMigrated)
        XCTAssertEqual(try store.schemaVersion(), 2)
    }
}
