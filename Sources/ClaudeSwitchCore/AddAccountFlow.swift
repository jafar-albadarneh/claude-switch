import Foundation
import Darwin

public enum AddAccountError: Error, Equatable {
    case identityNotFound
    case tokenNotFound
    /// Captured account's email already exists on another profile. Usually
    /// means the browser kept a Claude.ai session cookie and the OAuth flow
    /// silently re-authed as the previous user.
    case duplicateAccount(existingID: String, email: String)
}

/// Drives the "add another account" workflow:
/// 1. Snapshot the world for rollback.
/// 2. Create an empty profile slot.
/// 3. Flush the currently active account (so it's not lost).
/// 4. Repoint `~/.claude` at the empty slot, clear `~/.claude.json` and the
///    active Keychain item so `claude auth login` starts from a clean state.
/// 5. Run `claude auth login` (blocking).
/// 6. Capture the resulting identity + token into the new profile and mark active.
/// Any failure rolls everything back to the pre-call state.
public final class AddAccountFlow {
    private let paths: Paths
    private let store: ProfileStore
    private let keychain: KeychainStore
    private let claude: ClaudeCLI
    private let oauthReader: OAuthAccountReader
    private let fileManager: FileManager
    private let account: String
    private let activeKeychainService: String
    private let idGenerator: () -> String
    private let logger: ((String) -> Void)?

    public init(
        paths: Paths,
        store: ProfileStore,
        keychain: KeychainStore,
        claude: ClaudeCLI,
        account: String,
        fileManager: FileManager = .default,
        activeKeychainService: String = "Claude Code-credentials",
        oauthReader: @escaping OAuthAccountReader,
        idGenerator: @escaping () -> String = { UUID().uuidString },
        logger: ((String) -> Void)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.keychain = keychain
        self.claude = claude
        self.fileManager = fileManager
        self.account = account
        self.activeKeychainService = activeKeychainService
        self.oauthReader = oauthReader
        self.idGenerator = idGenerator
        self.logger = logger
    }

    @discardableResult
    public func addAccount(email: String?) throws -> Profile {
        let originalActiveID = try store.activeProfileID()
        let originalActiveToken = try keychain.read(
            service: activeKeychainService, account: account)
        let originalSymlinkTarget = try? fileManager.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path)

        // Backup live .claude.json for rollback.
        let stamp = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8))"
        let backupDir = paths.backupsDir.appendingPathComponent("addaccount-\(stamp)")
        try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: paths.liveClaudeJSON.path) {
            try fileManager.copyItem(
                at: paths.liveClaudeJSON,
                to: backupDir.appendingPathComponent("claude.json"))
        }

        let newID = idGenerator()

        do {
            // Empty slot for the new account.
            try fileManager.createDirectory(
                at: paths.profileDotClaude(newID), withIntermediateDirectories: true)

            // Save outgoing account's latest state before clearing it.
            if let activeID = originalActiveID {
                try flush(profileID: activeID)
            }

            // Point ~/.claude at the empty slot so login writes into it.
            try atomicSymlink(at: paths.liveClaudeDir, to: paths.profileDotClaude(newID))

            // Clear live state so login starts fresh.
            if fileManager.fileExists(atPath: paths.liveClaudeJSON.path) {
                try fileManager.removeItem(at: paths.liveClaudeJSON)
            }
            try keychain.delete(service: activeKeychainService, account: account)

            logger?("=== add-account START id=\(newID) email=\(email ?? "<nil>") ===")
            // Browser OAuth flow. Blocks until the user finishes signing in.
            try claude.authLogin(email: email)
            logger?("authLogin returned successfully")

            // Best-effort warm-up. Ignore failures.
            _ = try? claude.authStatusJSON()

            // Inherit "user has completed onboarding" flags from an existing
            // profile so a subsequent `claude` invocation doesn't run onboarding
            // (which itself asks the user to sign in again). Per-account fields
            // are stripped from the template so projects/MCP servers don't leak.
            mergeUserStateIntoLiveJSON(excludingProfileID: newID)

            logger?("--- post-login diagnostics ---")
            captureDiagnostics()

            // Capture identity + token written by claude.
            guard fileManager.fileExists(atPath: paths.liveClaudeJSON.path),
                  let info = try oauthReader(paths.liveClaudeJSON) else {
                throw AddAccountError.identityNotFound
            }
            guard let newToken = try keychain.read(
                service: activeKeychainService, account: account) else {
                throw AddAccountError.tokenNotFound
            }

            // Browser session cookies sometimes auto-re-auth the previous user,
            // so the OAuth flow can silently return the same identity already
            // captured under another profile. Detect that case and rollback so
            // we don't silently duplicate the row.
            let normalizedNewEmail = info.emailAddress.lowercased()
            if let conflict = (try? store.allProfiles())?.first(where: { other in
                other.id != newID
                    && other.emailAddress.lowercased() == normalizedNewEmail
            }) {
                throw AddAccountError.duplicateAccount(
                    existingID: conflict.id, email: info.emailAddress)
            }

            let profile = Profile(
                id: newID,
                emailAddress: info.emailAddress,
                displayName: info.displayName,
                organizationName: info.organizationName,
                planLabel: info.planLabel,
                accountUuid: info.accountUuid,
                avatarColorHex: AvatarColors.pick(seed: info.emailAddress)
            )
            try keychain.write(
                newToken, service: profile.keychainBackupService, account: account)
            try store.save(profile)
            try store.setActiveProfileID(newID)
            return profile
        } catch {
            rollback(
                originalActiveID: originalActiveID,
                originalActiveToken: originalActiveToken,
                originalSymlinkTarget: originalSymlinkTarget,
                backupDir: backupDir,
                newProfileID: newID
            )
            throw error
        }
    }

    // MARK: - Helpers

    /// Keys in `~/.claude.json` that are bound to a specific Anthropic account
    /// and must NOT be copied from a template profile when seeding a new one.
    private static let perAccountClaudeJSONKeys: Set<String> = [
        "oauthAccount", "userID", "projects", "mcpServers",
        "githubRepoPaths", "accountUuid",
    ]

    /// After `claude auth login` writes a minimal `~/.claude.json`, overlay
    /// the new account's keys on top of a template taken from an existing
    /// profile (the most recent one excluding the new profile). The template's
    /// per-account keys are dropped first.
    ///
    /// If there is no template (this is the user's very first profile), we
    /// still ensure `hasCompletedOnboarding=true` so claude doesn't ask the
    /// user to sign in again as part of its onboarding flow.
    private func mergeUserStateIntoLiveJSON(excludingProfileID: String) {
        guard fileManager.fileExists(atPath: paths.liveClaudeJSON.path) else {
            logger?("mergeUserState: live claude.json missing, skipping")
            return
        }
        guard let newData = try? Data(contentsOf: paths.liveClaudeJSON),
              let newJSON = (try? JSONSerialization.jsonObject(with: newData))
                as? [String: Any] else {
            logger?("mergeUserState: live claude.json not parseable as JSON object")
            return
        }

        var merged: [String: Any]
        if let template = templateClaudeJSON(excluding: excludingProfileID) {
            merged = template
            for key in Self.perAccountClaudeJSONKeys { merged.removeValue(forKey: key) }
            for (k, v) in newJSON { merged[k] = v }
            logger?("mergeUserState: merged template (\(template.count) keys) + new (\(newJSON.count) keys) -> \(merged.count) keys")
        } else {
            merged = newJSON
            logger?("mergeUserState: no template profile available")
        }
        if merged["hasCompletedOnboarding"] == nil {
            merged["hasCompletedOnboarding"] = true
            logger?("mergeUserState: defaulted hasCompletedOnboarding=true")
        }

        if let data = try? JSONSerialization.data(
            withJSONObject: merged, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: paths.liveClaudeJSON, options: .atomic)
        }
    }

    /// Picks the most-recently-created profile (excluding `excludingProfileID`)
    /// that has a saved `claude.json` we can read. Used as the seed for shared
    /// user-state flags in a freshly-added profile.
    private func templateClaudeJSON(excluding excludingProfileID: String) -> [String: Any]? {
        guard let profiles = try? store.allProfiles() else { return nil }
        let candidates = profiles
            .filter { $0.id != excludingProfileID }
            .sorted { $0.createdAt > $1.createdAt }
        for profile in candidates {
            let url = paths.profileClaudeJSON(profile.id)
            guard fileManager.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let json = (try? JSONSerialization.jsonObject(with: data))
                    as? [String: Any] else { continue }
            return json
        }
        return nil
    }

    /// Snapshots the post-login state into the diagnostic log so we can figure
    /// out why subsequent `claude` invocations sometimes prompt to sign in again.
    /// Logs only structure and sizes for credential data, never raw tokens.
    private func captureDiagnostics() {
        // ~/.claude.json
        if fileManager.fileExists(atPath: paths.liveClaudeJSON.path) {
            if let data = try? Data(contentsOf: paths.liveClaudeJSON),
               let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                logger?("liveClaudeJSON: present, size=\(data.count)B, topKeys=\(json.keys.sorted().joined(separator: ","))")
                if let oauth = json["oauthAccount"] as? [String: Any] {
                    logger?("  oauthAccount keys: \(oauth.keys.sorted().joined(separator: ","))")
                    if let v = oauth["emailAddress"] as? String { logger?("  oauthAccount.emailAddress=\(v)") }
                    if let v = oauth["displayName"] as? String { logger?("  oauthAccount.displayName=\(v)") }
                    if let v = oauth["organizationName"] as? String { logger?("  oauthAccount.organizationName=\(v)") }
                } else {
                    logger?("  oauthAccount: NOT PRESENT")
                }
            } else {
                logger?("liveClaudeJSON: present but not parseable as JSON object")
            }
        } else {
            logger?("liveClaudeJSON: MISSING")
        }

        // Keychain item
        if let token = try? keychain.read(service: activeKeychainService, account: account) {
            logger?("active keychain item: present, size=\(token.count)B")
            if let json = (try? JSONSerialization.jsonObject(with: token)) as? [String: Any] {
                logger?("  token JSON topKeys: \(json.keys.sorted().joined(separator: ","))")
                if let inner = json["claudeAiOauth"] as? [String: Any] {
                    logger?("  claudeAiOauth keys: \(inner.keys.sorted().joined(separator: ","))")
                    if let exp = inner["expiresAt"] { logger?("  claudeAiOauth.expiresAt=\(exp)") }
                    if let sub = inner["subscriptionType"] { logger?("  claudeAiOauth.subscriptionType=\(sub)") }
                    let hasAccess = (inner["accessToken"] as? String).map { !$0.isEmpty } ?? false
                    let hasRefresh = (inner["refreshToken"] as? String).map { !$0.isEmpty } ?? false
                    logger?("  hasAccessToken=\(hasAccess), hasRefreshToken=\(hasRefresh)")
                }
            } else {
                logger?("  token content is not JSON-decodable as a dict")
            }
        } else {
            logger?("active keychain item: MISSING")
        }

        // claude auth status --json
        if let data = try? claude.authStatusJSON() {
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                logger?("authStatus topKeys: \(json.keys.sorted().joined(separator: ","))")
                for key in ["isAuthenticated", "authenticated", "loggedIn", "status", "type", "method"] {
                    if let v = json[key] { logger?("  authStatus.\(key)=\(v)") }
                }
            } else if let text = String(data: data, encoding: .utf8) {
                logger?("authStatus output (non-object JSON, truncated): \(text.prefix(800))")
            }
        } else {
            logger?("authStatus: failed to run")
        }

        // ~/.claude top-level + sessions
        if let entries = try? fileManager.contentsOfDirectory(
            at: paths.liveClaudeDir, includingPropertiesForKeys: nil) {
            logger?("liveClaudeDir entries (\(entries.count)): \(entries.map { $0.lastPathComponent }.sorted().joined(separator: ","))")
        } else {
            logger?("liveClaudeDir: missing or unreadable")
        }
        let sessions = paths.liveClaudeDir.appendingPathComponent("sessions")
        if let entries = try? fileManager.contentsOfDirectory(
            at: sessions, includingPropertiesForKeys: nil) {
            logger?("liveClaudeDir/sessions entries: \(entries.count)")
            for e in entries.prefix(15) { logger?("  - \(e.lastPathComponent)") }
        }
    }

    private func flush(profileID: String) throws {
        let profile = try store.load(id: profileID)
        if fileManager.fileExists(atPath: paths.liveClaudeJSON.path) {
            let dst = paths.profileClaudeJSON(profileID)
            if fileManager.fileExists(atPath: dst.path) {
                try fileManager.removeItem(at: dst)
            }
            try fileManager.createDirectory(
                at: paths.profileDir(profileID), withIntermediateDirectories: true)
            try fileManager.copyItem(at: paths.liveClaudeJSON, to: dst)
        }
        if let liveToken = try keychain.read(
            service: activeKeychainService, account: account) {
            try keychain.write(
                liveToken, service: profile.keychainBackupService, account: account)
        }
    }

    private func atomicSymlink(at live: URL, to target: URL) throws {
        if let type = (try? fileManager.attributesOfItem(atPath: live.path))?[.type]
            as? FileAttributeType, type != .typeSymbolicLink {
            throw SwitchError.liveClaudeDirNotSymlink
        }
        let tmp = paths.home.appendingPathComponent(
            ".claude.addaccount-tmp-\(UUID().uuidString)")
        try? fileManager.removeItem(at: tmp)
        try fileManager.createSymbolicLink(at: tmp, withDestinationURL: target)
        if rename(tmp.path, live.path) != 0 {
            let code = errno
            try? fileManager.removeItem(at: tmp)
            throw SwitchError.symlinkSwapFailed(code: code)
        }
    }

    private func rollback(
        originalActiveID: String?,
        originalActiveToken: Data?,
        originalSymlinkTarget: String?,
        backupDir: URL,
        newProfileID: String
    ) {
        let backupJSON = backupDir.appendingPathComponent("claude.json")
        if fileManager.fileExists(atPath: backupJSON.path) {
            try? fileManager.removeItem(at: paths.liveClaudeJSON)
            try? fileManager.copyItem(at: backupJSON, to: paths.liveClaudeJSON)
        } else {
            try? fileManager.removeItem(at: paths.liveClaudeJSON)
        }

        try? fileManager.removeItem(at: paths.liveClaudeDir)
        if let target = originalSymlinkTarget {
            try? fileManager.createSymbolicLink(
                atPath: paths.liveClaudeDir.path, withDestinationPath: target)
        }

        if let token = originalActiveToken {
            try? keychain.write(token, service: activeKeychainService, account: account)
        } else {
            try? keychain.delete(service: activeKeychainService, account: account)
        }

        try? store.setActiveProfileID(originalActiveID)
        try? fileManager.removeItem(at: paths.profileDir(newProfileID))
        try? keychain.delete(
            service: "claude-switch:\(newProfileID)", account: account)
    }
}
