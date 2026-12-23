import Darwin
import Foundation
import IOKit

/// Load of every core since the previous call, performance cores first.
public final class CPUSampler {
    public struct Sample: Equatable, Sendable {
        /// 0...100 per core, performance cores first, then efficiency cores.
        public var cores: [Double]
        public var performanceCores: Int
        public var total: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
        public init(cores: [Double], performanceCores: Int) {
            self.cores = cores
            self.performanceCores = performanceCores
        }
    }

    private let host = mach_host_self()
    private var previous: [(busy: UInt32, total: UInt32)] = []
    private let order: [Int]
    private let performanceCores: Int

    public init() {
        let types = Self.clusterTypes()
        let performance = types.filter { $0.value != "E" }.keys.sorted()
        let efficiency = types.filter { $0.value == "E" }.keys.sorted()
        order = performance + efficiency
        performanceCores = performance.count
    }

    deinit { mach_port_deallocate(mach_task_self_, host) }

    /// The first call only sets the baseline and reports zeros.
    public func sample() -> Sample {
        let now = ticks()
        defer { previous = now }
        let known = order.count == now.count ? order : Array(now.indices)
        let cores = known.map { i -> Double in
            guard previous.count == now.count else { return 0 }
            // Tick counters are 32-bit and wrap around; wrapping subtraction stays correct.
            let total = now[i].total &- previous[i].total
            let busy = now[i].busy &- previous[i].busy
            return total == 0 ? 0 : min(100, Double(busy) / Double(total) * 100)
        }
        return Sample(cores: cores, performanceCores: order.count == now.count ? performanceCores : cores.count)
    }

    private func ticks() -> [(busy: UInt32, total: UInt32)] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            let bytes = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
        }
        return (0..<Int(count)).map { core in
            func tick(_ state: Int32) -> UInt32 {
                UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)])
            }
            let busy = tick(CPU_STATE_USER) &+ tick(CPU_STATE_SYSTEM) &+ tick(CPU_STATE_NICE)
            return (busy, busy &+ tick(CPU_STATE_IDLE))
        }
    }

    /// Reads once, at launch, which logical cores are "E" or "P" from the device tree.
    static func clusterTypes() -> [Int: String] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return [:] }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var types: [Int: String] = [:]
        while case let cpu = IOIteratorNext(iterator), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(cpu, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let id = (property("logical-cpu-id") as? Int) ?? (property("logical-cpu-id") as? Data).map { data in
                data.reversed().reduce(0) { $0 << 8 | Int($1) }
            }
            guard let id, let raw = property("cluster-type") as? Data, let first = raw.first else { continue }
            types[id] = String(UnicodeScalar(first))
        }
        return types
    }
}
