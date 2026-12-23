import Darwin
import Foundation

public enum ProcessProbe {
    public static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// True when `parent` has a direct child whose arguments contain `command`. Claude Code runs an
    /// approved shell command as a child process, which is the only sign that the user said yes.
    public static func isRunning(_ command: String, under parent: Int32) -> Bool {
        guard let needle = needle(in: command) else { return false }
        return children(of: parent).contains { arguments(of: $0)?.range(of: needle) != nil }
    }

    /// The longest piece of the command that no shell quoting can have rewritten.
    static func needle(in command: String) -> Data? {
        let unsafe = CharacterSet(charactersIn: "'\"\\$`!\n\t")
        let longest = command.components(separatedBy: unsafe).max { $0.utf8.count < $1.utf8.count } ?? ""
        let text = longest.trimmingCharacters(in: .whitespaces)
        return text.utf8.count >= 4 ? Data(text.utf8) : nil
    }

    static func children(of pid: Int32) -> [Int32] {
        var pids = [Int32](repeating: 0, count: 256)
        let count = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<Int32>.stride))
        return count > 0 ? Array(pids.prefix(Int(count))) : []
    }

    static func arguments(of pid: Int32) -> Data? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = Data(count: size)
        let ok = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) == 0 }
        return ok ? buffer.prefix(size) : nil
    }
}
