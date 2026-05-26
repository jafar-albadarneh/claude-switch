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
        try readState().activeProfileID
    }

    public func setActiveProfileID(_ id: String?) throws {
        try mutateState { $0.activeProfileID = id }
    }

    public func autoSwitchEnabled() throws -> Bool {
        try readState().autoSwitchEnabled ?? false
    }

    public func setAutoSwitchEnabled(_ enabled: Bool) throws {
        try mutateState { $0.autoSwitchEnabled = enabled }
    }

    private func readState() throws -> SwitchState {
        guard fileManager.fileExists(atPath: paths.stateFile.path) else {
            return SwitchState()
        }
        let data = try Data(contentsOf: paths.stateFile)
        return try Self.decoder.decode(SwitchState.self, from: data)
    }

    private func mutateState(_ block: (inout SwitchState) -> Void) throws {
        try fileManager.createDirectory(
            at: paths.switchRoot, withIntermediateDirectories: true)
        var state = try readState()
        block(&state)
        let data = try Self.encoder.encode(state)
        try data.write(to: paths.stateFile, options: .atomic)
    }

    public func deleteProfile(id: String) throws {
        let dir = paths.profileDir(id)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder = JSONDecoder()
}

/// Persisted state for Claude Switch. New optional fields can be added here
/// without breaking older state.json files because every field is optional.
struct SwitchState: Codable {
    var activeProfileID: String?
    var autoSwitchEnabled: Bool?
}
