import AppKit
import Testing
@testable import VitalCore
@testable import VitalNotch

/// From the button on screen to the settings of Claude Code, in a throwaway home folder.
@MainActor @Suite(.serialized, .enabled(if: !NSScreen.screens.isEmpty)) final class ConnectionTests {
    private let home: URL, link: ClaudeLink, controller: AppController, panel: NotchPanel

    init() throws {
        _ = NSApplication.shared
        home = FileManager.default.temporaryDirectory.appendingPathComponent("vitalnotch-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let helper = home.appendingPathComponent("bundled")
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        link = ClaudeLink(home: home, bundled: helper, claude: nil)
        controller = AppController(link: link)
        controller.connectDetail()
        panel = NotchPanel(screen: NSScreen.screens[0])
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    private var title: String? { controller.detail.window?.detailView.detail?.title }

    private func open(_ subject: Subject) {
        controller.detail.show(subject, on: panel)
        controller.detail.window?.alphaValue = 0
    }

    private func press(_ title: String) throws {
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.attributedTitle.string == title { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        let button = try #require(controller.detail.window.flatMap { find($0.detailView) }, "no button \(title)")
        button.sendAction(button.action, to: button.target)
    }

    private func wait(for wanted: String) async throws {
        for _ in 0..<100 where title != wanted { try await Task.sleep(for: .milliseconds(20)) }
        #expect(title == wanted)
    }

    @Test func aClickConnectsAndTheMenuDisconnects() async throws {
        open(.sessions)
        #expect(title == "Not connected to Claude Code" && !link.isConnected)
        try press("Connect")
        #expect(title == "Connecting to Claude Code", "and nobody can press it twice")
        try await wait(for: "Connected to Claude Code")
        #expect(link.isConnected)
        controller.detail.close()
        open(.sessions)
        #expect(title == "No Claude sessions", "the news is over")
        controller.disconnect()
        try await wait(for: "Not connected to Claude Code")
        #expect(!link.isConnected && !link.hasHelper)
        controller.detail.close()
    }

    @Test func aProblemIsExplainedAndCanBeRetried() async throws {
        let settings = home.appendingPathComponent(".claude/settings.json")
        try Data("{ broken".utf8).write(to: settings)
        open(.usage)
        try press("Connect")
        try await wait(for: "Could not connect")
        #expect(try String(contentsOf: settings, encoding: .utf8) == "{ broken")
        try Data("{}".utf8).write(to: settings)
        try press("Try again")
        try await wait(for: "Connected to Claude Code")
        controller.detail.close()
        try Data("{ broken".utf8).write(to: settings)
        open(.sessions)
        controller.disconnect()
        try await wait(for: "Could not disconnect")
        #expect(link.hasHelper, "the hooks may still need it")
        controller.detail.close()
    }

    @Test func theMenuOffersWhatMakesSense() throws {
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1))
        var wanted: [Bool] = []
        panel.notchView.onConnect = { wanted.append($0) }
        for (isConnected, title) in [(false, "Connect Claude Code"), (true, "Disconnect Claude Code")] {
            panel.notchView.isConnected = { isConnected }
            let menu = try #require(panel.notchView.menu(for: click)), item = try #require(menu.items.first)
            #expect(item.title == title && menu.items.last?.title == "Quit VitalNotch")
            NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        }
        #expect(wanted == [true, false])
    }
}
