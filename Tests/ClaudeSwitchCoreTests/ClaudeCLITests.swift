import XCTest
@testable import ClaudeSwitchCore

final class ClaudeCLITests: XCTestCase {
    func testAuthStatusReturnsStdoutOnSuccess() throws {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 0, stdout: Data(#"{"ok":true}"#.utf8))
        }
        let cli = ClaudeCLI(runner: runner)

        XCTAssertEqual(try cli.authStatusJSON(), Data(#"{"ok":true}"#.utf8))
        XCTAssertEqual(runner.calls.first?.executable, "claude")
        XCTAssertEqual(runner.calls.first?.args, ["auth", "status", "--json"])
    }

    func testAuthStatusThrowsOnNonZeroExit() {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 1, stderr: Data("nope".utf8))
        }
        let cli = ClaudeCLI(runner: runner)
        XCTAssertThrowsError(try cli.authStatusJSON())
    }

    func testAuthLoginConstructsClaudeaiCommand() throws {
        let runner = FakeProcessRunner()
        let cli = ClaudeCLI(runner: runner)
        try cli.authLogin(email: nil)
        XCTAssertEqual(runner.calls.first?.args, ["auth", "login", "--claudeai"])
    }

    func testAuthLoginIncludesEmailWhenProvided() throws {
        let runner = FakeProcessRunner()
        let cli = ClaudeCLI(runner: runner)
        try cli.authLogin(email: "x@y.com")
        XCTAssertEqual(runner.calls.first?.args,
                       ["auth", "login", "--claudeai", "--email", "x@y.com"])
    }

    func testAuthLogoutConstructsCommand() throws {
        let runner = FakeProcessRunner()
        let cli = ClaudeCLI(runner: runner)
        try cli.authLogout()
        XCTAssertEqual(runner.calls.first?.args, ["auth", "logout"])
    }

    func testAuthLoginWrapsInScriptForPTYWhenScriptBinarySet() throws {
        let runner = FakeProcessRunner()
        let cli = ClaudeCLI(
            runner: runner,
            claudeBinary: "/usr/local/bin/claude",
            scriptBinary: "/usr/bin/script")
        try cli.authLogin(email: nil)

        XCTAssertEqual(runner.calls.first?.executable, "/usr/bin/script")
        XCTAssertEqual(runner.calls.first?.args, [
            "-q", "/dev/null", "/usr/local/bin/claude", "auth", "login", "--claudeai",
        ])
    }

    func testRunChecksLogToProvidedLogger() throws {
        var lines: [String] = []
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 0, stdout: Data("ok".utf8),
                          stderr: Data("a warning".utf8))
        }
        let cli = ClaudeCLI(runner: runner, logger: { lines.append($0) })
        _ = try cli.authStatusJSON()
        XCTAssertTrue(lines.contains { $0.contains("auth status --json") && $0.contains("exit=0") })
        XCTAssertTrue(lines.contains { $0.contains("a warning") })
    }

    func testAuthLoginWrappedWithEmail() throws {
        let runner = FakeProcessRunner()
        let cli = ClaudeCLI(
            runner: runner,
            claudeBinary: "/usr/local/bin/claude",
            scriptBinary: "/usr/bin/script")
        try cli.authLogin(email: "x@y.com")

        XCTAssertEqual(runner.calls.first?.args, [
            "-q", "/dev/null", "/usr/local/bin/claude",
            "auth", "login", "--claudeai", "--email", "x@y.com",
        ])
    }

    func testIsClaudeRunningReturnsTrueWhenPgrepFindsAProcess() {
        let runner = FakeProcessRunner()
        runner.responder = { exec, _ in
            exec.hasSuffix("pgrep")
                ? ProcessResult(exitCode: 0, stdout: Data("12345\n".utf8))
                : ProcessResult(exitCode: 0)
        }
        let cli = ClaudeCLI(runner: runner)
        XCTAssertTrue(cli.isClaudeRunning())
    }

    func testIsClaudeRunningReturnsFalseWhenPgrepFindsNothing() {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in ProcessResult(exitCode: 1) }
        let cli = ClaudeCLI(runner: runner)
        XCTAssertFalse(cli.isClaudeRunning())
    }
}
