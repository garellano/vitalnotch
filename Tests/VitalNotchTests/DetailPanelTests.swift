import AppKit
import Testing
import VitalCore
@testable import VitalNotch

/// Presses the real buttons of the real window. It stays transparent and never takes the keyboard.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) struct DetailPanelTests {
    private let controller = DetailController(), panel: NotchPanel
    private final class Log { var actions: [Action] = [], open: [Subject?] = [] }
    private let log = Log()

    init() {
        _ = NSApplication.shared
        panel = NotchPanel(screen: NSScreen.screens[0])
        let sample = Gallery.sample()
        controller.snapshot = {
            var s = sample
            s.now = Date()
            return s
        }
        controller.perform = { [log] in log.actions.append($0) }
        controller.onChange = { [log] subject, _ in log.open.append(subject) }
    }

    private func announce(_ subject: Subject) {
        controller.announce(subject, on: panel)
        controller.window?.alphaValue = 0
    }

    private func button(_ title: String) -> NSButton? {
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.attributedTitle.string == title { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        return controller.window.flatMap { find($0.detailView) }
    }

    private var code: CodeView? { controller.window?.detailView.subviews.lazy.compactMap { $0 as? CodeView }.first }

    /// `performClick` spins an event loop of its own, which ends the test process without an error.
    private func press(_ button: NSButton) {
        if button.isEnabled { button.sendAction(button.action, to: button.target) }
    }

    @Test func aStrayClickCannotApprove() async throws {
        announce(.sessions)
        #expect(button("Allow once")?.isEnabled == false && button("Deny")?.isEnabled == false)
        controller.window?.detailView.onAction?(.allow(UUID()))
        #expect(log.actions.isEmpty, "only the question on screen can be answered")
        try await Task.sleep(for: .seconds(1.2))
        let allow = try #require(button("Allow once"))
        #expect(allow.isEnabled && allow.keyEquivalent.isEmpty, "Return must never approve")
        press(allow)
        guard case .allow = log.actions.first else { return #expect(Bool(false), "got \(log.actions)") }
        controller.close()
        #expect(controller.window == nil && log.open == [.sessions, nil])
    }

    /// Contrast between the lightest and the darkest point in the middle of a button, as WCAG counts it.
    private func contrast(_ button: NSButton) throws -> Double {
        let root = try #require(controller.window?.detailView), area = button.convert(button.bounds.insetBy(dx: 10, dy: 6), to: root)
        let picture = try #require(root.bitmapImageRepForCachingDisplay(in: area))
        root.cacheDisplay(in: area, to: picture)
        var lights: [Double] = []
        for x in 0..<picture.pixelsWide {
            for y in 0..<picture.pixelsHigh {
                guard let c = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                lights.append(0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent))
            }
        }
        return (try #require(lights.max()) + 0.05) / (try #require(lights.min()) + 0.05)
    }

    @Test func sleepingButtonsCanBeRead() throws {
        announce(.sessions)
        defer { controller.close() }
        for title in ["Allow once", "Deny"] {
            let sleeping = try #require(button(title)), found = try contrast(sleeping)
            #expect(!sleeping.isEnabled && found >= 4.5, "\(title): \(found)")
        }
    }

    @Test func theNextQuestionKeepsThePanelOpen() async throws {
        var s = Gallery.sample()
        s.board.apply(HookEvent(name: "PermissionRequest", sessionID: "api", pid: 2, cwd: "/code/api", tool: "Bash", detail: "git push"), at: Date())
        s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        controller.snapshot = {
            s.now = Date()
            return s
        }
        controller.perform = { if case .deny(let id) = $0 { s.board.resolve(id) } }
        announce(.sessions)
        defer { controller.close() }
        try await Task.sleep(for: .seconds(1.2))
        press(try #require(button("Deny")))
        #expect(controller.window?.detailView.detail?.title == "api needs you" && button("Allow once")?.isEnabled == false, "each question gets its own wait")
        try await Task.sleep(for: .seconds(2.5))
        #expect(controller.isOpen && button("Allow once")?.isEnabled == true)
        press(try #require(button("Deny")))
        try await Task.sleep(for: .seconds(2.3))
        #expect(!controller.isOpen, "nobody is waiting any more")
    }

    @Test func aQuestionThatArrivesWhileThePanelLeavesKeepsItOpen() async throws {
        var s = Gallery.sample()
        controller.snapshot = {
            s.now = Date()
            return s
        }
        controller.perform = { if case .deny(let id) = $0 { s.board.resolve(id) } }
        announce(.sessions)
        defer { controller.close() }
        try await Task.sleep(for: .seconds(1.2))
        press(try #require(button("Deny")))
        try await Task.sleep(for: .seconds(1))
        s.board.apply(HookEvent(name: "PermissionRequest", sessionID: "api", pid: 2, cwd: "/code/api", tool: "Bash", detail: "git push"), at: Date())
        s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        controller.refresh()
        try await Task.sleep(for: .seconds(1.5))
        #expect(controller.isOpen && button("Allow once")?.isEnabled == true)
    }

    /// Laying out a long request takes a while, and nobody can read it until then.
    @Test func theWaitStartsWhenTheRequestIsOnScreen() async throws {
        var s = Gallery.sample()
        controller.snapshot = {
            s.now = Date()
            return s
        }
        announce(.sessions)
        defer { controller.close() }
        s.board.resolve(s.board.waiting[0].requests[0].id)
        let file = String(repeating: "    let value = compute(input, factor: 42) // keep\n", count: 6000)
        s.board.apply(HookEvent(name: "PermissionRequest", sessionID: "api", pid: 2, cwd: "/code/api", tool: "Bash", detail: file), at: Date())
        s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        controller.refresh()
        let shown = ContinuousClock.now
        while button("Allow once")?.isEnabled == false, ContinuousClock.now - shown < .seconds(8) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(button("Allow once")?.isEnabled == true && ContinuousClock.now - shown >= .milliseconds(950))
    }

    /// Only the user can give the keyboard to the panel, by opening it.
    @Test func pressingAButtonLeavesTheKeyboardWhereItIs() throws {
        announce(.sessions)
        defer { controller.close() }
        #expect(try #require(controller.window).becomesKeyOnlyIfNeeded)
        #expect(try #require(button("Allow once")).needsPanelToBecomeKey == false)
    }

    /// The clock in the panel moves on while somebody reads a long command.
    @Test func aLongCommandScrollsAndKeepsItsPlace() async throws {
        var s = Gallery.sample(asking: false), later = 0.0
        func ask(_ command: String) {
            s.board.apply(HookEvent(name: "PermissionRequest", sessionID: "api", pid: 2, cwd: "/code/api", tool: "Bash", detail: command), at: Date())
            s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        }
        controller.snapshot = {
            s.now = Date().addingTimeInterval(later)
            return s
        }
        ask((1...3000).map { "echo \($0)" }.joined(separator: "\n"))
        announce(.sessions)
        defer { controller.close() }
        let window = try #require(controller.window), long = try #require(code)
        let scroll = try #require(long.subviews.first as? NSScrollView), page = try #require(scroll.documentView)
        #expect(long.linesToScroll == 3000 && page.frame.height > 40_000 && NSScreen.screens[0].frame.contains(window.frame))
        #expect(scroll.verticalScroller?.isHidden == false && scroll.scrollerStyle == .legacy)
        page.scroll(CGPoint(x: 0, y: page.frame.height))
        let end = scroll.documentVisibleRect
        #expect(abs(end.maxY - page.frame.height) < 1, "the last line can be reached")

        let before = window.detailView.detail
        later = 600
        controller.refresh()
        #expect(window.detailView.detail != before && code === long && scroll.documentVisibleRect == end)
        #expect(button("Allow once")?.isEnabled == true)

        s.board.resolve(s.board.waiting[0].requests[0].id)
        ask("git push")
        controller.refresh()
        #expect(code?.boxes == ["git push"] && code?.linesToScroll == nil, "a new question starts from its first line")
    }

    /// The announcement comes a moment after the question, which an open panel already shows.
    @Test func announcingAgainDoesNotDisarmTheButtons() async throws {
        announce(.sessions)
        defer { controller.close() }
        try await Task.sleep(for: .seconds(1.2))
        announce(.sessions)
        #expect(button("Deny")?.isEnabled == true)
    }

    @Test func leavingClosesThePanel() throws {
        announce(.usage)
        press(try #require(button("Open usage page")))
        #expect(log.actions == [.openUsagePage] && !controller.isOpen)
    }

    @Test func thePanelHangsFromTheNotch() throws {
        announce(.memory)
        defer { controller.close() }
        let frame = try #require(controller.window?.frame), screen = NSScreen.screens[0].frame
        #expect(abs(frame.maxY - panel.frame.minY) < 1 && screen.contains(frame) && !controller.window!.isKeyWindow)
        announce(.cpu)
        #expect(controller.subject == .cpu)
    }

    @Test func everyPictureHasItsOwnButton() {
        var clicked: [Subject] = []
        panel.notchView.onClick = { clicked.append($0) }
        let buttons = panel.notchView.subviews.compactMap { $0 as? NSButton }
        buttons.forEach(press)
        #expect(clicked == Subject.allCases)
        for (i, a) in buttons.enumerated() { for b in buttons[(i + 1)...] { #expect(!a.frame.intersects(b.frame)) } }
    }

    @Test(arguments: [("c071f18c", true), ("my_job-2", true), ("", false), ("-rf", false), ("a b", false), ("a;ls", false), ("é", false), ("a\n", false)])
    func onlyPlainNamesReachACommandLine(name: String, expected: Bool) { #expect(Destination.isPlainName(name) == expected) }
}
