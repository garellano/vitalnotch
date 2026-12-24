import Foundation

/// The four pictures of the notch, and the panel behind each one.
public enum Subject: String, CaseIterable, Sendable {
    case cpu, memory, sessions, usage

    public var name: String {
        switch self {
        case .cpu: "Processor"
        case .memory: "Memory"
        case .sessions: "Claude sessions"
        case .usage: "Claude usage"
        }
    }
}

/// What the user can do from a panel. Nothing here can stop a process or allow something for later.
public enum Action: Equatable, Sendable {
    case allow(UUID), deny(UUID)
    case goToSession(String)
    case openUsagePage, openActivityMonitor
    /// Add the hooks of VitalNotch to Claude Code.
    case connect
    /// Follow one session through memory and cores. `nil` shows everyone again.
    case follow(String?)
}

/// The content of a panel: plain values, so it can be compared, tested and drawn anywhere.
public struct Detail: Equatable, Sendable {
    public enum Tone: Sendable { case plain, good, caution, critical }

    public struct Segment: Equatable, Sendable {
        public enum Role: Sendable { case tests, claude, app, other, free, followed, dimmed }
        public var name: String
        public var value: Int
        public var role: Role
    }

    public struct Button: Equatable, Sendable {
        public var title: String
        public var action: Action
        public var isPrimary = false
        public var isEnabled = true
    }

    public struct Row: Equatable, Sendable {
        public var mood: Mood?
        public var title: String
        public var note: String
        public var action: Action?
        public var isSelected = false
    }

    public enum Block: Equatable, Sendable {
        case text(String)
        /// One box each. They scroll together when they are long.
        case code([String])
        case bar([Segment])
        case cores(CPUSampler.Sample, history: [Double?])
        case meter(name: String, note: String, percent: Double, tone: Tone, mark: Double?)
        case row(Row)
        case buttons([Button])
    }

    public var title: String
    public var tone: Tone
    public var blocks: [Block]
}
