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
        /// Time to answer in the terminal before the panel opens for the same question.
        static let courtesy = 1.5
    }

    private let cpu = CPUSampler(), memory = MemorySampler()
    private let vitals = Heartbeat(), poses = Heartbeat()
    private var celebration: DispatchWorkItem?
    private var server: EventServer?
    private var panels: [NotchPanel] = []
    private var board = SessionBoard()
    private var scene = Scene()
    private var cores = CPUSampler.Sample(cores: [], performanceCores: 0)
    private var memorySample = MemorySample(usedBytes: 0, totalBytes: 0)
    private var history = History()
    private var swapMinuteAgo: (at: Date, bytes: UInt64)?
    private var swapIsGrowing = false
    private var usage = UsageLedger(AppController.savedLimits())
    let detail = DetailController()
    /// Permission requests that Claude Code is still holding open for an answer from here.
    private var questions: [UUID: Question] = [:]
    private var announced: Set<UUID> = []
    private let link: ClaudeLink
    /// What the panel says about the connection until it closes.
    private var linking: Connection?
    /// One change at a time.
    private let changes = DispatchQueue(label: "vitalnotch.link", qos: .userInitiated)
    private var cpuSentinel = Sentinel(), memorySentinel = Sentinel()
    private var lastPrune = Date.distantPast
    private var screensAwake = true
    private var onBattery = AppController.isOnBattery()

    init(link: ClaudeLink = .current()) { self.link = link }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            server = try EventServer(canAsk: ProcessProbe.isInteractive) { [weak self] event, question in self?.receive(event, question) }
        } catch EventServer.Failure.alreadyRunning {
            print("VitalNotch is already running.")
            exit(0)
        } catch {
            // The laptop vitals are still useful without the Claude events.
            NSLog("VitalNotch cannot listen for Claude Code events: \(error)")
        }
        _ = cpu.sample()
        observeSystem()
        connectDetail()
        rebuildPanels()
        updateMood()
        startVitals()
        // A first reading soon after launch, so the chip is not empty for a whole interval.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.readVitals() }
        changes.async { [link] in link.refreshHelper() }
        welcome()
    }

    func applicationWillTerminate(_ notification: Notification) { server?.stop() }

    // MARK: Vitals

    private func startVitals() {
        guard screensAwake else { return }
        let interval = onBattery && !detail.isOpen ? Pace.battery : Pace.plugged
        vitals.start(every: interval, leeway: interval / 10) { [weak self] in self?.readVitals() }
    }

    private func readVitals() {
        let now = Date()
        cores = cpu.sample()
        memorySample = memory.sample()
        history.add(cores.total, at: now)
        scene.set(cpu: cores)
        scene.set(memory: memorySample)
        watchSwap(now)
        checkSessions()
        show()
        detail.count()
        detail.refresh()
        if cpuSentinel.observe(trouble: cores.total >= 90, at: now) { announce(.cpu) }
        if memorySentinel.observe(trouble: memorySample.level == .critical, at: now) { announce(.memory) }
    }

    private func watchSwap(_ now: Date) {
        let bytes = memorySample.swapUsedBytes
        guard let before = swapMinuteAgo else { return swapMinuteAgo = (now, bytes) }
        guard now.timeIntervalSince(before.at) >= 60 else { return }
        swapIsGrowing = bytes > before.bytes + 100 << 20
        swapMinuteAgo = (now, bytes)
    }

    private func checkSessions() {
        let now = Date()
        scene.weekPercent = usage.limits[.week].map { $0.percent(at: now).rounded() }
        if !board.waiting.isEmpty {
            board.clearRequests { session, request in
                request.tool == "Bash" && request.detail.map { ProcessProbe.isRunning($0, under: session.pid, since: request.askedAt) } == true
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

    private func receive(_ event: HookEvent, _ question: Question?) {
        log.debug("event \(event.name, privacy: .public) \(event.tool ?? "", privacy: .public) pid \(event.pid) session \(event.sessionID.prefix(8), privacy: .public)")
        if let week = event.week {
            log.debug("usage \(week.percent) resets \(week.resetsAt.timeIntervalSince1970) session \(event.sessionID.prefix(8), privacy: .public)")
        }
        if usage.apply(event, at: Date()) {
            Self.save(usage.limits)
            scene.weekPercent = usage.limits[.week].map { $0.percent(at: Date()).rounded() }
        }
        board.apply(event, at: Date())
        if let question {
            guard let id = board.sessions[event.sessionID]?.requests.last?.id else { return question.passToTerminal() }
            questions[id] = question
            // The prompt in the terminal outlives the hook, so only the buttons go away.
            question.onGone = { [weak self] in
                self?.questions[id] = nil
                self?.board.release(id)
                self?.detail.refresh()
            }
        }
        updateMood()
    }

    /// Drops questions that were answered somewhere else, and announces new ones.
    private func syncQuestions() {
        let pending = Set(board.waiting.flatMap { $0.requests.map(\.id) })
        for (id, question) in questions where !pending.contains(id) {
            question.passToTerminal()
            questions[id] = nil
        }
        if pending.isEmpty, !announced.isEmpty { detail.retreatFromSessions() }
        announced.formIntersection(pending)
        for id in pending.subtracting(announced) {
            announced.insert(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + Pace.courtesy) { [weak self] in
                guard let self, self.board.waiting.contains(where: { $0.requests.contains { $0.id == id } }) else { return }
                self.announce(.sessions)
            }
        }
    }

    private func answer(_ id: UUID, _ decision: Question.Decision) {
        guard let question = questions.removeValue(forKey: id) else { return }
        question.answer(decision)
        board.resolve(id)
        updateMood()
    }

    // MARK: Panel

    func connectDetail() {
        detail.snapshot = { [weak self] in
            var s = Snapshot(now: Date())
            guard let self else { return s }
            s.cpu = cores
            s.history = history
            s.memory = memorySample
            s.swapIsGrowing = swapIsGrowing
            s.week = usage.limits[.week]
            s.fiveHours = usage.limits[.fiveHours]
            s.board = board
            s.answerable = Set(questions.filter { $0.value.isOpen }.keys)
            s.connection = linking ?? (link.hasHelper ? .on : .off)
            return s
        }
        detail.perform = { [weak self] action in
            guard let self else { return }
            switch action {
            case .allow(let id): answer(id, .allow)
            case .deny(let id): answer(id, .deny)
            case .goToSession(let id): board.sessions[id].map(Destination.session)
            case .openUsagePage: Destination.usagePage()
            case .openActivityMonitor: Destination.activityMonitor()
            case .connect: connect()
            case .follow: break
            }
        }
        detail.onChange = { [weak self] subject, anchor in
            guard let self else { return }
            for panel in panels { panel.notchView.mark(panel === anchor ? subject : nil) }
            if subject == nil, linking != .connecting { linking = nil }
            if onBattery { startVitals() }
        }
    }

    /// Opens on the screen where the user is.
    private func announce(_ subject: Subject) {
        // A question from Claude matters more than a busy laptop.
        guard screensAwake, !Self.isLocked(), subject == .sessions || !detail.isOpen else { return }
        let mouse = NSEvent.mouseLocation
        guard let panel = panels.first(where: { $0.screen?.frame.contains(mouse) == true }) ?? panels.first else { return }
        detail.announce(subject, on: panel)
    }

    // MARK: Connection

    private func connect() {
        guard linking != .connecting else { return }
        linking = .connecting
        change(orElse: Connection.failed) { .fresh(hasUsage: try $0.connect().hasUsage) }
    }

    func disconnect() {
        // Nobody will tell how these sessions end.
        board = SessionBoard()
        updateMood()
        change(orElse: Connection.stuck) {
            _ = try $0.disconnect()
            return nil
        }
    }

    /// Away from the main thread, because it asks Claude Code for its version.
    private func change(orElse problem: @escaping @Sendable (String) -> Connection, _ work: @escaping @Sendable (ClaudeLink) throws -> Connection?) {
        changes.async { [link, weak self] in
            let result: Connection?
            do { result = try work(link) } catch { result = problem(error.localizedDescription) }
            DispatchQueue.main.async {
                self?.linking = result
                self?.detail.refresh()
            }
        }
    }

    /// Offers the connection once. After that it waits in the panel and in the menu.
    private func welcome() {
        guard !link.hasHelper, !UserDefaults.standard.bool(forKey: Self.welcomedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.welcomedKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.announce(.sessions) }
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
        syncQuestions()
        show()
        detail.refresh()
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
        detail.close()
        panels.forEach { $0.close() }
        panels = NSScreen.screens.map(NotchPanel.init)
        for panel in panels {
            panel.notchView.onClick = { [weak self, weak panel] subject in
                if let panel { self?.detail.toggle(subject, on: panel) }
            }
            panel.notchView.isConnected = { [link] in link.isConnected }
            panel.notchView.onConnect = { [weak self, weak panel] wanted in
                guard let self, let panel else { return }
                if wanted { connect() } else { disconnect() }
                detail.show(.sessions, on: panel)
            }
        }
        show()
        panels.forEach { $0.orderFrontRegardless() }
        announceWaiting()
    }

    /// For questions that came while nobody could see them, or whose panel went away with its screen.
    private func announceWaiting() {
        if !board.waiting.isEmpty { announce(.sessions) }
    }

    private func setScreensAwake(_ awake: Bool) {
        guard awake != screensAwake else { return }
        screensAwake = awake
        if awake {
            startVitals()
            announceWaiting()
        } else {
            vitals.stop()
            detail.close()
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
        // Behind the lock screen a panel would come and go without anybody seeing it.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.announceWaiting() }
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

    private static func isLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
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

    private static let limitsKey = "claudeLimits", welcomedKey = "offeredToConnect"

    private static func savedLimits() -> [UsageLimit.Window: UsageLimit] {
        let saved = UserDefaults.standard.data(forKey: limitsKey).flatMap { try? JSONDecoder().decode([String: UsageLimit].self, from: $0) } ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in UsageLimit.Window(rawValue: key).map { ($0, value) } })
    }

    private static func save(_ limits: [UsageLimit.Window: UsageLimit]) {
        let plain = Dictionary(uniqueKeysWithValues: limits.map { ($0.key.rawValue, $0.value) })
        UserDefaults.standard.set(try? JSONEncoder().encode(plain), forKey: limitsKey)
    }
}
