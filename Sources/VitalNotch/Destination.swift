import AppKit
import os
import VitalCore

/// Where the buttons of a panel lead.
@MainActor enum Destination {
    private static let log = Logger(subsystem: "com.garellano.vitalnotch", category: "go")
    private static let ghostty = "com.mitchellh.ghostty", terminal = "com.apple.Terminal"

    static func usagePage() {
        URL(string: "https://claude.ai/new#settings/usage").map { _ = NSWorkspace.shared.open($0) }
    }

    static func activityMonitor() { open("com.apple.ActivityMonitor") }

    /// A session in a terminal gets its own tab. A background session has none, so it opens in a new one.
    static func session(_ session: SessionBoard.Session) {
        if let job = session.jobID, isPlainName(job) {
            if isInstalled(ghostty) {
                script(attachInGhostty, job) { open(ghostty) }
            } else {
                script(attachInTerminal, job) { open(terminal) }
            }
            return
        }
        // The name comes from the environment of the session. A terminal in use is always running,
        // so anything else is not where this session lives and must not be started.
        let host = session.hostBundleID ?? terminal
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: host).isEmpty else { return }
        guard host == ghostty, let tty = ProcessProbe.terminal(of: session.pid) else { return open(host) }
        script(focusInGhostty, tty) { open(host) }
    }

    /// The job id becomes part of a command line, so nothing but a plain name may pass.
    static func isPlainName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 64 && text.first != "-" && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_"
        }
    }

    private static func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    private static func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Runs outside the app, because macOS may stop the script to ask the user for permission.
    private static func script(_ source: String, _ argument: String, otherwise: @escaping @MainActor () -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source, argument]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    log.debug("script ended with \(status)")
                    if status != 0 { otherwise() }
                }
            }
        }
        do { try process.run() } catch { otherwise() }
    }

    static let focusInGhostty = """
        on run argv
            tell application id "com.mitchellh.ghostty"
                focus (first terminal whose tty ends with (item 1 of argv))
                activate
            end tell
        end run
        """

    static let attachInGhostty = """
        on run argv
            tell application id "com.mitchellh.ghostty"
                activate
                set setup to new surface configuration from {initial input:"claude attach " & (item 1 of argv) & linefeed}
                if (count of windows) is 0 then
                    new window with configuration setup
                else
                    new tab in front window with configuration setup
                end if
            end tell
        end run
        """

    static let attachInTerminal = """
        on run argv
            tell application id "com.apple.Terminal"
                activate
                do script "claude attach " & (item 1 of argv)
            end tell
        end run
        """
}
