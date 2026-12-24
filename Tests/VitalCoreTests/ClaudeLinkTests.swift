import Foundation
import Testing
@testable import VitalCore

/// Works in a throwaway home folder. It never touches the real settings of Claude Code.
final class ClaudeLinkTests {
    private let home: URL, bundled: URL, claude: URL
    private let files = FileManager.default
    private static let plain = "#!/bin/bash\ninput=$(cat)\necho \"Opus ⚡ | main\"\n"
    private static let settings = """
        {
          "permissions": {
            "deny": [
              "Read(.env)"
            ]
          },
          "zoom": 1.50,
          "name": "caf\\u00e9 \\/ bar",
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ]
          },
          "statusLine": {
            "type": "command",
            "command": "~/.claude/statusline.sh"
          }
        }

        """

    init() throws {
        // The real path, because /var is a link and the tests compare paths.
        let folder = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("vitalnotch-link-\(UUID().uuidString)")
        (home, bundled, claude) = (folder.appendingPathComponent("home"), folder.appendingPathComponent("vitalnotch-hook"), folder.appendingPathComponent("claude"))
        try files.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0\n".write(to: bundled, atomically: true, encoding: .utf8)
        try say("2.1.335")
        try write(Self.settings, ".claude/settings.json")
        try write(Self.plain, ".claude/statusline.sh")
    }

    deinit { try? files.removeItem(at: home.deletingLastPathComponent()) }

    private func say(_ version: String) throws {
        try "#!/bin/sh\necho '\(version) (Claude Code)'\n".write(to: claude, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    }

    private func link(_ profile: String = ".claude") -> ClaudeLink {
        ClaudeLink(home: home, folder: home.appendingPathComponent(profile), bundled: bundled, claude: claude)
    }

    private func write(_ text: String, _ path: String) throws { try text.write(to: home.appendingPathComponent(path), atomically: true, encoding: .utf8) }
    private func read(_ path: String) throws -> String { try String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }
    private var backups: [String] { ((try? files.contentsOfDirectory(atPath: home.path + "/.claude")) ?? []).filter { $0.hasSuffix(".bak") } }
    private var leftovers: [String] { ((try? files.contentsOfDirectory(atPath: home.path + "/.claude")) ?? []).filter { $0.hasSuffix(".vitalnotch-new") } }

    private func problem(_ work: () throws -> Void) -> String {
        do { try work() } catch { return error.localizedDescription }
        return "no problem"
    }

    @Test func connectsEveryEventAndKeepsTheRest() throws {
        #expect(!link().isConnected && !link().hasHelper)
        let report = try link().connect()
        #expect(report.hasUsage && link().isConnected && files.isExecutableFile(atPath: link().helper.path))
        let after = try read(".claude/settings.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(after.utf8)) as? [String: Any])
        let hooks = try #require(object["hooks"] as? [String: [[String: Any]]])
        #expect(hooks.count == 10 && hooks["Stop"]?.count == 2 && hooks["Notification"]?.first?["matcher"] != nil)
        #expect(after.contains(#""name": "caf\u00e9 \/ bar""#) && after.contains(#""zoom": 1.50"#), "texts and numbers keep their spelling")
        #expect(after.contains(#""command": "say done""#) && after.contains(#""Read(.env)""#))
        let order = ["\"permissions\"", "\"zoom\"", "\"name\"", "\"hooks\"", "\"statusLine\""].compactMap { after.range(of: $0)?.lowerBound }
        #expect(order.count == 5 && order == order.sorted(), "and the keys keep their order")
        #expect(backups.count == 2 && leftovers.isEmpty)
    }

    @Test func onlyThePermissionRequestWaits() throws {
        _ = try link().connect()
        let settings = try #require(JSON(Data(try read(".claude/settings.json").utf8)))
        for event in ClaudeLink.events {
            guard case .array(let groups)? = settings["hooks"]?[event], case .array(let hooks)? = groups.last?["hooks"], let hook = hooks.first else {
                Issue.record("\(event) is missing")
                continue
            }
            #expect(hook["args"] == .array([.text(event)]) && hook["command"]?.text == link().helper.path)
            #expect(hook["async"] == (event == "PermissionRequest" ? nil : .scalar("true")))
            #expect(hook["timeout"] == .scalar(event == "PermissionRequest" ? "3600" : "5"))
        }
    }

    @Test func disconnectingRestoresEveryByte() throws {
        _ = try link().connect()
        #expect(try read(".claude/statusline.sh").contains("StatusLine"))
        _ = try link().disconnect()
        #expect(try read(".claude/settings.json") == Self.settings)
        #expect(try read(".claude/statusline.sh") == Self.plain)
        #expect(!link().hasHelper && !link().isConnected)
    }

    @Test func connectingAgainChangesNothing() throws {
        _ = try link().connect()
        let before = try read(".claude/settings.json"), copies = backups.count
        #expect(try link().connect().lines.allSatisfy { $0.hasPrefix("unchanged") })
        #expect(try read(".claude/settings.json") == before && backups.count == copies)
    }

    @Test func theTapReachesTheHelperAndTheOutputStays() throws {
        let log = home.appendingPathComponent("log")
        try "#!/bin/sh\n{ echo \"$1\"; cat; } > '\(log.path)'\n".write(to: bundled, atomically: true, encoding: .utf8)
        _ = try link().connect()
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [home.path + "/.claude/statusline.sh"]
        (process.standardInput, process.standardOutput) = (input, output)
        try process.run()
        input.fileHandleForWriting.write(Data(#"{"week":41}"#.utf8))
        try input.fileHandleForWriting.close()
        let shown = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(shown == "Opus ⚡ | main\n")
        for _ in 0..<100 where (try? String(contentsOf: log, encoding: .utf8))?.contains("41") != true { usleep(20_000) }
        #expect(try String(contentsOf: log, encoding: .utf8) == "StatusLine\n{\"week\":41}")
    }

    @Test(arguments: ["bash ~/.claude/statusline.sh", "bash \\\"$HOME/.claude/statusline.sh\\\"", "/bin/sh ~/.claude/statusline.sh"])
    func findsAScriptBehindAShell(command: String) throws {
        try write(#"{"statusLine":{"type":"command","command":"\#(command)"}}"#, ".claude/settings.json")
        #expect(try link().connect().hasUsage)
        #expect(try read(".claude/statusline.sh").contains("StatusLine"))
    }

    @Test(arguments: ["npx some-status-line", "~/.claude/missing.sh", "jq -r .model"])
    func leavesOtherStatusLinesAlone(command: String) throws {
        try write(#"{"statusLine":{"type":"command","command":"\#(command)"}}"#, ".claude/settings.json")
        #expect(try !link().connect().hasUsage)
        #expect(link().isConnected && backups.count == 1)
    }

    @Test func leavesAScriptWithBinaryDataAlone() throws {
        let script = "#!/bin/bash\ninput=$(cat)\nsep=\"\0\"\necho \"Opus | main\"\n"
        try write(script, ".claude/statusline.sh")
        #expect(try !link().connect().hasUsage)
        #expect(try read(".claude/statusline.sh") == script)
    }

    @Test func aScriptThatWouldBreakStopsEverything() throws {
        try write("#!/bin/bash\ninput=$(cat)\nif true; then\n", ".claude/statusline.sh")
        #expect(problem { _ = try link().connect() }.contains("statusline.sh would stop working"))
        #expect(try read(".claude/settings.json") == Self.settings && !link().hasHelper && backups.isEmpty)
    }

    @Test func anOldClaudeCodeIsRefused() throws {
        try say("2.1.99")
        #expect(problem { _ = try link().connect() } == "Claude Code 2.1.99 is too old. Update it to 2.1.335 or later and try again.")
        #expect(try read(".claude/settings.json") == Self.settings && !link().hasHelper)
        try say("2.2.0")
        #expect(problem { _ = try link().connect() } == "no problem")
    }

    @Test func anotherProfileKeepsItsHelper() throws {
        try files.createDirectory(at: home.appendingPathComponent(".claude-work"), withIntermediateDirectories: true)
        try write("{}", ".claude-work/settings.json")
        _ = try link().connect()
        #expect(try !link(".claude-work").connect().hasUsage)
        #expect(try link(".claude-work").disconnect().lines.last?.hasPrefix("kept") == true)
        #expect(link().isConnected && !link(".claude-work").isConnected)
        #expect(try read(".claude-work/settings.json") == "{}\n")
        _ = try link().disconnect()
        #expect(!link().hasHelper)
    }

    @Test func worksWithoutAnySettingsYet() throws {
        try files.removeItem(at: link().settingsFile)
        #expect(try link().disconnect().lines.allSatisfy { $0.hasPrefix("unchanged") })
        #expect(!files.fileExists(atPath: link().settingsFile.path), "there was nothing to undo")
        _ = try link().connect()
        #expect(link().isConnected && backups.isEmpty)
        #expect(try files.attributesOfItem(atPath: link().settingsFile.path)[.posixPermissions] as? Int == 0o600)
        try files.removeItem(at: home.appendingPathComponent(".claude"))
        #expect(problem { _ = try link().connect() }.hasPrefix("Claude Code was not found"))
    }

    @Test(arguments: ["{ // a note\n}", "[]", "{\"a\": 1,}", "", "{\"hooks\": []}", "{\"hooks\": {\"Stop\": {}}}"])
    func refusesSettingsItDoesNotUnderstand(text: String) throws {
        try write(text, ".claude/settings.json")
        #expect(problem { _ = try link().connect() } != "no problem")
        #expect(try read(".claude/settings.json") == text && backups.isEmpty && !link().hasHelper)
    }

    @Test func aLinkedFileKeepsItsLinkAndItsPermissions() throws {
        let real = home.appendingPathComponent("dotfiles.json")
        try files.moveItem(at: link().settingsFile, to: real)
        try files.createSymbolicLink(at: link().settingsFile, withDestinationURL: real)
        try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        #expect(setxattr(real.path, "com.example.note", "hi", 2, 0, 0) == 0)
        _ = try link().connect()
        #expect(try files.destinationOfSymbolicLink(atPath: link().settingsFile.path) == real.path)
        #expect(try files.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o640)
        #expect(getxattr(real.path, "com.example.note", nil, 0, 0, 0) == 2)
        #expect(link().isConnected)
    }

    @Test func aHelperFromAnOldVersionIsReplaced() throws {
        link().refreshHelper()
        #expect(!link().hasHelper, "nobody asked to connect")
        _ = try link().connect()
        // Like an app that was downloaded: macOS would stop a helper that carries this mark.
        #expect(setxattr(bundled.path, "com.apple.quarantine", "0083;0;Safari;", 14, 0, 0) == 0)
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: bundled)
        #expect(try link().status().contains("from another version"))
        link().refreshHelper()
        #expect(files.contentsEqual(atPath: bundled.path, andPath: link().helper.path) && link().hasHelper)
        #expect(getxattr(link().helper.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
    }

    @Test func thePreviewChangesNothing() throws {
        let preview = try link().preview()
        #expect(preview.contains("+") && preview.contains("PermissionRequest") && preview.contains("StatusLine"))
        #expect(!preview.split(separator: "\n").contains { $0.hasPrefix("-") && !$0.hasPrefix("---") && !$0.contains("}") }, "it only adds")
        #expect(try read(".claude/settings.json") == Self.settings && !link().hasHelper && backups.isEmpty)
    }

    @Test func theStatusTellsWhatIsMissing() throws {
        #expect(try link().status() == "hooks: 0 of 10\nweekly usage: not connected\nhelper: missing")
        _ = try link().connect()
        #expect(try link().status() == "hooks: 10 of 10\nweekly usage: connected\nhelper: \(link().helper.path)")
    }
}

@Test(arguments: ["{}", "[]", "{\n  \"a\": [\n    1e5,\n    -0.10,\n    null\n  ],\n  \"b\\\"\\\\\": {\n    \"c\": \"\\ud83d\\ude00 {,]\"\n  }\n}", "\"text\"", "12"])
func jsonIsWrittenAsItWasRead(text: String) { #expect(JSON(Data(text.utf8))?.written() == text) }

@Test(arguments: ["", "{", "{\"a\"}", "{\"a\":}", "[1 2]", "{} {}", "\"open", "{\"a\": 1 // no\n}", "nope"])
func brokenJSONIsRefused(text: String) { #expect(JSON(Data(text.utf8)) == nil) }
