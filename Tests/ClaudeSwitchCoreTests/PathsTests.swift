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
    }

    func testDerivesPerProfilePaths() {
        let paths = Paths(home: URL(fileURLWithPath: "/tmp/fakehome"))
        let base = "/tmp/fakehome/.claude-switch/profiles/abc"

        XCTAssertEqual(paths.profileDir("abc").path, base)
        XCTAssertEqual(paths.profileClaudeJSON("abc").path, "\(base)/claude.json")
        XCTAssertEqual(paths.profileDotClaude("abc").path, "\(base)/dot-claude")
        XCTAssertEqual(paths.profileMeta("abc").path, "\(base)/profile.json")
    }
}
