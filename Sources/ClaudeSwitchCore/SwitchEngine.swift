import Foundation
import Darwin

public enum SwitchError: Error, Equatable {
    case profileNotFound(String)
    case missingToken(String)
    case claudeRunning
    case liveClaudeDirNotSymlink
    case symlinkSwapFailed(code: Int32)
    case notActive(String)
}

/// Orchestrates switching the machine's active Claude account.
///
/// Each profile owns a full `~/.claude` world stored at `dot-claude`. `~/.claude`
/// is a symlink to the active profile's `dot-claude`, so switching is mostly a
/// symlink repoint; only `~/.claude.json` (a file Claude rewrites) is copied, and
/// the OAuth token is swapped in the Keychain.
public final class SwitchEngine {
    private let paths: Paths
    private let store: ProfileStore
    private let keychain: KeychainStore
    private let fileManager: FileManager
    private let account: String
    private let activeKeychainService: String
    private let isClaudeRunning: () -> Bool

    public init(
        paths: Paths,
        store: ProfileStore,
        keychain: KeychainStore,
        account: String,
        fileManager: FileManager = .default,
        activeKeychainService: String = "Claude Code-credentials",
        isClaudeRunning: @escaping () -> Bool
    ) {
        self.paths = paths
        self.store = store
        self.keychain = keychain
        self.fileManager = fileManager
        self.account = account
        self.activeKeychainService = activeKeychainService
        self.isClaudeRunning = isClaudeRunning
    }

    /// Hands the active profile's data back to the canonical `~/.claude`
    /// location as a regular directory and stops managing it. ~/.claude.json
    /// and the active Keychain item are left in place so the account stays
    /// signed in. After this, Claude Switch no longer tracks this account.
    ///
    /// Only works on the *active* profile so we never silently destroy a
    /// non-active account's saved world.
    public func unmanage(profileID: String, force: Bool = false) throws {
        let active = try store.activeProfileID()
        guard active == profileID else {
            throw SwitchError.notActive(profileID)
        }
        if isClaudeRunning() && !force {
            throw SwitchError.claudeRunning
        }

        // Replace the ~/.claude symlink with the profile's dot-claude dir.
        try? fileManager.removeItem(at: paths.liveClaudeDir)
        let src = paths.profileDotClaude(profileID)
        if fileManager.fileExists(atPath: src.path) {
            try fileManager.moveItem(at: src, to: paths.liveClaudeDir)
        }

        // Clean up profile metadata + backup Keychain item; keep the active
        // Keychain item and ~/.claude.json so the account stays signed in.
        let profile = try? store.load(id: profileID)
        let backupService = profile?.keychainBackupService ?? "claude-switch:\(profileID)"
        try? keychain.delete(service: backupService, account: account)
        try store.deleteProfile(id: profileID)
        try store.setActiveProfileID(nil)
    }

    /// Removes a saved profile. If the profile is currently active, the live
    /// `~/.claude` symlink, live `~/.claude.json`, and the active Keychain item
    /// are cleared so the user is fully signed out and the canonical locations
    /// are returned to a fresh state.
    public func removeProfile(id: String, force: Bool = false) throws {
        let active = try store.activeProfileID()
        let isActive = (active == id)

        if isActive, isClaudeRunning(), !force {
            throw SwitchError.claudeRunning
        }

        if isActive {
            try? fileManager.removeItem(at: paths.liveClaudeDir)
            try? fileManager.removeItem(at: paths.liveClaudeJSON)
            try keychain.delete(service: activeKeychainService, account: account)
            try store.setActiveProfileID(nil)
        }

        let savedProfile = try? store.load(id: id)
        let backupService = savedProfile?.keychainBackupService ?? "claude-switch:\(id)"
        try keychain.delete(service: backupService, account: account)
        try store.deleteProfile(id: id)
    }

    public func switchTo(profileID: String, force: Bool = false) throws {
        let active = try store.activeProfileID()
        if active == profileID { return }   // already active: no-op

        guard fileManager.fileExists(atPath: paths.profileMeta(profileID).path) else {
            throw SwitchError.profileNotFound(profileID)
        }
        if isClaudeRunning() && !force {
            throw SwitchError.claudeRunning
        }

        let target = try store.load(id: profileID)
        guard let token = try keychain.read(
            service: target.keychainBackupService, account: account) else {
            throw SwitchError.missingToken(profileID)
        }

        // Capture the world we'll restore on failure. These reads happen BEFORE
        // any mutation so a failure mid-activate can put us back exactly as we were.
        let origActiveToken = try keychain.read(
            service: activeKeychainService, account: account)
        let origSymlinkTarget = try? fileManager.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path)

        var backupDir: URL?
        if let active = active {
            backupDir = try backupLiveState()
            try flush(profileID: active)
        }

        do {
            try activate(profileID: profileID, token: token)
        } catch {
            rollback(
                originalActiveID: active,
                originalActiveToken: origActiveToken,
                originalSymlinkTarget: origSymlinkTarget,
                backupDir: backupDir
            )
            throw error
        }
    }

    /// Best-effort restoration of the world to the pre-switch state. Idempotent:
    /// each step writes the captured original value (or removes if there was none),
    /// so partial activation progress is undone safely.
    private func rollback(
        originalActiveID: String?,
        originalActiveToken: Data?,
        originalSymlinkTarget: String?,
        backupDir: URL?
    ) {
        // Live .claude.json.
        let backupJSON = backupDir?.appendingPathComponent("claude.json")
        if let backupJSON, fileManager.fileExists(atPath: backupJSON.path) {
            try? fileManager.removeItem(at: paths.liveClaudeJSON)
            try? fileManager.copyItem(at: backupJSON, to: paths.liveClaudeJSON)
        } else {
            try? fileManager.removeItem(at: paths.liveClaudeJSON)
        }

        // Live .claude symlink.
        try? fileManager.removeItem(at: paths.liveClaudeDir)
        if let target = originalSymlinkTarget {
            try? fileManager.createSymbolicLink(
                atPath: paths.liveClaudeDir.path, withDestinationPath: target)
        }

        // Active Keychain token.
        if let token = originalActiveToken {
            try? keychain.write(token, service: activeKeychainService, account: account)
        } else {
            try? keychain.delete(service: activeKeychainService, account: account)
        }

        // Active-profile pointer.
        try? store.setActiveProfileID(originalActiveID)
    }

    // MARK: - Steps

    /// Captures the outgoing account's latest live state back into its profile.
    /// Crucially also re-reads the Keychain token, which Claude may have refreshed
    /// in place while this account was active, and re-parses identity fields out
    /// of the freshly-saved claude.json so plan upgrades or display-name edits
    /// flow into the row metadata.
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
            _ = try? store.refreshMetadata(profileID: profileID, fromClaudeJSON: dst)
        }
        if let liveToken = try keychain.read(service: activeKeychainService, account: account) {
            try keychain.write(
                liveToken, service: profile.keychainBackupService, account: account)
        }
    }

    /// Records the live .claude.json plus the live symlink target into a timestamped
    /// backup so a failed switch can be undone and any catastrophe is recoverable.
    @discardableResult
    private func backupLiveState() throws -> URL {
        let stamp = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8))"
        let dir = paths.backupsDir.appendingPathComponent(stamp)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: paths.liveClaudeJSON.path) {
            try fileManager.copyItem(
                at: paths.liveClaudeJSON, to: dir.appendingPathComponent("claude.json"))
        }
        if let dest = try? fileManager.destinationOfSymbolicLink(
            atPath: paths.liveClaudeDir.path) {
            try Data(dest.utf8).write(to: dir.appendingPathComponent("claude-dir-symlink.txt"))
        }
        return dir
    }

    private func activate(profileID: String, token: Data) throws {
        try writeLiveClaudeJSON(from: paths.profileClaudeJSON(profileID))
        try repointLiveClaudeDir(to: paths.profileDotClaude(profileID))
        try keychain.write(token, service: activeKeychainService, account: account)
        try store.setActiveProfileID(profileID)
    }

    private func writeLiveClaudeJSON(from src: URL) throws {
        let dst = paths.liveClaudeJSON
        if fileManager.fileExists(atPath: dst.path) {
            try fileManager.removeItem(at: dst)
        }
        try fileManager.copyItem(at: src, to: dst)
    }

    /// Atomically points `~/.claude` at `target` using a temp symlink + rename.
    /// Refuses to clobber a real directory (only a symlink or nothing may exist).
    private func repointLiveClaudeDir(to target: URL) throws {
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        let live = paths.liveClaudeDir
        if let type = (try? fileManager.attributesOfItem(atPath: live.path))?[.type]
            as? FileAttributeType, type != .typeSymbolicLink {
            throw SwitchError.liveClaudeDirNotSymlink
        }
        let tmp = paths.home.appendingPathComponent(".claude.switch-tmp-\(UUID().uuidString)")
        try? fileManager.removeItem(at: tmp)
        try fileManager.createSymbolicLink(at: tmp, withDestinationURL: target)
        if rename(tmp.path, live.path) != 0 {
            let code = errno
            try? fileManager.removeItem(at: tmp)
            throw SwitchError.symlinkSwapFailed(code: code)
        }
    }
}
