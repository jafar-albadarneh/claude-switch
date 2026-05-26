import Foundation
@testable import ClaudeSwitchCore

/// Seeds a profile on disk + in the keychain so engine tests can simulate an
/// already-captured account: profile.json, a dot-claude dir with a marker file
/// (to prove directory isolation), a saved claude.json, and a backup token.
@discardableResult
func seedProfile(
    store: ProfileStore,
    paths: Paths,
    keychain: KeychainStore,
    account: String,
    id: String,
    email: String = "user@example.com",
    claudeJSON: String,
    token: String,
    marker: String = "data",
    createdAt: Date = Date()
) throws -> Profile {
    let profile = Profile(id: id, emailAddress: email, createdAt: createdAt)
    try store.save(profile)
    let dot = paths.profileDotClaude(id)
    try FileManager.default.createDirectory(at: dot, withIntermediateDirectories: true)
    try Data(marker.utf8).write(to: dot.appendingPathComponent("marker.txt"))
    try Data(claudeJSON.utf8).write(to: paths.profileClaudeJSON(id))
    try keychain.write(Data(token.utf8), service: profile.keychainBackupService, account: account)
    return profile
}
