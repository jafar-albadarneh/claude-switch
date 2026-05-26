import Foundation

/// Minimal generic-password store. The engine talks to this protocol so tests
/// can substitute an in-memory fake instead of touching the real Keychain.
public protocol KeychainStore {
    /// Returns the stored secret, or nil if no item exists.
    func read(service: String, account: String) throws -> Data?
    /// Creates or replaces the secret for (service, account).
    func write(_ data: Data, service: String, account: String) throws
    /// Removes the item. A missing item is not an error.
    func delete(service: String, account: String) throws
}
