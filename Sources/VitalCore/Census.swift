import Darwin
import Foundation

/// Who is using the machine, grouped the way a person thinks about it: tests, Claude, each app.
public struct Census: Equatable, Sendable {
    public enum Owner: Hashable, Sendable {
        case tests, claude, app(String)

        public var name: String {
            switch self {
            case .tests: "Tests"
            case .claude: "Claude"
            case .app(let name): name
            }
        }
    }

    public struct Load: Equatable, Sendable {
        public var bytes: UInt64 = 0
        /// In cores: 2.5 means two and a half cores busy.
        public var cores = 0.0
        public init(bytes: UInt64 = 0, cores: Double = 0) {
            self.bytes = bytes
            self.cores = cores
        }
        static func += (a: inout Load, b: Load) {
            a.bytes += b.bytes
            a.cores += b.cores
        }
    }

    /// All runs of one test runner that share a project and a Claude session.
    public struct TestRun: Equatable, Sendable {
        public var runner: String
        public var project: String
        public var sessionPID: Int32?
        public var count: Int
        public var load: Load
        public init(runner: String, project: String, sessionPID: Int32? = nil, count: Int, load: Load) {
            self.runner = runner
            self.project = project
            self.sessionPID = sessionPID
            self.count = count
            self.load = load
        }
    }

    public var owners: [Owner: Load]
    public var tests: [TestRun]
    /// Everything started by a Claude Code process, keyed by its pid. Includes its tests.
    public var sessions: [Int32: Load]
    /// False on the first reading, which has nothing to compare CPU time with.
    public var measuredCores: Bool

    public init(owners: [Owner: Load], tests: [TestRun] = [], sessions: [Int32: Load] = [:], measuredCores: Bool = true) {
        self.owners = owners
        self.tests = tests
        self.sessions = sessions
        self.measuredCores = measuredCores
    }
}

/// Takes a census. It looks at every process, so it runs only while a panel is open.
public final class CensusTaker {
    struct Process: Equatable {
        var pid: Int32, parent: Int32
        var kind: Kind
        var load: Census.Load
    }
    enum Kind: Equatable {
        case testRunner(String), claude, app(String), plain
    }
    /// A pid can be reused, so it only identifies a process together with its start time.
    private struct Identity: Hashable { let pid: Int32, start: Int64 }

    private var kinds: [Identity: Kind] = [:]
    private var previous: (at: UInt64, cpu: [Identity: UInt64])?
    private let ticksToNanoseconds: Double

    public init() {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        ticksToNanoseconds = Double(base.numer) / Double(base.denom)
    }

    public func take() -> Census {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), wallStart = Date().timeIntervalSince1970
        let elapsed = previous.map { Double(now - $0.at) / 1e9 } ?? 0
        var cpu: [Identity: UInt64] = [:], known: [Identity: Kind] = [:], processes: [Process] = []
        for info in Self.processTable() {
            let pid = info.kp_proc.p_pid, start = info.kp_proc.p_un.__p_starttime
            guard pid > 0 else { continue }
            let identity = Identity(pid: pid, start: Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec))
            var usage = rusage_info_v4()
            let readable = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            } == 0
            var load = Census.Load(bytes: readable ? usage.ri_phys_footprint : 0)
            if readable {
                let total = usage.ri_user_time + usage.ri_system_time
                cpu[identity] = total
                if let previous, elapsed > 0 {
                    // A process born after the last reading spent all its time since then.
                    let bornSince = wallStart - Double(start.tv_sec) < elapsed
                    let before = previous.cpu[identity] ?? (bornSince ? 0 : total)
                    load.cores = Double(total &- min(before, total)) * ticksToNanoseconds / 1e9 / elapsed
                }
            }
            let kind = kinds[identity] ?? Self.kind(of: pid)
            known[identity] = kind
            processes.append(Process(pid: pid, parent: info.kp_eproc.e_ppid, kind: kind, load: load))
        }
        let measured = previous != nil
        previous = (now, cpu)
        kinds = known
        var census = Self.group(processes) { ProcessProbe.workingDirectory(of: $0).map(SessionBoard.projectName) ?? "" }
        census.measuredCores = measured
        return census
    }

    // MARK: Grouping

    static func group(_ processes: [Process], project: (Int32) -> String) -> Census {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        struct RunKey: Hashable { let runner: String, project: String, session: Int32? }
        var census = Census(owners: [:]), runs: [RunKey: Census.TestRun] = [:]
        var keys: [Int32: RunKey] = [:]

        for process in processes {
            // The nearest special ancestor owns the process; the outermost runner names the run.
            var owner: Census.Owner?, runner: Process?, session: Int32?
            var current: Process? = process, steps = 0
            while let step = current, steps < 64 {
                switch step.kind {
                case .testRunner: (owner, runner) = (.tests, step)
                case .claude:
                    if owner == nil || owner?.isApp == true { owner = .claude }
                    session = session ?? step.pid
                case .app(let name): if owner == nil { owner = .app(name) }
                case .plain: break
                }
                if session != nil { break }
                current = step.parent > 1 ? byPID[step.parent] : nil
                steps += 1
            }
            if let session { census.sessions[session, default: .init()] += process.load }
            guard let owner else { continue }
            census.owners[owner, default: .init()] += process.load
            guard let runner, case .testRunner(let name) = runner.kind else { continue }
            let key = keys[runner.pid] ?? RunKey(runner: name, project: project(runner.pid), session: session)
            keys[runner.pid] = key
            var run = runs[key] ?? Census.TestRun(runner: name, project: key.project, sessionPID: session, count: 0, load: .init())
            if process.pid == runner.pid { run.count += 1 }
            run.load += process.load
            runs[key] = run
        }
        census.tests = runs.values.sorted { ($0.load.bytes, $0.project) > ($1.load.bytes, $1.project) }
        return census
    }

    // MARK: Naming processes

    private static func kind(of pid: Int32) -> Kind {
        guard let path = ProcessProbe.executable(of: pid) else { return .plain }
        if let runner = testRunner(ProcessProbe.arguments(of: pid)) { return .testRunner(runner) }
        if isClaudeCode(path) { return .claude }
        if let app = appName(path) { return .app(app) }
        // System helpers such as a virtual machine belong to the app that asked for them.
        if let owner = responsible(for: pid), owner != pid, let app = ProcessProbe.executable(of: owner).flatMap(appName) { return .app(app) }
        return .plain
    }

    static func isClaudeCode(_ path: String) -> Bool {
        path.contains("/claude/versions/") || (path.hasSuffix("/claude") && !path.contains(".app/"))
    }

    /// `/Applications/Google Chrome.app/…/Helper.app/…` belongs to `Chrome`.
    static func appName(_ path: String) -> String? {
        guard let range = path.range(of: ".app/"), !path.hasPrefix("/System/Library/") else { return nil }
        let name = URL(fileURLWithPath: String(path[..<range.lowerBound])).lastPathComponent
        for maker in ["Google ", "Microsoft "] where name.hasPrefix(maker) { return String(name.dropFirst(maker.count)) }
        return name
    }

    /// Test runners by the file they run or by the verb after a tool that also does other things.
    static func testRunner(_ arguments: [String]) -> String? {
        let words = arguments.prefix(6).map { argument in
            var word = argument.split(separator: "/").last.map(String.init) ?? argument
            for suffix in [".mjs", ".cjs", ".js"] where word.hasSuffix(suffix) { word.removeLast(suffix.count) }
            return word
        }
        let runners: Set<String> = ["vitest", "jest", "mocha", "pytest", "cypress", "rspec", "phpunit", "bats", "ctest", "swiftpm-testing-helper"]
        let verbs: Set<String> = ["playwright", "go", "cargo", "swift", "bun", "deno", "xcodebuild"]
        for (i, word) in words.enumerated() {
            // Workers rename themselves, as in `node (vitest 1)`.
            if let title = word.split(separator: "(").last, let first = title.split(separator: " ").first, runners.contains(String(first)) {
                return String(first)
            }
            if runners.contains(word) { return word == "swiftpm-testing-helper" ? "swift test" : word }
            if verbs.contains(word), words.dropFirst(i + 1).first == "test" { return word == "playwright" ? word : "\(word) test" }
            if word.hasPrefix("Gradle Test Executor") { return "gradle test" }
        }
        return nil
    }

    // MARK: Kernel

    private static func processTable() -> ArraySlice<kinfo_proc> {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        size += 64 * stride // processes that start between both calls
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
        guard sysctl(&mib, 3, &table, &size, nil, 0) == 0 else { return [] }
        return table.prefix(size / stride)
    }

    /// The call behind "responsible process" in Activity Monitor. Undocumented, so it may be missing.
    private static let responsibleCall: (@convention(c) (Int32) -> Int32)? = {
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        return symbol.map { unsafeBitCast($0, to: (@convention(c) (Int32) -> Int32).self) }
    }()

    private static func responsible(for pid: Int32) -> Int32? {
        responsibleCall.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil }
    }
}

private extension Census.Owner {
    var isApp: Bool { if case .app = self { true } else { false } }
}
