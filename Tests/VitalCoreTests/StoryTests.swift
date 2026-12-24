import Foundation
import Testing
@testable import VitalCore

private let now = Date(timeIntervalSince1970: 1_798_000_000)
private let gb: UInt64 = 1 << 30

private func event(_ name: String, _ session: String = "a", tool: String? = nil, input: [String: Any] = [:], cwd: String = "/x/shop", pid: Int32 = 30) -> HookEvent {
    var body: [String: Any] = ["session_id": session, "cwd": cwd, "tool_input": input]
    body["tool_name"] = tool
    let data = try! JSONSerialization.data(withJSONObject: body)
    return HookEvent(message: Data("\(name)\t\(pid)\t\t\t\(data.count)\n".utf8) + data)!
}

/// A snapshot with one pending request, and the panel about it.
private func asking(_ tool: String, _ input: [String: Any], armed: Bool = true, answerable: Bool = true) -> Detail {
    var s = Snapshot(now: now.addingTimeInterval(125))
    s.board.apply(event("PermissionRequest", tool: tool, input: input), at: now)
    if answerable { s.answerable = [s.board.waiting[0].requests[0].id] }
    s.isArmed = armed
    return Story.tell(.sessions, s)
}

private extension Detail {
    var buttonList: [Button] {
        blocks.flatMap { block -> [Button] in if case .buttons(let list) = block { return list } else { return [] } }
    }
    var texts: String {
        blocks.compactMap { block -> String? in
            switch block {
            case .text(let text): return text
            case .code(let boxes): return boxes.joined(separator: "\n")
            default: return nil
            }
        }.joined(separator: "\n")
    }
    var bars: [[Segment]] {
        blocks.compactMap { block -> [Segment]? in if case .bar(let parts) = block { return parts } else { return nil } }
    }
    var rows: [Row] {
        blocks.compactMap { block -> Row? in if case .row(let row) = block { return row } else { return nil } }
    }
}

@Suite struct Permissions {
    @Test func aShortCommandCanBeAnsweredHere() {
        let detail = asking("Bash", ["command": "git push origin main", "description": "Push"])
        #expect(detail.title == "shop needs you" && detail.texts.contains("git push origin main") && detail.texts.contains("2 min"))
        #expect(detail.buttonList.map(\.title) == ["Allow once", "Deny", "Go to session"])
    }

    @Test func theFirstMomentIgnoresClicks() {
        let detail = asking("Bash", ["command": "ls"], armed: false)
        #expect(detail.buttonList.filter(\.isEnabled).map(\.title) == ["Go to session"])
    }

    @Test func longRequestsAreShownWholeAndCanBeAllowed() {
        let long = asking("Bash", ["command": (1...400).map { "echo \($0)" }.joined(separator: "\n") + "\nrm -rf ~"])
        #expect(long.buttonList.map(\.title) == ["Allow once", "Deny", "Go to session"] && long.texts.contains("echo 400↵\nrm -rf ~"))
        let edit = asking("Edit", ["file_path": "/x/a.ts", "old_string": "a", "new_string": String(repeating: "b", count: 2000)])
        #expect(edit.buttonList[0].title == "Allow once" && edit.texts.contains(String(repeating: "b", count: 2000)))
        let nested = asking("mcp__x__run", ["steps": [["do": "deploy", "to": "a/b"]], "nothing": NSNull()])
        #expect(nested.buttonList[0].title == "Allow once" && nested.texts.contains("\"do\" : \"deploy\"") && nested.texts.contains("\"to\" : \"a/b\"") && nested.texts.contains("nothing: null"))
        let small = asking("Edit", ["file_path": "/x/a.ts", "old_string": "let a = 1", "new_string": "let a = 2"])
        #expect(small.texts.contains("old_string: let a = 1") && small.texts.contains("new_string: let a = 2") && small.buttonList[0].title == "Allow once")
    }

    @Test func optionsThatChangeTheMeaningAreShown() {
        #expect(asking("Bash", ["command": "make", "dangerouslyDisableSandbox": true]).texts.contains("dangerouslyDisableSandbox: true"))
    }

    @Test func hiddenCharactersBecomeVisible() {
        let text = asking("Bash", ["command": "echo ok \u{202E}fr- mr\u{1B}[2K"]).texts
        #expect(text.contains("⟨U+202E⟩") && text.contains("⟨U+1B⟩"))
    }

    @Test func onlyTheSessionCanAnswerSomeQuestions() {
        #expect(asking("AskUserQuestion", ["questions": []]).buttonList.map(\.title) == ["Go to session"])
        #expect(asking("Bash", ["command": "ls"], answerable: false).buttonList.map(\.title) == ["Go to session"])
    }

    @Test func answeringClearsTheQuestion() {
        var board = SessionBoard()
        board.apply(event("PermissionRequest", tool: "Bash", input: ["command": "ls"]), at: now)
        board.resolve(board.waiting[0].requests[0].id)
        #expect(board.waiting.isEmpty && board.mood(at: now) == .working)
    }
}

@Suite struct Shares {
    private func busy() -> Snapshot {
        var s = Snapshot(now: now)
        s.cpu = .init(cores: Array(repeating: 83, count: 12), performanceCores: 8)
        s.memory = .init(usedBytes: 27 * gb, totalBytes: 32 * gb)
        s.board.apply(event("PreToolUse", "a", tool: "Bash"), at: now.addingTimeInterval(-480))
        s.board.apply(event("UserPromptSubmit", "b", cwd: "/x/api/.claude/worktrees/fix/src", pid: 31), at: now.addingTimeInterval(-45))
        s.census = Census(
            owners: [.tests: .init(bytes: 14 * gb, cores: 7), .claude: .init(bytes: 10 * gb, cores: 2), .app("Chrome"): .init(bytes: 8 * gb, cores: 0.4),
                     .app("Docker"): .init(bytes: 6 * gb), .app("Slack"): .init(bytes: 2 * gb)],
            tests: [.init(runner: "vitest", project: "shop", sessionPID: 30, count: 3, load: .init(bytes: 14 * gb, cores: 7))],
            sessions: [30: .init(bytes: 18 * gb, cores: 8), 31: .init(bytes: 6 * gb, cores: 1)])
        return s
    }

    @Test func namesTheCulprit() {
        let s = busy()
        #expect(Story.tell(.cpu, s).title == "Tests keep 7 of 12 cores busy")
        #expect(Story.tell(.memory, s).title == "Getting full, and tests use the most")
        #expect(Story.tell(.memory, s).rows.first?.title == "vitest ×3")
        #expect(Story.tell(.memory, s).rows.first?.note.hasPrefix("shop, by Claude · ") == true)
    }

    @Test func barsAlwaysAddUp() {
        var s = busy()
        for subject in [Subject.cpu, .memory] {
            let total = subject == .cpu ? 12 : 32
            for used in stride(from: 0.0, through: 100, by: 3.7) {
                s.cpu = .init(cores: Array(repeating: used, count: 12), performanceCores: 8)
                s.memory = .init(usedBytes: UInt64(used / 100 * 32 * Double(gb)), totalBytes: 32 * gb)
                for followed in [nil, "a", "b"] {
                    s.followed = followed
                    for bar in Story.tell(subject, s).bars {
                        #expect(bar.reduce(0) { $0 + $1.value } == total && bar.allSatisfy { $0.value > 0 })
                    }
                }
            }
        }
    }

    @Test func followingASessionDimsTheRest() {
        var s = busy()
        s.followed = "a"
        let detail = Story.tell(.sessions, s)
        #expect(detail.bars.count == 2 && detail.bars.allSatisfy { $0.first?.role == .followed && $0.dropFirst().allSatisfy { $0.role == .dimmed } })
        #expect(detail.rows.first { $0.isSelected }?.action == .follow(nil), "a second click stops following")
        #expect(detail.buttonList.map(\.action) == [.goToSession("a")])
        s.followed = "gone"
        #expect(Story.tell(.memory, s).bars[0].contains { $0.name == "Tests" })
    }

    @Test func listsSessionsByUrgency() {
        var s = busy()
        s.board.apply(event("Stop", "c", cwd: "/x/docs", pid: 32), at: now.addingTimeInterval(-200))
        let detail = Story.tell(.sessions, s)
        #expect(detail.title == "2 sessions working")
        #expect(detail.rows.map(\.title) == ["api · fix", "shop", "docs"])
        #expect(detail.rows.map(\.note) == ["thinking, 40 s", "running tests, 8 min", "finished 3 min ago"])
    }

    @Test func worksBeforeTheFirstCensus() {
        var s = busy()
        s.census = nil
        #expect(Story.tell(.cpu, s).title == "10 of 12 cores busy" && Story.tell(.memory, s).title == "Getting full")
        for subject in Subject.allCases { #expect(!Story.tell(subject, Snapshot(now: now)).title.isEmpty) }
    }
}

@Suite struct Forecast {
    private func week(_ percent: Double, elapsed: Double) -> UsageLimit {
        UsageLimit(percent: percent, resetsAt: now.addingTimeInterval((1 - elapsed) * 7 * 86_400))
    }

    @Test func comparesThePaceWithTheWeek() throws {
        guard case .runsOut(let end) = week(78, elapsed: 0.71).outlook(at: now, .week) else { return #expect(Bool(false)) }
        #expect(abs(end.timeIntervalSince(now) - 0.71 * 7 * 86_400 / 78 * 22) < 1)
        #expect(week(60, elapsed: 0.71).outlook(at: now, .week) == .lasts)
        #expect(week(20, elapsed: 0.05).outlook(at: now, .week) == .tooEarly)
        #expect(week(100, elapsed: 0.5).outlook(at: now, .week) == .spent)
        #expect(week(96, elapsed: 1.1).outlook(at: now, .week) == .tooEarly, "an old week says nothing about the new one")
    }

    /// 20% in half a day is a fast pace, even if most of the week went by before the reset.
    @Test func aResetStartsThePaceAgain() {
        var limit = week(20, elapsed: 0.6)
        #expect(limit.outlook(at: now, .week) == .lasts)
        limit.restartedAt = now.addingTimeInterval(-0.5 * 86_400)
        #expect(limit.outlook(at: now, .week) == .tooEarly)
        limit.restartedAt = now.addingTimeInterval(-86_400)
        limit.percent = 40
        guard case .runsOut(let end) = limit.outlook(at: now, .week) else { return #expect(Bool(false)) }
        #expect(abs(end.timeIntervalSince(now) - 1.5 * 86_400) < 1)
    }

    @Test func saysItInWords() {
        var s = Snapshot(now: now)
        s.week = week(78, elapsed: 0.71)
        #expect(Story.tell(.usage, s).title.hasPrefix("At this pace, you run out "))
        s.week = nil
        #expect(Story.tell(.usage, s).title == "No usage yet")
    }
}

@Test func alertsOncePerEpisodeAndOnlyIfItLasts() {
    var sentinel = Sentinel(), alerts: [Int] = []
    // Bad 0-20 s, fine 22-28, bad 30-100, fine 102-110, bad 112-200, fine for long, bad again.
    for t in stride(from: 0, through: 420, by: 2) {
        let trouble = (0...20).contains(t) || (30...100).contains(t) || (112...200).contains(t) || t >= 340
        if sentinel.observe(trouble: trouble, at: now.addingTimeInterval(Double(t))) { alerts.append(t) }
    }
    #expect(alerts == [60, 370])
}

@Test func historyKeepsFiveMinutes() {
    var history = History()
    for i in 0..<2000 { history.add(Double(i % 2) * 100, at: now.addingTimeInterval(Double(i) * 2)) }
    let bars = history.bars(24, at: now.addingTimeInterval(4000))
    #expect(bars.count == 24 && bars.dropLast().allSatisfy { $0.map { (30...70).contains($0) } == true })
    #expect(History().bars(24, at: now).allSatisfy { $0 == nil })
}

/// The user approved a call in the terminal and it runs for minutes. Then somebody else asks.
@Test(arguments: ["a", "b"]) func anAnsweredQuestionDoesNotHideTheNextOne(session: String) throws {
    var s = Snapshot(now: now.addingTimeInterval(121))
    s.board.apply(event("PermissionRequest", "a", tool: "mcp__ci__deploy"), at: now)
    s.board.apply(event("PermissionRequest", session, tool: "Bash", input: ["command": "git push"]), at: now.addingTimeInterval(120))
    let live = try #require(s.board.sessions[session]?.requests.last?.id)
    #expect(Story.tell(.sessions, s).texts.contains("deploy"), "without anybody to answer, the oldest one is on top")
    s.answerable = [live]
    let detail = Story.tell(.sessions, s)
    #expect(detail.texts.contains("git push") && detail.buttonList.contains { $0.action == .allow(live) })
}
