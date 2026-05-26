import Foundation

/// Live quota snapshot from Anthropic's OAuth usage endpoint. Utilization
/// values are direct percentages (3.0 means 3%), matching the API shape.
public struct UsageQuota: Equatable {
    public var fiveHourUtilization: Double
    public var fiveHourResetsAt: Date?
    public var sevenDayUtilization: Double
    public var sevenDayResetsAt: Date?

    public init(
        fiveHourUtilization: Double = 0,
        fiveHourResetsAt: Date? = nil,
        sevenDayUtilization: Double = 0,
        sevenDayResetsAt: Date? = nil
    ) {
        self.fiveHourUtilization = fiveHourUtilization
        self.fiveHourResetsAt = fiveHourResetsAt
        self.sevenDayUtilization = sevenDayUtilization
        self.sevenDayResetsAt = sevenDayResetsAt
    }
}

/// JSON shape parser for `https://api.anthropic.com/api/oauth/usage`. Tolerant
/// of null/missing blocks so an unauthenticated or stale token doesn't crash
/// the menu.
public enum UsageQuotaParser {
    public static func parse(_ data: Data) -> UsageQuota? {
        guard let json = (try? JSONSerialization.jsonObject(with: data))
            as? [String: Any] else { return nil }
        let fiveHour = json["five_hour"] as? [String: Any]
        let sevenDay = json["seven_day"] as? [String: Any]
        return UsageQuota(
            fiveHourUtilization: (fiveHour?["utilization"] as? Double) ?? 0,
            fiveHourResetsAt: (fiveHour?["resets_at"] as? String).flatMap(Self.parseDate),
            sevenDayUtilization: (sevenDay?["utilization"] as? Double) ?? 0,
            sevenDayResetsAt: (sevenDay?["resets_at"] as? String).flatMap(Self.parseDate)
        )
    }

    private static func parseDate(_ s: String) -> Date? {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.date(from: s)
    }
}
