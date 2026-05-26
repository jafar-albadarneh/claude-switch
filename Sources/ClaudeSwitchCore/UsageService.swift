import Foundation

/// Lightweight summary of Claude Code's per-profile local activity, read from
/// `<profile>/dot-claude/stats-cache.json`. Returns nil when the cache hasn't
/// been written yet (a freshly added profile won't have one until claude has
/// run at least once).
public struct UsageSummary: Equatable {
    public var totalMessages: Int
    public var totalSessions: Int
    public var lastComputed: Date?

    public init(totalMessages: Int = 0, totalSessions: Int = 0,
                lastComputed: Date? = nil) {
        self.totalMessages = totalMessages
        self.totalSessions = totalSessions
        self.lastComputed = lastComputed
    }
}

public final class UsageService {
    private let paths: Paths
    private let fileManager: FileManager

    public init(paths: Paths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    public func summary(forProfileID id: String) -> UsageSummary? {
        let url = paths.profileDotClaude(id).appendingPathComponent("stats-cache.json")
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] else { return nil }
        return UsageSummary(
            totalMessages: (json["totalMessages"] as? Int) ?? 0,
            totalSessions: (json["totalSessions"] as? Int) ?? 0,
            lastComputed: (json["lastComputedDate"] as? String).flatMap {
                ISO8601DateFormatter().date(from: $0)
            }
        )
    }
}
