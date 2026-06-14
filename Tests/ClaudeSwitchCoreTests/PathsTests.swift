import XCTest
@testable import ClaudeSwitchCore

final class PathsTests: XCTestCase {
    func testDerivesLayoutFromHome() {
        let paths = Paths(home: URL(fileURLWithPath: "/tmp/fakehome"))

        XCTAssertEqual(paths.liveClaudeJSON.path, "/tmp/fakehome/.claude.json")
        XCTAssertEqual(paths.liveClaudeDir.path, "/tmp/fakehome/.claude")
        XCTAssertEqual(paths.switchRoot.path, "/tmp/fakehome/.claude-switch")
        XCTAssertEqual(paths.profilesDir.path, "/tmp/fakehome/.claude-switch/profiles")
        XCTAssertEqual(paths.stateFile.path, "/tmp/fakehome/.claude-switch/state.json")
        XCTAssertEqual(paths.backupsDir.path, "/tmp/fakehome/.claude-switch/backups")
        XCTAssertEqual(paths.bindingsFile.path,
                       "/tmp/fakehome/.claude-switch/bindings.json")
    }

    func testDerivesPerProfilePathsV2Layout() {
        let paths = Paths(home: URL(fileURLWithPath: "/tmp/fakehome"))
        let base = "/tmp/fakehome/.claude-switch/profiles/abc"

        XCTAssertEqual(paths.profileDir("abc").path, base)
        XCTAssertEqual(paths.profileMeta("abc").path, "\(base)/profile.json")
        XCTAssertEqual(paths.profileConfigDir("abc").path, "\(base)/config")
        XCTAssertEqual(paths.profileClaudeJSON("abc").path,
                       "\(base)/config/.claude.json")
        XCTAssertEqual(paths.profileDotClaude("abc").path,
                       "\(base)/config/.claude")
    }

    func testDerivesMcpAndSkillsPaths() {
        let paths = Paths(home: URL(fileURLWithPath: "/tmp/fakehome"))
        let base = "/tmp/fakehome/.claude-switch/profiles/abc"

        XCTAssertEqual(paths.profileSettingsJSON("abc").path,
                       "\(base)/config/.claude/settings.json")
        XCTAssertEqual(paths.profileSkillsDir("abc").path,
                       "\(base)/config/.claude/skills")
        XCTAssertEqual(paths.profileInstalledPluginsJSON("abc").path,
                       "\(base)/config/.claude/plugins/installed_plugins.json")
        XCTAssertEqual(paths.profileDisabledMcp("abc").path,
                       "\(base)/disabled-mcp.json")
    }

    func testLegacyV1PathsRemainAvailableForMigration() {
        let paths = Paths(home: URL(fileURLWithPath: "/tmp/fakehome"))
        let base = "/tmp/fakehome/.claude-switch/profiles/abc"

        XCTAssertEqual(paths.legacyProfileClaudeJSON("abc").path,
                       "\(base)/claude.json")
        XCTAssertEqual(paths.legacyProfileDotClaude("abc").path,
                       "\(base)/dot-claude")
    }
}
