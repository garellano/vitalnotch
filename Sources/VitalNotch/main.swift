import AppKit
import VitalArt
import VitalCore

let arguments = CommandLine.arguments.dropFirst()

switch arguments.first {
case "--render":
    try Gallery.render(to: arguments.dropFirst().first ?? "gallery")
case "--showcase":
    try Showcase.render(to: arguments.dropFirst().first ?? "docs/art")
case "--sample":
    // One reading of everything, to compare against Activity Monitor.
    let cpu = CPUSampler()
    _ = cpu.sample()
    Thread.sleep(forTimeInterval: 1)
    let cores = cpu.sample(), memory = MemorySampler().sample()
    print("cpu \(Int(cores.total))%  cores \(cores.cores.map { Int($0) })  performance \(cores.performanceCores)")
    print("memory \(Int(memory.percent))% of \(memory.totalBytes >> 30) GB  swap \(memory.swapUsedBytes >> 20) MB  pressure \(memory.pressure)  level \(memory.level)")
case "--census":
    // Who uses the machine, to compare against Activity Monitor.
    let taker = CensusTaker()
    _ = taker.take()
    Thread.sleep(forTimeInterval: 2)
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), census = taker.take()
    print(String(format: "took %.1f ms", Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6))
    func line(_ name: String, _ load: Census.Load) {
        print(name.padding(toLength: 44, withPad: " ", startingAt: 0), String(format: "%6.2f GB %6.2f cores", Double(load.bytes) / 1_073_741_824, load.cores))
    }
    for (owner, load) in census.owners.sorted(by: { $0.value.bytes > $1.value.bytes }).prefix(12) { line(owner.name, load) }
    for run in census.tests { line("  \(run.runner) ×\(run.count) in \(run.project), session \(run.sessionPID ?? 0)", run.load) }
    for (pid, load) in census.sessions.sorted(by: { $0.value.bytes > $1.value.bytes }) { line("  session \(pid)", load) }
case "--connect", "--disconnect", "--connection":
    // The same as the panel and the menu, for a terminal. CLAUDE_CONFIG_DIR picks another profile of Claude Code.
    let link = ClaudeLink.current()
    do {
        switch (arguments.first, arguments.dropFirst().first) {
        case ("--connect", nil):
            let report = try link.connect()
            print(report.lines.joined(separator: "\n"))
            if !report.hasUsage { print("note: no status line script with the line 'input=$(cat)' was found, so the weekly usage stays unknown") }
        case ("--connect", "--preview"): print(try link.preview(), terminator: "")
        case ("--disconnect", nil): print(try link.disconnect().lines.joined(separator: "\n"))
        case ("--connection", nil): print(try link.status())
        default:
            print("usage: VitalNotch --connect [--preview] | --disconnect | --connection")
            exit(2)
        }
    } catch {
        FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
case "--bench":
    // Cost of each step of a tick. The app must stay invisible in Activity Monitor.
    let cpu = CPUSampler(), memory = MemorySampler()
    let load = CPUSampler.Sample(cores: (0..<12).map { Double($0 * 8) }, performanceCores: 8)
    func bench(_ name: String, _ work: () -> Void) {
        let runs = 400, start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<runs { work() }
        let micros = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / Double(runs) / 1000
        print(name.padding(toLength: 16, withPad: " ", startingAt: 0), String(format: "%7.1f µs", micros))
    }
    bench("read cpu") { _ = cpu.sample() }
    bench("read memory") { _ = memory.sample() }
    let taker = CensusTaker()
    _ = taker.take()
    bench("census (panel)") { _ = taker.take() }
    bench("draw cpu") { _ = Art.cpu(load).image(scale: 2) }
    bench("draw memory") { _ = Art.memory(percent: 70, level: .fine).image(scale: 2) }
    bench("draw burst") { _ = Art.burst(percent: 62).image(scale: 2) }
    bench("draw mascot") { _ = Art.mascot(.overloaded, pose: 1).image(scale: 2) }
default:
    let app = NSApplication.shared
    let controller = AppController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
