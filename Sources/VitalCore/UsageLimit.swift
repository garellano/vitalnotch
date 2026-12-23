import Foundation

/// How much of one Claude limit is gone, as Claude Code reports it to status lines.
public struct UsageLimit: Codable, Equatable, Sendable {
    public enum Window: String, Sendable {
        case week = "seven_day", fiveHours = "five_hour"
        public var length: TimeInterval { self == .week ? 7 * 86_400 : 5 * 3600 }
    }

    /// Where the current pace leads.
    public enum Outlook: Equatable, Sendable {
        case tooEarly, lasts, runsOut(Date), spent
    }

    public var percent: Double
    public var resetsAt: Date

    public init(percent: Double, resetsAt: Date) {
        self.percent = percent
        self.resetsAt = resetsAt
    }

    init?(statusLine body: [String: Any], _ window: Window) {
        guard let limits = body["rate_limits"] as? [String: Any],
              let limit = limits[window.rawValue] as? [String: Any],
              let percent = limit["used_percentage"] as? Double,
              let resets = limit["resets_at"] as? Double else { return nil }
        self.init(percent: min(100, max(0, percent)), resetsAt: Date(timeIntervalSince1970: resets))
    }

    /// An idle session keeps repeating the numbers of its last reply. Usage only grows within a
    /// window, so the highest value of the newest window is the current one.
    public func merged(with other: UsageLimit) -> UsageLimit {
        let sameWindow = abs(other.resetsAt.timeIntervalSince(resetsAt)) < 3600
        if sameWindow { return other.percent >= percent ? other : self }
        return other.resetsAt > resetsAt ? other : self
    }

    /// Once the window resets the old number is wrong, and the new one starts at zero.
    public func percent(at now: Date) -> Double { now >= resetsAt ? 0 : percent }

    /// 0...1, how much of the window has gone by.
    public func elapsed(at now: Date, _ window: Window) -> Double {
        min(1, max(0, 1 - resetsAt.timeIntervalSince(now) / window.length))
    }

    public func outlook(at now: Date, _ window: Window) -> Outlook {
        let used = percent(at: now), elapsed = elapsed(at: now, window)
        if used >= 100 { return .spent }
        // The first day of a week says little about the rest of it.
        if now >= resetsAt || elapsed < 0.14 || used < 1 { return .tooEarly }
        let secondsPerPercent = elapsed * window.length / used
        let end = now.addingTimeInterval((100 - used) * secondsPerPercent)
        return end < resetsAt ? .runsOut(end) : .lasts
    }
}
