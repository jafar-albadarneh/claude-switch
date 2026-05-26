import Foundation

/// One row of `~/.claude-switch/bindings.json`. Says "any path under `prefix`
/// belongs to `profileID`." The optional `label` is purely cosmetic for the
/// management UI (e.g. "work", "personal").
public struct Binding: Codable, Equatable {
    public var prefix: String
    public var profileID: String
    public var label: String?

    public init(prefix: String, profileID: String, label: String? = nil) {
        self.prefix = prefix
        self.profileID = profileID
        self.label = label
    }

    /// Canonical form for a path: resolve symlinks (so a symlinked clone hits
    /// the binding for its real location) and strip the trailing slash unless
    /// the path is `/`. Both BindingsStore (on write) and BindingResolver (on
    /// read) run incoming paths through this helper so equality and prefix
    /// comparisons line up.
    public static func normalize(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if resolved.count > 1 && resolved.hasSuffix("/") {
            return String(resolved.dropLast())
        }
        return resolved
    }
}
