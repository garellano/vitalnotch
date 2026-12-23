import AppKit
import IOKit.ps
import os
import VitalArt
import VitalCore

/// Free unless someone is watching: `log stream --level debug --predicate 'subsystem == "com.garellano.vitalnotch"'`.
/// Never logs commands or file names.
private let log = Logger(subsystem: "com.garellano.vitalnotch", category: "claude")

@MainActor final class AppController: NSObject, NSApplicationDelegate {
    private enum Pace {
        static let plugged = 2.0, battery = 5.0
        /// Seconds between checks for Claude sessions that died without saying goodbye.
        static let prune = 30.0
    }

    private let cpu = CPUSampler(), memory = MemorySampler()
    private let vitals = Heartbeat(), poses = Heartbeat()
    private var celebration: DispatchWorkItem?
    private var server: EventServer?
    private var panels: [NotchPanel] = []
    private var board = SessionBoard()
    private var scene = Scene()
    private var week: WeeklyUsage? = AppController.savedWeek()
    private var lastPrune = Date.distantPast
    private var screensAwake = true
    private var onBattery = AppController.isOnBattery()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            server = try EventServer { [weak self] event, question in
                question?.passToTerminal()
                self?.receive(event)
            }
        } catch EventServer.Failure.alreadyRunning {
            print("VitalNotch is already running.")
            exit(0)
        } catch {
            // The laptop vitals are still useful without the Claude events.
            NSLog("VitalNotch cannot listen for Claude Code events: \(error)")
        }
        _ = cpu.sample()
        observeSystem()
        rebuildPanels()
        updateMood()
        startVitals()
        // A first reading soon after launch, so the chip is not empty for a whole interval.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.readVitals() }
    }

    func applicationWillTerminate(_ notification: Notification) { server?.stop() }

    // MARK: Vitals

    private func startVitals() {
        guard screensAwake else { return }
        let interval = onBattery ? Pace.battery : Pace.plugged
        vitals.start(every: interval, leeway: interval / 10) { [weak self] in self?.readVitals() }
    }

    private func readVitals() {
        scene.set(cpu: cpu.sample())
        scene.set(memory: memory.sample())
        checkSessions()
        show()
    }

    private func checkSessions() {
        let now = Date()
        scene.weekPercent = week.map { $0.percent(at: now).rounded() }
        if !board.waiting.isEmpty {
            board.clearRequests { session, request in
                request.tool == "Bash" && request.detail.map { ProcessProbe.isRunning($0, under: session.pid) } == true
            }
            updateMood()
        }
        if now.timeIntervalSince(lastPrune) > Pace.prune {
            lastPrune = now
            board.prune(isAlive: ProcessProbe.isAlive)
            updateMood()
        }
    }

    // MARK: Claude

    private func receive(_ event: HookEvent) {
        if let usage = event.weeklyUsage {
            let merged = week?.merged(with: usage) ?? usage
            if merged != week {
                week = merged
                Self.save(merged)
                scene.weekPercent = merged.percent(at: Date()).rounded()
            }
        }
        log.debug("event \(event.name, privacy: .public) \(event.tool ?? "", privacy: .public) pid \(event.pid) session \(event.sessionID.prefix(8), privacy: .public)")
        board.apply(event, at: Date())
        updateMood()
    }

    private func updateMood() {
        let now = Date(), mood = board.mood(at: now)
        celebration?.cancel()
        if mood == .done, let end = board.celebrationEnd(after: now) {
            let sleep = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateMood() } }
            celebration = sleep
            DispatchQueue.main.asyncAfter(deadline: .now() + end.timeIntervalSince(now) + 0.05, execute: sleep)
        }
        if mood != scene.mood {
            log.debug("mood \(self.scene.mood.rawValue, privacy: .public) -> \(mood.rawValue, privacy: .public)")
            scene.mood = mood
            scene.pose = 0
            startPoses()
        }
        show()
    }

    private func startPoses() {
        guard screensAwake, scene.mood.posesPerSecond > 0 else { return poses.stop() }
        let interval = 1 / scene.mood.posesPerSecond
        poses.start(every: interval, leeway: interval / 5) { [weak self] in
            guard let self else { return }
            scene.pose = (scene.pose + 1) % scene.mood.poses
            show()
        }
    }

    // MARK: Screens and power

    private func show() { for panel in panels { panel.notchView.show(scene) } }

    private func rebuildPanels() {
        panels.forEach { $0.close() }
        panels = NSScreen.screens.map(NotchPanel.init)
        show()
        panels.forEach { $0.orderFrontRegardless() }
    }

    private func setScreensAwake(_ awake: Bool) {
        guard awake != screensAwake else { return }
        screensAwake = awake
        if awake {
            startVitals()
        } else {
            vitals.stop()
        }
        startPoses()
    }

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setScreensAwake(false) }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setScreensAwake(true) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildPanels() }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let powerChanged: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<AppController>.fromOpaque(context).takeUnretainedValue().powerChanged() }
        }
        if let source = IOPSNotificationCreateRunLoopSource(powerChanged, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func powerChanged() {
        let battery = Self.isOnBattery()
        guard battery != onBattery else { return }
        onBattery = battery
        startVitals()
    }

    private static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
    }

    // MARK: Storage

    private static let weekKey = "weeklyUsage"

    private static func savedWeek() -> WeeklyUsage? {
        UserDefaults.standard.data(forKey: weekKey).flatMap { try? JSONDecoder().decode(WeeklyUsage.self, from: $0) }
    }

    private static func save(_ week: WeeklyUsage) {
        UserDefaults.standard.set(try? JSONEncoder().encode(week), forKey: weekKey)
    }
}
