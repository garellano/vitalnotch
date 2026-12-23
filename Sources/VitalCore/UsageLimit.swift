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
    /// Set when the limit was given back in the middle of a window, so the pace counts from there.
    public var restartedAt: Date?

    public init(percent: Double, resetsAt: Date, restartedAt: Date? = nil) {
        self.percent = percent
        self.resetsAt = resetsAt
        self.restartedAt = restartedAt
    }

    init?(statusLine body: [String: Any], _ window: Window) {
        guard let limits = body["rate_limits"] as? [String: Any],
              let limit = limits[window.rawValue] as? [String: Any],
              let percent = limit["used_percentage"] as? Double,
              let resets = limit["resets_at"] as? Double else { return nil }
        self.init(percent: min(100, max(0, percent)), resetsAt: Date(timeIntervalSince1970: resets))
    }

    /// Replies can overlap, so a slightly lower number is just an older one.
    static let overlap = 5.0

    /// Usage grows within a window, so the highest value of the newest window is the current one.
    /// The exception is a reset by Anthropic: a big drop, believed only from a reply that just came in.
    public func merged(with other: UsageLimit, isFresh: Bool = false, at now: Date = Date()) -> UsageLimit {
        guard abs(other.resetsAt.timeIntervalSince(resetsAt)) < 3600 else { return other.resetsAt > resetsAt ? other : self }
        // After a reset, a much higher number may come from a session that has been idle since before it.
        if restartedAt != nil, !isFresh, other.percent - percent > Self.overlap { return self }
        if other.percent >= percent { return .init(percent: other.percent, resetsAt: other.resetsAt, restartedAt: restartedAt) }
        return isFresh && percent - other.percent > Self.overlap ? .init(percent: other.percent, resetsAt: other.resetsAt, restartedAt: now) : self
    }

    /// Once the window resets the old number is wrong, and the new one starts at zero.
    public func percent(at now: Date) -> Double { now >= resetsAt ? 0 : percent }

    /// 0...1, how much of the window has gone by.
    public func elapsed(at now: Date, _ window: Window) -> Double {
        min(1, max(0, 1 - resetsAt.timeIntervalSince(now) / window.length))
    }

    public func outlook(at now: Date, _ window: Window) -> Outlook {
        let used = percent(at: now)
        let elapsed = restartedAt.map { max(0, now.timeIntervalSince($0) / window.length) } ?? elapsed(at: now, window)
        if used >= 100 { return .spent }
        // The first day of a week says little about the rest of it.
        if now >= resetsAt || elapsed < 0.14 || used < 1 { return .tooEarly }
        let secondsPerPercent = elapsed * window.length / used
        let end = now.addingTimeInterval((100 - used) * secondsPerPercent)
        return end < resetsAt ? .runsOut(end) : .lasts
    }
}

/// Turns what every session reports into one number for each window.
public struct UsageLedger: Sendable {
    public private(set) var limits: [UsageLimit.Window: UsageLimit]
    /// How long each session has waited for replies so far. It moves only when a new one arrives.
    private var apiTime: [String: Double] = [:]

    public init(_ limits: [UsageLimit.Window: UsageLimit] = [:]) { self.limits = limits }

    /// Says whether anything changed.
    public mutating func apply(_ event: HookEvent, at now: Date) -> Bool {
        if event.name == "SessionEnd" { apiTime[event.sessionID] = nil }
        guard event.week != nil || event.fiveHours != nil else { return false }
        let before = apiTime[event.sessionID], isFresh = before != nil && event.apiTime != nil && before != event.apiTime
        apiTime[event.sessionID] = event.apiTime
        // An idle session keeps repeating the numbers of its last reply.
        if before != nil, !isFresh { return false }
        let old = limits
        for (window, new) in [(UsageLimit.Window.week, event.week), (.fiveHours, event.fiveHours)] {
            guard let new else { continue }
            limits[window] = limits[window]?.merged(with: new, isFresh: isFresh, at: now) ?? new
        }
        return limits != old
    }
}
