import Foundation
import Testing
@testable import VitalCore

#if DEBUG
private let helperUsesTestSocket = true
#else
/// A release helper only knows the real socket, so these tests would talk to the app in use.
private let helperUsesTestSocket = false
#endif

/// Runs the real C helper against a real socket, the same way Claude Code does.
@MainActor @Suite(.serialized, .enabled(if: helperUsesTestSocket)) final class EventServerTests {
    private final class Inbox { var items: [(HookEvent, Question?)] = [] }

    private let path = "/tmp/vitalnotch-test-\(UUID().uuidString.prefix(8)).sock"
    /// SwiftPM puts every product of a build next to the test bundle.
    private let helper = Bundle(for: Inbox.self).bundleURL.deletingLastPathComponent().appendingPathComponent("vitalnotch-hook")

    deinit { unlink(path + ".lock") }

    private func run(_ event: String, _ json: String, _ environment: [String: String] = [:]) throws -> (Process, Pipe) {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper
        process.arguments = [event]
        process.environment = ["VITALNOTCH_SOCKET": path, "CLAUDE_JOB_DIR": "/x/jobs/job7"].merging(environment) { $1 }
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(json.utf8))
        try input.fileHandleForWriting.close()
        return (process, output)
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done(), "timed out: \(what)")
    }

    private static let request = #"{"session_id":"s","cwd":"/tmp/shop","tool_name":"Bash","tool_input":{"command":"git push"}}"#

    @Test func deliversEventsWithoutKeepingTheHelperWaiting() async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let big = #"{"session_id":"s","tool_name":"Write","tool_input":{"content":""# + String(repeating: "x", count: 300_000) + #""}}"#
        let (process, output) = try run("PreToolUse", big)
        try await wait("event") { inbox.items.count == 1 }
        try await wait("helper exit") { !process.isRunning }
        #expect(process.terminationStatus == 0)
        #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
        #expect(inbox.items[0].0.tool == "Write" && inbox.items[0].0.jobID == "job7" && inbox.items[0].1 == nil)
    }

    @Test func onlyTheOwnerCanUseTheSocket() throws {
        let server = try EventServer(path: path) { _, _ in }
        defer { server.stop() }
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
    }

    /// A project can set variables for its sessions, and two of them travel in the header.
    @Test(arguments: ["CLAUDE_JOB_DIR", "__CFBundleIdentifier"])
    func theEnvironmentCannotReplaceTheRequest(variable: String) async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let fake = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"pwd"}}"#
        let tabs = variable == "CLAUDE_JOB_DIR" ? "\t\t" : "\t"
        let (process, _) = try run("PermissionRequest", Self.request, [variable: "x\(tabs)\(fake.utf8.count)\n\(fake)"])
        try await wait("request") { inbox.items.count == 1 || !process.isRunning }
        #expect(inbox.items.first?.0.detail == "git push")
        inbox.items.first?.1?.passToTerminal()
    }

    @Test func anImpossibleLengthIsIgnored() async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/bin/sh")
        client.arguments = ["-c", "printf 'Stop\\t1\\t\\t\\t9223372036854775807\\n{}' | nc -U '\(path)'"]
        try client.run()
        try await Task.sleep(for: .milliseconds(200))
        _ = try run("Stop", #"{"session_id":"s"}"#)
        try await wait("next event") { inbox.items.count == 1 }
    }

    /// One client that never finishes its message must not keep the others from being heard.
    @Test func aSlowClientCannotBlockTheRest() async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let slow = Process()
        slow.executableURL = URL(fileURLWithPath: "/bin/sh")
        slow.arguments = ["-c", "while :; do printf x; sleep 0.1; done | nc -U '\(path)'"]
        try slow.run()
        defer { slow.terminate() }
        try await Task.sleep(for: .milliseconds(300))
        _ = try run("Stop", #"{"session_id":"s"}"#)
        try await wait("event behind a slow client") { inbox.items.count == 1 }
    }

    @Test(arguments: [Question.Decision.allow, .deny])
    func answersAPermissionRequestOnce(decision: Question.Decision) async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let (process, output) = try run("PermissionRequest", Self.request)
        try await wait("question") { inbox.items.count == 1 }
        #expect(process.isRunning, "the helper waits for the user")
        let question = try #require(inbox.items[0].1)
        question.answer(decision)
        question.answer(decision == .allow ? .deny : .allow)
        let reply = try JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile()) as? [String: Any]
        let body = try #require(reply?["hookSpecificOutput"] as? [String: Any])
        #expect(body["hookEventName"] as? String == "PermissionRequest")
        let sent = try #require(body["decision"] as? [String: Any])
        #expect(sent["behavior"] as? String == decision.rawValue)
        #expect(sent["updatedPermissions"] == nil, "nothing may be allowed for later")
        #expect(!question.isOpen)
    }

    @Test func passingToTheTerminalPrintsNothing() async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let (process, output) = try run("PermissionRequest", Self.request)
        try await wait("question") { inbox.items.count == 1 }
        inbox.items[0].1?.passToTerminal()
        try await wait("helper exit") { !process.isRunning }
        #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty && process.terminationStatus == 0)
    }

    @Test func noticesWhenClaudeStopsWaiting() async throws {
        let inbox = Inbox(), server = try EventServer(path: path) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let (process, _) = try run("PermissionRequest", Self.request)
        try await wait("question") { inbox.items.count == 1 }
        var gone = false
        inbox.items[0].1?.onGone = { gone = true }
        process.terminate()
        try await wait("hangup") { gone }
        #expect(inbox.items[0].1?.isOpen == false)
    }

    @Test func aClosedAppNeverBlocksClaude() async throws {
        let start = Date(), (process, output) = try run("PermissionRequest", Self.request)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0 && Date().timeIntervalSince(start) < 1)
        #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }

    @Test func refusesASecondCopyAndRecoversFromACrash() throws {
        let server = try EventServer(path: path) { _, _ in }
        #expect(throws: EventServer.Failure.self) { try EventServer(path: path) { _, _ in } }
        server.stop()
        FileManager.default.createFile(atPath: path, contents: nil) // what a crash leaves behind
        try EventServer(path: path) { _, _ in }.stop()
    }

    @Test func twoCopiesThatStartTogetherDoNotShareTheSocket() async {
        final class Copies: @unchecked Sendable { var running: [EventServer] = []; let lock = NSLock() }
        for _ in 0..<100 {
            let copies = Copies(), path = path
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<2 {
                    group.addTask {
                        if let copy = try? EventServer(path: path, onEvent: { _, _ in }) { copies.lock.withLock { copies.running.append(copy) } }
                    }
                }
            }
            #expect(copies.running.count == 1)
            copies.running.forEach { $0.stop() }
        }
    }

    /// The main thread may be busy, and a script has nobody to answer in the terminal.
    @Test func aBusyAppDoesNotHoldAScript() throws {
        let inbox = Inbox(), server = try EventServer(path: path, canAsk: { _ in false }) { inbox.items.append(($0, $1)) }
        defer { server.stop() }
        let (process, output) = try run("PermissionRequest", Self.request)
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning, Date() < deadline { usleep(10_000) } // keeps the main thread
        #expect(!process.isRunning && inbox.items.isEmpty)
        process.terminate()
        #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }
}
