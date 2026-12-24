import Foundation

/// How far VitalNotch got with Claude Code.
public enum Connection: Equatable, Sendable {
    case off, connecting, on
    /// Just now. Without a status line the weekly usage stays unknown.
    case fresh(hasUsage: Bool)
    /// Could not connect, or could not disconnect, and why.
    case failed(String), stuck(String)
}

/// Everything the panels can talk about, at one moment.
public struct Snapshot {
    public var now: Date
    public var cpu = CPUSampler.Sample(cores: [], performanceCores: 0)
    public var history = History()
    public var memory = MemorySample(usedBytes: 0, totalBytes: 0)
    public var swapIsGrowing = false
    public var week: UsageLimit?
    public var fiveHours: UsageLimit?
    public var board = SessionBoard()
    public var census: Census?
    /// The session being followed through memory and cores.
    public var followed: String?
    /// Requests that can still be answered from here.
    public var answerable: Set<UUID> = []
    /// False during the first moment of a question, so a stray click cannot approve it.
    public var isArmed = true
    public var connection = Connection.on

    public init(now: Date) { self.now = now }
}

/// Turns numbers into a short answer: what is going on, who causes it, what to do about it.
public enum Story {
    static let maxRows = 6

    public static func tell(_ subject: Subject, _ s: Snapshot) -> Detail {
        switch subject {
        case .cpu: cpu(s)
        case .memory: memory(s)
        case .sessions: sessions(s)
        case .usage: usage(s)
        }
    }

    // MARK: Processor

    private static func cpu(_ s: Snapshot) -> Detail {
        let count = s.cpu.cores.count, load = s.cpu.total
        let busy = Int((load / 100 * Double(count)).rounded())
        let tone: Detail.Tone = load > 85 ? .critical : load > 60 ? .caution : .good
        let known = s.census.flatMap { $0.measuredCores ? $0 : nil }
        let top = known.flatMap { largest($0) { $0.cores } }
        let title: String = if load < 30 {
            "Plenty of room"
        } else if let top, top.load.cores >= 1 {
            "\(top.owner.name) \(top.owner == .tests ? "keep" : "keeps") \(min(busy, Int(top.load.cores.rounded()))) of \(count) cores busy"
        } else {
            "\(busy) of \(count) cores busy"
        }
        var blocks: [Detail.Block] = []
        if let line = followedLine(s) { blocks.append(.text(line)) } else if load < 30 { blocks.append(.text("\(busy) of \(count) cores busy")) }
        if let known { blocks.append(.bar(segments(s, known, total: count, used: busy) { $0.cores })) }
        blocks.append(.cores(s.cpu, history: s.history.bars(24, at: s.now)))
        blocks += testRows(s) { "\(oneDecimal($0.cores)) cores" }
        blocks.append(.buttons(footer(s)))
        return Detail(title: title, tone: tone, blocks: blocks)
    }

    // MARK: Memory

    private static func memory(_ s: Snapshot) -> Detail {
        let total = gigabytes(s.memory.totalBytes), used = min(total, gigabytes(s.memory.usedBytes))
        let top = s.census.flatMap { largest($0) { Double($0.bytes) } }
        let culprit = top.map { ", and \($0.owner == .tests ? "tests use" : "\($0.owner.name) uses") the most" } ?? ""
        let (title, tone): (String, Detail.Tone) = switch s.memory.level {
        case .light, .fine: ("Plenty of room", .good)
        case .caution: ("Getting full\(culprit)", .caution)
        case .critical: ("Almost full\(culprit)", .critical)
        }
        var blocks: [Detail.Block] = [.text(followedLine(s) ?? "\(used) of \(total) GB in use")]
        if let census = s.census { blocks.append(.bar(segments(s, census, total: total, used: used) { Double($0.bytes) })) }
        let scale = s.census.map { byteScale($0, used: s.memory.usedBytes) } ?? 1
        blocks += testRows(s) { "\(oneDecimal(Double($0.bytes) * scale / 1_073_741_824)) GB" }
        if s.swapIsGrowing {
            blocks.append(.row(.init(title: "Spilling to disk", note: "\(oneDecimal(Double(s.memory.swapUsedBytes) / 1_073_741_824)) GB and rising")))
        }
        blocks.append(.buttons(footer(s)))
        return Detail(title: title, tone: tone, blocks: blocks)
    }

    // MARK: Sessions

    private static func sessions(_ s: Snapshot) -> Detail {
        let ranked = s.board.ranked
        if let detail = connecting(s), ranked.isEmpty { return detail }
        let question = question(s)
        guard let first = question?.session ?? ranked.first else {
            return Detail(title: "No Claude sessions", tone: .plain, blocks: [.text("Sessions show up here when they do something.")])
        }
        var detail = Detail(title: "", tone: .plain, blocks: [])
        if let request = question?.request {
            detail.title = "\(first.title) needs you"
            detail.tone = .caution
            detail.blocks = ask(first, request, s)
        } else {
            let busy = ranked.filter { $0.phase != .done }
            detail.title = busy.isEmpty ? "All quiet" : busy.count > 1 ? "\(busy.count) sessions working"
                : "\(busy[0].title) is \(busy[0].phase == .thinking ? "thinking" : "working")"
            detail.tone = busy.count >= SessionBoard.overload ? .caution : .good
        }
        let listed = ranked.filter { $0.id != first.id || !first.needsUser }
        detail.blocks += listed.prefix(maxRows).map { session in
            .row(.init(mood: mood(of: session, s.now), title: session.title, note: note(session, s),
                       action: .follow(s.followed == session.id ? nil : session.id), isSelected: s.followed == session.id))
        }
        if listed.count > maxRows { detail.blocks.append(.text("and \(listed.count - maxRows) more")) }
        if let id = s.followed, let session = s.board.sessions[id] {
            if let census = s.census {
                let total = gigabytes(s.memory.totalBytes), used = min(total, gigabytes(s.memory.usedBytes))
                detail.blocks.append(.text("Memory used by \(session.title), in GB"))
                detail.blocks.append(.bar(segments(s, census, total: total, used: used) { Double($0.bytes) }))
                if census.measuredCores {
                    let count = s.cpu.cores.count, busy = Int((s.cpu.total / 100 * Double(count)).rounded())
                    detail.blocks.append(.text("Cores it keeps busy"))
                    detail.blocks.append(.bar(segments(s, census, total: count, used: busy) { $0.cores }))
                }
            }
            if id != first.id || !first.needsUser {
                detail.blocks.append(.buttons([.init(title: "Go to session", action: .goToSession(id))]))
            }
        }
        return detail
    }

    /// `nil` once Claude Code is connected and there is nothing to say about it.
    private static func connecting(_ s: Snapshot) -> Detail? {
        func offer(_ title: String) -> Detail.Block { .buttons([.init(title: title, action: .connect, isPrimary: true)]) }
        return switch s.connection {
        case .on: nil
        case .off: Detail(title: "Not connected to Claude Code", tone: .plain, blocks: [
                .text("Connect it, and the mascot follows your sessions and tells you when one needs you."),
                .text("This adds hooks to the settings of Claude Code and keeps a copy of the file. Right-click the notch to undo it."), offer("Connect")])
        case .connecting: Detail(title: "Connecting to Claude Code", tone: .plain, blocks: [.text("This takes a moment.")])
        case .fresh(let hasUsage): Detail(title: "Connected to Claude Code", tone: .good, blocks: [
                .text("Sessions show up here when they do something. Restart the ones that were already open.")]
                + (hasUsage ? [] : [.text("Your weekly usage also needs a status line. The page of VitalNotch on GitHub explains how to add one.")]))
        case .failed(let reason): Detail(title: "Could not connect", tone: .caution, blocks: [.text(name(reason)), offer("Try again")])
        case .stuck(let reason): Detail(title: "Could not disconnect", tone: .caution, blocks: [.text(name(reason))])
        }
    }

    /// The question on top: the oldest one that can be answered from here. One that was approved in the terminal
    /// stays on the board while its tool runs, and must not hide somebody who is still waiting.
    public static func question(_ s: Snapshot) -> (session: SessionBoard.Session, request: SessionBoard.Request)? {
        let all = s.board.waiting.flatMap { session in session.requests.map { (session: session, request: $0) } }
        return all.filter { s.answerable.contains($0.request.id) }.min { $0.request.askedAt < $1.request.askedAt } ?? all.first
    }

    private static func ask(_ session: SessionBoard.Session, _ request: SessionBoard.Request, _ s: Snapshot) -> [Detail.Block] {
        let seconds = s.now.timeIntervalSince(request.askedAt), wait = seconds < 10 ? "Waiting" : "Waiting \(duration(seconds))"
        let go = Detail.Button(title: "Go to session", action: .goToSession(session.id))
        guard !request.isQuestion, request.tool != nil else {
            return [.text("\(wait) for your answer"), .buttons([.init(title: go.title, action: go.action, isPrimary: true)])]
        }
        // One box each. In a list, the end of a long value could look like a field of its own.
        let boxes = ([request.detail].compactMap { $0 } + request.extras).map(marked).filter { !$0.isEmpty }
        let folder = request.folder.map { "\nin \(name(($0 as NSString).abbreviatingWithTildeInPath))" } ?? ""
        var blocks: [Detail.Block] = [.text("\(wait) for permission to use \(name(request.tool ?? "a tool"))\(folder)")]
        if !boxes.isEmpty { blocks.append(.code(boxes)) }
        if !request.isComplete { blocks.append(.text("Some of it cannot be shown here. Read it in the session before you allow it.")) }
        var buttons: [Detail.Button] = []
        if s.answerable.contains(request.id) {
            if request.isComplete { buttons.append(.init(title: "Allow once", action: .allow(request.id), isPrimary: true, isEnabled: s.isArmed)) }
            buttons.append(.init(title: "Deny", action: .deny(request.id), isEnabled: s.isArmed))
        }
        return blocks + [.buttons(buttons + [go])]
    }

    private static func mood(of session: SessionBoard.Session, _ now: Date) -> Mood {
        if session.needsUser { return .waiting }
        switch session.phase {
        case .thinking: return .thinking
        case .working: return .working
        case .done: return now.timeIntervalSince(session.since) < 600 ? .done : .sleeping
        }
    }

    private static func note(_ session: SessionBoard.Session, _ s: Snapshot) -> String {
        let time = s.now.timeIntervalSince(session.since)
        // Counting single seconds would redraw the row all the time and tell nobody anything.
        func lasting(_ what: String, _ seconds: Double) -> String { seconds < 10 ? what : "\(what), \(duration(seconds))" }
        if session.needsUser { return lasting("needs you", s.now.timeIntervalSince(session.requests[0].askedAt)) }
        switch session.phase {
        case .thinking: return lasting("thinking", time)
        case .working: return lasting(s.census?.tests.contains { $0.sessionPID == session.pid } == true ? "running tests" : "working", time)
        case .done: return time < 10 ? "just finished" : "finished \(duration(time)) ago"
        }
    }

    // MARK: Usage

    private static func usage(_ s: Snapshot) -> Detail {
        guard let week = s.week else {
            if let detail = connecting(s) { return detail }
            return Detail(title: "No usage yet", tone: .plain, blocks: [
                .text("It arrives with a reply from Claude Code, through your status line. If you just added one, let VitalNotch look for it."),
                .buttons([.init(title: "Look for it", action: .connect, isPrimary: true), .init(title: "Open usage page", action: .openUsagePage)])])
        }
        let used = week.percent(at: s.now), tone = tone(.weeklyUsage(percent: used))
        var detail = Detail(title: "", tone: tone, blocks: [])
        switch week.outlook(at: s.now, .week) {
        case .spent: (detail.title, detail.tone) = ("Nothing left until \(moment(week.resetsAt, from: s.now))", .critical)
        case .runsOut(let end): (detail.title, detail.tone) = ("At this pace, you run out \(roughly(end, from: s.now))", max(tone, .caution))
        case .lasts: detail.title = "At this pace, it lasts the week"
        case .tooEarly: detail.title = week.restartedAt == nil ? "The week has just started" : "Your limit was reset this week"
        }
        let elapsed = week.elapsed(at: s.now, .week) * 100
        let reset = s.now < week.resetsAt
        detail.blocks.append(.meter(name: "Week", note: "\(Int(used.rounded()))% used" + (reset ? ", resets \(moment(week.resetsAt, from: s.now))" : ""),
                                    percent: used, tone: tone, mark: reset ? elapsed : nil))
        if reset { detail.blocks.append(.text("The white line is now: \(Int(elapsed.rounded()))% of the week has passed")) }
        if let limit = s.fiveHours, s.now < limit.resetsAt {
            detail.blocks.append(.meter(name: "5 hours", note: "\(Int(limit.percent.rounded()))% used, resets \(moment(limit.resetsAt, from: s.now))",
                                        percent: limit.percent, tone: self.tone(.weeklyUsage(percent: limit.percent)), mark: nil))
        }
        detail.blocks.append(.buttons([.init(title: "Open usage page", action: .openUsagePage)]))
        return detail
    }

    private static func tone(_ level: Level) -> Detail.Tone {
        switch level {
        case .light, .fine: .good
        case .caution: .caution
        case .critical: .critical
        }
    }

    // MARK: Shares

    private static func largest(_ census: Census, _ value: (Census.Load) -> Double) -> (owner: Census.Owner, load: Census.Load)? {
        census.owners.max { (value($0.value), $0.key.name) < (value($1.value), $1.key.name) }.map { ($0.key, $0.value) }
    }

    /// macOS counts the memory of a process before compression, so the sum can exceed what is
    /// really in use. Everyone shrinks by the same factor, which keeps the proportions right.
    private static func byteScale(_ census: Census, used: UInt64) -> Double {
        let sum = census.owners.values.reduce(0.0) { $0 + Double($1.bytes) }
        return sum > Double(used) ? Double(used) / sum : 1
    }

    /// Splits `total` whole units among the owners. The parts always add up to `total`.
    static func segments(_ s: Snapshot, _ census: Census, total: Int, used: Int, _ value: (Census.Load) -> Double) -> [Detail.Segment] {
        let unit = value(.init(bytes: 1_073_741_824, cores: 1))
        let owners = census.owners.mapValues { value($0) / unit }
        let scale = min(1, Double(used) / max(owners.values.reduce(0, +), 0.001))
        func whole(_ amount: Double) -> Int { Int((amount * scale).rounded()) }

        if let id = s.followed, let session = s.board.sessions[id] {
            let share = min(used, whole((census.sessions[session.pid].map(value) ?? 0) / unit))
            return [.init(name: session.project, value: share, role: .followed), .init(name: "Others", value: used - share, role: .dimmed),
                    .init(name: "Free", value: total - used, role: .dimmed)].filter { $0.value > 0 }
        }
        let apps = owners.filter { if case .app = $0.key { true } else { false } }
            .sorted { ($0.value, $1.key.name) > ($1.value, $0.key.name) }.prefix(2)
        var left = used, parts: [Detail.Segment] = []
        func add(_ name: String, _ amount: Double, _ role: Detail.Segment.Role) {
            let share = min(left, whole(amount))
            guard share > 0 else { return }
            left -= share
            parts.append(.init(name: name, value: share, role: role))
        }
        add("Tests", owners[.tests] ?? 0, .tests)
        add("Claude", owners[.claude] ?? 0, .claude)
        for app in apps { add(app.key.name, app.value, .app) }
        if left > 0 { parts.append(.init(name: "Other", value: left, role: .other)) }
        if total > used { parts.append(.init(name: "Free", value: total - used, role: .free)) }
        return parts
    }

    private static func followedLine(_ s: Snapshot) -> String? {
        s.followed.flatMap { s.board.sessions[$0] }.map { "Only what \($0.title) uses" }
    }

    private static func testRows(_ s: Snapshot, _ amount: (Census.Load) -> String) -> [Detail.Block] {
        let followed = s.followed.flatMap { s.board.sessions[$0]?.pid }
        return (s.census?.tests ?? []).filter { followed == nil || $0.sessionPID == followed }.prefix(3).map { run in
            let session = run.sessionPID.flatMap { pid in s.board.sessions.values.first { $0.pid == pid } }
            let who = [run.project, run.sessionPID == nil ? "" : "by Claude"].filter { !$0.isEmpty }.joined(separator: ", ")
            return .row(.init(title: run.count > 1 ? "\(run.runner) ×\(run.count)" : run.runner,
                              note: [who, amount(run.load)].filter { !$0.isEmpty }.joined(separator: " · "),
                              action: session.map { .follow(s.followed == $0.id ? nil : $0.id) }))
        }
    }

    private static func footer(_ s: Snapshot) -> [Detail.Button] {
        let monitor = Detail.Button(title: "Activity Monitor", action: .openActivityMonitor)
        guard let id = s.followed, s.board.sessions[id] != nil else { return [monitor] }
        return [.init(title: "Go to session", action: .goToSession(id)), .init(title: "Show everyone", action: .follow(nil))]
    }

    // MARK: Words

    private static func gigabytes(_ bytes: UInt64) -> Int { Int((Double(bytes) / 1_073_741_824).rounded()) }
    private static func oneDecimal(_ value: Double) -> String { String(format: "%.1f", value) }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s / 10 * 10) s" : s < 3600 ? "\(s / 60) min" : s < 86_400 ? "\(s / 3600) h" : "\(s / 86_400) d"
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// `Fri 9:00 AM`, or just the time when it is today.
    static func moment(_ date: Date, from now: Date) -> String {
        format(date, Calendar.current.isDate(date, inSameDayAs: now) ? "h:mm a" : "EEE h:mm a")
    }

    /// A forecast is never exact, so it does not pretend to be: `today around 4 PM`, `Thursday evening`.
    static func roughly(_ date: Date, from now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "today around \(format(date, "h a"))" }
        let part = switch calendar.component(.hour, from: date) {
        case 5..<12: "morning"
        case 12..<17: "afternoon"
        case 17..<21: "evening"
        default: "night"
        }
        return "\(format(date, "EEEE")) \(part)"
    }

    /// Letters of Cyrillic and Greek that look like the ones of English.
    private static let twins = Set("аеорсухіјѕһԁԛԝАВЕКМНОРСТУХІЈЅԚԜονρυκΑΒΕΖΗΙΚΜΝΟΡΤΥΧ".unicodeScalars)

    /// Twins in words that could be read as English, such as `docker` with a Cyrillic `о`. One letter that English
    /// does not have gives a word away, so text that is really in another language stays as it is.
    private static func impostors(in text: [Unicode.Scalar]) -> Set<Int> {
        func isForeign(_ scalar: Unicode.Scalar) -> Bool { (0x370...0x52F).contains(scalar.value) && !twins.contains(scalar) }
        guard text.contains(where: twins.contains) else { return [] }
        let isEnglish = !text.contains(where: isForeign)
        var found = Set<Int>()
        // A chunk has no spaces, like an address. A word has only letters.
        for chunk in text.indices.split(whereSeparator: { text[$0].properties.isWhitespace }) {
            let hasEnglish = isEnglish || text[chunk.first!] == "-" || chunk.contains { text[$0].isASCII && (text[$0].properties.isAlphabetic || text[$0].properties.numericType != nil) }
            guard hasEnglish else { continue }
            for word in chunk.split(whereSeparator: { !text[$0].properties.isAlphabetic }) where word.allSatisfy({ text[$0].isASCII || twins.contains(text[$0]) }) {
                found.formUnion(word.filter { !text[$0].isASCII })
            }
        }
        return found
    }

    /// Characters that print nothing, that reverse the text after them or that pass for others could hide part of a command.
    static func visible(_ text: String) -> String {
        // The usual case, and this runs each time that the panel is drawn.
        if text.utf8.allSatisfy({ (0x20..<0x7F).contains($0) || $0 == 0x0A || $0 == 0x09 }) { return text }
        var result = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars), impostors = impostors(in: scalars)
        for (i, scalar) in scalars.enumerated() {
            let isHidden = switch scalar.properties.generalCategory {
            case .control: scalar != "\n" && scalar != "\t"
            case .format, .lineSeparator, .paragraphSeparator, .unassigned, .privateUse: true
            case .spaceSeparator: scalar != " "
            // Fillers and variation selectors, and the empty Braille pattern, which has a category of its own.
            // The object placeholder looks like a space, and the arrow and the open box are marks of the panel.
            default: scalar.properties.isDefaultIgnorableCodePoint || impostors.contains(i)
                || ["\u{2800}", "\u{FFFC}", "↵", "␣"].contains(scalar) || signs.contains(scalar)
            }
            if isHidden {
                // One by one: adding them together copies everything before them.
                for mark in "⟨U+\(String(scalar.value, radix: 16, uppercase: true))⟩".unicodeScalars { result.append(mark) }
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// They look like `-`, `/`, `:` and `;`, but no program reads them that way.
    private static let signs: Set<Unicode.Scalar> = ["\u{2010}", "\u{2011}", "\u{2212}", "\u{2215}", "\u{2044}", "\u{A789}", "\u{2236}", "\u{37E}"]

    /// Without a mark, a new line looks like the rest of a long one, such as a comment.
    private static func marked(_ text: String) -> String {
        var shown = visible(text).replacingOccurrences(of: "\n", with: "↵\n", options: .literal)
        // Nothing comes after the last space to give it away.
        if let last = shown.unicodeScalars.last, last == " " || last == "\t" {
            shown.unicodeScalars.removeLast()
            shown += last == " " ? "␣" : "⟨U+9⟩"
        }
        return shown
    }

    /// For names, which never have a reason to contain a line break.
    static func name(_ text: String) -> String { visible(text).replacingOccurrences(of: "\n", with: "↵", options: .literal) }
}

private func max(_ a: Detail.Tone, _ b: Detail.Tone) -> Detail.Tone { a == .critical || b == .critical ? .critical : b == .caution ? b : a }
