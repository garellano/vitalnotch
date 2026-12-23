import Darwin

public struct MemorySample: Equatable, Sendable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var swapUsedBytes: UInt64
    public var pressure: MemoryPressure

    public var percent: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) * 100 }
    public var level: Level { .memory(percent: percent, pressure: pressure) }

    public init(usedBytes: UInt64, totalBytes: UInt64, swapUsedBytes: UInt64 = 0, pressure: MemoryPressure = .normal) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.swapUsedBytes = swapUsedBytes
        self.pressure = pressure
    }
}

public final class MemorySampler {
    private let host = mach_host_self()
    private let pageSize = UInt64(getpagesize())
    private let total: UInt64 = sysctlValue("hw.memsize") ?? 0

    public init() {}
    deinit { mach_port_deallocate(mach_task_self_, host) }

    public func sample() -> MemorySample {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        // Same definition as "Memory Used" in Activity Monitor: app + wired + compressed.
        // File cache is left out because macOS gives it back on demand.
        var pages: UInt64 = 0
        if result == KERN_SUCCESS {
            let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
            pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        }
        let swap: xsw_usage? = sysctlValue("vm.swapusage")
        let pressure: Int32? = sysctlValue("kern.memorystatus_vm_pressure_level")
        return MemorySample(
            usedBytes: min(pages * pageSize, total),
            totalBytes: total,
            swapUsedBytes: swap?.xsu_used ?? 0,
            pressure: pressure.flatMap(MemoryPressure.init) ?? .normal
        )
    }
}

func sysctlValue<T: BitwiseCopyable>(_ name: String) -> T? {
    var size = MemoryLayout<T>.size
    return withUnsafeTemporaryAllocation(of: T.self, capacity: 1) { buffer in
        guard let base = buffer.baseAddress, sysctlbyname(name, base, &size, nil, 0) == 0,
              size == MemoryLayout<T>.size else { return nil }
        return base.pointee
    }
}
