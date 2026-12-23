import Foundation

/// How much of the weekly Claude limit is gone, as Claude Code reports it to status lines.
public struct WeeklyUsage: Codable, Equatable, Sendable {
    public var percent: Double
    public var resetsAt: Date

    public init(percent: Double, resetsAt: Date) {
        self.percent = percent
        self.resetsAt = resetsAt
    }

    init?(statusLine body: [String: Any]) {
        guard let limits = body["rate_limits"] as? [String: Any],
              let week = limits["seven_day"] as? [String: Any],
              let percent = week["used_percentage"] as? Double,
              let resets = week["resets_at"] as? Double else { return nil }
        self.init(percent: min(100, max(0, percent)), resetsAt: Date(timeIntervalSince1970: resets))
    }

    /// An idle session keeps repeating the numbers of its last reply. Usage only grows within a
    /// week, so the highest value of the newest week is the current one.
    public func merged(with other: WeeklyUsage) -> WeeklyUsage {
        let sameWeek = abs(other.resetsAt.timeIntervalSince(resetsAt)) < 3600
        if sameWeek { return other.percent >= percent ? other : self }
        return other.resetsAt > resetsAt ? other : self
    }

    /// Once the week resets the old number is wrong, and the new week starts at zero.
    public func percent(at now: Date) -> Double { now >= resetsAt ? 0 : percent }
}
