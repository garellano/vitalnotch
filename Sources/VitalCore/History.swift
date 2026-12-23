import Foundation

/// Total CPU load of the last minutes. Costs one append per reading.
public struct History: Equatable, Sendable {
    public static let span: TimeInterval = 300

    private var readings: [(at: Date, load: Double)] = []

    public init() {}

    public static func == (a: History, b: History) -> Bool {
        a.readings.count == b.readings.count && a.readings.last?.at == b.readings.last?.at
    }

    public mutating func add(_ load: Double, at now: Date) {
        readings.append((now, load))
        // Trimming in batches keeps the array from moving on every reading.
        if readings.count > 400 { readings.removeAll { now.timeIntervalSince($0.at) > Self.span } }
    }

    /// Average load per slice of the span, oldest first. `nil` where nothing was measured.
    public func bars(_ count: Int, at now: Date) -> [Double?] {
        var sums = [Double](repeating: 0, count: count), hits = [Int](repeating: 0, count: count)
        for reading in readings {
            let age = now.timeIntervalSince(reading.at)
            guard age >= 0, age < Self.span else { continue }
            let slot = count - 1 - Int(age / Self.span * Double(count))
            sums[slot] += reading.load
            hits[slot] += 1
        }
        return zip(sums, hits).map { $1 == 0 ? nil : $0 / Double($1) }
    }
}
