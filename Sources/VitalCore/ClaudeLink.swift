import Darwin
import Foundation

/// Connects Claude Code to VitalNotch, or disconnects it.
///
/// It only appends its own entries: hooks in the settings, and one line in the script of the status line, which is where
/// Claude Code shares the usage limits. Existing hooks and the output of the status line stay the same.
public struct ClaudeLink: Sendable {
    public struct Problem: LocalizedError, Equatable {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    public struct Report: Equatable, Sendable {
        /// One line for each file, to print.
        public var lines: [String] = []
        /// False when there is no status line to listen to, so the weekly usage stays unknown.
        public var hasUsage = false
    }

    /// The first version that knows every event below. An older one warns about the settings each time it starts.
    static let oldest = "2.1.335"
    static let events = ["UserPromptSubmit", "PreToolUse", "PostToolBatch", "PermissionRequest", "PermissionDenied", "Stop", "StopFailure", "Interrupt",
                         "SessionEnd", "Notification"]
    private static let prompts = "permission_prompt|elicitation_dialog|elicitation_url_dialog|elicitation_response|elicitation_complete"
    private static let marker = "# vitalnotch: share the weekly limit with the notch"

    let home: URL, folder: URL, bundled: URL?, claude: URL?

    /// `folder` is where Claude Code keeps its settings. `bundled` is the helper inside the app.
    init(home: URL, folder: URL? = nil, bundled: URL?, claude: URL?) {
        self.home = home
        self.folder = folder ?? home.appendingPathComponent(".claude")
        self.bundled = bundled
        self.claude = claude
    }

    /// For the user who runs this app.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> ClaudeLink {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // An app that is opened from the Finder does not get the PATH of the terminal.
        let places = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["\(home.path)/.local/bin", "\(home.path)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
        let claude = places.map { $0 + "/claude" }.first(where: FileManager.default.isExecutableFile)
        return ClaudeLink(home: home, folder: environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) },
                          bundled: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/vitalnotch-hook"),
                          claude: claude.map { URL(fileURLWithPath: $0) })
    }

    var settingsFile: URL { folder.appendingPathComponent("settings.json") }
    /// A copy outside of the app, so the hooks do not break when somebody moves the app or throws it away.
    var helper: URL { home.appendingPathComponent("Library/Application Support/VitalNotch/bin/vitalnotch-hook") }

    // MARK: What to do

    /// Cheap enough to ask each time that a panel is drawn.
    public var hasHelper: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }

    /// Whether every hook is in place, in the settings of this folder.
    public var isConnected: Bool { hasHelper && (try? settings()).map { countHooks($0) == Self.events.count } == true }

    public func connect() throws(Problem) -> Report {
        guard let bundled, let program = try? Data(contentsOf: bundled) else {
            throw Problem("The helper is missing from the app. Build it with scripts/build-app.sh, or download it again.")
        }
        let edits = try editsToConnect()
        try checkVersion()
        try install(program)
        var report = Report(hasUsage: edits.contains { $0.file != settingsFile })
        for edit in edits { report.lines += try apply(edit) }
        return report
    }

    public func disconnect() throws(Problem) -> Report {
        var report = Report()
        for edit in try editsToDisconnect() { report.lines += try apply(edit) }
        if isUsedElsewhere() {
            report.lines.append("kept       \(helper.path), another profile uses it")
        } else {
            try? FileManager.default.removeItem(at: helper)
        }
        return report
    }

    /// What `connect` would change, as a `diff`.
    public func preview() throws(Problem) -> String {
        var result = ""
        for edit in try editsToConnect() where edit.old != edit.new {
            result += try withTemporary(edit.new) { new in Self.run("/usr/bin/diff", ["-u", edit.old == nil ? "/dev/null" : edit.file.path, new.path])?.output ?? "" }
        }
        return result
    }

    public func status() throws(Problem) -> String {
        let settings = try settings()
        let tap = try statusScript(settings).map { $0.text.contains(Self.marker) } ?? false
        let state = !hasHelper ? "missing" : isCurrent ? helper.path : "from another version, open VitalNotch to replace it"
        return "hooks: \(countHooks(settings)) of \(Self.events.count)\nweekly usage: \(tap ? "connected" : "not connected")\nhelper: \(state)"
    }

    /// The app was updated, and the copy of its helper was not. Does nothing for somebody who never connected.
    public func refreshHelper() {
        guard hasHelper, !isCurrent, let bundled, let program = try? Data(contentsOf: bundled) else { return }
        try? install(program)
    }

    private var isCurrent: Bool { bundled.map { FileManager.default.contentsEqual(atPath: $0.path, andPath: helper.path) } ?? false }

    // MARK: Settings

    private func settings() throws(Problem) -> JSON {
        guard let data = try read(settingsFile) else { return .object([]) }
        guard let settings = JSON(data), case .object = settings else {
            throw Problem("\(short(settingsFile)) is not valid JSON, so VitalNotch did not touch it.")
        }
        return settings
    }

    private func isOurs(_ hook: JSON) -> Bool { hook["command"]?.text == helper.path }

    private func countHooks(_ settings: JSON) -> Int {
        Self.events.count { event in
            guard case .array(let groups)? = settings["hooks"]?[event] else { return false }
            return groups.contains { if case .array(let hooks)? = $0["hooks"] { hooks.contains(where: isOurs) } else { false } }
        }
    }

    private func withoutHooks(_ settings: JSON) -> JSON {
        guard case .object(let events)? = settings["hooks"] else { return settings }
        let kept = events.compactMap { event -> JSON.Member? in
            guard case .array(let groups) = event.value else { return event }
            let left = groups.compactMap { group -> JSON? in
                guard case .array(let hooks)? = group["hooks"] else { return group }
                let others = hooks.filter { !isOurs($0) }
                guard others.count < hooks.count else { return group }
                guard !others.isEmpty else { return nil }
                var group = group
                group["hooks"] = .array(others)
                return group
            }
            return left.isEmpty && !groups.isEmpty ? nil : JSON.Member(key: event.key, value: .array(left))
        }
        var result = settings
        result["hooks"] = kept.isEmpty && !events.isEmpty ? nil : .object(kept)
        return result
    }

    private func withHooks(_ settings: JSON) throws(Problem) -> JSON {
        var result = withoutHooks(settings), hooks = result["hooks"] ?? .object([])
        let unknown = Problem("The hooks in \(short(settingsFile)) have a form that VitalNotch does not know, so it did not touch them.")
        guard case .object = hooks else { throw unknown }
        for event in Self.events {
            guard case .array(let groups) = hooks[event] ?? .array([]) else { throw unknown }
            var entry = JSON.object([])
            entry["type"] = .text("command")
            entry["command"] = .text(helper.path)
            entry["args"] = .array([.text(event)])
            // Only a permission request waits, for an answer from the notch. The terminal asks at the same time and the
            // first answer wins. Without the app the helper ends at once.
            if event == "PermissionRequest" {
                entry["timeout"] = .scalar("3600")
            } else {
                entry["async"] = .scalar("true")
                entry["timeout"] = .scalar("5")
            }
            var group = JSON.object([])
            if event == "Notification" { group["matcher"] = .text(Self.prompts) }
            group["hooks"] = .array([entry])
            hooks[event] = .array(groups + [group])
        }
        result["hooks"] = hooks
        return result
    }

    // MARK: Status line

    /// The script behind the status line, when it is a plain file that reads its input in a line of its own.
    private func statusScript(_ settings: JSON) throws(Problem) -> (file: URL, text: String)? {
        guard var path = settings["statusLine"]?["command"]?.text?.trimmingCharacters(in: .whitespaces) else { return nil }
        for shell in ["bash ", "/bin/bash ", "sh ", "/bin/sh ", "zsh ", "/bin/zsh "] where path.hasPrefix(shell) {
            path = path.dropFirst(shell.count).trimmingCharacters(in: .whitespaces)
            break
        }
        if path.count > 1, path.hasPrefix("\""), path.hasSuffix("\"") { path = String(path.dropFirst().dropLast()) }
        for start in ["~/", "$HOME/"] where path.hasPrefix(start) { path = home.path + "/" + path.dropFirst(start.count) }
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else { return nil }
        let file = URL(fileURLWithPath: path)
        // A file with other kinds of data in it would not survive the trip through a text.
        guard let data = try? Data(contentsOf: file), !data.contains(0), let text = String(data: data, encoding: .utf8) else { return nil }
        return Self.lines(text).contains(Self.reading) ? (file, text) : nil
    }

    private static let reading = "input=$(cat)"
    private static func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    private func withoutTap(_ text: String) -> String { Self.lines(text).filter { !$0.contains(Self.marker) }.joined(separator: "\n") }

    private func withTap(_ text: String) -> String {
        var lines = Self.lines(withoutTap(text))
        guard let place = lines.firstIndex(of: Self.reading) else { return text }
        let hook = "\"\(helper.path)\""
        lines.insert("[ -x \(hook) ] && printf \"%s\" \"$input\" | \(hook) StatusLine >/dev/null 2>&1 & \(Self.marker)", at: place + 1)
        return lines.joined(separator: "\n")
    }

    // MARK: Files

    private struct Edit {
        let file: URL
        /// `nil` when there is no file yet.
        let old: Data?
        let new: Data
    }

    private func editsToConnect() throws(Problem) -> [Edit] {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw Problem("Claude Code was not found. Install it, open it once and try again.")
        }
        let settings = try settings()
        var edits = [try edit(settings, into: try withHooks(settings))]
        if let script = try statusScript(settings) {
            let new = Data(withTap(script.text).utf8)
            let isSound = try withTemporary(new) { Self.run("/bin/bash", ["-n", $0.path])?.status == 0 }
            guard isSound else { throw Problem("\(short(script.file)) would stop working with the line that VitalNotch needs, so nothing was changed.") }
            edits.append(Edit(file: script.file, old: Data(script.text.utf8), new: new))
        }
        return edits
    }

    private func editsToDisconnect() throws(Problem) -> [Edit] {
        let settings = try settings()
        var edits = [try edit(settings, into: withoutHooks(settings))]
        if let script = try statusScript(settings) { edits.append(Edit(file: script.file, old: Data(script.text.utf8), new: Data(withoutTap(script.text).utf8))) }
        return edits
    }

    private func edit(_ settings: JSON, into new: JSON) throws(Problem) -> Edit {
        let old = try read(settingsFile)
        // Somebody may like other spaces than ours. Without a real change the file stays as it is.
        if new == settings { return Edit(file: settingsFile, old: old ?? Data(), new: old ?? Data()) }
        let data = Data((new.written() + "\n").utf8)
        guard JSON(data) == new else { throw Problem("The new settings would not be valid, so nothing was changed.") }
        return Edit(file: settingsFile, old: old, new: data)
    }

    /// Swaps the file in one step, so an interruption never leaves half of it. The copy keeps permissions and extended
    /// attributes, and a link keeps pointing to the same file.
    private func apply(_ edit: Edit) throws(Problem) -> [String] {
        guard edit.old != edit.new else { return ["unchanged  \(edit.file.path)"] }
        let files = FileManager.default, real = edit.file.resolvingSymlinksInPath(), draft = URL(fileURLWithPath: real.path + ".vitalnotch-new")
        var report = ["updated    \(edit.file.path)"]
        do {
            try? files.removeItem(at: draft)
            if edit.old != nil {
                let backup = freeName(edit.file.path + ".vitalnotch-" + Self.stamp())
                try files.copyItem(at: real, to: backup)
                try files.copyItem(at: real, to: draft)
                report.append("backup     \(backup.path)")
            } else {
                files.createFile(atPath: draft.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            defer { try? files.removeItem(at: draft) }
            try edit.new.write(to: draft)
            // Claude Code saves its settings too, and that change must not get lost.
            guard try read(edit.file) == edit.old else { throw Problem("\(short(edit.file)) changed in the meantime. Try again.") }
            guard rename(draft.path, real.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem("\(short(edit.file)) could not be saved. \(error.localizedDescription)")
        }
        return report
    }

    /// Writes a new file instead of copying the old one, which may carry the mark of a download that macOS stops.
    private func install(_ program: Data) throws(Problem) {
        let draft = URL(fileURLWithPath: helper.path + ".new"), files = FileManager.default
        do {
            try files.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? files.removeItem(at: draft)
            guard files.createFile(atPath: draft.path, contents: program, attributes: [.posixPermissions: 0o755]), rename(draft.path, helper.path) == 0
            else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            throw Problem("The helper could not be saved in \(short(helper.deletingLastPathComponent())). \(error.localizedDescription)")
        }
    }

    private func read(_ file: URL) throws(Problem) -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do { return try Data(contentsOf: file) } catch { throw Problem("\(short(file)) could not be read. \(error.localizedDescription)") }
    }

    /// Every profile shares one helper, so it stays while another one uses it.
    private func isUsedElsewhere() -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [], own = settingsFile.resolvingSymlinksInPath().path
        return names.filter { $0.hasPrefix(".claude") }.contains { name in
            let other = home.appendingPathComponent("\(name)/settings.json")
            guard other.resolvingSymlinksInPath().path != own, let data = try? Data(contentsOf: other), let settings = JSON(data) else { return false }
            return countHooks(settings) > 0
        }
    }

    private func short(_ file: URL) -> String { file.path.hasPrefix(home.path + "/") ? "~" + file.path.dropFirst(home.path.count) : file.path }

    private func freeName(_ start: String) -> URL {
        var name = "\(start).bak", count = 1
        while FileManager.default.fileExists(atPath: name) {
            count += 1
            name = "\(start)-\(count).bak"
        }
        return URL(fileURLWithPath: name)
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func withTemporary<T>(_ data: Data, _ body: (URL) -> T) throws(Problem) -> T {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vitalnotch-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Problem("There is no room for temporary files.")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        return body(file)
    }

    // MARK: Programs

    /// Without an answer there is nothing to compare, and the version is only a courtesy.
    private func checkVersion() throws(Problem) {
        guard let claude, let output = Self.run(claude.path, ["--version"])?.output else { return }
        let version = String(output.prefix { $0.isNumber || $0 == "." })
        guard version.split(separator: ".").count == 3, version.compare(Self.oldest, options: .numeric) == .orderedAscending else { return }
        throw Problem("Claude Code \(version) is too old. Update it to \(Self.oldest) or later and try again.")
    }

    /// `nil` if the program does not start or takes too long.
    private static func run(_ program: String, _ arguments: [String]) -> (status: Int32, output: String)? {
        let process = Process(), pipe = Pipe(), ended = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        // A program made with Node looks for `node`, which usually sits next to it.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (program as NSString).deletingLastPathComponent + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { process.terminate() } }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        ended.wait()
        return process.terminationReason == .exit ? (process.terminationStatus, String(decoding: output, as: UTF8.self)) : nil
    }
}
