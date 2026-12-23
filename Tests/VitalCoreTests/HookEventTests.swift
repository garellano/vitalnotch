import Foundation
import Testing
@testable import VitalCore

private func message(_ header: String, _ json: String) -> Data { Data((header + "\n" + json).utf8) }

@Test func parsesAPermissionRequest() throws {
    let e = try #require(HookEvent(message: message("PermissionRequest\t42\tjob1\tcom.example.terminal\t0", """
    {"session_id":"abc","cwd":"/tmp/shop","tool_name":"Bash","tool_input":{"command":"git push\\norigin","description":"Push"},"agent_id":"sub"}
    """)))
    #expect(e == HookEvent(name: "PermissionRequest", sessionID: "abc", pid: 42, jobID: "job1", hostBundleID: "com.example.terminal",
                           agentID: "sub", cwd: "/tmp/shop", tool: "Bash", detail: "git push\norigin"))
}

@Test func parsesTheWeeklyLimitFromAStatusLine() throws {
    let e = try #require(HookEvent(message: message("StatusLine\t1\t\t\t0", """
    {"session_id":"abc","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41.2,"resets_at":1738857600}}}
    """)))
    #expect(e.week == UsageLimit(percent: 41.2, resetsAt: Date(timeIntervalSince1970: 1_738_857_600)))
    #expect(e.hostBundleID == nil)
}

@Test(arguments: ["", "Stop", "Stop\t1\t\t\t0\n", "Stop\t1\t\t\t0\nnot json", "Stop\t1\t\t\t0\n{}", "Stop\t1\n{\"session_id\":\"a\"}"])
func rejectsBrokenMessages(text: String) {
    #expect(HookEvent(message: Data(text.utf8)) == nil)
}

@Test func aResetInTheMiddleOfTheWeekIsNoticed() {
    let now = Date(timeIntervalSince1970: 1_900_000), week = Date(timeIntervalSince1970: 2_000_000)
    func reading(_ session: String, _ percent: Double, _ apiTime: Double?) -> HookEvent {
        var event = HookEvent(name: "StatusLine", sessionID: session, week: .init(percent: percent, resetsAt: week))
        event.apiTime = apiTime
        return event
    }
    var ledger = UsageLedger([.week: .init(percent: 98, resetsAt: week)])
    func apply(_ event: HookEvent) -> Double? {
        _ = ledger.apply(event, at: now)
        return ledger.limits[.week]?.percent
    }
    #expect(apply(reading("busy", 0, 100)) == 98, "the first number of a session may be old")
    #expect(apply(reading("busy", 0, 100)) == 98, "repeated")
    #expect(apply(reading("busy", 0, 250)) == 0, "a new reply says so")
    #expect(ledger.limits[.week]?.restartedAt == now)
    #expect(apply(reading("busy", 9, 300)) == 9)
    #expect(apply(reading("busy", 7, 350)) == 9, "replies that overlap")
    #expect(ledger.limits[.week]?.restartedAt == now)

    var idle = UsageLedger([.week: .init(percent: 97, resetsAt: week)])
    _ = idle.apply(reading("idle", 98, 500), at: now)
    _ = idle.apply(reading("busy", 98, 100), at: now)
    _ = idle.apply(reading("busy", 1, 200), at: now)
    #expect(!idle.apply(reading("idle", 98, 500), at: now) && idle.limits[.week]?.percent == 1, "an idle session does not bring the old number back")
}

/// When the app opens again it knows no session, and an idle one still repeats the number from before the reset.
@Test func anIdleSessionCannotUndoAResetAfterARestart() {
    let now = Date(timeIntervalSince1970: 1_900_000), week = Date(timeIntervalSince1970: 2_000_000)
    func reading(_ percent: Double, _ apiTime: Double, resets: Date? = nil) -> HookEvent {
        var event = HookEvent(name: "StatusLine", sessionID: "idle", week: .init(percent: percent, resetsAt: resets ?? week))
        event.apiTime = apiTime
        return event
    }
    let saved = UsageLimit(percent: 1, resetsAt: week, restartedAt: now.addingTimeInterval(-600))
    var ledger = UsageLedger([.week: saved])
    #expect(!ledger.apply(reading(98, 500), at: now) && ledger.limits[.week] == saved)
    _ = ledger.apply(reading(12, 600), at: now)
    #expect(ledger.limits[.week]?.percent == 12, "a new reply is believed, however much it grew")
    #expect(ledger.limits[.week]?.restartedAt == saved.restartedAt)

    var other = UsageLedger([.week: saved])
    _ = other.apply(reading(4, 500), at: now)
    #expect(other.limits[.week]?.percent == 4, "a small step needs no proof")
    var next = UsageLedger([.week: saved])
    _ = next.apply(reading(30, 500, resets: week.addingTimeInterval(7 * 86_400)), at: now)
    #expect(next.limits[.week]?.percent == 30 && next.limits[.week]?.restartedAt == nil, "a new week starts clean")
    var usual = UsageLedger([.week: .init(percent: 1, resetsAt: week)])
    _ = usual.apply(reading(60, 500), at: now)
    #expect(usual.limits[.week]?.percent == 60, "without a reset, the highest number is the current one")
}

@Test func usageKeepsTheFreshestNumber() {
    let week = Date(timeIntervalSince1970: 2_000_000), next = week + 7 * 86_400
    let current = UsageLimit(percent: 62, resetsAt: week)
    #expect(current.merged(with: .init(percent: 40, resetsAt: week)).percent == 62, "an idle session repeats old numbers")
    #expect(current.merged(with: .init(percent: 63, resetsAt: week + 1)).percent == 63)
    #expect(current.merged(with: .init(percent: 2, resetsAt: next)).percent == 2, "a new week starts low")
    #expect(UsageLimit(percent: 2, resetsAt: next).merged(with: current).percent == 2, "last week never comes back")
    #expect(current.percent(at: week - 1) == 62)
    #expect(current.percent(at: week) == 0)
}
