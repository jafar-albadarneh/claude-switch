import Foundation

/// Glue between `BindingsStore`, `BindingResolver`, the profile metadata,
/// and the per-profile Keychain backup item. Decides what should happen for
/// a given cwd in env-var (parallel-binding) mode.
///
/// The applier does two things: (1) write the profile's credentials blob
/// into `config/.credentials.json` so claude can read + refresh + rotate it
/// autonomously, and (2) emit a shell snippet that exports
/// `CLAUDE_CONFIG_DIR` for the current shell.
///
/// We also slurp any refreshed credentials back into the Keychain backup on
/// each hook fire: claude rotates the access token when it expires and
/// writes the new pair to the file. By copying the file's contents back
/// into `claude-switch:<id>` when the file is newer, the Keychain backup
/// stays current across sessions and survives profile reactivation.
public final class BindingsApplier {
    public enum AppliedDecision: Equatable {
        /// No binding matched this path. Shell should unset both env vars
        /// (auto-unload semantics, mirrors direnv).
        case noMatch
        /// A binding matched, but the profile it points at no longer exists.
        case missingProfile(profileID: String)
        /// A binding matched, but the per-profile Keychain backup item
        /// (`claude-switch:<id>`) wasn't found. Profile is known; token is not.
        case missingToken(profileID: String, emailAddress: String)
        /// Happy path: credentials are staged in `config/.credentials.json`
        /// and CLAUDE_CONFIG_DIR is ready to be exported.
        case activated(
            profileID: String,
            emailAddress: String,
            configDir: URL)
    }

    private let bindingsStore: BindingsStore
    private let profileStore: ProfileStore
    private let paths: Paths
    private let keychain: KeychainStore
    private let account: String
    private let fileManager: FileManager

    public init(
        bindingsStore: BindingsStore,
        profileStore: ProfileStore,
        paths: Paths,
        keychain: KeychainStore,
        account: String,
        fileManager: FileManager = .default
    ) {
        self.bindingsStore = bindingsStore
        self.profileStore = profileStore
        self.paths = paths
        self.keychain = keychain
        self.account = account
        self.fileManager = fileManager
    }

    /// Resolves what should happen for `path`, writes the credentials file
    /// when activating, and slurps back any newer credentials claude
    /// already rotated into the file.
    public func apply(forPath path: String) throws -> AppliedDecision {
        let bindings = try bindingsStore.load()
        guard let binding = BindingResolver.resolve(path: path, in: bindings) else {
            return .noMatch
        }
        guard let profile = try? profileStore.load(id: binding.profileID) else {
            return .missingProfile(profileID: binding.profileID)
        }
        let configDir = paths.profileConfigDir(profile.id)
        let credsURL = configDir.appendingPathComponent(".credentials.json")

        // Slurp first: if claude already wrote a newer .credentials.json
        // (token rotated), copy it into the Keychain backup so the backup
        // stays current. Best-effort: failure here doesn't block activation.
        slurpRotatedCredentialsBack(credsURL: credsURL, profile: profile)

        // Stage the credentials file. The keychain backup is the source of
        // truth; we just lay it down where claude expects to find it.
        guard let credsData = try keychain.read(
                service: profile.keychainBackupService, account: account) else {
            return .missingToken(
                profileID: profile.id, emailAddress: profile.emailAddress)
        }
        do {
            try writeCredentialsFile(credsURL: credsURL, data: credsData)
        } catch {
            return .missingToken(
                profileID: profile.id, emailAddress: profile.emailAddress)
        }

        return .activated(
            profileID: profile.id,
            emailAddress: profile.emailAddress,
            configDir: configDir)
    }

    /// Renders a decision to the shell snippet the hook will `eval`.
    public func snippet(for decision: AppliedDecision) -> String {
        switch decision {
        case .noMatch:
            return ParallelActivator.unsetSnippet()
        case .missingProfile(let id):
            return ParallelActivator.unsetSnippet()
                + ParallelActivator.comment(
                    "binding points at missing profile \(id); falling back to active account")
        case .missingToken(let id, let email):
            return ParallelActivator.unsetSnippet()
                + ParallelActivator.comment(
                    "no saved credentials for \(email) (\(id)); falling back to active account")
        case .activated(_, _, let configDir):
            return ParallelActivator.exportSnippet(configDir: configDir)
        }
    }

    // MARK: - Private

    /// Writes the keychain blob into `<configDir>/.credentials.json`
    /// atomically. macOS sets 0600 by default on temp-rename writes from
    /// Foundation; we don't need to chmod separately.
    private func writeCredentialsFile(credsURL: URL, data: Data) throws {
        try fileManager.createDirectory(
            at: credsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try data.write(to: credsURL, options: [.atomic])
    }

    /// If `.credentials.json` exists AND was modified later than the
    /// Keychain backup item's stored copy (we use a content hash since
    /// Keychain items don't carry mtime), copy the file's content into the
    /// backup so it stays in sync. Best-effort.
    private func slurpRotatedCredentialsBack(credsURL: URL, profile: Profile) {
        guard fileManager.fileExists(atPath: credsURL.path),
              let fileData = try? Data(contentsOf: credsURL) else { return }
        let current = try? keychain.read(
            service: profile.keychainBackupService, account: account)
        guard current != fileData else { return }
        try? keychain.write(
            fileData,
            service: profile.keychainBackupService, account: account)
    }
}
