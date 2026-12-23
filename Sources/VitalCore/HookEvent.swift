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
    /// The rest of the tool input, one `key: value` each. It can change what an approval means.
    public var extras: [String] = []
    /// False when some of the input is too long to list in `extras`, such as the text of an edit.
    public var isComplete = true
    public var notificationType: String?
    public var week: UsageLimit?
    public var fiveHours: UsageLimit?
    /// Milliseconds that the session has spent waiting for replies.
    public var apiTime: Double?

    public init(name: String, sessionID: String, pid: Int32 = 0, jobID: String? = nil, hostBundleID: String? = nil, agentID: String? = nil,
                cwd: String? = nil, tool: String? = nil, detail: String? = nil, notificationType: String? = nil,
                week: UsageLimit? = nil, fiveHours: UsageLimit? = nil) {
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
        self.week = week
        self.fiveHours = fiveHours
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
            tool: body["tool_name"] as? String,
            notificationType: body["notification_type"] as? String,
            week: UsageLimit(statusLine: body, .week), fiveHours: UsageLimit(statusLine: body, .fiveHours)
        )
        apiTime = (body["cost"] as? [String: Any])?["total_api_duration_ms"] as? Double
        if let input { describe(input) } else { isComplete = body["tool_input"] == nil }
    }

    private mutating func describe(_ input: [String: Any]) {
        let main = ["command", "file_path", "notebook_path", "url", "query", "pattern", "description"].first {
            (input[$0] as? String)?.isEmpty == false
        }
        detail = main.flatMap { input[$0] as? String }
        // Bash has a summary by Claude and a time limit, which do not change what gets approved.
        // In any other tool the same names can carry real content.
        let harmless: Set = tool == "Bash" ? ["description", "timeout"] : []
        for key in input.keys.sorted() where key != main && !harmless.contains(key) {
            let text = (input[key] as? String) ?? (input[key] as? NSNumber).map { value in
                CFGetTypeID(value) == CFBooleanGetTypeID() ? (value.boolValue ? "true" : "false") : value.stringValue
            }
            if let text, text.count <= 80, !(key + text).contains(where: \.isNewline) {
                extras.append("\(key): \(text)")
            } else {
                isComplete = false
            }
        }
    }
}
