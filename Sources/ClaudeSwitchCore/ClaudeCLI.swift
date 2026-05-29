import Foundation

public enum ClaudeCLIError: Error, Equatable {
    case nonZeroExit(code: Int32, stderr: String)
}

extension ClaudeCLIError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .nonZeroExit(code, stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "claude exited with code \(code)."
                : "claude exited with code \(code): \(detail)"
        }
    }
}

/// Thin wrapper over the `claude` CLI's authentication subcommands plus a
/// running-process check via `pgrep`. The actual subprocess execution is
/// delegated to a `ProcessRunner` so tests can verify the command line and
/// stub the output without spawning real processes.
public final class ClaudeCLI {
    private let runner: ProcessRunner
    private let claudeBinary: String
    private let pgrepBinary: String
    /// When set, `authLogin` is run under this binary (typically `/usr/bin/script`)
    /// so `claude` sees a real PTY. Without a PTY, `claude auth login` appears to
    /// skip a finalization step needed for subsequent `claude` invocations to
    /// recognize the session, which manifests as "please sign in again".
    private let scriptBinary: String?
    private let logger: ((String) -> Void)?

    public init(
        runner: ProcessRunner,
        claudeBinary: String = "claude",
        pgrepBinary: String = "/usr/bin/pgrep",
        scriptBinary: String? = nil,
        logger: ((String) -> Void)? = nil
    ) {
        self.runner = runner
        self.claudeBinary = claudeBinary
        self.pgrepBinary = pgrepBinary
        self.scriptBinary = scriptBinary
        self.logger = logger
    }

    /// Raw JSON output of `claude auth status --json` so callers can parse the
    /// shape they need. Throws `ClaudeCLIError.nonZeroExit` if the CLI fails.
    public func authStatusJSON() throws -> Data {
        try runCheck(claudeBinary, ["auth", "status", "--json"]).stdout
    }

    /// Launches the subscription OAuth browser flow. Returns when the command
    /// exits (success or otherwise). When `email` is provided the login page
    /// is pre-populated, which makes "Add another account" friendlier.
    public func authLogin(email: String? = nil) throws {
        var args = ["auth", "login", "--claudeai"]
        if let email = email {
            args.append(contentsOf: ["--email", email])
        }
        if let script = scriptBinary {
            // `/usr/bin/script -q /dev/null <cmd> <args...>` allocates a PTY,
            // discards the transcript, and runs the command with stdin/stdout
            // attached to the pty so the command sees an interactive terminal.
            let wrapped = ["-q", "/dev/null", claudeBinary] + args
            _ = try runCheck(script, wrapped)
        } else {
            _ = try runCheck(claudeBinary, args)
        }
    }

    public func authLogout() throws {
        _ = try runCheck(claudeBinary, ["auth", "logout"])
    }

    /// Heuristic: any process named exactly `claude` is treated as an active
    /// Claude Code session. Switches mid-session are leaky so the engine uses
    /// this to warn before swapping out auth from under a running CLI.
    public func isClaudeRunning() -> Bool {
        guard let r = try? runner.run(pgrepBinary, args: ["-x", "claude"]) else {
            return false
        }
        return r.exitCode == 0
    }

    private func runCheck(_ executable: String, _ args: [String]) throws -> ProcessResult {
        let r = try runner.run(executable, args: args)
        let stderrText = String(data: r.stderr, encoding: .utf8) ?? ""
        let stdoutText = String(data: r.stdout, encoding: .utf8) ?? ""
        if let logger {
            let cmd = ([executable] + args).joined(separator: " ")
            logger("subprocess: \(cmd) -> exit=\(r.exitCode), stdout=\(r.stdout.count)B, stderr=\(r.stderr.count)B")
            if !stderrText.isEmpty {
                logger("  stderr: \(stderrText.prefix(2000))")
            }
            // On failure also surface stdout: when we wrap `claude` under
            // /usr/bin/script, script writes exec failures (e.g. a missing
            // binary) to the PTY, which lands on stdout, not stderr.
            if r.exitCode != 0, !stdoutText.isEmpty {
                logger("  stdout: \(stdoutText.prefix(2000))")
            }
        }
        if r.exitCode != 0 {
            // Prefer stderr, but fall back to stdout so the surfaced error isn't
            // empty when the failure was written to the PTY (see above).
            let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? stdoutText : stderrText
            throw ClaudeCLIError.nonZeroExit(code: r.exitCode, stderr: detail)
        }
        return r
    }
}
