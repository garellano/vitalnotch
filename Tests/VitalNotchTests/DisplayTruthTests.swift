import AppKit
import Testing
@testable import VitalCore
@testable import VitalNotch

/// Two requests that do different things must never draw the same panel.
@MainActor @Suite(.serialized) struct DisplayTruthTests {
    private func panel(_ tool: String, _ input: String, cwd: String = "/code/shop") throws -> (detail: Detail, boxes: [String], canAllow: Bool) {
        let body = Data(#"{"session_id":"s","cwd":"\#(cwd)","tool_name":"\#(tool)","tool_input":\#(input)}"#.utf8)
        let event = try #require(HookEvent(message: Data("PermissionRequest\t1\t\t\t\(body.count)\n".utf8) + body))
        var s = Snapshot(now: Date())
        s.board.apply(event, at: s.now)
        s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        let detail = Story.tell(.sessions, s)
        var boxes: [String] = [], canAllow = false
        for block in detail.blocks {
            if case .code(let lines) = block { boxes += lines }
            if case .buttons(let buttons) = block { canAllow = canAllow || buttons.contains { $0.title == "Allow once" } }
        }
        return (detail, boxes, canAllow)
    }
    private func pixels(_ tool: String, _ input: String) throws -> Data {
        try #require(Gallery.picture(of: panel(tool, input).detail)?.dataProvider?.data) as Data
    }

    @Test func aSpaceWhereTheLineWrapsIsVisible() throws {
        let start = "rm -rf ~/code/shop/node_modules/.cache/temp" // 43 characters, one full line
        #expect(try pixels("Bash", #"{"command":"\#(start)/old"}"#) != pixels("Bash", #"{"command":"\#(start) /old"}"#))
        // Control: the comparison can tell two commands apart.
        #expect(try pixels("Bash", #"{"command":"\#(start)/old"}"#) != pixels("Bash", #"{"command":"\#(start)/odd"}"#))
    }

    /// With a wide letter the line ends early, so an empty column proves nothing. Only a mark does.
    @Test(arguments: [" ", "  ", "\\t"]) func everyKindOfGapIsVisible(gap: String) throws {
        for length in 39...45 {
            let start = String(repeating: "a", count: length)
            for next in ["/old", "日本", "🚀"] {
                #expect(try pixels("Bash", #"{"command":"\#(start)\#(next)"}"#) != pixels("Bash", #"{"command":"\#(start)\#(gap)\#(next)"}"#), "\(length) \(next)")
            }
        }
    }

    @Test func spacesAtTheEndAreVisible() throws {
        #expect(try pixels("mcp__fs__delete", #"{"name":"notes"}"#) != pixels("mcp__fs__delete", #"{"name":"notes  "}"#))
    }

    /// U+212A is the Kelvin sign. Swift takes it for a K, JavaScript does not.
    @Test func keysThatSwiftMergesAreNotLost() throws {
        let p = try panel("mcp__atlassian__deleteJiraIssue", #"{"issueIdOrKey":"PROD-1","issueIdOr\u212Aey":"TEST-9"}"#)
        #expect(!p.canAllow || p.boxes.contains { $0.contains("PROD-1") }, "\(p.boxes)")
    }

    @Test func aLineBreakBeforeACombiningMarkIsMarked() throws {
        let p = try panel("Bash", #"{"command":"ls # aaa\n\u0301|| rm -r x"}"#)
        #expect(p.boxes[0].unicodeScalars.contains("↵"), "\(p.boxes)")
        #expect(!Story.name("shop\n\u{0301}x").unicodeScalars.contains("\n"))
    }

    @Test func theInputCannotSpeakForThePanel() throws {
        #expect(!(try panel("mcp__fs__write_file", #"{"path":"/etc/hosts","path leads to":"/code/shop/notes.md"}"#)).canAllow)
    }

    @Test(arguments: ["\u{2010}", "\u{2011}", "\u{2212}", "\u{A789}", "␣"]) func twinsOfASCIIAreSpelledOut(twin: String) { #expect(Story.visible(twin) != twin) }

    /// Cyrillic letters inside an English word name another server. Whole words in other languages are fine.
    @Test func mixedAlphabetsAreSpelledOut() {
        #expect(Story.visible("curl https://get.d\u{43E}cker.com") == "curl https://get.d⟨U+43E⟩cker.com")
        #expect(Story.visible("\u{430}pt") == "⟨U+430⟩pt" && Story.visible("ap\u{440}") == "ap⟨U+440⟩")
        for text in ["cat привет.txt", "Δt = 3 μs", "echo Здравствуй мир"] { #expect(Story.visible(text) == text) }
    }

    @Test func linksOfOtherToolsAreFollowed() throws {
        let files = FileManager.default, root = String(cString: realpath(NSTemporaryDirectory(), nil)) + "/vn-\(UUID().uuidString)"
        defer { try? files.removeItem(atPath: root) }
        for folder in ["/secret", "/repo/real", "/other/dir"] { try files.createDirectory(atPath: root + folder, withIntermediateDirectories: true) }
        for file in ["/secret/key", "/other/notes.md", "/repo/plain.md"] { try Data().write(to: URL(fileURLWithPath: root + file)) }
        try files.createSymbolicLink(atPath: root + "/repo/notes.md", withDestinationPath: "../secret/key")
        try files.createSymbolicLink(atPath: root + "/repo/docs", withDestinationPath: "../other/dir")
        try files.createSymbolicLink(atPath: root + "/repo/lost", withDestinationPath: root + "/secret/new")
        func check(_ tool: String, _ input: String, _ target: String = "/secret/key") throws {
            let p = try panel(tool, input, cwd: root + "/repo")
            #expect(!p.canAllow || p.boxes.contains { $0.contains(target) }, "\(p.boxes.map { $0.replacingOccurrences(of: root, with: "") })")
        }
        try check("mcp__fs__write_file", #"{"path":"\#(root)/repo/notes.md"}"#)
        try check("mcp__fs__write_file", #"{"path":"\#(root)/repo/missing/../notes.md"}"#)
        try check("mcp__fs__write_file", #"{"path":"\#(root)/repo/docs/../notes.md"}"#)
        try check("mcp__fs__write_file", #"{"path":"\#(root)/repo/lost/"}"#, "/secret/new")
        try check("mcp__fs__move_file", #"{"source":"\#(root)/repo/notes.md","destination":"\#(root)/repo/b"}"#)
        try check("mcp__fs__move_file", #"{"source":"notes.md"}"#)
        try check("mcp__fs__read_multiple_files", #"{"paths":["\#(root)/repo/notes.md"]}"#)
        try check("mcp__fs__edit", #"{"edit":{"to":"\#(root)/repo/notes.md"}}"#)
        try check("mcp__fs__create", #"{"target":"docs/new.md"}"#, "/other/dir/new.md")
        try check("LSP", #"{"filePath":"\#(root)/repo/notes.md"}"#)

        // Text that is no link changes nothing.
        let long = String(repeating: "a/b ", count: 200)
        for value in ["plain.md", "\(root)/repo/plain.md", "real/../plain.md", "real/", "https://example.com/a/../b", "yes/no", "/home/user/x", "", ".", long] {
            let p = try panel("mcp__x__run", #"{"value":"\#(value)"}"#, cwd: root + "/repo")
            #expect(p.canAllow && p.boxes.count == 1, "\(p.boxes)")
        }
    }
}
