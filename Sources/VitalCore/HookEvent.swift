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
    /// The command that Claude wants to run. Never shortened: the user approves based on this text.
    public var detail: String?
    /// The rest of the tool input, one `key: value` each. It can change what an approval means.
    public var extras: [String] = []
    /// False when some of the input cannot be shown truthfully, so nobody could know what they approve.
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
        // Swift takes some different names for the same one, such as `Key` with a Kelvin sign, and keeps only one of them.
        if let all = body["tool_input"] as? NSDictionary, all.count != input?.count { isComplete = false }
    }

    private mutating func describe(_ input: [String: Any]) {
        // Bash has a summary by Claude and a time limit, which do not change what gets approved.
        // In any other tool the same names can carry real content, so everything is listed by name.
        let isBash = tool == "Bash"
        var links = name.hasPrefix("Permission") ? LinkFinder(cwd: cwd) : nil
        if isBash { detail = input["command"] as? String }
        for key in input.keys.sorted() where !isBash || !["command", "description", "timeout"].contains(key) {
            let text = (input[key] as? String) ?? (input[key] as? NSNumber).map { value in
                CFGetTypeID(value) == CFBooleanGetTypeID() ? (value.boolValue ? "true" : "false") : value.stringValue
            } ?? Self.json(input[key])
            // With spaces, a name could pretend to be another field, or the note about where a link leads.
            guard let text, !key.unicodeScalars.contains(where: \.properties.isWhitespace) else {
                isComplete = false
                continue
            }
            extras.append(text.isEmpty ? "\(key):" : "\(key): \(text)")
            if links != nil { follow(input[key], key, with: &links!) }
        }
        if links?.gaveUp == true { isComplete = false }
        if isBash, detail == nil { isComplete = false }
    }

    /// For lists and objects. Without the check, a number that JSON cannot write would crash the app.
    private static func json(_ value: Any?) -> String? {
        if value is NSNull { return "null" }
        guard let value, isShallow(value), JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Notes where the text leads, if that is not where it says.
    private mutating func follow(_ value: Any?, _ key: String, with links: inout LinkFinder) {
        if let list = value as? [Any] { return list.forEach { follow($0, key, with: &links) } }
        if let object = value as? [String: Any] { return object.values.forEach { follow($0, key, with: &links) } }
        guard let text = value as? String else { return }
        switch links.lead(of: text, isPath: ["file_path", "notebook_path", "path"].contains(key)) {
        case .to(let target): extras.append("\(key) leads to: \(target)")
        case .unknown:
            extras.append("\(key) leads to: unknown")
            isComplete = false
        case nil: break
        }
    }

    /// Writing deep nesting needs more stack than a background thread has.
    private static func isShallow(_ value: Any, levels: Int = 64) -> Bool {
        guard levels > 0 else { return false }
        if let list = value as? [Any] { return list.allSatisfy { isShallow($0, levels: levels - 1) } }
        if let object = value as? [String: Any] { return object.values.allSatisfy { isShallow($0, levels: levels - 1) } }
        return true
    }
}
