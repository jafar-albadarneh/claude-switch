import Foundation

/// Pure: pick the binding whose `prefix` is the longest path-prefix of the
/// given path. Path-prefix means component-boundary aware — `/foo` does NOT
/// match `/foobar` — and uses the same normalization helper as BindingsStore
/// so trailing slashes and symlinks are handled consistently on both sides.
public enum BindingResolver {
    public static func resolve(path: String, in bindings: [Binding]) -> Binding? {
        let normalizedPath = Binding.normalize(path)
        return bindings
            .filter { matches(path: normalizedPath, prefix: Binding.normalize($0.prefix)) }
            .max(by: { $0.prefix.count < $1.prefix.count })
    }

    /// True when `path` is the same as `prefix` or sits below it as a child
    /// directory entry. Prevents `/foo` from matching `/foobar` (string-prefix
    /// match would, path-prefix match must not).
    private static func matches(path: String, prefix: String) -> Bool {
        if path == prefix { return true }
        if prefix == "/" { return path.hasPrefix("/") }
        return path.hasPrefix(prefix + "/")
    }
}
