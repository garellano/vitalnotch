import Foundation

/// One message from `vitalnotch-hook`: a header line (`event \t pid \t job id \t bundle id \t length`)
/// followed by the JSON that Claude Code gave the hook, untouched.
public struct HookEvent: Equatable, Sendable {
    public var name: String
    public var pid: Int32
    /// Set for background sessions, which have no terminal of their own.
    public var jobID: String?
    public var hostBundleID: String?
    public var sessionID: String
    public var agentID: String?
    public var cwd: String?
    public var tool: String?
    /// What Claude wants to run or touch. Never shortened: the user approves based on this text.
    public var detail: String?
    public var notificationType: String?
    public var weeklyUsage: WeeklyUsage?

    public init(name: String, sessionID: String, pid: Int32 = 0, jobID: String? = nil, hostBundleID: String? = nil, agentID: String? = nil,
                cwd: String? = nil, tool: String? = nil, detail: String? = nil, notificationType: String? = nil,
                weeklyUsage: WeeklyUsage? = nil) {
        self.name = name
        self.sessionID = sessionID
        self.pid = pid
        self.jobID = jobID
        self.hostBundleID = hostBundleID
        self.agentID = agentID
        self.cwd = cwd
        self.tool = tool
        self.detail = detail
        self.notificationType = notificationType
        self.weeklyUsage = weeklyUsage
    }

    public init?(message: Data) {
        guard let newline = message.firstIndex(of: 0x0A),
              let header = String(data: message[..<newline], encoding: .utf8) else { return nil }
        let fields = header.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5,
              let body = try? JSONSerialization.jsonObject(with: message[(newline + 1)...]) as? [String: Any],
              let session = body["session_id"] as? String else { return nil }
        let input = body["tool_input"] as? [String: Any]
        self.init(
            name: fields[0], sessionID: session, pid: Int32(fields[1]) ?? 0,
            jobID: fields[2].isEmpty ? nil : fields[2], hostBundleID: fields[3].isEmpty ? nil : fields[3],
            agentID: body["agent_id"] as? String, cwd: body["cwd"] as? String,
            tool: body["tool_name"] as? String, detail: input.flatMap(Self.describe),
            notificationType: body["notification_type"] as? String,
            weeklyUsage: WeeklyUsage(statusLine: body)
        )
    }

    private static func describe(_ input: [String: Any]) -> String? {
        for key in ["command", "file_path", "notebook_path", "url", "query", "pattern", "description"] {
            if let text = input[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }
}
