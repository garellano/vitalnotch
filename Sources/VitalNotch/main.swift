import AppKit
import VitalArt
import VitalCore

let arguments = CommandLine.arguments.dropFirst()

switch arguments.first {
case "--render":
    try Gallery.render(to: arguments.dropFirst().first ?? "gallery")
case "--sample":
    // One reading of everything, to compare against Activity Monitor.
    let cpu = CPUSampler()
    _ = cpu.sample()
    Thread.sleep(forTimeInterval: 1)
    let cores = cpu.sample(), memory = MemorySampler().sample()
    print("cpu \(Int(cores.total))%  cores \(cores.cores.map { Int($0) })  performance \(cores.performanceCores)")
    print("memory \(Int(memory.percent))% of \(memory.totalBytes >> 30) GB  swap \(memory.swapUsedBytes >> 20) MB  pressure \(memory.pressure)  level \(memory.level)")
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
