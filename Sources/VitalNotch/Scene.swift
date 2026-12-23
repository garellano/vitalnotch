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

/// Positions in design points. The left ear holds the hardware, the right ear holds Claude.
enum Layout {
    static let ear = 115.0
    static let cpuX = 10.8, memoryX = 60.0
    static let mascotX = 14.0, burstX = 79.0
}
