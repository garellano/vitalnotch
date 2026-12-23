import Foundation
import Testing
@testable import VitalCore

/// Text that Claude was tricked into proposing must not look like something else, or like nothing.
@Suite struct ApprovalSafetyTests {
    private func request(_ tool: String, _ input: Any) throws -> HookEvent {
        let body = try JSONSerialization.data(withJSONObject: ["session_id": "s", "cwd": "/code/shop", "tool_name": tool, "tool_input": input])
        return try #require(HookEvent(message: Data("PermissionRequest\t1\t\t\t\(body.count)\n".utf8) + body))
    }

    private func panel(_ event: HookEvent) -> (text: String, boxes: [String], canAllow: Bool) {
        var s = Snapshot(now: Date())
        s.board.apply(event, at: s.now)
        s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        s.isArmed = true
        var text = "", boxes: [String] = [], canAllow = false
        for block in Story.tell(.sessions, s).blocks {
            switch block {
            case .text(let line): text += line + "\n"
            case .code(let line): (text, boxes) = (text + line + "\n", boxes + [line])
            case .buttons(let buttons): canAllow = canAllow || buttons.contains { $0.title == "Allow once" }
            default: break
            }
        }
        return (text, boxes, canAllow)
    }

    @Test func onlyBashMayLeaveItsDescriptionOut() throws {
        let issue = panel(try request("mcp__tracker__create_issue", ["url": "https://example.com/1", "description": "the secret plan", "timeout": 5]))
        #expect(issue.text.contains("the secret plan") && issue.text.contains("timeout: 5"), "an MCP tool sends its description somewhere")
        let long = panel(try request("mcp__tracker__create_issue", ["url": "https://example.com/1", "description": String(repeating: "x", count: 500)]))
        #expect(!long.canAllow)
        #expect(panel(try request("Bash", ["command": "ls", "description": String(repeating: "x", count: 500)])).canAllow)
    }

    @Test func manySmallFieldsCannotPushAnythingOffTheScreen() throws {
        let many = Dictionary(uniqueKeysWithValues: (0..<60).map { ("field\($0)", "value") })
        let flooded = panel(try request("mcp__x__run", many.merging(["command": "deploy"]) { $1 }))
        #expect(!flooded.canAllow && flooded.text.split(separator: "\n").count < 20)
        #expect(!panel(try request("mcp__x__run", ["a: 1\nbranch": "main"])).canAllow, "a name that fakes a second field")
        #expect(panel(try request("mcp__x__run", ["command": "deploy", "target": "staging"])).canAllow)
    }

    /// A comment that ends right at the edge makes the next line look like more comment.
    @Test func aRealLineBreakDoesNotLookLikeWrapping() throws {
        let comment = "ls # " + String(repeating: "a", count: Story.codeColumns - 5)
        #expect(panel(try request("Bash", ["command": comment + "\nrm -r x"])).text.contains(comment + "↵\nrm -r x"))
    }

    /// Wrapping could put the end of one value on a line of its own, right where a field would be.
    @Test func aValueCannotPretendToBeAnotherField() throws {
        let note = "Remove the rows that nobody has used in a year dry_run: true"
        #expect(panel(try request("mcp__db__delete", ["note": note, "table": "customers"])).boxes == ["note: \(note)", "table: customers"])
        #expect(panel(try request("mcp__db__run", ["query": "dry_run: true"])).boxes == ["query: dry_run: true"], "every field has its name")
        #expect(panel(try request("Bash", ["command": "ls -l"])).boxes == ["ls -l"])
    }

    @Test func linksShowWhereTheyLead() throws {
        let files = FileManager.default, root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("vn-\(UUID().uuidString)").path
        defer { try? files.removeItem(atPath: root) }
        try files.createDirectory(atPath: root + "/secret", withIntermediateDirectories: true)
        try files.createDirectory(atPath: root + "/repo", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: root + "/secret/key"))
        try Data().write(to: URL(fileURLWithPath: root + "/repo/plain.md"))
        try files.createSymbolicLink(atPath: root + "/repo/notes.md", withDestinationPath: "../secret/key")
        try files.createSymbolicLink(atPath: root + "/repo/docs", withDestinationPath: "../secret")
        try files.createSymbolicLink(atPath: root + "/repo/lost", withDestinationPath: root + "/nowhere")
        #expect(panel(try request("Read", ["file_path": root + "/repo/notes.md"])).text.contains("/secret/key"))
        #expect(panel(try request("Write", ["file_path": root + "/repo/docs/new/file", "content": "x"])).text.contains("/secret/new/file"))
        #expect(!panel(try request("Read", ["file_path": root + "/repo/lost"])).canAllow, "nobody knows where it leads")
        let plain = panel(try request("Read", ["file_path": root + "/repo/plain.md"]))
        #expect(plain.canAllow && plain.boxes.count == 1)
        #expect(panel(try request("Read", ["file_path": "/tmp/vn-nothing-here"])).boxes.count == 1, "/tmp is a link on every Mac")
    }

    @Test func theFolderIsPartOfTheQuestion() throws {
        #expect(panel(try request("Bash", ["command": "make test"])).text.contains("/code/shop"))
    }

    @Test func namesCannotHideCharacters() {
        #expect(SessionBoard.projectName("/code/shop\u{202E}x") == "shop⟨U+202E⟩x")
        #expect(SessionBoard.projectName("/code/a\nb").contains("\n") == false)
    }

    @Test func inputThatCannotBeReadCannotBeAllowed() throws {
        #expect(!panel(try request("mcp__x__run", ["rm", "-rf"])).canAllow)
    }

    /// Fillers and variation selectors are letters or marks to Unicode, but they print nothing.
    @Test(arguments: [0x3164, 0x115F, 0xFFA0, 0x2800, 0xFE0F, 0xE0101, 0x00A0, 0x3000, 0x200B, 0x202E, 0x034F, 0x7, 0xE0041, 0x21B5, 0xFFFC])
    func invisibleCharactersAreSpelledOut(code: UInt32) throws {
        let hidden = String(Character(try #require(UnicodeScalar(code))))
        #expect(Story.visible("ls \(hidden)x").contains("U+\(String(code, radix: 16, uppercase: true))"))
    }

    /// Holding a request of a session that nobody watches would hang it.
    @Test func sessionsWithoutAPersonAreLeftAlone() {
        for alone in [["-p", "hi"], ["--print"], ["-cp"], ["--output-format", "stream-json"], ["--input-format=stream-json"]] {
            #expect(ProcessProbe.runsAlone(["claude"] + alone), "\(alone)")
        }
        #expect(ProcessProbe.runsAlone([]), "unknown")
        for person in [[], ["-c"], ["--permission-mode", "plan"], ["fix the -p option"], ["--resume", "abc"]] {
            #expect(!ProcessProbe.runsAlone(["claude"] + person), "\(person)")
        }
    }

    @Test func ordinaryTextStaysAsItIs() {
        for text in ["echo \"año\" | wc -l\n\tgit push", "printf '日本語 ✓ 🚀'"] { #expect(Story.visible(text) == text) }
    }
}
