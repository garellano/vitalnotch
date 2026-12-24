import Foundation
import Testing
@testable import VitalCore

@Test(arguments: [(0.0, Level.light), (59.9, .light), (60, .fine), (79.9, .fine), (80, .caution), (91.9, .caution), (92, .critical), (100, .critical)])
func memoryLevels(percent: Double, expected: Level) {
    #expect(Level.memory(percent: percent) == expected)
}

@Test func kernelPressureOnlyRaisesTheMemoryLevel() {
    #expect(Level.memory(percent: 40, pressure: .warning) == .caution)
    #expect(Level.memory(percent: 95, pressure: .warning) == .critical)
    #expect(Level.memory(percent: 40, pressure: .critical) == .critical)
}

@Test(arguments: [(49.0, Level.light), (50, .fine), (75, .caution), (90, .critical)])
func weeklyLevels(percent: Double, expected: Level) {
    #expect(Level.weeklyUsage(percent: percent) == expected)
}

@Test func samplersReturnSaneValues() {
    let cpu = CPUSampler()
    #expect(cpu.sample().cores.allSatisfy { $0 == 0 }, "the first call is only a baseline")
    var x = 0.0
    for i in 0..<20_000_000 { x += Double(i).squareRoot() }
    #expect(x > 0)
    let sample = cpu.sample()
    #expect(!sample.cores.isEmpty)
    #expect(sample.cores.allSatisfy { (0...100).contains($0) })
    #expect(sample.cores.contains { $0 > 0 })
    #expect((1...sample.cores.count).contains(sample.performanceCores))

    let memory = MemorySampler().sample()
    #expect(memory.totalBytes == ProcessInfo.processInfo.physicalMemory)
    #expect(memory.percent > 5 && memory.percent <= 100)
}
