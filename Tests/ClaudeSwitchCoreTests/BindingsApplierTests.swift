import XCTest
@testable import ClaudeSwitchCore

final class BindingsApplierTests: XCTestCase {
    /// Per-profile keychain blob in the shape Claude writes: a JSON object
    /// with a top-level `claudeAiOauth` key holding accessToken,
    /// refreshToken, expiresAt, scopes.
    private static let goodBlob =
        #"{"claudeAiOauth":{"accessToken":"sk-ant-fake","refreshToken":"r","expiresAt":1}}"#

    private func seedTwoProfiles(_ store: ProfileStore) throws -> (Profile, Profile) {
        let a = Profile(id: "A", emailAddress: "a@x.com")
        let b = Profile(id: "B", emailAddress: "b@x.com")
        try store.save(a)
        try store.save(b)
        return (a, b)
    }

    private func makeApplier(
        _ paths: Paths, _ profileStore: ProfileStore, _ keychain: InMemoryKeychain,
        bindingsStore: BindingsStore
    ) -> BindingsApplier {
        BindingsApplier(
            bindingsStore: bindingsStore,
            profileStore: profileStore,
            paths: paths,
            keychain: keychain,
            account: "tester")
    }

    // MARK: - apply()

    func testNoMatchWhenPathHasNoBinding() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        _ = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        XCTAssertEqual(try applier.apply(forPath: "/tmp/x"), .noMatch)
    }

    func testMissingProfileWhenBindingPointsAtDeletedProfile() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: "ghost"))
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        XCTAssertEqual(try applier.apply(forPath: "/x"),
                       .missingProfile(profileID: "ghost"))
    }

    func testMissingTokenWhenKeychainBackupIsEmpty() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (a, _) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: a.id))
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        XCTAssertEqual(try applier.apply(forPath: "/x"),
                       .missingToken(profileID: a.id,
                                     emailAddress: a.emailAddress))
    }

    func testActivatedWritesCredentialsFileAndReturnsConfigDir() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (_, b) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: b.id))

        let keychain = InMemoryKeychain()
        try keychain.write(
            Data(Self.goodBlob.utf8),
            service: b.keychainBackupService, account: "tester")
        let applier = makeApplier(paths, store, keychain, bindingsStore: bindings)

        let decision = try applier.apply(forPath: "/x/src")
        if case let .activated(id, email, dir) = decision {
            XCTAssertEqual(id, b.id)
            XCTAssertEqual(email, b.emailAddress)
            XCTAssertEqual(dir.path, paths.profileConfigDir(b.id).path)
        } else {
            XCTFail("expected .activated, got \(decision)")
        }

        // The credentials file was staged from the keychain blob.
        let credsURL = paths.profileConfigDir(b.id)
            .appendingPathComponent(".credentials.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: credsURL.path))
        XCTAssertEqual(
            try String(contentsOf: credsURL, encoding: .utf8), Self.goodBlob)
    }

    func testSlurpsBackRefreshedCredentialsIntoKeychain() throws {
        // Simulate: previous claude session refreshed the token and wrote a
        // newer .credentials.json. On the next hook fire, the applier
        // should copy that fresh blob back into the keychain backup so the
        // backup stays current even if the user removes the profile dir
        // and re-binds later from another shell.
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (a, _) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: a.id))

        // Keychain has the OLD blob.
        let keychain = InMemoryKeychain()
        try keychain.write(
            Data(Self.goodBlob.utf8),
            service: a.keychainBackupService, account: "tester")

        // Disk has a newer blob (the "refreshed" one).
        let configDir = paths.profileConfigDir(a.id)
        try FileManager.default.createDirectory(
            at: configDir, withIntermediateDirectories: true)
        let refreshed =
            #"{"claudeAiOauth":{"accessToken":"sk-ant-new","refreshToken":"r2","expiresAt":2}}"#
        try Data(refreshed.utf8).write(
            to: configDir.appendingPathComponent(".credentials.json"))

        let applier = makeApplier(paths, store, keychain, bindingsStore: bindings)
        _ = try applier.apply(forPath: "/x")

        // After apply, the keychain backup should hold the refreshed blob.
        // (The apply also re-writes the file from the freshly-updated
        // keychain, but content-wise it's the same blob, so the file stays
        // at the refreshed version too.)
        let kcAfter = try XCTUnwrap(try keychain.read(
            service: a.keychainBackupService, account: "tester"))
        XCTAssertEqual(String(data: kcAfter, encoding: .utf8), refreshed)
    }

    // MARK: - snippet()

    func testSnippetForActivatedEmitsExport() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (_, b) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        let snippet = applier.snippet(for: .activated(
            profileID: b.id,
            emailAddress: b.emailAddress,
            configDir: paths.profileConfigDir(b.id)))
        XCTAssertTrue(snippet.contains("export CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CODE_OAUTH_TOKEN"))
    }

    func testSnippetForNoMatchEmitsUnsets() {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        let snippet = applier.snippet(for: .noMatch)
        XCTAssertTrue(snippet.contains("unset CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CODE_OAUTH_TOKEN"))
    }

    func testSnippetForMissingProfileUnsetsPlusDiagnostic() {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        let snippet = applier.snippet(for: .missingProfile(profileID: "ghost"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("# claude-switch:"))
        XCTAssertTrue(snippet.contains("ghost"))
    }

    func testSnippetForMissingTokenUnsetsPlusDiagnostic() {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        let snippet = applier.snippet(for: .missingToken(
            profileID: "id", emailAddress: "u@x.com"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("u@x.com"))
    }
}
