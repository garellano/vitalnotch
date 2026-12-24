import Foundation
import Testing
@testable import VitalCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func board(_ events: [(Double, HookEvent)]) -> SessionBoard {
    var board = SessionBoard()
    for (offset, event) in events { board.apply(event, at: t0 + offset) }
    return board
}

private func event(_ name: String, _ session: String = "a", agent: String? = nil, tool: String? = nil, detail: String? = nil, pid: Int32 = 1) -> HookEvent {
    HookEvent(name: name, sessionID: session, pid: pid, agentID: agent, cwd: "/Users/me/code/shop", tool: tool, detail: detail)
}

@Test func oneTurnFromPromptToSleep() {
    var b = SessionBoard()
    #expect(b.mood(at: t0) == .sleeping)
    b.apply(event("UserPromptSubmit"), at: t0)
    #expect(b.mood(at: t0) == .thinking)
    b.apply(event("PreToolUse", tool: "Bash"), at: t0 + 1)
    #expect(b.mood(at: t0 + 1) == .working)
    b.apply(event("Stop"), at: t0 + 2)
    #expect(b.mood(at: t0 + 2) == .done)
    #expect(b.celebrationEnd(after: t0 + 2) == t0 + 2 + SessionBoard.celebration)
    #expect(b.mood(at: t0 + 2 + SessionBoard.celebration) == .sleeping)
}

@Test func threeBusySessionsPutTheHelmetOn() {
    let b = board([(0, event("UserPromptSubmit", "a")), (0, event("PreToolUse", "b", tool: "Read")), (0, event("UserPromptSubmit", "c"))])
    #expect(b.mood(at: t0) == .overloaded)
}

@Test func aQuestionBeatsEverythingElse() {
    let b = board([(0, event("PreToolUse", "a", tool: "Bash")), (0, event("PreToolUse", "b", tool: "Bash")), (0, event("PreToolUse", "c", tool: "Bash")),
                   (1, event("PermissionRequest", "b", tool: "Bash", detail: "git push"))])
    #expect(b.mood(at: t0 + 1) == .waiting)
    #expect(b.waiting.map(\.id) == ["b"])
    #expect(b.waiting.first?.requests.first?.detail == "git push")
    #expect(b.waiting.first?.project == "shop")
}

@Test func aLatePreToolUseDoesNotHideTheQuestion() {
    let b = board([(0, event("PermissionRequest", tool: "Bash", detail: "x")), (0.1, event("PreToolUse", tool: "Bash", detail: "x"))])
    #expect(b.mood(at: t0 + 1) == .waiting)
}

@Test func finishingTheToolAnswersOnlyThatAgent() {
    var b = board([(0, event("PermissionRequest", tool: "Bash", detail: "main")), (0, event("PermissionRequest", agent: "sub", tool: "Bash", detail: "sub"))])
    b.apply(event("PostToolBatch", agent: "sub"), at: t0 + 3)
    #expect(b.waiting.first?.requests.map(\.detail) == ["main"])
    b.apply(event("PostToolBatch"), at: t0 + 4)
    #expect(b.mood(at: t0 + 4) == .working)
}

@Test(arguments: ["Interrupt", "Stop", "StopFailure", "UserPromptSubmit"])
func turnEventsClearQuestions(name: String) {
    let b = board([(0, event("PermissionRequest", tool: "Bash")), (1, event(name))])
    #expect(b.waiting.isEmpty)
}

@Test func askingAQuestionCountsAsWaiting() {
    var b = board([(0, event("PreToolUse", tool: "AskUserQuestion"))])
    #expect(b.mood(at: t0) == .waiting)
    b.apply(event("PostToolBatch"), at: t0 + 30)
    #expect(b.mood(at: t0 + 30) == .working)
}

@Test func aSlowNotificationDoesNotDuplicateTheQuestion() {
    let b = board([(0, event("PermissionRequest", tool: "Bash", detail: "x")), (6, event("Notification"))])
    #expect(b.waiting.first?.requests.count == 1)
}

@Test func deadAndEndedSessionsDisappear() {
    var b = board([(0, event("PreToolUse", "a", pid: 10)), (0, event("PreToolUse", "b", pid: 20))])
    b.prune { $0 == 20 }
    #expect(Array(b.sessions.keys) == ["b"])
    b.apply(event("SessionEnd", "b"), at: t0)
    #expect(b.sessions.isEmpty)
}

@Test func unknownEventsAreIgnored() {
    #expect(board([(0, event("SomethingNew"))]).sessions.isEmpty)
}

@Test func worktreesShowTheirProject() {
    #expect(SessionBoard.projectName("/Users/me/code/shop/.claude/worktrees/fix-login") == "shop")
    #expect(SessionBoard.projectName("/Users/me/code/shop") == "shop")
}

/// A subagent in the background asks. The main conversation ends its turn, or the user types the next prompt.
@Test(arguments: ["Stop", "StopFailure", "UserPromptSubmit"])
func theMainTurnDoesNotAnswerASubagent(name: String) {
    var b = board([(0, event("PermissionRequest", agent: "bg", tool: "Bash", detail: "git push")), (1, event(name))])
    #expect(b.waiting.first?.requests.map(\.detail) == ["git push"] && b.mood(at: t0 + 1) == .waiting)
    b.release(b.waiting[0].requests[0].id)
    b.apply(event(name), at: t0 + 2)
    #expect(b.waiting.isEmpty, "a subagent that is gone does not wait forever")
}

@Test func anInterruptionEndsEveryQuestion() {
    #expect(board([(0, event("PermissionRequest", agent: "bg", tool: "Bash")), (1, event("Interrupt"))]).waiting.isEmpty)
}

/// `test:watch` runs in the background when Claude asks to run `test`.
@Test func onlyANewProcessMeansThatTheUserSaidYes() throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "sleep 20; : pnpm test:watch"]
    let before = Date()
    try child.run()
    defer { child.terminate() }
    Thread.sleep(forTimeInterval: 0.2)
    #expect(ProcessProbe.isRunning("pnpm test", under: getpid(), since: before))
    #expect(!ProcessProbe.isRunning("pnpm test", under: getpid(), since: Date()))
}

/// An MCP server asks for something and goes on working for minutes after the answer.
@Test(arguments: ["elicitation_response", "elicitation_complete"])
func answeringAServerEndsTheWait(type: String) {
    var b = board([(0, event("PreToolUse", tool: "mcp__crm__sync"))])
    func notify(_ type: String, _ seconds: Double) {
        b.apply(HookEvent(name: "Notification", sessionID: "a", pid: 1, cwd: "/code/shop", notificationType: type), at: t0 + seconds)
    }
    notify("elicitation_dialog", 8)
    #expect(b.mood(at: t0 + 8) == .waiting)
    notify(type, 10)
    #expect(b.mood(at: t0 + 10) == .working)
    b.apply(event("PermissionRequest", tool: "Bash", detail: "git push"), at: t0 + 11)
    notify(type, 12)
    #expect(b.mood(at: t0 + 12) == .waiting, "a permission is another question")
}

/// Only a permission waits for an answer from here, so nothing would ever release the plan of a subagent.
@Test func aPlanOfASubagentDoesNotStayForever() {
    #expect(board([(0, event("PreToolUse", agent: "sub", tool: "ExitPlanMode")), (600, event("Stop"))]).waiting.isEmpty)
}
