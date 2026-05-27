import XCTest
@testable import ClaudeSwitchCore

final class ShellHookInstallerTests: XCTestCase {
    private func tempRcFile() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("shell-hook-tests")
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(".zshrc")
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return url
    }

    // MARK: - Shell detection

    func testDetectZshFromShellPath() {
        XCTAssertEqual(ShellHookInstaller.detect(from: "/bin/zsh"), .zsh)
        XCTAssertEqual(ShellHookInstaller.detect(from: "/usr/local/bin/zsh"), .zsh)
    }

    func testDetectBashFromShellPath() {
        XCTAssertEqual(ShellHookInstaller.detect(from: "/bin/bash"), .bash)
        XCTAssertEqual(ShellHookInstaller.detect(from: "/opt/homebrew/bin/bash"), .bash)
    }

    func testDetectReturnsNilForUnsupportedShell() {
        XCTAssertNil(ShellHookInstaller.detect(from: "/usr/local/bin/fish"))
        XCTAssertNil(ShellHookInstaller.detect(from: nil))
        XCTAssertNil(ShellHookInstaller.detect(from: ""))
    }

    // MARK: - install / uninstall

    func testInstallAppendsMarkerBlockToMissingFile() throws {
        let rc = tempRcFile()
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        let content = try String(contentsOf: rc, encoding: .utf8)
        XCTAssertTrue(content.contains("# >>> Claude Switch >>>"))
        XCTAssertTrue(content.contains("# <<< Claude Switch <<<"))
        XCTAssertTrue(content.contains("claude-switch ensure-for"))
    }

    func testZshSnippetEvalsEnsureForOutput() {
        // 0.2.0+: the hook must `eval` ensure-for's stdout so the env-var
        // path (CLAUDE_CONFIG_DIR, CLAUDE_CODE_OAUTH_TOKEN) reaches the
        // current shell. A plain command invocation would print the export
        // lines but not actually export them.
        let snippet = ShellHookInstaller.snippet(for: .zsh)
        XCTAssertTrue(snippet.contains(#"eval "$(command claude-switch ensure-for "$PWD" 2>/dev/null)""#),
                      "zsh snippet must eval-wrap ensure-for")
    }

    func testBashSnippetEvalsEnsureForOutput() {
        let snippet = ShellHookInstaller.snippet(for: .bash)
        XCTAssertTrue(snippet.contains(#"eval "$(command claude-switch ensure-for "$PWD" 2>/dev/null)""#),
                      "bash snippet must eval-wrap ensure-for")
    }

    func testInstallPreservesExistingContent() throws {
        let rc = tempRcFile()
        try "alias ls='ls -G'\nexport FOO=bar\n".write(
            to: rc, atomically: true, encoding: .utf8)
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        let content = try String(contentsOf: rc, encoding: .utf8)
        XCTAssertTrue(content.contains("alias ls='ls -G'"))
        XCTAssertTrue(content.contains("export FOO=bar"))
        XCTAssertTrue(content.contains("# >>> Claude Switch >>>"))
    }

    func testInstallTwiceLeavesOnlyOneBlock() throws {
        let rc = tempRcFile()
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        let content = try String(contentsOf: rc, encoding: .utf8)
        let occurrences = content.components(of: "# >>> Claude Switch >>>").count - 1
        XCTAssertEqual(occurrences, 1)
    }

    func testUninstallRemovesMarkerBlock() throws {
        let rc = tempRcFile()
        try "alias ls='ls -G'\n".write(to: rc, atomically: true, encoding: .utf8)
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        try ShellHookInstaller.uninstall(rcFile: rc)
        let content = try String(contentsOf: rc, encoding: .utf8)
        XCTAssertFalse(content.contains("# >>> Claude Switch >>>"))
        XCTAssertFalse(content.contains("claude-switch ensure-for"))
        XCTAssertTrue(content.contains("alias ls='ls -G'"))
    }

    func testUninstallIsNoOpWhenFileMissing() {
        let rc = tempRcFile()
        XCTAssertNoThrow(try ShellHookInstaller.uninstall(rcFile: rc))
    }

    func testIsInstalledReflectsState() throws {
        let rc = tempRcFile()
        XCTAssertFalse(ShellHookInstaller.isInstalled(rcFile: rc))
        try ShellHookInstaller.install(.zsh, rcFile: rc)
        XCTAssertTrue(ShellHookInstaller.isInstalled(rcFile: rc))
        try ShellHookInstaller.uninstall(rcFile: rc)
        XCTAssertFalse(ShellHookInstaller.isInstalled(rcFile: rc))
    }

    func testBashSnippetUsesPromptCommand() throws {
        let rc = tempRcFile()
        try ShellHookInstaller.install(.bash, rcFile: rc)
        let content = try String(contentsOf: rc, encoding: .utf8)
        XCTAssertTrue(content.contains("PROMPT_COMMAND"))
        XCTAssertTrue(content.contains("_CLAUDE_SWITCH_LAST_PWD"))
    }
}

private extension String {
    /// Helper used in testInstallTwiceLeavesOnlyOneBlock to count occurrences.
    func components(of substring: String) -> [String] {
        components(separatedBy: substring)
    }
}
