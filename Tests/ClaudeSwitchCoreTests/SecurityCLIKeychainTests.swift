import XCTest
@testable import ClaudeSwitchCore

final class SecurityCLIKeychainTests: XCTestCase {
    func testReadStripsTrailingNewlineFromSecurityOutput() throws {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 0, stdout: Data("tokenvalue\n".utf8))
        }
        let kc = SecurityCLIKeychain(runner: runner)
        XCTAssertEqual(try kc.read(service: "svc", account: "me"), Data("tokenvalue".utf8))
    }

    func testReadConstructsFindCommand() throws {
        let runner = FakeProcessRunner()
        let kc = SecurityCLIKeychain(runner: runner)
        _ = try kc.read(service: "Claude Code-credentials", account: "me")
        XCTAssertEqual(runner.calls.first?.args,
                       ["find-generic-password", "-s", "Claude Code-credentials", "-a", "me", "-w"])
    }

    func testReadReturnsNilWhenItemNotFound() throws {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(
                exitCode: 44,
                stderr: Data("security: SecKeychain... could not be found in the keychain.".utf8))
        }
        let kc = SecurityCLIKeychain(runner: runner)
        XCTAssertNil(try kc.read(service: "svc", account: "me"))
    }

    func testReadThrowsOnOtherErrors() {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 5, stderr: Data("permission denied".utf8))
        }
        let kc = SecurityCLIKeychain(runner: runner)
        XCTAssertThrowsError(try kc.read(service: "svc", account: "me"))
    }

    func testWriteConstructsAddCommandWithUpdateFlag() throws {
        let runner = FakeProcessRunner()
        let kc = SecurityCLIKeychain(runner: runner)
        try kc.write(Data("data".utf8), service: "svc", account: "me")
        XCTAssertEqual(runner.calls.first?.args,
                       ["add-generic-password", "-U", "-s", "svc", "-a", "me", "-w", "data"])
    }

    func testDeleteTreatsNotFoundAsSuccess() throws {
        let runner = FakeProcessRunner()
        runner.responder = { _, _ in
            ProcessResult(exitCode: 44, stderr: Data("could not be found".utf8))
        }
        let kc = SecurityCLIKeychain(runner: runner)
        XCTAssertNoThrow(try kc.delete(service: "svc", account: "me"))
    }

    func testDeleteConstructsDeleteCommand() throws {
        let runner = FakeProcessRunner()
        let kc = SecurityCLIKeychain(runner: runner)
        try kc.delete(service: "svc", account: "me")
        XCTAssertEqual(runner.calls.first?.args,
                       ["delete-generic-password", "-s", "svc", "-a", "me"])
    }
}
