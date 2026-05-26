import XCTest
@testable import ClaudeSwitchCore

final class SwitchEngineTests: XCTestCase {
    private let activeService = "Claude Code-credentials"

    private func makeEngine(
        _ paths: Paths, _ store: ProfileStore, _ kc: KeychainStore, claudeRunning: Bool = false
    ) -> SwitchEngine {
        SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { claudeRunning })
    }

    func testActivatesTargetFromCleanState() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB", marker: "B-data")

        try engine.switchTo(profileID: "B")

        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8), #"{"who":"B"}"#)
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), Data("tokB".utf8))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: paths.liveClaudeDir.path),
            paths.profileDotClaude("B").path)
        XCTAssertEqual(try store.activeProfileID(), "B")
    }

    func testFlushesOutgoingThenActivatesTarget() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA",
                        createdAt: Date(timeIntervalSince1970: 100))
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB",
                        createdAt: Date(timeIntervalSince1970: 200))

        try engine.switchTo(profileID: "A")
        // Simulate Claude using A: it rewrites .claude.json and refreshes the token in place.
        try Data(#"{"who":"A","v":2}"#.utf8).write(to: paths.liveClaudeJSON)
        try kc.write(Data("tokA-refreshed".utf8), service: activeService, account: "me")

        try engine.switchTo(profileID: "B")

        // A's latest live state was flushed back into its profile.
        XCTAssertEqual(try String(contentsOf: paths.profileClaudeJSON("A"), encoding: .utf8),
                       #"{"who":"A","v":2}"#)
        XCTAssertEqual(try kc.read(service: "claude-switch:A", account: "me"),
                       Data("tokA-refreshed".utf8))
        // B is now active.
        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8), #"{"who":"B"}"#)
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), Data("tokB".utf8))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: paths.liveClaudeDir.path),
            paths.profileDotClaude("B").path)
        XCTAssertEqual(try store.activeProfileID(), "B")
    }

    func testSwitchToActiveProfileIsNoOp() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB")
        try engine.switchTo(profileID: "B")
        try kc.write(Data("sentinel".utf8), service: activeService, account: "me")

        try engine.switchTo(profileID: "B")

        XCTAssertEqual(try kc.read(service: activeService, account: "me"), Data("sentinel".utf8))
    }

    func testThrowsWhenClaudeRunningAndNotForced() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc, claudeRunning: true)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB")

        XCTAssertThrowsError(try engine.switchTo(profileID: "B")) {
            XCTAssertEqual($0 as? SwitchError, .claudeRunning)
        }
        XCTAssertNil(try store.activeProfileID())
    }

    func testForceSwitchesEvenWhenClaudeRunning() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc, claudeRunning: true)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB")

        try engine.switchTo(profileID: "B", force: true)
        XCTAssertEqual(try store.activeProfileID(), "B")
    }

    func testThrowsWhenTargetHasNoSavedToken() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try store.save(Profile(id: "C", emailAddress: "c@x.com"))
        try FileManager.default.createDirectory(
            at: paths.profileDotClaude("C"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: paths.profileClaudeJSON("C"))

        XCTAssertThrowsError(try engine.switchTo(profileID: "C")) {
            XCTAssertEqual($0 as? SwitchError, .missingToken("C"))
        }
    }

    func testThrowsForUnknownProfile() {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        XCTAssertThrowsError(try engine.switchTo(profileID: "ghost")) {
            XCTAssertEqual($0 as? SwitchError, .profileNotFound("ghost"))
        }
    }

    func testRemoveNonActiveProfileDeletesDirAndBackupToken() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB")
        try engine.switchTo(profileID: "A")

        try engine.removeProfile(id: "B")

        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("B").path))
        XCTAssertNil(try kc.read(service: "claude-switch:B", account: "me"))
        XCTAssertEqual(try store.activeProfileID(), "A")
        XCTAssertEqual(try kc.read(service: activeService, account: "me"),
                       Data("tokA".utf8))
    }

    func testRemoveActiveProfileClearsLiveStateAndUnsetsActive() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        try engine.switchTo(profileID: "A")

        try engine.removeProfile(id: "A")

        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("A").path))
        XCTAssertNil(try kc.read(service: "claude-switch:A", account: "me"))
        XCTAssertNil(try kc.read(service: activeService, account: "me"))
        XCTAssertNil(try store.activeProfileID())
        XCTAssertNil(try? FileManager.default.attributesOfItem(
            atPath: paths.liveClaudeDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.liveClaudeJSON.path))
    }

    func testRemoveActiveProfileThrowsWhenClaudeRunningAndNotForced() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        // Activate A using a quiet engine, then attempt removal with the noisy one.
        let setup = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        try setup.switchTo(profileID: "A")

        let noisy = makeEngine(paths, store, kc, claudeRunning: true)
        XCTAssertThrowsError(try noisy.removeProfile(id: "A")) {
            XCTAssertEqual($0 as? SwitchError, .claudeRunning)
        }
        XCTAssertEqual(try store.activeProfileID(), "A")
    }

    func testUnmanageReplacesSymlinkWithRealDirectoryAndKeepsLiveJSON() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA",
                        marker: "plugins-and-stuff")
        try engine.switchTo(profileID: "A")
        let liveJSONBefore = try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8)
        let liveTokenBefore = try kc.read(service: activeService, account: "me")

        try engine.unmanage(profileID: "A")

        // ~/.claude is a regular directory again, with the profile's data in it.
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: paths.liveClaudeDir.path, isDirectory: &isDir)
        XCTAssertTrue(exists)
        XCTAssertTrue(isDir.boolValue)
        let symlinkType = (try? FileManager.default.attributesOfItem(
            atPath: paths.liveClaudeDir.path))?[.type] as? FileAttributeType
        XCTAssertNotEqual(symlinkType, .typeSymbolicLink)
        XCTAssertEqual(
            try String(contentsOf: paths.liveClaudeDir.appendingPathComponent("marker.txt"),
                       encoding: .utf8),
            "plugins-and-stuff")
        // Live ~/.claude.json and active Keychain item left in place.
        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8),
                       liveJSONBefore)
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), liveTokenBefore)
        // Profile metadata + backup item cleaned up.
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.profileDir("A").path))
        XCTAssertNil(try kc.read(service: "claude-switch:A", account: "me"))
        XCTAssertNil(try store.activeProfileID())
    }

    func testUnmanageThrowsWhenProfileIsNotActive() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: "{}", token: "tokA")
        XCTAssertThrowsError(try engine.unmanage(profileID: "A")) {
            XCTAssertEqual($0 as? SwitchError, .notActive("A"))
        }
    }

    func testUnmanageThrowsWhenClaudeRunningAndNotForced() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let setup = SwitchEngine(
            paths: paths, store: store, keychain: kc, account: "me",
            activeKeychainService: activeService, isClaudeRunning: { false })
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: "{}", token: "tokA")
        try setup.switchTo(profileID: "A")
        let noisy = makeEngine(paths, store, kc, claudeRunning: true)
        XCTAssertThrowsError(try noisy.unmanage(profileID: "A")) {
            XCTAssertEqual($0 as? SwitchError, .claudeRunning)
        }
        XCTAssertEqual(try store.activeProfileID(), "A")
    }

    func testRollsBackLiveStateWhenActivateFails() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let kc = InMemoryKeychain()
        let engine = makeEngine(paths, store, kc)
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "A", claudeJSON: #"{"who":"A"}"#, token: "tokA")
        try seedProfile(store: store, paths: paths, keychain: kc, account: "me",
                        id: "B", claudeJSON: #"{"who":"B"}"#, token: "tokB")
        try engine.switchTo(profileID: "A")

        // Snapshot the live world with A active.
        let liveJSONBefore = try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8)
        let liveTokenBefore = try kc.read(service: activeService, account: "me")
        let symlinkBefore = try FileManager.default.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path)

        // Arm a one-shot failure on the active-token write so activation fails
        // after .claude.json has already been overwritten and the symlink repointed.
        kc.failNextWriteToService = activeService

        XCTAssertThrowsError(try engine.switchTo(profileID: "B"))

        XCTAssertEqual(try String(contentsOf: paths.liveClaudeJSON, encoding: .utf8),
                       liveJSONBefore)
        XCTAssertEqual(try kc.read(service: activeService, account: "me"), liveTokenBefore)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path), symlinkBefore)
        XCTAssertEqual(try store.activeProfileID(), "A")
    }
}
