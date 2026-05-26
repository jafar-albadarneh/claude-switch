import XCTest
@testable import ClaudeSwitchCore

final class InMemoryKeychainTests: XCTestCase {
    func testWriteThenReadReturnsData() throws {
        let kc = InMemoryKeychain()
        try kc.write(Data("token".utf8), service: "svc", account: "me")
        XCTAssertEqual(try kc.read(service: "svc", account: "me"), Data("token".utf8))
    }

    func testReadMissingReturnsNil() throws {
        let kc = InMemoryKeychain()
        XCTAssertNil(try kc.read(service: "svc", account: "me"))
    }

    func testWriteOverwrites() throws {
        let kc = InMemoryKeychain()
        try kc.write(Data("a".utf8), service: "svc", account: "me")
        try kc.write(Data("b".utf8), service: "svc", account: "me")
        XCTAssertEqual(try kc.read(service: "svc", account: "me"), Data("b".utf8))
    }

    func testDeleteRemoves() throws {
        let kc = InMemoryKeychain()
        try kc.write(Data("a".utf8), service: "svc", account: "me")
        try kc.delete(service: "svc", account: "me")
        XCTAssertNil(try kc.read(service: "svc", account: "me"))
    }

    func testDeleteMissingIsNoOp() throws {
        let kc = InMemoryKeychain()
        XCTAssertNoThrow(try kc.delete(service: "svc", account: "me"))
    }

    func testServiceAndAccountFormDistinctKeys() throws {
        let kc = InMemoryKeychain()
        try kc.write(Data("1".utf8), service: "svc", account: "a")
        try kc.write(Data("2".utf8), service: "svc", account: "b")
        XCTAssertEqual(try kc.read(service: "svc", account: "a"), Data("1".utf8))
        XCTAssertEqual(try kc.read(service: "svc", account: "b"), Data("2".utf8))
    }
}
