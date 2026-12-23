/// How worried the user should be. Every drawing maps its value to one of these.
public enum Level: Int, Comparable, CaseIterable, Sendable {
    case light, fine, caution, critical

    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

    /// macOS keeps memory busy on purpose, so caution starts high. The kernel's own
    /// pressure signal can raise the level, never lower it.
    public static func memory(percent: Double, pressure: MemoryPressure = .normal) -> Level {
        let byPercent = level(percent, fine: 60, caution: 80, critical: 92)
        switch pressure {
        case .normal: return byPercent
        case .warning: return max(byPercent, .caution)
        case .critical: return .critical
        }
    }

    public static func weeklyUsage(percent: Double) -> Level {
        level(percent, fine: 50, caution: 75, critical: 90)
    }

    /// A busy core is normal, so there is no "light" step here.
    public static func core(percent: Double) -> Level {
        percent > 85 ? .critical : percent > 60 ? .caution : .fine
    }

    private static func level(_ v: Double, fine: Double, caution: Double, critical: Double) -> Level {
        v >= critical ? .critical : v >= caution ? .caution : v >= fine ? .fine : .light
    }
}

/// Values of `kern.memorystatus_vm_pressure_level`.
public enum MemoryPressure: Int32, Sendable {
    case normal = 1, warning = 2, critical = 4
}
