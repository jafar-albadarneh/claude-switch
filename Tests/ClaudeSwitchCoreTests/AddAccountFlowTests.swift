import XCTest
@testable import ClaudeSwitchCore

final class AddAccountFlowTests: XCTestCase {
    private let activeService = "Claude Code-credentials"

    /// Returns a ProcessRunner whose responder simulates a successful claude
    /// login by writing the given .claude.json content and active-token blob
    /// into the live locations.
    private func makeSuccessfulLoginRunner(
        paths: Paths,
        keychain: InMemoryKeychain,
        accountJSON: String,
        token: String,
        loginExit: Int32 = 0
    ) -> FakeProcessRunner {
        let runner = FakeProcessRunner()
        runner.responder = { [activeService] _, args in
            if args.first == "auth", args.count >= 2, args[1] == "login" {
                if loginExit == 0 {
                    try? Data(accountJSON.utf8).write(to: paths.liveClaudeJSON)
                    try? keychain.write(Data(token.utf8),
                                        service: activeService, account: "me")
                }
                return ProcessResult(exitCode: loginExit)
            }
            return ProcessResult(exitCode: 0)
        }
        return runner
    }

    private func makeFlow(
        paths: Paths,
        store: ProfileStore,
        keychain: InMemoryKeychain,
        runner: FakeProcessRunner,
        id: String = "N1"
    ) -> AddAccountFlow {
        AddAccountFlow(
            paths: paths,
            store: store,
            keychain: keychain,
            claude: ClaudeCLI(runner: runner),
            account: "me",
            activeKeychainService: activeService,
            oauthReader: ClaudeJSON.readOAuthAccount,
            idGenerator: { id }
        )
    }

    func testAddAccountFromCleanStateCapturesNewProfile() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"new@x.com","displayName":"New User","seatTier":"max_subscription"}}"#,
            token: "newtoken")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner)

        let profile = try flow.addAccount(email: nil)

        XCTAssertEqual(profile.id, "N1")
        XCTAssertEqual(profile.emailAddress, "new@x.com")
        XCTAssertEqual(profile.displayName, "New User")
        XCTAssertEqual(profile.planLabel, "Max")
        XCTAssertEqual(try store.activeProfileID(), "N1")
        XCTAssertEqual(try kc.read(service: "claude-switch:N1", account: "me"),
                       Data("newtoken".utf8))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: paths.liveClaudeDir.path),
            paths.profileDotClaude("N1").path)
        XCTAssertEqual(runner.calls.first?.args, ["auth", "login", "--claudeai"])
    }

    func testAddAccountPassesEmailToLogin() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"u@x.com"}}"#,
            token: "t")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner)

        _ = try flow.addAccount(email: "u@x.com")

        XCTAssertEqual(runner.calls.first?.args,
                       ["auth", "login", "--claudeai", "--email", "u@x.com"])
    }

    func testAddAccountFromActiveAccountFlushesOldAndActivatesNew() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        // Pre-seed A and activate it via the engine.
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        let engine = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try engine.switchTo(profileID: "A")
        // A's live token "refreshes" before we add the new account.
        try kc.write(Data("tokA-refreshed".utf8), service: activeService, account: "me")
        try Data(#"{"who":"A","v":2}"#.utf8).write(to: paths.liveClaudeJSON)

        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"new@x.com"}}"#,
            token: "newtoken")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        let profile = try flow.addAccount(email: nil)

        XCTAssertEqual(profile.id, "N1")
        XCTAssertEqual(try store.activeProfileID(), "N1")
        // A flushed (latest refreshed state captured).
        XCTAssertEqual(try String(contentsOf: paths.profileClaudeJSON("A"), encoding: .utf8),
                       #"{"who":"A","v":2}"#)
        XCTAssertEqual(try kc.read(service: "claude-switch:A", account: "me"),
                       Data("tokA-refreshed".utf8))
        // New active.
        XCTAssertEqual(try kc.read(service: activeService, account: "me"),
                       Data("newtoken".utf8))
        XCTAssertEqual(try kc.read(service: "claude-switch:N1", account: "me"),
                       Data("newtoken".utf8))
    }

    func testAddAccountRollsBackOnLoginFailure() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        let engine = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try engine.switchTo(profileID: "A")
        let liveJSONBefore = try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8)
        let liveTokenBefore = try kc.read(service: activeService, account: "me")
        let symlinkBefore = try FileManager.default.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path)

        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc, accountJSON: "{}", token: "t", loginExit: 1)
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        XCTAssertThrowsError(try flow.addAccount(email: nil))

        XCTAssertEqual(try store.activeProfileID(), "A")
        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8),
                       liveJSONBefore)
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), liveTokenBefore)
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: paths.liveClaudeDir.path),
            symlinkBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("N1").path))
    }

    func testAddAccountInheritsOnboardingFlagsFromAnotherProfileTemplate() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        // Seed profile A as an existing (and active) account with completion flags
        // and account-specific data the new profile should NOT inherit.
        let templateJSON = #"""
        {
            "hasCompletedOnboarding": true,
            "hasIdeOnboardingBeenShown": true,
            "lastOnboardingVersion": "v5",
            "numStartups": 42,
            "projects": {"/some/dir": {"trusted": true}},
            "mcpServers": {"foo": {}},
            "oauthAccount": {"emailAddress": "old@x.com"},
            "userID": "old-uid"
        }
        """#
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: templateJSON, token: "tokA",
                        createdAt: Date(timeIntervalSince1970: 100))
        let setup = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try setup.switchTo(profileID: "A")

        // Simulate `claude auth login` writing a minimal new claude.json + token.
        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"new@x.com"},"userID":"new-uid","claudeCodeFirstTokenDate":"2026-05-26"}"#,
            token: "newtoken")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        _ = try flow.addAccount(email: nil)

        let merged = try JSONSerialization.jsonObject(
            with: try Data(contentsOf: paths.liveClaudeJSON)) as! [String: Any]

        // Onboarding/completion flags inherited from the template.
        XCTAssertEqual(merged["hasCompletedOnboarding"] as? Bool, true)
        XCTAssertEqual(merged["hasIdeOnboardingBeenShown"] as? Bool, true)
        XCTAssertEqual(merged["lastOnboardingVersion"] as? String, "v5")
        XCTAssertEqual(merged["numStartups"] as? Int, 42)

        // Per-account fields come from the new account, not the template.
        let oauth = try XCTUnwrap(merged["oauthAccount"] as? [String: Any])
        XCTAssertEqual(oauth["emailAddress"] as? String, "new@x.com")
        XCTAssertEqual(merged["userID"] as? String, "new-uid")
        XCTAssertEqual(merged["claudeCodeFirstTokenDate"] as? String, "2026-05-26")

        // Account-data fields should NOT leak from the template into the new account.
        XCTAssertNil(merged["projects"])
        XCTAssertNil(merged["mcpServers"])
    }

    func testAddAccountThrowsAndRollsBackWhenEmailMatchesExistingProfile() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", email: "same@x.com",
                        claudeJSON: #"{"who":"A"}"#, token: "tokA")
        let setup = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try setup.switchTo(profileID: "A")

        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"same@x.com","displayName":"Same"}}"#,
            token: "tokSame")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        XCTAssertThrowsError(try flow.addAccount(email: nil)) { error in
            guard case let AddAccountError.duplicateAccount(existingID, email) = error else {
                return XCTFail("expected .duplicateAccount, got \(error)")
            }
            XCTAssertEqual(existingID, "A")
            XCTAssertEqual(email, "same@x.com")
        }

        // Rollback: original active profile preserved, new profile dir gone.
        XCTAssertEqual(try store.activeProfileID(), "A")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("N1").path))
        XCTAssertNil(try kc.read(service: "claude-switch:N1", account: "me"))
    }

    func testAddAccountSetsHasCompletedOnboardingEvenWithNoTemplate() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let runner = makeSuccessfulLoginRunner(
            paths: paths, keychain: kc,
            accountJSON: #"{"oauthAccount":{"emailAddress":"a@x.com"}}"#,
            token: "tok")
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        _ = try flow.addAccount(email: nil)

        let merged = try JSONSerialization.jsonObject(
            with: try Data(contentsOf: paths.liveClaudeJSON)) as! [String: Any]
        XCTAssertEqual(merged["hasCompletedOnboarding"] as? Bool, true)
    }

    func testAddAccountRollsBackWhenLoginSucceedsButIdentityMissing() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()

        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        let engine = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try engine.switchTo(profileID: "A")
        let liveTokenBefore = try kc.read(service: activeService, account: "me")

        // Login "succeeds" but writes no usable identity, and no new token.
        let runner = FakeProcessRunner()
        runner.responder = { _, args in
            args.first == "auth" && args[1] == "login"
                ? ProcessResult(exitCode: 0)
                : ProcessResult(exitCode: 0)
        }
        let flow = makeFlow(paths: paths, store: store, keychain: kc, runner: runner,
                            id: "N1")

        XCTAssertThrowsError(try flow.addAccount(email: nil))
        XCTAssertEqual(try store.activeProfileID(), "A")
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), liveTokenBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("N1").path))
    }
}
