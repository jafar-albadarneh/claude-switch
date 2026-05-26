import Foundation

/// Persists `[Binding]` to `~/.claude-switch/bindings.json`. Normalizes every
/// prefix on write so two writes for `/foo` and `/foo/` collapse onto the same
/// row, and so prefix comparisons in `BindingResolver` are meaningful.
public final class BindingsStore {
    private let paths: Paths
    private let fileManager: FileManager

    public init(paths: Paths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    public func load() throws -> [Binding] {
        guard fileManager.fileExists(atPath: paths.bindingsFile.path) else { return [] }
        let data = try Data(contentsOf: paths.bindingsFile)
        // Be tolerant: a malformed file shouldn't brick the menu. The Manage
        // window will offer to overwrite on next save.
        return (try? Self.decoder.decode([Binding].self, from: data)) ?? []
    }

    public func save(_ bindings: [Binding]) throws {
        try fileManager.createDirectory(
            at: paths.switchRoot, withIntermediateDirectories: true)
        let normalized = bindings.map {
            Binding(prefix: Binding.normalize($0.prefix),
                    profileID: $0.profileID, label: $0.label)
        }
        let data = try Self.encoder.encode(normalized)
        try data.write(to: paths.bindingsFile, options: .atomic)
    }

    public func add(_ binding: Binding) throws {
        let normalizedPrefix = Binding.normalize(binding.prefix)
        var current = try load()
        current.removeAll { Binding.normalize($0.prefix) == normalizedPrefix }
        current.append(Binding(
            prefix: normalizedPrefix,
            profileID: binding.profileID,
            label: binding.label))
        try save(current)
    }

    public func remove(prefix: String) throws {
        let normalized = Binding.normalize(prefix)
        var current = try load()
        current.removeAll { Binding.normalize($0.prefix) == normalized }
        try save(current)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder = JSONDecoder()
}
