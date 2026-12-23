import Foundation

/// Decides when trouble deserves opening the panel by itself: only if it lasts, and once per episode.
public struct Sentinel: Sendable {
    /// Test runs peak all the time, so a short burst is not news.
    public static let patience: TimeInterval = 30
    /// How long things must stay fine before the same trouble counts as new.
    public static let calm: TimeInterval = 120

    private var troubleSince: Date?
    private var fineSince: Date?
    private var alerted = false

    public init() {}

    /// Returns true exactly once per episode.
    public mutating func observe(trouble: Bool, at now: Date) -> Bool {
        guard trouble else {
            troubleSince = nil
            fineSince = fineSince ?? now
            if let fineSince, now.timeIntervalSince(fineSince) >= Self.calm { alerted = false }
            return false
        }
        fineSince = nil
        troubleSince = troubleSince ?? now
        guard !alerted, let troubleSince, now.timeIntervalSince(troubleSince) >= Self.patience else { return false }
        alerted = true
        return true
    }
}
