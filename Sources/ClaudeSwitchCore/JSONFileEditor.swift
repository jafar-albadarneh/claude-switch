import Foundation

public enum JSONFileEditorError: Error, Equatable {
    /// The file does not exist and `createIfMissing` was false.
    case missingFile(path: String)
    /// The file's top-level JSON value is not an object.
    case notAnObject(path: String)
}

extension JSONFileEditorError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .missingFile(path):
            return "No JSON file at \(path)."
        case let .notAnObject(path):
            return "Expected a JSON object at the top level of \(path)."
        }
    }
}

/// Safe read-modify-write for *foreign* JSON config files — `~/.claude.json`,
/// `settings.json` — that hold dozens of keys Claude Switch does not own.
///
/// Every edit goes through `JSONSerialization` end to end, mutating the parsed
/// `[String: Any]` in place, so unknown keys (and their nested structure) are
/// preserved byte-for-structure across a write. We deliberately never `Codable`
/// round-trip these files: a typed model would silently drop any key it doesn't
/// declare.
///
/// `modifyObject` re-reads the file at call time, mutates, and writes
/// immediately, so the window in which a concurrent `claude` session could
/// clobber our edit (or vice versa) is milliseconds rather than the lifetime of
/// a Settings window. No-op edits skip the write entirely so we don't perturb
/// mtimes or wake file watchers.
public enum JSONFileEditor {

    /// Tolerant read. Returns nil when the file is missing or empty (callers
    /// treat that as "no config yet"). Throws `notAnObject` when the top-level
    /// JSON is not a dictionary, and rethrows genuine parse errors so a corrupt
    /// file surfaces rather than silently reading as empty.
    public static func readObject(
        at url: URL,
        fileManager: FileManager = .default
    ) throws -> [String: Any]? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return nil }
        let parsed = try JSONSerialization.jsonObject(with: data)
        guard let object = parsed as? [String: Any] else {
            throw JSONFileEditorError.notAnObject(path: url.path)
        }
        return object
    }

    /// Read-fresh → mutate → atomic write. Returns true when a write actually
    /// happened (false on a no-op edit or when nothing changed).
    ///
    /// - When the file is missing: starts from `{}` if `createIfMissing` is
    ///   true (used for `settings.json`, which a never-launched profile lacks),
    ///   otherwise throws `missingFile` (used for `.claude.json`, whose absence
    ///   means the profile was never captured).
    /// - Preserves the file's POSIX permissions across the atomic replace.
    @discardableResult
    public static func modifyObject(
        at url: URL,
        createIfMissing: Bool = false,
        fileManager: FileManager = .default,
        _ mutate: (inout [String: Any]) throws -> Void
    ) throws -> Bool {
        let existed = fileManager.fileExists(atPath: url.path)
        var object: [String: Any]
        if existed {
            object = try readObject(at: url, fileManager: fileManager) ?? [:]
        } else if createIfMissing {
            object = [:]
        } else {
            throw JSONFileEditorError.missingFile(path: url.path)
        }

        let original = object
        try mutate(&object)

        // No-op detection: deep structural equality via NSDictionary so we
        // don't rewrite (and reorder/reflow) a file that didn't actually change.
        if existed,
           (original as NSDictionary).isEqual(to: object as NSDictionary) {
            return false
        }

        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys])

        // Capture permissions before the atomic replace; `.atomic` writes a new
        // inode via a temp file + rename, so the original mode is not inherited.
        let mode = try? (fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)

        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)

        if let mode = mode ?? nil {
            try? fileManager.setAttributes(
                [.posixPermissions: mode], ofItemAtPath: url.path)
        }
        return true
    }
}
