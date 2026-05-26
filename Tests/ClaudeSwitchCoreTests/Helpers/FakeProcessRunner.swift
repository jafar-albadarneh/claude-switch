import Foundation
@testable import ClaudeSwitchCore

/// Records subprocess invocations and returns whatever `responder` says (or
/// exit 0 with empty output if unset). Used by ClaudeCLI tests.
final class FakeProcessRunner: ProcessRunner {
    var calls: [(executable: String, args: [String])] = []
    var responder: ((String, [String]) -> ProcessResult)?

    func run(_ executable: String, args: [String]) throws -> ProcessResult {
        calls.append((executable, args))
        return responder?(executable, args) ?? ProcessResult(exitCode: 0)
    }
}
