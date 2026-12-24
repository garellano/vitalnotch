import Foundation

/// Finds out where the paths of one request really lead. A project can bring a link with a harmless name that
/// leads to a private file. Every tool names its paths in its own way, so any text could be one.
///
/// It runs while other sessions wait for their turn, so it asks the disk as little as it can.
struct LinkFinder {
    enum Lead: Equatable { case to(String), unknown }

    /// Set when there was too much to look at, so nobody knows whether the rest leads somewhere else.
    private(set) var gaveUp = false
    private let folder: String
    private let deadline = ContinuousClock.now + .milliseconds(80)
    private var checked = 0
    /// Long lists tend to name files of a few folders.
    private var folders: [String: String?] = [:]

    init(cwd: String?) { folder = cwd.map { Self.destination(of: $0) ?? $0 } ?? "" }

    /// Nil when the text is no path, or a path that leads where it says. `isPath` is for text that can only be one.
    mutating func lead(of text: String, isPath: Bool) -> Lead? {
        guard isPath || !text.isEmpty && text.utf8.count < Int(PATH_MAX), !gaveUp else { return nil }
        checked += 1
        // A normal request never gets this far, not even on a busy Mac.
        guard checked <= 64 || ContinuousClock.now < deadline else {
            gaveUp = true
            return nil
        }
        let path = text.prefix(5).lowercased() == "file:" ? URL(string: text)?.path ?? text : text
        var full = path.utf8.first == UInt8(ascii: "/") ? path : folder + "/" + path
        if path == "~" || path.utf8.starts(with: "~/".utf8) {
            // Some programs take it for the home folder and others for a folder with that name.
            if Self.kind(of: folder + "/~") != nil { return .unknown }
            full = NSHomeDirectory() + "/" + path.dropFirst()
        } else if !isPath, !path.utf8.contains(UInt8(ascii: "/")), Self.kind(of: full) != S_IFLNK {
            return nil
        }
        let tidy = Self.tidy(full)
        // macOS looks for these on the network, which takes a while. They are common in paths of other computers.
        if !isPath, ["/home/", "/Network/", "/net/"].contains(where: tidy.hasPrefix) { return nil }

        let target = target(of: tidy)
        // Some programs drop `folder/..` before they follow links and others after, which can lead to two places.
        if full.contains(".."), Self.destination(of: full) != target { return .unknown }
        guard let target else { return isPath || Self.hasLink(tidy) ? .unknown : nil }
        // /tmp, /var and /home are links on every Mac.
        return ["", "/private", "/System/Volumes/Data"].contains { target == $0 + tidy } ? nil : .to(target)
    }

    private mutating func target(of path: String) -> String? {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")), slash != path.startIndex else { return Self.destination(of: path) }
        let parent = String(path[..<slash])
        if folders[parent] == nil { folders[parent] = .some(Self.destination(of: parent)) }
        guard case let real?? = folders[parent] else { return nil }
        let place = (real == "/" ? "" : real) + String(path[slash...])
        return Self.kind(of: place) == S_IFLNK ? Self.destination(of: place) : place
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
            guard errno == ENOENT, kind(of: existing) == nil, existing.count > 1 else { return nil }
            missing.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
    }

    private static func hasLink(_ path: String) -> Bool {
        var path = path
        while path.count > 1 {
            if kind(of: path) == S_IFLNK { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    /// What is at the end of a path, without following it. Nil if there is nothing.
    private static func kind(of path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }
}
