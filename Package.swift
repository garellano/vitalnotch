// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VitalNotch",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: samplers, levels, Claude session state. No UI.
        .target(name: "VitalCore"),
        // Pure drawing: turns values into CGImages. No windows, no timers.
        .target(name: "VitalArt", dependencies: ["VitalCore"]),
        // The app: windows, timers and the local event socket.
        .executableTarget(name: "VitalNotch", dependencies: ["VitalCore", "VitalArt"]),
        // Tiny C helper that Claude Code runs on each hook event.
        .executableTarget(name: "vitalnotch-hook", cSettings: [.unsafeFlags(["-Os"]), .define("VITALNOTCH_TESTING", .when(configuration: .debug))]),
        .testTarget(name: "VitalNotchTests", dependencies: ["VitalNotch"]),
        .testTarget(name: "VitalCoreTests", dependencies: ["VitalCore", "VitalArt", "vitalnotch-hook"]),
    ]
)
