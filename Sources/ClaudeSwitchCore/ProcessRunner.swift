import Foundation

/// Result of running a subprocess to completion.
public struct ProcessResult: Equatable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Indirection over launching subprocesses so tests can inject canned output
/// without touching the real system.
public protocol ProcessRunner {
    func run(_ executable: String, args: [String]) throws -> ProcessResult
}
