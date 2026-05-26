import Foundation
@testable import ClaudeSwitchCore

/// In-memory `KeychainStore` test double. Shared by the engine tests so they
/// never touch the real macOS Keychain.
final class InMemoryKeychain: KeychainStore {
    private var store: [String: Data] = [:]

    /// Test hook: when set, the next `write` to that service throws once and
    /// clears the flag. Used to drive rollback tests.
    var failNextWriteToService: String?

    private func key(_ service: String, _ account: String) -> String {
        "\(service)\u{0}\(account)"
    }

    func read(service: String, account: String) throws -> Data? {
        store[key(service, account)]
    }

    func write(_ data: Data, service: String, account: String) throws {
        if failNextWriteToService == service {
            failNextWriteToService = nil
            throw NSError(domain: "InMemoryKeychain", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "injected failure"])
        }
        store[key(service, account)] = data
    }

    func delete(service: String, account: String) throws {
        store[key(service, account)] = nil
    }
}
