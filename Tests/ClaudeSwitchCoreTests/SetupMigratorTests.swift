import XCTest
@testable import ClaudeSwitchCore

final class SetupMigratorTests: XCTestCase {
    private let activeService = "Claude Code-credentials"

    private func makeMigrator(
        paths: Paths,
        store: ProfileStore,
        keychain: KeychainStore,
        id: String = "P1",
        info: OAuthAccountInfo? = OAuthAccountInfo(
            emailAddress: "jafar@example.com",
            displayName: "Jafar A",
            organizationName: "Org",
            accountUuid: "u-1",
            planLabel: "Max"
        )
    ) -> SetupMigrator {
        SetupMigrator(
            paths: paths, store: store, keychain: keychain,
            account: "me",
            activeKeychainService: activeService,
            idGenerator: { id },
            oauthReader: { _ in info }
        )
    }

    func testMigratesCurrentAccountWhenLoggedIn() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        let live = #"{"who":"jafar"}"#
        try Data(live.utf8).write(to: paths.liveClaudeJSON)
        try FileManager.default.createDirectory(
            at: paths.liveClaudeDir, withIntermediateDirectories: true)
        try Data("plugins-and-stuff".utf8).write(
            to: paths.liveClaudeDir.appendingPathComponent("marker.txt"))
        try kc.write(Data("realtoken".utf8), service: activeService, account: "me")

        let migrator = makeMigrator(paths: paths, store: store, keychain: kc)

        let profile = try XCTUnwrap(try migrator.migrateCurrentAccountIfNeeded())

        XCTAssertEqual(profile.id, "P1")
        XCTAssertEqual(profile.emailAddress, "jafar@example.com")
        XCTAssertEqual(profile.displayName, "Jafar A")
        XCTAssertEqual(profile.organizationName, "Org")
        XCTAssertEqual(profile.accountUuid, "u-1")
        XCTAssertEqual(profile.planLabel, "Max")

        XCTAssertEqual(try store.activeProfileID(), "P1")
        XCTAssertEqual(try store.load(id: "P1"), profile)

        // ~/.claude was moved into the profile.
        XCTAssertEqual(
            try String(contentsOf: paths.profileDotClaude("P1")
                .appendingPathComponent("marker.txt"), encoding: .utf8),
            "plugins-and-stuff")
        // ~/.claude is now a symlink to the relocated dir.
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: paths.liveClaudeDir.path),
            paths.profileDotClaude("P1").path)
        // ~/.claude.json copied into profile, live still present.
        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8), live)
        XCTAssertEqual(
            try String(contentsOf: paths.profileClaudeJSON("P1"), encoding: .utf8), live)
        // Keychain backup item populated, active item unchanged.
        XCTAssertEqual(try kc.read(service: "claude-switch:P1", account: "me"),
                       Data("realtoken".utf8))
        XCTAssertEqual(try kc.read(service: activeService, account: "me"),
                       Data("realtoken".utf8))
    }

    func testReturnsNilWhenAlreadyMigrated() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try store.setActiveProfileID("existing")
        let kc = InMemoryKeychain()
        let migrator = makeMigrator(paths: paths, store: store, keychain: kc)
        XCTAssertNil(try migrator.migrateCurrentAccountIfNeeded())
    }

    func testReturnsNilWhenNoClaudeJSON() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let migrator = makeMigrator(paths: paths, store: store, keychain: kc, info: nil)
        XCTAssertNil(try migrator.migrateCurrentAccountIfNeeded())
    }

    func testReturnsNilWhenOAuthInfoUnavailable() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try Data("{}".utf8).write(to: paths.liveClaudeJSON)
        let kc = InMemoryKeychain()
        try kc.write(Data("t".utf8), service: activeService, account: "me")
        let migrator = makeMigrator(paths: paths, store: store, keychain: kc, info: nil)
        XCTAssertNil(try migrator.migrateCurrentAccountIfNeeded())
    }

    func testReturnsNilWhenKeychainTokenMissing() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        try Data("{}".utf8).write(to: paths.liveClaudeJSON)
        let kc = InMemoryKeychain()
        let migrator = makeMigrator(paths: paths, store: store, keychain: kc)
        XCTAssertNil(try migrator.migrateCurrentAccountIfNeeded())
    }
}
