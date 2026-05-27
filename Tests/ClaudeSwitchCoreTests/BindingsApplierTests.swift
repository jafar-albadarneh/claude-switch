import XCTest
@testable import ClaudeSwitchCore

final class BindingsApplierTests: XCTestCase {
    /// Per-profile keychain blob in the shape Claude writes (we extract
    /// claudeAiOauth.accessToken out of this).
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
        // Keychain has no entry for claude-switch:A
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        XCTAssertEqual(try applier.apply(forPath: "/x"),
                       .missingToken(profileID: a.id,
                                     emailAddress: a.emailAddress))
    }

    func testActivatedExtractsAccessTokenFromKeychainBlob() throws {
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
        XCTAssertEqual(decision, .activated(
            profileID: b.id,
            emailAddress: b.emailAddress,
            configDir: paths.profileConfigDir(b.id),
            token: "sk-ant-fake"))
    }

    func testActivatedFallsBackToRawBlobWhenJSONShapeDoesNotMatch() throws {
        // Defensive: if Claude ever changes the keychain shape, we still
        // pass *something* to claude-code rather than silently failing.
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (a, _) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: a.id))
        let keychain = InMemoryKeychain()
        try keychain.write(
            Data("opaque-blob".utf8),
            service: a.keychainBackupService, account: "tester")
        let applier = makeApplier(paths, store, keychain, bindingsStore: bindings)

        let decision = try applier.apply(forPath: "/x")
        XCTAssertEqual(decision, .activated(
            profileID: a.id,
            emailAddress: a.emailAddress,
            configDir: paths.profileConfigDir(a.id),
            token: "opaque-blob"))
    }

    // MARK: - snippet()

    func testSnippetForActivatedEmitsExports() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (_, b) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        let applier = makeApplier(paths, store, InMemoryKeychain(), bindingsStore: bindings)

        let snippet = applier.snippet(for: .activated(
            profileID: b.id,
            emailAddress: b.emailAddress,
            configDir: paths.profileConfigDir(b.id),
            token: "tok"))
        XCTAssertTrue(snippet.contains("export CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("export CLAUDE_CODE_OAUTH_TOKEN='tok'"))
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
