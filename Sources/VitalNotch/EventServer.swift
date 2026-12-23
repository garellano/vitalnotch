import Darwin
import Foundation
import VitalCore

/// Receives hook events on a Unix socket that only this user can open. Nothing is polled:
/// the queue sleeps until a hook connects.
final class EventServer: Sendable {
    enum Failure: Error { case alreadyRunning, socket(Int32) }

    static var defaultPath: String {
        ProcessInfo.processInfo.environment["VITALNOTCH_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/VitalNotch/events.sock"
    }

    private static let maxMessage = 1_100_000
    private let source: any DispatchSourceRead
    private let path: String

    init(path: String = EventServer.defaultPath, onEvent: @escaping @MainActor (HookEvent) -> Void) throws {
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

        // A live socket means another copy is running. A dead one is left over from a crash.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        let taken = with(connect, probe) == 0
        close(probe)
        if taken { throw Failure.alreadyRunning }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let previousMask = umask(0o177)
        let bound = with(bind, fd) == 0
        umask(previousMask)
        guard fd >= 0, bound, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            throw Failure.socket(code)
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "vitalnotch.events", qos: .utility))
        source.setEventHandler {
            while case let client = accept(fd, nil, nil), client >= 0 {
                if let data = Self.readAll(client), let event = HookEvent(message: data) {
                    DispatchQueue.main.async { MainActor.assumeIsolated { onEvent(event) } }
                }
                close(client)
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func stop() {
        source.cancel()
        unlink(path)
    }

    private static func readAll(_ fd: Int32) -> Data? {
        _ = fcntl(fd, F_SETFL, 0)
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count == 0 { return data }
            guard count > 0, data.count + count <= maxMessage else { return nil }
            data.append(contentsOf: chunk[0..<count])
        }
    }
}
