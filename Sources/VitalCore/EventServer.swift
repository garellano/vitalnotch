import Darwin
import Foundation

/// Receives hook events on a Unix socket that only this user can open. Nothing is polled:
/// the queue sleeps until a hook connects.
public final class EventServer: Sendable {
    public enum Failure: Error { case alreadyRunning, socket(Int32) }

    public static var defaultPath: String {
        NSHomeDirectory() + "/Library/Application Support/VitalNotch/events.sock"
    }

    private static let maxMessage = 1_100_000
    /// The helper sends everything at once. Clients take turns, so a slow one would silence the rest.
    private static let patience: Duration = .milliseconds(500)
    private let source: any DispatchSourceRead
    private let path: String, lock: Int32

    /// `onEvent` gets a `Question` only when Claude Code is waiting for an answer. A request from a process that
    /// `canAsk` rejects is left alone right here, because the main thread may be busy and a script would hang.
    public init(path: String = EventServer.defaultPath, canAsk: @escaping @Sendable (Int32) -> Bool = { _ in true },
                onEvent: @escaping @MainActor (HookEvent, Question?) -> Void) throws {
        self.path = path
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw Failure.socket(ENAMETOOLONG) }
        withUnsafeMutablePointer(to: &address.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, path, capacity) }
        }
        func with(_ call: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32, _ fd: Int32) -> Int32 {
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
        }

        // Only one copy at a time, even if two start together. The system lets go of the lock after a crash.
        lock = open(path + ".lock", O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw errno == EWOULDBLOCK ? Failure.alreadyRunning : Failure.socket(errno) }
        // Versions before the lock only have the socket. A dead one is left over from a crash.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        let taken = with(connect, probe) == 0
        close(probe)
        if taken {
            close(lock)
            throw Failure.alreadyRunning
        }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // The mask belongs to the whole process. A stricter one would break any folder created meanwhile.
        let previousMask = umask(0o077)
        let bound = with(bind, fd) == 0 && chmod(path, 0o600) == 0
        umask(previousMask)
        guard fd >= 0, bound, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            close(lock)
            throw Failure.socket(code)
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "vitalnotch.events", qos: .utility))
        source.setEventHandler {
            while case let client = accept(fd, nil, nil), client >= 0 {
                guard let event = Self.readEvent(client) else {
                    close(client)
                    continue
                }
                let isRequest = event.name == "PermissionRequest"
                if isRequest, !canAsk(event.pid) {
                    close(client)
                    continue
                }
                let question = isRequest ? Question(client) : nil
                if question == nil { close(client) }
                DispatchQueue.main.async { MainActor.assumeIsolated { onEvent(event, question) } }
            }
        }
        source.setCancelHandler { [lock] in
            close(fd)
            close(lock)
        }
        source.resume()
    }

    public func stop() {
        // While the lock is held, the socket can only be the one of this copy.
        unlink(path)
        flock(lock, LOCK_UN)
        source.cancel()
    }

    /// Reads exactly one message. The peer may keep the connection open for the answer.
    private static func readEvent(_ fd: Int32) -> HookEvent? {
        _ = fcntl(fd, F_SETFL, 0)
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let deadline = ContinuousClock.now + patience
        var data = Data(), needed: Int?
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while needed.map({ data.count < $0 }) ?? true {
            let count = read(fd, &chunk, chunk.count)
            guard count > 0, data.count + count <= maxMessage, ContinuousClock.now < deadline else { return nil }
            data.append(contentsOf: chunk[0..<count])
            if needed == nil, let newline = data.firstIndex(of: 0x0A) {
                let last = data[..<newline].split(separator: 0x09, omittingEmptySubsequences: false).last ?? Data()
                guard let length = String(data: last, encoding: .utf8).flatMap(Int.init), (0...maxMessage).contains(length) else { return nil }
                needed = newline + 1 + length
            }
        }
        return needed.flatMap { HookEvent(message: data.prefix($0)) }
    }
}

/// A permission request that can still be answered from here. The terminal shows the same prompt
/// meanwhile, so whoever owns this must drop it once the session moves on. It ends once: with a
/// decision, by leaving it to the terminal, or because the asking process went away.
@MainActor public final class Question {
    public enum Decision: String, Sendable { case allow, deny }

    private var fd: Int32
    private let hangup: any DispatchSourceRead
    /// Called if Claude Code stops waiting before there is an answer.
    public var onGone: (() -> Void)?

    nonisolated init(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        self.fd = fd
        // The helper sends nothing after its message, so "readable" can only mean it closed.
        hangup = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        hangup.setCancelHandler { close(fd) }
        hangup.setEventHandler { [weak self] in Self.askerLeft(self) }
        hangup.resume()
    }

    /// Apart from the initializer, because Xcode 16 does not follow `self` from there to the main actor.
    private nonisolated static func askerLeft(_ question: Question?) {
        MainActor.assumeIsolated {
            guard let question, question.isOpen else { return }
            question.finish()
            question.onGone?()
        }
    }

    public var isOpen: Bool { fd >= 0 }

    /// Answers this one request. The helper knows only these two words, so nothing is allowed for later.
    public func answer(_ decision: Decision) {
        guard isOpen else { return }
        Data(decision.rawValue.utf8).withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
        finish()
    }

    /// Stops listening for an answer here. The prompt in the terminal stays as it is.
    public func passToTerminal() { if isOpen { finish() } }

    private func finish() {
        // Hang up now. The descriptor itself is closed by the cancel handler, which needs the
        // main queue, and Claude Code must not wait for a busy app.
        shutdown(fd, SHUT_RDWR)
        fd = -1
        hangup.cancel()
    }
}
