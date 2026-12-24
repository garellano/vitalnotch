import Foundation

/// JSON that keeps the order of the keys and the spelling of every text and number, so editing a file that belongs to
/// somebody else changes nothing but the edit. It is written with the same spaces as Claude Code uses.
enum JSON: Equatable {
    struct Member: Equatable {
        var key: String
        var value: JSON
    }

    case object([Member])
    case array([JSON])
    /// A text with its quotes, a number, `true`, `false` or `null`.
    case scalar(String)

    init?(_ data: Data) {
        // Foundation decides what is valid and how deep it may go. The reader only has to follow.
        guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else { return nil }
        var reader = Reader(bytes: Array(data))
        guard let value = reader.value(), reader.isAtEnd else { return nil }
        self = value
    }

    static func text(_ text: String) -> JSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return .scalar((try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"")
    }

    var text: String? {
        guard case .scalar(let raw) = self else { return nil }
        return Self.plain(raw)
    }

    subscript(key: String) -> JSON? {
        get {
            guard case .object(let members) = self else { return nil }
            return members.last { Self.plain($0.key) == key }?.value
        }
        set {
            guard case .object(var members) = self else { return }
            let place = members.lastIndex { Self.plain($0.key) == key }
            switch (place, newValue) {
            case (let place?, let value?): members[place].value = value
            case (let place?, nil): members.remove(at: place)
            case (nil, let value?):
                guard case .scalar(let raw) = Self.text(key) else { return }
                members.append(Member(key: raw, value: value))
            case (nil, nil): return
            }
            self = .object(members)
        }
    }

    func written(_ margin: String = "") -> String {
        let inner = margin + "  "
        func block(_ open: String, _ lines: [String], _ close: String) -> String {
            lines.isEmpty ? open + close : "\(open)\n" + lines.map { inner + $0 }.joined(separator: ",\n") + "\n\(margin)\(close)"
        }
        return switch self {
        case .object(let members): block("{", members.map { "\($0.key): \($0.value.written(inner))" }, "}")
        case .array(let values): block("[", values.map { $0.written(inner) }, "]")
        case .scalar(let raw): raw
        }
    }

    private static func plain(_ raw: String) -> String? {
        guard raw.first == "\"" else { return nil }
        guard raw.utf8.contains(UInt8(ascii: "\\")) else { return String(raw.dropFirst().dropLast()) }
        return (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)) as? String
    }

    private struct Reader {
        let bytes: [UInt8]
        private var at = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        var isAtEnd: Bool {
            mutating get {
                skipSpace()
                return at == bytes.count
            }
        }

        private static let space = Set(" \t\r\n".utf8), end = Set(" \t\r\n,]}".utf8)
        private static let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")

        private mutating func skipSpace() { while at < bytes.count, Self.space.contains(bytes[at]) { at += 1 } }

        private mutating func take(_ character: Character) -> Bool {
            skipSpace()
            guard at < bytes.count, bytes[at] == character.asciiValue else { return false }
            at += 1
            return true
        }

        private func slice(from start: Int) -> String? { at > start && at <= bytes.count ? String(bytes: bytes[start..<at], encoding: .utf8) : nil }

        mutating func value() -> JSON? {
            if take("{") {
                var members: [Member] = []
                if take("}") { return .object([]) }
                repeat {
                    guard let key = quoted(), take(":"), let value = value() else { return nil }
                    members.append(Member(key: key, value: value))
                } while take(",")
                return take("}") ? .object(members) : nil
            }
            if take("[") {
                var values: [JSON] = []
                if take("]") { return .array([]) }
                repeat {
                    guard let value = value() else { return nil }
                    values.append(value)
                } while take(",")
                return take("]") ? .array(values) : nil
            }
            if let text = quoted() { return .scalar(text) }
            let start = at
            while at < bytes.count, !Self.end.contains(bytes[at]) { at += 1 }
            return slice(from: start).map(JSON.scalar)
        }

        private mutating func quoted() -> String? {
            skipSpace()
            guard at < bytes.count, bytes[at] == Self.quote else { return nil }
            let start = at
            at += 1
            while at < bytes.count, bytes[at] != Self.quote { at += bytes[at] == Self.backslash ? 2 : 1 }
            at += 1
            return slice(from: start)
        }
    }
}
