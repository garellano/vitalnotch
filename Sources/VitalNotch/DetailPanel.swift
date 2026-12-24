import AppKit
import VitalCore

/// The window that hangs from the notch. It exists only while something is open.
final class DetailWindow: NSPanel {
    let detailView = DetailView(frame: .zero)
    var onEscape: (() -> Void)?
    var onLoseFocus: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Pressing a button must not take the keyboard away from whoever is typing.
        becomesKeyOnlyIfNeeded = true
        contentView = detailView
    }

    // Needed for Esc. The app in use stays in use: only the keyboard focus moves here.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func resignKey() {
        super.resignKey()
        onLoseFocus?()
    }
}

/// Opens, refreshes and closes the panel. Clicking a picture explains; only its buttons act.
@MainActor final class DetailController {
    private enum Timing {
        /// A question must have been readable for this long before it can be answered.
        static let arm = 1.0
        /// How long a panel that opened by itself stays when nobody touches it.
        static let linger = 12.0
        /// The first census has nothing to compare CPU time with, so a second one follows soon.
        static let secondCensus = 0.6
    }

    /// Fills in everything except what this controller knows itself.
    var snapshot: () -> Snapshot = { Snapshot(now: Date()) }
    var perform: (Action) -> Void = { _ in }
    /// Called with what is open now, on which notch.
    var onChange: (Subject?, NotchPanel?) -> Void = { _, _ in }

    private(set) var subject: Subject?
    private weak var anchor: NotchPanel?
    private(set) var window: DetailWindow?
    private var isAutomatic = false
    private var followed: String?
    private var question: (id: UUID, readableAt: Date)?
    private var census: Census?
    private let counter = CensusRunner()
    private var clickMonitor: Any?
    private var retreat: DispatchWorkItem?

    var isOpen: Bool { subject != nil }

    // MARK: Opening and closing

    func toggle(_ subject: Subject, on panel: NotchPanel) {
        if self.subject == subject, anchor === panel, !isAutomatic { return close() }
        open(subject, on: panel, automatically: false)
    }

    /// Never replaces something that the user opened.
    func announce(_ subject: Subject, on panel: NotchPanel) {
        guard !isOpen || isAutomatic else { return }
        // Opening it again would make the buttons wait once more, right when somebody is about to click.
        if self.subject == subject { return scheduleRetreat(after: Timing.linger) }
        open(subject, on: panel, automatically: true)
    }

    /// For the menu, which closes whatever was open.
    func show(_ subject: Subject, on panel: NotchPanel) { open(subject, on: panel, automatically: false) }

    private func open(_ subject: Subject, on panel: NotchPanel, automatically: Bool) {
        let wasOpen = isOpen
        self.subject = subject
        anchor = panel
        isAutomatic = automatically
        question = nil
        if !wasOpen {
            census = nil
            followed = nil
            counter.reset()
        }
        let window = window ?? makeWindow()
        self.window = window
        refresh()
        count()
        if !wasOpen { DispatchQueue.main.asyncAfter(deadline: .now() + Timing.secondCensus) { [weak self] in self?.count() } }
        window.orderFrontRegardless()
        if automatically {
            scheduleRetreat(after: Timing.linger)
        } else {
            settle()
        }
        onChange(subject, panel)
    }

    /// The question that opened this panel was answered somewhere else.
    func retreatFromSessions() {
        if isAutomatic, subject == .sessions { scheduleRetreat(after: 2) }
    }

    /// From here on the panel belongs to the user: it closes with Esc or a click elsewhere.
    private func settle() {
        isAutomatic = false
        retreat?.cancel()
        window?.makeKey()
        window?.makeFirstResponder(nil)
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        }
    }

    func close() {
        guard isOpen else { return }
        subject = nil
        retreat?.cancel()
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
        let old = window
        window = nil
        old?.onLoseFocus = nil
        old?.orderOut(nil)
        census = nil
        counter.reset()
        onChange(nil, nil)
    }

    private func scheduleRetreat(after delay: Double) {
        retreat?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isAutomatic, let window = self.window else { return }
                // Somebody is reading it.
                if window.frame.contains(NSEvent.mouseLocation) { self.scheduleRetreat(after: 3) } else { self.close() }
            }
        }
        retreat = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makeWindow() -> DetailWindow {
        let window = DetailWindow()
        window.onEscape = { [weak self] in self?.close() }
        window.onLoseFocus = { [weak self] in
            // Closing inside the notification would pull the window out from under AppKit.
            DispatchQueue.main.async { if self?.isAutomatic == false { self?.close() } }
        }
        window.detailView.onAction = { [weak self] in self?.act($0) }
        return window
    }

    // MARK: Content

    /// Cheap: the view compares the new content with the old one and usually has nothing to do.
    func refresh() {
        guard let subject, let window, let anchor else { return }
        // Never swap a button while it is being pressed.
        guard NSEvent.pressedMouseButtons & 1 == 0 || !window.frame.contains(NSEvent.mouseLocation) else { return }
        var s = snapshot()
        s.census = census
        s.followed = followed
        s.isArmed = arm(s)
        window.detailView.show(Story.tell(subject, s))
        let size = window.detailView.frame.size, bar = anchor.frame
        let limits = anchor.screen?.frame ?? bar
        let x = min(max(bar.minX + anchor.centerX - size.width / 2, limits.minX + 6), limits.maxX - size.width - 6)
        let frame = CGRect(x: x.rounded(), y: bar.minY - size.height, width: size.width, height: size.height)
        if frame != window.frame {
            window.setFrame(frame, display: true)
            window.invalidateShadow()
        }
        // The wait starts once the question can be read. Laying out a long one can take most of a second.
        if question?.readableAt == .distantFuture {
            window.displayIfNeeded()
            question?.readableAt = Date().addingTimeInterval(Timing.arm)
            DispatchQueue.main.asyncAfter(deadline: .now() + Timing.arm + 0.05) { [weak self] in self?.refresh() }
        }
    }

    /// A new question can take the place of an old one, so each gets its own waiting time.
    private func arm(_ s: Snapshot) -> Bool {
        guard subject == .sessions, let id = Story.question(s)?.request.id, s.answerable.contains(id) else {
            question = nil
            return true
        }
        if question?.id != id {
            question = (id, .distantFuture)
            // It may arrive just as the panel is about to leave.
            if isAutomatic { scheduleRetreat(after: Timing.linger) }
        }
        return question.map { s.now >= $0.readableAt } ?? true
    }

    func count() {
        guard isOpen else { return }
        counter.run { [weak self] census in
            guard let self, self.isOpen else { return }
            self.census = census
            self.refresh()
        }
    }

    private func act(_ action: Action) {
        switch action {
        case .follow(let session):
            followed = session
            if isAutomatic { settle() }
            refresh()
        case .allow(let id), .deny(let id):
            guard let question, question.id == id, Date() >= question.readableAt else { return }
            perform(action)
            // Show the result for a moment and get out of the way, unless somebody else is waiting.
            if isAutomatic { scheduleRetreat(after: snapshot().board.waiting.isEmpty ? 2 : Timing.linger) }
            refresh()
        case .connect:
            if isAutomatic { settle() }
            perform(action)
            refresh()
        case .goToSession, .openUsagePage, .openActivityMonitor:
            perform(action)
            close()
        }
    }
}

/// Reads all processes away from the main thread, one reading at a time.
@MainActor private final class CensusRunner {
    private final class Box: @unchecked Sendable { var taker = CensusTaker() }

    private let queue = DispatchQueue(label: "vitalnotch.census", qos: .userInitiated)
    private let box = Box()
    private var isRunning = false

    func run(_ done: @escaping @MainActor (Census) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        queue.async { [box] in
            let census = box.taker.take()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isRunning = false
                    done(census)
                }
            }
        }
    }

    /// Old CPU times would average over the whole time the panel was closed.
    func reset() { queue.async { [box] in box.taker = CensusTaker() } }
}
