import Foundation

/// Persists profiles under `~/.claude-switch/profiles/<id>/profile.json` and the
/// active-profile pointer in `~/.claude-switch/state.json`.
public final class ProfileStore {
    private let paths: Paths
    private let fileManager: FileManager

    public init(paths: Paths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    /// Creates the Claude Switch storage directories if they do not exist yet.
    public func ensureDirectories() throws {
        for dir in [paths.switchRoot, paths.profilesDir, paths.backupsDir] {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public func save(_ profile: Profile) throws {
        try fileManager.createDirectory(
            at: paths.profileDir(profile.id), withIntermediateDirectories: true)
        let data = try Self.encoder.encode(profile)
        try data.write(to: paths.profileMeta(profile.id), options: .atomic)
    }

    public func load(id: String) throws -> Profile {
        let data = try Data(contentsOf: paths.profileMeta(id))
        return try Self.decoder.decode(Profile.self, from: data)
    }

    /// All saved profiles, oldest first. Entries without a readable profile.json
    /// are skipped rather than failing the whole listing.
    public func allProfiles() throws -> [Profile] {
        guard fileManager.fileExists(atPath: paths.profilesDir.path) else { return [] }
        let entries = try fileManager.contentsOfDirectory(
            at: paths.profilesDir, includingPropertiesForKeys: nil)
        let profiles: [Profile] = entries.compactMap { entry in
            let meta = entry.appendingPathComponent("profile.json")
            guard let data = try? Data(contentsOf: meta) else { return nil }
            return try? Self.decoder.decode(Profile.self, from: data)
        }
        return profiles.sorted { $0.createdAt < $1.createdAt }
    }

    public func activeProfileID() throws -> String? {
        try loadState().activeProfileID
    }

    public func setActiveProfileID(_ id: String?) throws {
        var state = try loadState()
        state.activeProfileID = id
        try writeState(state)
    }

    /// The persisted on-disk schema version. nil means v1 (no version field
    /// was ever written; v0.1.x layout). v0.2.0 sets this to 2 after the
    /// profile-dir migration completes.
    public func schemaVersion() throws -> Int? {
        try loadState().schemaVersion
    }

    public func setSchemaVersion(_ version: Int?) throws {
        var state = try loadState()
        state.schemaVersion = version
        try writeState(state)
    }

    private func loadState() throws -> SwitchState {
        guard fileManager.fileExists(atPath: paths.stateFile.path) else {
            return SwitchState(activeProfileID: nil, schemaVersion: nil)
        }
        let data = try Data(contentsOf: paths.stateFile)
        return try Self.decoder.decode(SwitchState.self, from: data)
    }

    private func writeState(_ state: SwitchState) throws {
        try fileManager.createDirectory(
            at: paths.switchRoot, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(state)
        try data.write(to: paths.stateFile, options: .atomic)
    }

    public func deleteProfile(id: String) throws {
        let dir = paths.profileDir(id)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
    }

    /// Re-reads the OAuth identity block out of a claude.json snapshot and
    /// updates the saved Profile's identity fields (email, displayName,
    /// organizationName, planLabel, accountUuid) in place. User-supplied
    /// overrides (customName, avatarColorHex, createdAt) are preserved.
    ///
    /// Used to backfill metadata for profiles captured before a parser fix,
    /// and called after every flush so the active account's plan stays current
    /// if Anthropic upgrades the user's tier.
    ///
    /// No-op if the JSON file is missing or doesn't carry an oauthAccount
    /// block. Returns the resulting profile in either case.
    @discardableResult
    public func refreshMetadata(profileID: String, fromClaudeJSON url: URL) throws -> Profile {
        var profile = try load(id: profileID)
        guard fileManager.fileExists(atPath: url.path),
              let info = try ClaudeJSON.readOAuthAccount(from: url) else {
            return profile
        }
        profile.emailAddress = info.emailAddress
        profile.displayName = info.displayName ?? profile.displayName
        profile.organizationName = info.organizationName ?? profile.organizationName
        profile.accountUuid = info.accountUuid ?? profile.accountUuid
        // planLabel: take the freshly parsed value when available, otherwise keep
        // whatever was on disk. We never demote a known plan back to nil.
        if let plan = info.planLabel { profile.planLabel = plan }
        try save(profile)
        return profile
    }

    /// Sweeps every saved profile and refreshes its metadata from that
    /// profile's stored `claude.json` snapshot. Cheap: a handful of small
    /// JSON files. Call from app launch / Settings reload to fix profiles
    /// captured by older parser versions.
    public func refreshAllMetadataFromStoredSnapshots() throws {
        for profile in try allProfiles() {
            _ = try? refreshMetadata(
                profileID: profile.id,
                fromClaudeJSON: paths.profileClaudeJSON(profile.id))
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder = JSONDecoder()
}

/// Persisted Claude Switch state. `schemaVersion` was added in v0.2.0 to gate
/// the v1->v2 profile-dir migration; absent / missing on disk means v1.
struct SwitchState: Codable {
    var activeProfileID: String?
    var schemaVersion: Int?
}
