import Foundation

/// What the mascot is doing. One mascot stands for every session, showing the most urgent thing.
public enum Mood: String, CaseIterable, Sendable {
    case sleeping, thinking, working, overloaded, waiting, done
}

/// State of every Claude Code session, built only from hook events.
public struct SessionBoard: Sendable {
    public enum Phase: String, Sendable { case thinking, working, done }

    public struct Request: Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var agentID: String?
        public var tool: String?
        public var detail: String?
        public var extras: [String] = []
        public var isComplete = true
        /// Nobody waits for an answer from here any more, so the next turn of the session may drop it.
        public var isReleased = false
        /// Where it would run. The same command does different things in different folders.
        public var folder: String?
        public var askedAt: Date
        /// Asks for an answer in words, which only the session itself can take.
        public var isQuestion: Bool { tool.map(SessionBoard.questionTools.contains) ?? false }
    }

    public struct Session: Equatable, Sendable {
        public var id: String
        public var project: String
        /// Tells apart sessions that work on the same project.
        public var worktree: String?
        public var pid: Int32
        public var jobID: String?
        public var hostBundleID: String?
        public var phase: Phase
        public var since: Date
        public var requests: [Request] = []
        public var needsUser: Bool { !requests.isEmpty }
        public var title: String { worktree.map { "\(project) · \($0)" } ?? project }
    }

    /// How long the mascot celebrates before going back to sleep.
    public static let celebration: TimeInterval = 8
    /// This many busy sessions at once make the mascot put on the helmet.
    public static let overload = 3
    /// Tools whose whole purpose is asking the user something.
    static let questionTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]
    /// `PreToolUse` runs just before `PermissionRequest` and may be delivered after it.
    static let reorderWindow: TimeInterval = 2

    public private(set) var sessions: [String: Session] = [:]

    public init() {}

    public var waiting: [Session] {
        sessions.values.filter(\.needsUser).sorted { $0.requests[0].askedAt < $1.requests[0].askedAt }
    }

    public mutating func apply(_ event: HookEvent, at now: Date) {
        if event.name == "SessionEnd" {
            sessions[event.sessionID] = nil
            return
        }
        guard let phase = nextPhase(for: event) else { return }
        var session = sessions[event.sessionID] ?? Session(
            id: event.sessionID, project: "", pid: event.pid, jobID: event.jobID, hostBundleID: event.hostBundleID, phase: phase, since: now)
        if let cwd = event.cwd {
            session.project = Self.projectName(cwd)
            session.worktree = Self.worktreeName(cwd)
        }
        if event.pid > 0 { session.pid = event.pid }
        if let host = event.hostBundleID { session.hostBundleID = host }
        updateRequests(&session, event, now)
        if session.phase != phase {
            session.phase = phase
            session.since = now
        }
        sessions[event.sessionID] = session
    }

    private func nextPhase(for event: HookEvent) -> Phase? {
        let current = sessions[event.sessionID]?.phase
        switch event.name {
        case "UserPromptSubmit": return .thinking
        case "PreToolUse", "PermissionRequest": return .working
        case "PostToolBatch", "PermissionDenied": return current ?? .working
        case "Notification": return current ?? .working
        case "Stop", "StopFailure", "Interrupt": return .done
        default: return nil
        }
    }

    private func updateRequests(_ session: inout Session, _ event: HookEvent, _ now: Date) {
        var request = Request(agentID: event.agentID, tool: event.tool, detail: event.detail, extras: event.extras,
                              isComplete: event.isComplete, folder: event.cwd, askedAt: now)
        // Only a permission can be answered from here.
        request.isReleased = event.name != "PermissionRequest"
        switch event.name {
        case "PermissionRequest":
            session.requests.append(request)
        case "PreToolUse":
            // The same agent moving on to another tool means the earlier question was answered.
            session.requests.removeAll {
                $0.agentID == event.agentID && now.timeIntervalSince($0.askedAt) > Self.reorderWindow
            }
            if let tool = event.tool, Self.questionTools.contains(tool) { session.requests.append(request) }
        case "PostToolBatch":
            session.requests.removeAll { $0.agentID == event.agentID }
        case "PermissionDenied":
            session.requests.removeAll { $0.agentID == event.agentID && $0.tool == event.tool && $0.detail == event.detail && $0.extras == event.extras }
        case "Notification":
            // Covers prompts without a PermissionRequest, such as a sandboxed network call.
            if ["elicitation_response", "elicitation_complete"].contains(event.notificationType) {
                session.requests.removeAll { $0.tool == nil }
            } else if session.requests.isEmpty {
                session.requests.append(request)
            }
        case "Interrupt":
            session.requests.removeAll()
        default:
            // A subagent in the background goes on waiting when the main conversation ends its turn or gets a new prompt.
            session.requests.removeAll { $0.agentID == event.agentID || $0.isReleased }
        }
    }

    /// Claude Code stopped waiting for an answer from here. The prompt in the terminal may still be there.
    public mutating func release(_ request: UUID) {
        for (id, session) in sessions {
            for i in session.requests.indices where session.requests[i].id == request { sessions[id]?.requests[i].isReleased = true }
        }
    }

    /// Claude Code has no event for "the user approved", so the app checks whether the command started.
    public mutating func clearRequests(where answered: (Session, Request) -> Bool) {
        for (id, session) in sessions where session.needsUser {
            sessions[id]?.requests.removeAll { answered(session, $0) }
        }
    }

    /// For a request that the user has just answered from here.
    public mutating func resolve(_ request: UUID) {
        for id in sessions.keys { sessions[id]?.requests.removeAll { $0.id == request } }
    }

    /// Most urgent first: who needs the user, then who is busy, then who finished last.
    public var ranked: [Session] {
        func rank(_ s: Session) -> Int { s.needsUser ? 0 : s.phase == .done ? 2 : 1 }
        return sessions.values.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.needsUser { return (a.requests[0].askedAt, a.id) < (b.requests[0].askedAt, b.id) }
            return (a.since, a.id) > (b.since, b.id)
        }
    }

    /// Forgets sessions whose process is gone, for example after closing the terminal window.
    public mutating func prune(isAlive: (Int32) -> Bool) {
        sessions = sessions.filter { $0.value.pid <= 0 || isAlive($0.value.pid) }
    }

    public func mood(at now: Date) -> Mood {
        if sessions.values.contains(where: \.needsUser) { return .waiting }
        let busy = sessions.values.filter { $0.phase != .done }
        if busy.count >= Self.overload { return .overloaded }
        if busy.contains(where: { $0.phase == .working }) { return .working }
        if !busy.isEmpty { return .thinking }
        return celebrationEnd(after: now) == nil ? .sleeping : .done
    }

    /// When the mood will change without a new event, so the app can set one timer instead of polling.
    public func celebrationEnd(after now: Date) -> Date? {
        sessions.values.filter { $0.phase == .done }
            .map { $0.since.addingTimeInterval(Self.celebration) }
            .filter { $0 > now }.max()
    }

    private static let worktrees = "/.claude/worktrees/"

    /// `…/vitalnotch/.claude/worktrees/fix-login` reads better as `vitalnotch`.
    static func projectName(_ path: String) -> String {
        let root = path.range(of: worktrees).map { String(path[..<$0.lowerBound]) } ?? path
        return Story.name(URL(fileURLWithPath: root).lastPathComponent)
    }

    static func worktreeName(_ path: String) -> String? {
        path.range(of: worktrees).flatMap { path[$0.upperBound...].split(separator: "/").first.map { Story.name(String($0)) } }
    }
}
