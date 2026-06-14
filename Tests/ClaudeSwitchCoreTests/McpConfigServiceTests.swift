import XCTest
@testable import ClaudeSwitchCore

final class McpConfigServiceTests: XCTestCase {

    private func makeService(
        _ testCase: XCTestCase,
        claudeRunning: Bool = false
    ) -> (McpConfigService, ProfileStore, Paths) {
        let paths = makeTempHome(testCase)
        let store = ProfileStore(paths: paths)
        try! store.ensureDirectories()
        let bindings = BindingsStore(paths: paths)
        let service = McpConfigService(
            paths: paths, store: store, bindingsStore: bindings,
            isClaudeRunning: { claudeRunning })
        return (service, store, paths)
    }

    // MARK: - User scope discovery + toggle

    func testListsUserServers() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "mcpServers": {
            "ctx": { "type": "stdio", "command": "npx", "args": ["-y", "ctx"] },
            "remote": { "type": "http", "url": "https://example.com/mcp" }
        } }
        """)
        let servers = try service.userServers(profileID: "p1")
        XCTAssertEqual(servers.map(\.name), ["ctx", "remote"])
        XCTAssertEqual(servers[0].transport, "stdio")
        XCTAssertEqual(servers[0].detail, "npx -y ctx")
        XCTAssertTrue(servers.allSatisfy { $0.enablement == .enabled })
    }

    func testDisableStashesAndRemovesThenRestores() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "numStartups": 7, "mcpServers": {
            "ctx": { "type": "stdio", "command": "npx", "args": ["-y", "ctx"], "env": {"K": "V"} }
        } }
        """)

        try service.setUserServer(name: "ctx", enabled: false, profileID: "p1")

        // Gone from live, foreign keys preserved.
        let live = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        XCTAssertTrue((live["mcpServers"] as? [String: Any])?.isEmpty ?? false)
        XCTAssertEqual(live["numStartups"] as? Int, 7)

        // Shows as disabled.
        var servers = try service.userServers(profileID: "p1")
        XCTAssertEqual(servers.count, 1)
        XCTAssertEqual(servers[0].enablement, .disabled)
        XCTAssertEqual(servers[0].origin, .stashed)

        // Restore: byte-equivalent definition returns.
        try service.setUserServer(name: "ctx", enabled: true, profileID: "p1")
        servers = try service.userServers(profileID: "p1")
        XCTAssertEqual(servers[0].enablement, .enabled)
        let restored = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        let def = try XCTUnwrap((restored["mcpServers"] as? [String: Any])?["ctx"] as? [String: Any])
        XCTAssertEqual(def["command"] as? String, "npx")
        XCTAssertEqual((def["env"] as? [String: Any])?["K"] as? String, "V")
        // Stash cleared.
        XCTAssertTrue(DisabledMcpStore(paths: paths).load(profileID: "p1").isEmpty)
    }

    func testReconciliationLiveWinsOverStash() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "mcpServers": { "ctx": { "command": "new" } } }
        """)
        // Simulate a stale stash entry for a server the user re-added by hand.
        try DisabledMcpStore(paths: paths).stash(
            name: "ctx", definition: ["command": "old"], profileID: "p1")

        let servers = try service.userServers(profileID: "p1")
        XCTAssertEqual(servers.count, 1)  // not duplicated
        XCTAssertEqual(servers[0].enablement, .enabled)
        // Stash dropped.
        XCTAssertTrue(DisabledMcpStore(paths: paths).load(profileID: "p1").isEmpty)
    }

    // MARK: - Routing (active vs inactive)

    func testActiveProfileEditsLiveFileNotSnapshot() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "mcpServers": { "ctx": { "command": "npx" } } }
        """)
        // Make p1 active and seed a DIFFERENT live ~/.claude.json.
        try store.setActiveProfileID("p1")
        try Data("""
        { "mcpServers": { "ctx": { "command": "npx" }, "extra": { "command": "node" } } }
        """.utf8).write(to: paths.liveClaudeJSON)

        try service.setUserServer(name: "extra", enabled: false, profileID: "p1")

        // The live file changed...
        let live = try XCTUnwrap(JSONFileEditor.readObject(at: paths.liveClaudeJSON))
        XCTAssertNil((live["mcpServers"] as? [String: Any])?["extra"])
        // ...the snapshot did NOT.
        let snap = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        XCTAssertEqual((snap["mcpServers"] as? [String: Any])?.count, 1)
    }

    func testClaudeRunningGuardOnActiveProfile() throws {
        let (service, store, paths) = makeService(self, claudeRunning: true)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "mcpServers": { "ctx": { "command": "npx" } } }
        """)
        try store.setActiveProfileID("p1")
        try Data("""
        { "mcpServers": { "ctx": { "command": "npx" } } }
        """.utf8).write(to: paths.liveClaudeJSON)

        XCTAssertThrowsError(
            try service.setUserServer(name: "ctx", enabled: false, profileID: "p1")
        ) { XCTAssertEqual($0 as? McpConfigError, .claudeRunning) }

        // force bypasses the guard.
        try service.setUserServer(name: "ctx", enabled: false, profileID: "p1", force: true)
        XCTAssertEqual(try service.userServers(profileID: "p1").first?.enablement, .disabled)
    }

    func testInactiveProfileNotGuardedByRunningClaude() throws {
        let (service, store, paths) = makeService(self, claudeRunning: true)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "mcpServers": { "ctx": { "command": "npx" } } }
        """)
        // p1 is NOT active, so a running claude doesn't matter.
        try service.setUserServer(name: "ctx", enabled: false, profileID: "p1")
        XCTAssertEqual(try service.userServers(profileID: "p1").first?.enablement, .disabled)
    }

    func testDeleteUserServerRemovesDefinitionAndStash() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "numStartups": 3, "mcpServers": {
            "ctx": { "command": "npx" },
            "keep": { "command": "node" }
        } }
        """)
        // Also leave a stash entry to prove delete clears it.
        try DisabledMcpStore(paths: paths).stash(
            name: "ctx", definition: ["command": "old"], profileID: "p1")

        try service.deleteUserServer(name: "ctx", profileID: "p1")

        let live = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        let servers = try XCTUnwrap(live["mcpServers"] as? [String: Any])
        XCTAssertNil(servers["ctx"])
        XCTAssertNotNil(servers["keep"])           // sibling untouched
        XCTAssertEqual(live["numStartups"] as? Int, 3)
        XCTAssertTrue(DisabledMcpStore(paths: paths).load(profileID: "p1").isEmpty)
        // Gone from the listing entirely.
        XCTAssertEqual(try service.userServers(profileID: "p1").map(\.name), ["keep"])
    }

    func testDeleteUserServerIsIdempotent() throws {
        let (service, store, paths) = makeService(self)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: "{}")
        XCTAssertNoThrow(try service.deleteUserServer(name: "ghost", profileID: "p1"))
    }

    // MARK: - Project scope

    func testProjectServersReflectEnabledDisabledArrays() throws {
        let (service, store, paths) = makeService(self)
        // A project dir with a .mcp.json.
        let projectDir = paths.home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try Data("""
        { "mcpServers": {
            "play": { "command": "playwright" },
            "sql":  { "command": "sqlite" },
            "fresh": { "command": "x" }
        } }
        """.utf8).write(to: projectDir.appendingPathComponent(".mcp.json"))

        let projectKey = Binding.normalize(projectDir.path)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "projects": { "\(projectKey)": {
            "enabledMcpjsonServers": ["play"],
            "disabledMcpjsonServers": ["sql"],
            "lastCost": 1.5
        } } }
        """)

        let servers = try service.projectServers(profileID: "p1", projectPath: projectDir.path)
        let byName = Dictionary(uniqueKeysWithValues: servers.map { ($0.name, $0.enablement) })
        XCTAssertEqual(byName["play"], .enabled)
        XCTAssertEqual(byName["sql"], .disabled)
        XCTAssertEqual(byName["fresh"], .undecided)
    }

    func testSetProjectServerPreservesSiblingKeys() throws {
        let (service, store, paths) = makeService(self)
        let projectDir = paths.home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try Data("""
        { "mcpServers": { "play": { "command": "playwright" } } }
        """.utf8).write(to: projectDir.appendingPathComponent(".mcp.json"))

        let projectKey = Binding.normalize(projectDir.path)
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "projects": { "\(projectKey)": {
            "disabledMcpServers": ["plugin:context7:context7"],
            "lastCost": 2.0
        } } }
        """)

        try service.setProjectServer(
            name: "play", enabled: true, profileID: "p1", projectPath: projectDir.path)

        let root = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        let entry = try XCTUnwrap((root["projects"] as? [String: Any])?[projectKey] as? [String: Any])
        XCTAssertEqual(entry["enabledMcpjsonServers"] as? [String], ["play"])
        // The undocumented native key and other siblings survive.
        XCTAssertEqual(entry["disabledMcpServers"] as? [String], ["plugin:context7:context7"])
        XCTAssertEqual(entry["lastCost"] as? Double, 2.0)
    }

    func testSetProjectServerCreatesEntryWhenAbsent() throws {
        let (service, store, paths) = makeService(self)
        let projectDir = paths.home.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try Data("{ \"mcpServers\": { \"play\": { \"command\": \"x\" } } }".utf8)
            .write(to: projectDir.appendingPathComponent(".mcp.json"))
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: "{}")

        try service.setProjectServer(
            name: "play", enabled: false, profileID: "p1", projectPath: projectDir.path)

        let key = Binding.normalize(projectDir.path)
        let root = try XCTUnwrap(JSONFileEditor.readObject(at: paths.profileClaudeJSON("p1")))
        let entry = try XCTUnwrap((root["projects"] as? [String: Any])?[key] as? [String: Any])
        XCTAssertEqual(entry["disabledMcpjsonServers"] as? [String], ["play"])
    }

    // MARK: - knownProjects

    func testKnownProjectsSortedByRecencyMostRecentFirst() throws {
        let (service, store, paths) = makeService(self)
        let fm = FileManager.default
        // Three real dirs with controlled modification times.
        func makeDir(_ name: String, daysAgo: Int) throws -> String {
            let dir = paths.home.appendingPathComponent(name)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let date = Date(timeIntervalSinceNow: TimeInterval(-daysAgo * 86_400))
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: dir.path)
            return dir.path
        }
        let old = try makeDir("old-proj", daysAgo: 30)
        let recent = try makeDir("recent-proj", daysAgo: 1)
        let middle = try makeDir("mid-proj", daysAgo: 10)
        let bindings = BindingsStore(paths: paths)
        for p in [old, recent, middle] { try bindings.add(Binding(prefix: p, profileID: "p1")) }
        try seedProfileConfig(store: store, paths: paths, id: "p1")

        let projects = try service.knownProjects(profileID: "p1")
        XCTAssertEqual(projects.map { ($0.path as NSString).lastPathComponent },
                       ["recent-proj", "mid-proj", "old-proj"])
    }

    func testKnownProjectsUnionsAndFiltersStale() throws {
        let (service, store, paths) = makeService(self)
        // One real dir from bindings, one stale path from .claude.json projects.
        let realDir = paths.home.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        try BindingsStore(paths: paths).add(
            Binding(prefix: realDir.path, profileID: "p1"))

        let stale = paths.home.appendingPathComponent("ghost").path
        try seedProfileConfig(store: store, paths: paths, id: "p1", claudeJSON: """
        { "projects": { "\(Binding.normalize(stale))": {} } }
        """)

        let projects = try service.knownProjects(profileID: "p1")
        XCTAssertEqual(projects.map(\.path), [Binding.normalize(realDir.path)])
        XCTAssertTrue(projects[0].fromBinding)
    }
}
