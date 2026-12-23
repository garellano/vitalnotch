import VitalArt
import VitalCore

/// Everything the notch shows right now, already rounded to what the eye can tell apart.
/// Two equal scenes look the same, so equal parts are never redrawn.
struct Scene: Equatable {
    var cpu = CPUSampler.Sample(cores: [], performanceCores: 0)
    var memoryPercent = 0.0
    var memoryLevel = Level.light
    var weekPercent: Double?
    var mood = Mood.sleeping
    var pose = 0

    mutating func set(cpu sample: CPUSampler.Sample) {
        cpu = .init(cores: sample.cores.map { ($0 / 5).rounded() * 5 }, performanceCores: sample.performanceCores)
    }

    mutating func set(memory sample: MemorySample) {
        memoryPercent = sample.percent.rounded()
        memoryLevel = sample.level
    }
}

/// Positions in points. The left ear holds the hardware, the right ear holds Claude. The ears are
/// as narrow as possible because they cover app menus on one side and status icons on the other.
enum Layout {
    static let leftEar = 65.0, rightEar = 49.0
    /// Space between both halves on a screen without a notch.
    static let pillGap = 1.0
    static let cpuX = 5.0, memoryX = 34.0
    static let mascotX = 3.0, burstX = 30.0
    /// Where one click area ends and the next one begins, inside each ear.
    static let leftSplit = 32.0, rightSplit = 30.0
}
