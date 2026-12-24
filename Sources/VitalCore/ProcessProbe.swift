import Darwin
import Foundation

/// Small questions about single processes.
public enum ProcessProbe {
    public static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// True when `parent` has a direct child whose arguments contain `command`. Claude Code runs an
    /// approved shell command as a child process, which is the only sign that the user said yes. One that was
    /// running before the question, such as `test:watch` when Claude asks for `test`, says nothing.
    public static func isRunning(_ command: String, under parent: Int32, since asked: Date) -> Bool {
        guard let needle = needle(in: command) else { return false }
        return children(of: parent).contains { startTime(of: $0).map { $0 >= asked } == true && rawArguments(of: $0)?.range(of: needle) != nil }
    }

    static func startTime(of pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    /// Whether a person can answer this session. `claude -p` denies what it cannot ask, so holding
    /// one of its requests open would hang a script that nobody is watching.
    public static func isInteractive(_ pid: Int32) -> Bool {
        guard terminal(of: pid) != nil else { return false }
        return !runsAlone(arguments(of: pid, limit: .max))
    }

    /// Short options can be joined, as in `-cp`. Programs that drive Claude Code may only set a format,
    /// which exists for nothing else. A wrong guess is harmless: the terminal asks as always.
    static func runsAlone(_ arguments: [String]) -> Bool {
        arguments.isEmpty || arguments.dropFirst().contains { argument in
            if argument.hasPrefix("--") { return ["--print", "--input-format", "--output-format"].contains { argument == $0 || argument.hasPrefix($0 + "=") } }
            return argument.hasPrefix("-") && argument.contains("p") && argument.dropFirst().allSatisfy { $0.isASCII && $0.isLetter }
        }
    }

    /// Name of the terminal device, such as `ttys004`.
    public static func terminal(of pid: Int32) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.e_tdev != 0, info.e_tdev != UInt32.max,
              let name = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR) else { return nil }
        let text = String(cString: name)
        return text.hasPrefix("tty") ? text : nil
    }

    public static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            let text = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            return text.isEmpty ? nil : text
        }
    }

    public static func executable(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    /// The command line, without the environment that the kernel returns next to it.
    public static func arguments(of pid: Int32, limit: Int = 64) -> [String] {
        rawArguments(of: pid).map { parse($0, limit: limit) } ?? []
    }

    /// Layout: argument count, executable path, padding zeros, arguments, environment.
    static func parse(_ data: Data, limit: Int = 64) -> [String] {
        let head = MemoryLayout<Int32>.size
        guard data.count > head else { return [] }
        let count = data.prefix(head).reversed().reduce(0) { $0 << 8 | Int($1) }
        var rest = data.dropFirst(head).drop { $0 != 0 }.drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < min(count, limit), !rest.isEmpty {
            let argument = rest.prefix { $0 != 0 }
            arguments.append(String(decoding: argument, as: UTF8.self))
            rest = rest.dropFirst(argument.count + 1)
        }
        return arguments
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

    private static func rawArguments(of pid: Int32) -> Data? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = Data(count: size)
        let ok = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) == 0 }
        return ok ? buffer.prefix(size) : nil
    }
}
