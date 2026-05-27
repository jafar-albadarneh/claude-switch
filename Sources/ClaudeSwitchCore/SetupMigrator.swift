import Foundation

/// First-run migration: captures the user's currently logged-in account into
/// "Profile 1" so the app can start managing it without disrupting their setup.
///
/// Moves `~/.claude` into the new profile's `dot-claude` (same-filesystem rename,
/// instant), copies `~/.claude.json`, snapshots the active Keychain token, and
/// repoints `~/.claude` at the relocated directory.
public final class SetupMigrator {
    private let paths: Paths
    private let store: ProfileStore
    private let keychain: KeychainStore
    private let fileManager: FileManager
    private let account: String
    private let activeKeychainService: String
    private let idGenerator: () -> String
    private let oauthReader: OAuthAccountReader

    public init(
        paths: Paths,
        store: ProfileStore,
        keychain: KeychainStore,
        account: String,
        fileManager: FileManager = .default,
        activeKeychainService: String = "Claude Code-credentials",
        idGenerator: @escaping () -> String = { UUID().uuidString },
        oauthReader: @escaping OAuthAccountReader
    ) {
        self.paths = paths
        self.store = store
        self.keychain = keychain
        self.fileManager = fileManager
        self.account = account
        self.activeKeychainService = activeKeychainService
        self.idGenerator = idGenerator
        self.oauthReader = oauthReader
    }

    /// Runs the migration if it has not been done yet. Returns the new profile,
    /// or nil if there is nothing to migrate (already migrated, not logged in,
    /// or the current state is inconsistent and not safe to touch).
    public func migrateCurrentAccountIfNeeded() throws -> Profile? {
        if try store.activeProfileID() != nil { return nil }
        guard fileManager.fileExists(atPath: paths.liveClaudeJSON.path) else { return nil }
        guard let info = try oauthReader(paths.liveClaudeJSON) else { return nil }
        guard let token = try keychain.read(
            service: activeKeychainService, account: account) else { return nil }

        let id = idGenerator()
        try fileManager.createDirectory(
            at: paths.profileDir(id), withIntermediateDirectories: true)
        // v2 layout: `.claude/` and `.claude.json` live under config/.
        try fileManager.createDirectory(
            at: paths.profileConfigDir(id), withIntermediateDirectories: true)

        if fileManager.fileExists(atPath: paths.liveClaudeDir.path) {
            // If ~/.claude is already a symlink without an active profile recorded,
            // we are in a half-migrated state; refuse to clobber.
            let attrs = try? fileManager.attributesOfItem(atPath: paths.liveClaudeDir.path)
            if (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink {
                return nil
            }
            try fileManager.moveItem(at: paths.liveClaudeDir, to: paths.profileDotClaude(id))
        } else {
            try fileManager.createDirectory(
                at: paths.profileDotClaude(id), withIntermediateDirectories: true)
        }

        try fileManager.copyItem(at: paths.liveClaudeJSON, to: paths.profileClaudeJSON(id))

        let profile = Profile(
            id: id,
            emailAddress: info.emailAddress,
            displayName: info.displayName,
            organizationName: info.organizationName,
            planLabel: info.planLabel,
            accountUuid: info.accountUuid,
            avatarColorHex: AvatarColors.pick(seed: info.emailAddress)
        )
        try keychain.write(token, service: profile.keychainBackupService, account: account)
        try store.save(profile)
        try fileManager.createSymbolicLink(
            atPath: paths.liveClaudeDir.path,
            withDestinationPath: paths.profileDotClaude(id).path)
        try store.setActiveProfileID(id)
        return profile
    }
}
