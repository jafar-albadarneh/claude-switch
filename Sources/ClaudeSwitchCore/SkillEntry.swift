import Foundation

/// Where a skill comes from. Plugin skills carry their plugin's id and current
/// enablement so the UI can dim a skill whose plugin is off.
public enum SkillSource: Equatable {
    case personal
    case project(path: String)
    case plugin(pluginID: String, pluginEnabled: Bool)
}

/// A single skill row. `isEnabled` reflects the account's `skillOverrides`
/// (a value of `"off"` means disabled; absent or any other value means on).
public struct SkillEntry: Equatable, Identifiable {
    public var name: String
    public var source: SkillSource
    /// First line of the skill's frontmatter `description`, for the subtitle.
    public var summary: String?
    public var isEnabled: Bool

    public init(name: String, source: SkillSource, summary: String? = nil, isEnabled: Bool) {
        self.name = name
        self.source = source
        self.summary = summary
        self.isEnabled = isEnabled
    }

    /// The single source of truth for how a skill maps to a `skillOverrides`
    /// key. Personal and project skills key by bare name. Plugin skills are
    /// assumed to key by bare name too in v1; if the empirical verification pass
    /// shows Claude uses a `plugin:skill` form, this is the one line to change.
    public var overrideKey: String { name }

    public var id: String {
        switch source {
        case .personal: return "personal:\(name)"
        case .project(let path): return "project:\(path):\(name)"
        case .plugin(let pluginID, _): return "plugin:\(pluginID):\(name)"
        }
    }
}

/// Minimal, dependency-free reader for the bits of SKILL.md frontmatter we
/// show: `name` and `description`. Not a general YAML parser — it only handles
/// the shapes skills actually use (a plain scalar, or a `|`/`>` block scalar
/// whose first content line we surface as the summary).
public enum SkillFrontmatter {
    public static func parse(_ contents: String) -> (name: String?, description: String?) {
        let lines = contents.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, nil)
        }
        var name: String?
        var description: String?
        var index = 1
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }  // end of frontmatter

            if let value = scalar(after: "name:", in: line) {
                name = value
            } else if line.hasPrefix("description:") {
                let raw = String(line.dropFirst("description:".count))
                    .trimmingCharacters(in: .whitespaces)
                if raw == "|" || raw == ">" || raw == "|-" || raw == ">-" {
                    // Block scalar: take the first non-empty indented line.
                    description = firstIndentedLine(from: index + 1, in: lines)
                } else {
                    description = unquote(raw)
                }
            }
            index += 1
        }
        return (name, description)
    }

    private static func scalar(after key: String, in line: String) -> String? {
        guard line.hasPrefix(key) else { return nil }
        let raw = String(line.dropFirst(key.count))
            .trimmingCharacters(in: .whitespaces)
        return raw.isEmpty ? nil : unquote(raw)
    }

    private static func firstIndentedLine(from start: Int, in lines: [String]) -> String? {
        var i = start
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { return nil }
            if !trimmed.isEmpty { return trimmed }
            i += 1
        }
        return nil
    }

    private static func unquote(_ s: String) -> String {
        var v = s
        if (v.hasPrefix("\"") && v.hasSuffix("\"") && v.count >= 2)
            || (v.hasPrefix("'") && v.hasSuffix("'") && v.count >= 2) {
            v = String(v.dropFirst().dropLast())
        }
        return v
    }
}
