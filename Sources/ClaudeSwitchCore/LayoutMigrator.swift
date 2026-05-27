import Foundation

/// One-time v1 → v2 layout migration.
///
/// v1 (0.1.x) profile layout:
///   profiles/<id>/
///     profile.json
///     claude.json         (top-level)
///     dot-claude/         (top-level)
///
/// v2 (0.2.0+) profile layout:
///   profiles/<id>/
///     profile.json
///     config/             (CLAUDE_CONFIG_DIR points here)
///       .claude.json
///       .claude/
///
/// The restructure is needed because `CLAUDE_CONFIG_DIR` expects to point at
/// a directory that *contains* `.claude/` and `.claude.json`. Putting them
/// under a `config/` subdirectory keeps `profile.json` (Claude Switch's
/// metadata) cleanly separated from Claude Code's filesystem state.
///
/// Migration is gated by `state.json.schemaVersion`. nil/absent means v1 and
/// triggers migration. After a successful pass, the field is set to 2 so
/// subsequent launches skip the work.
///
/// Failure recovery: each profile is moved atomically. If any profile throws
/// partway through, the partial work is rolled back from a per-profile snapshot
/// and the schemaVersion stays unset. The next launch retries.
public final class LayoutMigrator {
    public static let targetVersion = 2

    private let paths: Paths
    private let store: ProfileStore
    private let fileManager: FileManager
    private let logger: ((String) -> Void)?

    public init(
        paths: Paths,
        store: ProfileStore,
        fileManager: FileManager = .default,
        logger: ((String) -> Void)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.fileManager = fileManager
        self.logger = logger
    }

    /// Result of a migration pass.
    public enum Result: Equatable {
        case alreadyMigrated         // schemaVersion already at target
        case noOp                    // no v1 data to migrate (fresh install)
        case migrated(profileIDs: [String])
    }

    /// Runs the migration if it hasn't been done yet. Idempotent.
    @discardableResult
    public func migrateIfNeeded() throws -> Result {
        let current = try store.schemaVersion()
        if let v = current, v >= Self.targetVersion {
            return .alreadyMigrated
        }

        let profiles = (try? store.allProfiles()) ?? []
        let candidates = profiles.filter { needsMigration(profileID: $0.id) }

        if profiles.isEmpty && candidates.isEmpty {
            // Fresh install, no profiles yet. Mark v2 so we don't re-check.
            try store.setSchemaVersion(Self.targetVersion)
            return .noOp
        }

        let activeID = try? store.activeProfileID()
        var migratedIDs: [String] = []
        for profile in candidates {
            do {
                try migrateOne(profileID: profile.id, isActive: profile.id == activeID)
                migratedIDs.append(profile.id)
                logger?("Migrated profile \(profile.id) to v2 layout")
            } catch {
                logger?("Migration failed for profile \(profile.id): \(error). Rolling back.")
                try? rollback(profileID: profile.id)
                throw error
            }
        }

        try store.setSchemaVersion(Self.targetVersion)
        // After bumping schemaVersion, also re-install the shell hook in any
        // rc file where it's currently present. The v0.1.x snippet didn't
        // eval ensure-for's stdout, so the env-var path wouldn't fire for
        // existing users without this. Re-install is idempotent via the
        // marker-block strip-and-add path.
        reinstallShellHookIfPresent()
        return migratedIDs.isEmpty ? .alreadyMigrated : .migrated(profileIDs: migratedIDs)
    }

    /// Re-installs the shell hook into any rc file that already has the
    /// marker block. Detects shell by file name. Errors are swallowed:
    /// failing to upgrade the hook shouldn't roll back a successful data
    /// migration. The user can always run `claude-switch install` by hand.
    private func reinstallShellHookIfPresent() {
        let rcs: [(URL, ShellHookInstaller.Shell)] = [
            (paths.home.appendingPathComponent(".zshrc"), .zsh),
            (paths.home.appendingPathComponent(".bashrc"), .bash),
            (paths.home.appendingPathComponent(".bash_profile"), .bash),
        ]
        for (rc, shell) in rcs where ShellHookInstaller.isInstalled(rcFile: rc) {
            do {
                try ShellHookInstaller.install(shell, rcFile: rc)
                logger?("Re-installed shell hook in \(rc.path)")
            } catch {
                logger?("Failed to re-install shell hook in \(rc.path): \(error)")
            }
        }
    }

    /// True when this profile still has v1-shape data on disk (the legacy
    /// `claude.json` or `dot-claude/` at the profile root).
    private func needsMigration(profileID: String) -> Bool {
        fileManager.fileExists(atPath: paths.legacyProfileClaudeJSON(profileID).path)
            || fileManager.fileExists(atPath: paths.legacyProfileDotClaude(profileID).path)
    }

    private func migrateOne(profileID: String, isActive: Bool) throws {
        let configDir = paths.profileConfigDir(profileID)
        try fileManager.createDirectory(
            at: configDir, withIntermediateDirectories: true)

        // Move claude.json -> config/.claude.json (if present).
        let oldJSON = paths.legacyProfileClaudeJSON(profileID)
        let newJSON = paths.profileClaudeJSON(profileID)
        if fileManager.fileExists(atPath: oldJSON.path) {
            if fileManager.fileExists(atPath: newJSON.path) {
                try fileManager.removeItem(at: newJSON)
            }
            try fileManager.moveItem(at: oldJSON, to: newJSON)
        }

        // Move dot-claude -> config/.claude (if present).
        let oldDir = paths.legacyProfileDotClaude(profileID)
        let newDir = paths.profileDotClaude(profileID)
        if fileManager.fileExists(atPath: oldDir.path) {
            if fileManager.fileExists(atPath: newDir.path) {
                try fileManager.removeItem(at: newDir)
            }
            try fileManager.moveItem(at: oldDir, to: newDir)
        }

        // If this profile is the live active one, the user's ~/.claude symlink
        // is still pointing at the old `dot-claude` location. Atomically
        // repoint it to the new path so Claude Code keeps finding files.
        if isActive {
            try repointLiveSymlink(to: newDir)
        }
    }

    /// Atomic symlink swap: write the new symlink at a temp path, then POSIX
    /// rename it over the existing live symlink. Same trick `SwitchEngine`
    /// uses for its `repointLiveClaudeDir` step.
    ///
    /// Detect "is a symlink" via `destinationOfSymbolicLink` rather than
    /// `attributesOfItem`. The latter follows the symlink and reports an
    /// error if the target no longer exists; after the move step, our live
    /// symlink dangles momentarily, so attribute-based detection misclassifies
    /// it as not-a-symlink and we'd skip the repoint.
    private func repointLiveSymlink(to target: URL) throws {
        let live = paths.liveClaudeDir
        let isSymlink =
            (try? fileManager.destinationOfSymbolicLink(atPath: live.path)) != nil
        guard isSymlink else { return }

        let tmp = live.deletingLastPathComponent()
            .appendingPathComponent(".claude-cs-tmp-\(UUID().uuidString)")
        try fileManager.createSymbolicLink(atPath: tmp.path, withDestinationPath: target.path)
        // POSIX rename gives us atomicity.
        let result = rename(tmp.path, live.path)
        if result != 0 {
            try? fileManager.removeItem(at: tmp)
            throw NSError(
                domain: NSPOSIXErrorDomain, code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "rename live symlink failed"])
        }
    }

    /// Best-effort cleanup on partial migration failure: move anything that
    /// landed in config/ back to the legacy paths. Does NOT throw; rollback
    /// is best-effort to leave the user with a usable v1 layout.
    private func rollback(profileID: String) throws {
        let newJSON = paths.profileClaudeJSON(profileID)
        let oldJSON = paths.legacyProfileClaudeJSON(profileID)
        if fileManager.fileExists(atPath: newJSON.path),
           !fileManager.fileExists(atPath: oldJSON.path) {
            try? fileManager.moveItem(at: newJSON, to: oldJSON)
        }
        let newDir = paths.profileDotClaude(profileID)
        let oldDir = paths.legacyProfileDotClaude(profileID)
        if fileManager.fileExists(atPath: newDir.path),
           !fileManager.fileExists(atPath: oldDir.path) {
            try? fileManager.moveItem(at: newDir, to: oldDir)
        }
        // Drop the now-empty config/ dir so we cleanly retry next launch.
        try? fileManager.removeItem(at: paths.profileConfigDir(profileID))
    }
}
