import AppKit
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
default:
    let app = NSApplication.shared
    let controller = AppController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}
