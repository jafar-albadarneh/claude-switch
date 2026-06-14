import XCTest
@testable import ClaudeSwitchCore

final class DiagnosticsServiceTests: XCTestCase {
    private func makeService(_ testCase: XCTestCase) -> (DiagnosticsService, ProfileStore, BindingsStore, InMemoryKeychain, Paths) {
        let paths = makeTempHome(testCase)
        let store = ProfileStore(paths: paths)
        try! store.ensureDirectories()
        let bindings = BindingsStore(paths: paths)
        let keychain = InMemoryKeychain()
        let skills = SkillCatalogService(paths: paths, store: store)
        let svc = DiagnosticsService(
            paths: paths, store: store, bindingsStore: bindings,
            keychain: keychain, account: "tester", skillCatalog: skills)
        return (svc, store, bindings, keychain, paths)
    }

    private func item(_ items: [DiagnosticItem], _ id: String) -> DiagnosticItem? {
        items.first { $0.id == id }
    }

    private func installHook(_ paths: Paths) throws {
        try ShellHookInstaller.install(.zsh, rcFile: paths.home.appendingPathComponent(".zshrc"))
    }

    // MARK: - Shell integration

    func testNoHookReportsWarning() {
        let (svc, _, _, _, _) = makeService(self)
        let items = svc.run()
        XCTAssertEqual(item(items, "shell.hook")?.severity, .warning)
    }

    func testHookInstalledButSymlinkDanglingFails() throws {
        let (svc, _, _, _, paths) = makeService(self)
        try installHook(paths)
        // Dangling symlink → target doesn't exist.
        let link = CLISymlink.url(home: paths.home)
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: link.path, withDestinationPath: "/nope/claude-switch")

        let result = item(svc.run(), "shell.symlink")
        XCTAssertEqual(result?.severity, .failure)
        XCTAssertEqual(result?.fix, .repairCLISymlink)
    }

    func testHookInstalledWithValidSymlinkIsOK() throws {
        let (svc, _, _, _, paths) = makeService(self)
        try installHook(paths)
        // Valid symlink → points at a real executable.
        let app = paths.home.appendingPathComponent("App.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let cli = app.appendingPathComponent("claude-switch")
        FileManager.default.createFile(atPath: cli.path, contents: Data("#!/bin/sh\n".utf8),
                                       attributes: [.posixPermissions: NSNumber(value: Int16(0o755))])
        _ = CLISymlink.repair(home: paths.home, target: cli)

        XCTAssertEqual(item(svc.run(), "shell.symlink")?.severity, .ok)
    }

    // MARK: - Bindings

    func testStaleBindingsFlaggedWithFix() throws {
        let (svc, store, bindings, _, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        // One valid binding, one to a missing folder, one to a removed profile.
        let realDir = paths.home.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        try bindings.add(Binding(prefix: realDir.path, profileID: "p1"))
        try bindings.add(Binding(prefix: paths.home.appendingPathComponent("ghost").path, profileID: "p1"))
        try bindings.add(Binding(prefix: realDir.path + "-x", profileID: "removed-profile"))
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: realDir.path + "-x"), withIntermediateDirectories: true)

        let result = item(svc.run(), "bindings.stale")
        XCTAssertEqual(result?.severity, .failure)
        if case .removeBindings(let prefixes)? = result?.fix {
            XCTAssertEqual(Set(prefixes).count, 2)  // ghost + removed-profile binding
            XCTAssertTrue(prefixes.contains { $0.hasSuffix("ghost") })
        } else { XCTFail("expected removeBindings fix") }
    }

    func testAllValidBindingsAreOK() throws {
        let (svc, store, bindings, _, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        let dir = paths.home.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try bindings.add(Binding(prefix: dir.path, profileID: "p1"))
        XCTAssertEqual(item(svc.run(), "bindings")?.severity, .ok)
    }

    // MARK: - Per-profile

    func testMissingKeychainTokenWarnsForInactiveProfile() throws {
        let (svc, store, _, _, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        // No token written, p1 not active → warning.
        XCTAssertEqual(item(svc.run(), "token.p1")?.severity, .warning)
    }

    func testDanglingPluginFlaggedWithCleanFix() throws {
        let (svc, store, _, _, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        // enabledPlugins references a plugin not present on disk at all.
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "enabledPlugins": { "ralph-loop@official": true } }
        """)
        let result = item(svc.run(), "plugins.p1")
        XCTAssertEqual(result?.severity, .failure)
        XCTAssertEqual(result?.fix, .cleanPlugins(profileID: "p1", ids: ["ralph-loop@official"]))
    }

    func testHealthyPluginNotFlagged() throws {
        let (svc, store, _, _, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1")
        try seedPluginCache(paths: paths, id: "p1", pluginID: "good@official", version: "1.0.0")
        try seedSettingsJSON(paths: paths, id: "p1", json: """
        { "enabledPlugins": { "good@official": true } }
        """)
        XCTAssertNil(item(svc.run(), "plugins.p1"))  // no dangling-plugin item
    }

    // MARK: - Active pointer

    func testOrphanedActivePointerFails() throws {
        let (svc, store, _, _, _) = makeService(self)
        try store.setActiveProfileID("ghost-profile")
        XCTAssertEqual(item(svc.run(), "active.orphaned")?.severity, .failure)
    }
}
