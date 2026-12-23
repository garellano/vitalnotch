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
    #expect(e.weeklyUsage == WeeklyUsage(percent: 41.2, resetsAt: Date(timeIntervalSince1970: 1_738_857_600)))
    #expect(e.hostBundleID == nil)
}

@Test(arguments: ["", "Stop", "Stop\t1\t\t\t0\n", "Stop\t1\t\t\t0\nnot json", "Stop\t1\t\t\t0\n{}", "Stop\t1\n{\"session_id\":\"a\"}"])
func rejectsBrokenMessages(text: String) {
    #expect(HookEvent(message: Data(text.utf8)) == nil)
}

@Test func weeklyUsageKeepsTheFreshestNumber() {
    let week = Date(timeIntervalSince1970: 2_000_000), next = week + 7 * 86_400
    let current = WeeklyUsage(percent: 62, resetsAt: week)
    #expect(current.merged(with: .init(percent: 40, resetsAt: week)).percent == 62, "an idle session repeats old numbers")
    #expect(current.merged(with: .init(percent: 63, resetsAt: week + 1)).percent == 63)
    #expect(current.merged(with: .init(percent: 2, resetsAt: next)).percent == 2, "a new week starts low")
    #expect(WeeklyUsage(percent: 2, resetsAt: next).merged(with: current).percent == 2, "last week never comes back")
    #expect(current.percent(at: week - 1) == 62)
    #expect(current.percent(at: week) == 0)
}
