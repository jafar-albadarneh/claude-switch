import XCTest
@testable import ClaudeSwitchCore

final class ParallelActivatorTests: XCTestCase {
    func testExportSnippetSetsConfigDirAndClearsLegacyTokenVar() {
        // CLAUDE_CONFIG_DIR is the only thing claude needs. The legacy
        // CLAUDE_CODE_OAUTH_TOKEN env var (used during early dev) is
        // explicitly unset so a stale value from before this release can't
        // win over the credentials file claude reads.
        let dir = URL(fileURLWithPath: "/Users/x/.claude-switch/profiles/p1/config")
        let snippet = ParallelActivator.exportSnippet(configDir: dir)

        XCTAssertTrue(snippet.contains("export CLAUDE_CONFIG_DIR='/Users/x/.claude-switch/profiles/p1/config'"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CODE_OAUTH_TOKEN"))
        XCTAssertTrue(snippet.hasSuffix("\n"))
    }

    func testExportSnippetSingleQuotesPaths() {
        // Single-quoting protects against $, `, and other expansions.
        let dir = URL(fileURLWithPath: "/tmp/has$var")
        let snippet = ParallelActivator.exportSnippet(configDir: dir)
        XCTAssertTrue(snippet.contains("'/tmp/has$var'"))
    }

    func testUnsetSnippetUnsetsBoth() {
        let snippet = ParallelActivator.unsetSnippet()
        XCTAssertTrue(snippet.contains("unset CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(snippet.contains("unset CLAUDE_CODE_OAUTH_TOKEN"))
        XCTAssertTrue(snippet.hasSuffix("\n"))
    }

    func testCommentEmitsShellSafeComment() {
        XCTAssertEqual(ParallelActivator.comment("hello"),
                       "# claude-switch: hello\n")
    }

    func testCommentStripsNewlinesToPreventEscape() {
        // A multi-line message could otherwise inject shell code on the
        // second line. Comments must stay single-line.
        let snippet = ParallelActivator.comment("line1\nrm -rf /")
        XCTAssertFalse(snippet.contains("\nrm -rf"))
        XCTAssertTrue(snippet.contains("line1 rm -rf /"))
    }
}
