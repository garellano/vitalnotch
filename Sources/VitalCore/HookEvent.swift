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
        let deadline = ContinuousClock.now + .milliseconds(300)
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
            extras.append("\(key): \(text)")
            if name.hasPrefix("Permission") { follow(input[key], key, until: deadline) }
        }
        if isBash, detail == nil { isComplete = false }
    }

    /// For lists and objects. Without the check, a number that JSON cannot write would crash the app.
    private static func json(_ value: Any?) -> String? {
        if value is NSNull { return "null" }
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// A project can bring a link with a harmless name that leads to a private file. Every tool names its
    /// paths in its own way, so this looks at all the text that could be one.
    private mutating func follow(_ value: Any?, _ key: String, until deadline: ContinuousClock.Instant) {
        if let list = value as? [Any] { return list.forEach { follow($0, key, until: deadline) } }
        if let object = value as? [String: Any] { return object.values.forEach { follow($0, key, until: deadline) } }
        guard let path = value as? String else { return }
        let isPath = ["file_path", "notebook_path", "path"].contains(key)
        guard isPath || !path.isEmpty && path.utf8.count < Int(PATH_MAX) && !path.contains("\n") && !path.contains("://") else { return }
        // Each one is a question to the disk, which can be slow, and the next event is waiting.
        guard ContinuousClock.now < deadline else { return isComplete = false }

        let folder = cwd.map { Self.destination(of: $0) ?? $0 } ?? ""
        let full = path.hasPrefix("/") ? path : path == "~" || path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : folder + "/" + path
        let tidy = Self.tidy(full), target = Self.destination(of: tidy)
        // Some programs drop `folder/..` before they follow links and others after, which can lead to two places.
        let hasOneMeaning = !full.contains("..") || Self.destination(of: full) == target
        guard let target, hasOneMeaning else {
            var info = stat()
            guard isPath || target != nil || lstat(tidy, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK else { return }
            extras.append("\(key) leads to: unknown")
            isComplete = false
            return
        }
        // /tmp, /var and /home are links on every Mac.
        if !["", "/private", "/System/Volumes/Data"].contains(where: { target == $0 + tidy }) { extras.append("\(key) leads to: \(target)") }
    }

    /// The same path without `.`, `..`, or slashes that say nothing.
    static func tidy(_ path: String) -> String {
        var parts: [String] = []
        // By bytes, because Swift does not see a slash with an accent on it as a slash.
        for part in path.utf8.split(separator: UInt8(ascii: "/")).map({ String(Substring($0)) }) where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Where a path really is, even if its last parts do not exist yet. Nil if that cannot be told.
    static func destination(of path: String) -> String? {
        var existing = path, missing: [String] = []
        while true {
            if let real = realpath(existing, nil) {
                defer { free(real) }
                return tidy(([String(cString: real)] + missing).joined(separator: "/"))
            }
            var info = stat()
            guard errno == ENOENT, lstat(existing, &info) != 0, existing.count > 1 else { return nil }
            missing.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
    }
}
