import Foundation

public enum KeychainCLIError: Error, Equatable {
    case notUTF8
    case security(code: Int32, stderr: String)
}

/// `KeychainStore` backed by the `/usr/bin/security` CLI. This is the path the
/// prior-art tools settle on because launching `security` only triggers one
/// "Always Allow" prompt (cross-app SecItem access trips it repeatedly).
public final class SecurityCLIKeychain: KeychainStore {
    private let runner: ProcessRunner
    private let securityBinary: String

    public init(
        runner: ProcessRunner = SystemProcessRunner(),
        securityBinary: String = "/usr/bin/security"
    ) {
        self.runner = runner
        self.securityBinary = securityBinary
    }

    public func read(service: String, account: String) throws -> Data? {
        let r = try runner.run(
            securityBinary,
            args: ["find-generic-password", "-s", service, "-a", account, "-w"])
        if r.exitCode == 0 {
            var bytes = r.stdout
            if bytes.last == 0x0A { bytes = bytes.dropLast() }   // strip trailing newline
            return bytes
        }
        if isNotFound(r) { return nil }
        throw KeychainCLIError.security(code: r.exitCode, stderr: stderrText(r))
    }

    public func write(_ data: Data, service: String, account: String) throws {
        guard let secret = String(data: data, encoding: .utf8) else {
            throw KeychainCLIError.notUTF8
        }
        let r = try runner.run(
            securityBinary,
            args: ["add-generic-password", "-U", "-s", service, "-a", account, "-w", secret])
        if r.exitCode != 0 {
            throw KeychainCLIError.security(code: r.exitCode, stderr: stderrText(r))
        }
    }

    public func delete(service: String, account: String) throws {
        let r = try runner.run(
            securityBinary,
            args: ["delete-generic-password", "-s", service, "-a", account])
        if r.exitCode == 0 || isNotFound(r) { return }
        throw KeychainCLIError.security(code: r.exitCode, stderr: stderrText(r))
    }

    private func isNotFound(_ r: ProcessResult) -> Bool {
        // The CLI reports "could not be found" with various exit codes across
        // OS versions; match the stderr text rather than rely on the code.
        stderrText(r).localizedCaseInsensitiveContains("could not be found")
    }

    private func stderrText(_ r: ProcessResult) -> String {
        String(data: r.stderr, encoding: .utf8) ?? ""
    }
}
