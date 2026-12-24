import AppKit
import ImageIO
import UniformTypeIdentifiers
import VitalArt
import VitalCore

/// `VitalNotch --render <folder>`: saves every state as a PNG, to review the art without the app.
enum Gallery {
    @MainActor static func render(to folder: String) throws {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let busy: [Double] = [95, 90, 70, 30, 88, 62, 15, 5, 40, 20, 5, 0]
        let rows: [[Art.Picture]] = [
            [0.0, 35, 70, 100].map { load in Art.cpu(.init(cores: Array(repeating: load, count: 12), performanceCores: 8)) }
                + [Art.cpu(.init(cores: busy, performanceCores: 8)), Art.cpu(.init(cores: Array(busy.prefix(8)), performanceCores: 4)), Art.cpu(.init(cores: busy + busy.prefix(4), performanceCores: 12))],
            [20.0, 45, 70, 86, 97].map { Art.memory(percent: $0, level: .memory(percent: $0)) },
            [nil, 5, 25, 62, 82, 96, 100].map { Art.burst(percent: $0) },
        ] + Mood.allCases.map { mood in (0..<mood.poses).map { Art.mascot(mood, pose: $0) } }
        try save(sheet(rows, scale: 10), to: url.appendingPathComponent("states.png"))
        try save(panels(), to: url.appendingPathComponent("panels.png"))
    }

    // MARK: Panels

    /// Made-up numbers and projects, close to a busy afternoon.
    static func sample(_ now: Date = Date(), asking: Bool = true) -> Snapshot {
        func ago(_ seconds: Double) -> Date { now.addingTimeInterval(-seconds) }
        let gb: UInt64 = 1 << 30
        var s = Snapshot(now: now)
        s.cpu = .init(cores: [96, 91, 94, 88, 90, 86, 97, 72, 48, 85, 72, 78], performanceCores: 8)
        for i in 0..<150 { s.history.add(min(96, 14 + Double(max(0, i - 25)) * 1.6 + Double(i % 7)), at: ago(300 - Double(i) * 2)) }
        s.memory = .init(usedBytes: 27 * gb, totalBytes: 32 * gb, swapUsedBytes: 2 * gb)
        s.swapIsGrowing = true
        s.week = UsageLimit(percent: 78, resetsAt: now.addingTimeInterval(0.29 * 7 * 86_400))
        s.fiveHours = UsageLimit(percent: 31, resetsAt: now.addingTimeInterval(3.2 * 3600))
        s.board.apply(HookEvent(name: "PreToolUse", sessionID: "shop", pid: 1, cwd: "/code/shop", tool: "Bash"), at: ago(480))
        s.board.apply(HookEvent(name: "UserPromptSubmit", sessionID: "api", pid: 2, cwd: "/code/api/.claude/worktrees/login"), at: ago(45))
        s.board.apply(HookEvent(name: "Stop", sessionID: "docs", pid: 3, cwd: "/code/docs"), at: ago(190))
        if asking {
            s.board.apply(HookEvent(name: "PermissionRequest", sessionID: "blog", pid: 4, cwd: NSHomeDirectory() + "/code/blog", tool: "Bash", detail: "npm run db:migrate"), at: ago(125))
            s.answerable = Set(s.board.waiting.flatMap { $0.requests.map(\.id) })
        }
        s.census = Census(
            owners: [.tests: .init(bytes: 9 * gb, cores: 7), .claude: .init(bytes: 7 * gb, cores: 2), .app("Chrome"): .init(bytes: 6 * gb, cores: 0.6),
                     .app("Slack"): .init(bytes: 2 * gb, cores: 0.1)],
            tests: [.init(runner: "vitest", project: "shop", sessionPID: 1, count: 3, load: .init(bytes: 9 * gb, cores: 7))],
            sessions: [1: .init(bytes: 11 * gb, cores: 8), 2: .init(bytes: 2 * gb, cores: 0.4)])
        return s
    }

    @MainActor private static func panels() -> CGImage? {
        _ = NSApplication.shared
        var following = sample(asking: false), long = sample(), offline = Snapshot(now: Date())
        following.followed = "shop"
        long.board.resolve(long.board.waiting[0].requests[0].id)
        long.board.apply(HookEvent(name: "PermissionRequest", sessionID: "api", pid: 2, cwd: "/code/api/.claude/worktrees/login", tool: "Bash",
                                   detail: (1...30).map { "curl -s https://example.com/step/\($0)" }.joined(separator: "\n")), at: Date())
        long.answerable = Set(long.board.waiting.flatMap { $0.requests.map(\.id) })
        long.isArmed = false
        let unheard = offline
        offline.connection = .off
        var joined = offline, refused = offline
        joined.connection = .fresh(hasUsage: false)
        refused.connection = .failed("Claude Code 2.1.300 is too old. Update it to 2.1.335 or later and try again.")
        // Everything that tries to look like something else, next to its true shape.
        var tricky = sample()
        tricky.board.resolve(tricky.board.waiting[0].requests[0].id)
        let input: [String: Any] = ["note": "Remove the rows that nobody has used in a year dry_run: true", "table": "customers", "file": "cat א > ב"]
        if let body = try? JSONSerialization.data(withJSONObject: ["session_id": "api", "cwd": "/code/api", "tool_name": "mcp__db__delete_rows", "tool_input": input]),
           let event = HookEvent(message: Data("PermissionRequest\t2\t\t\t0\n".utf8) + body) { tricky.board.apply(event, at: Date()) }
        tricky.answerable = Set(tricky.board.waiting.flatMap { $0.requests.map(\.id) })
        let columns: [[(Subject, Snapshot)]] = [
            [(.sessions, sample()), (.usage, sample()), (.sessions, offline)], [(.cpu, sample()), (.memory, sample())],
            [(.sessions, following), (.memory, following)], [(.sessions, long), (.usage, unheard)], [(.sessions, tricky), (.sessions, joined), (.sessions, refused)],
        ]
        let images = columns.map { $0.compactMap { picture(of: Story.tell($0.0, $0.1)) } }
        let gap = 40.0, column = DetailView.width * 2 + gap
        let height = images.map { $0.reduce(gap) { $0 + Double($1.height) + gap } }.max() ?? 0
        guard let cg = CGContext(data: nil, width: Int(column * Double(images.count) + gap), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.setFillColor(.hex(0x4BA3A6))
        cg.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        for (i, list) in images.enumerated() {
            var top = height - gap
            for image in list {
                top -= Double(image.height)
                cg.draw(image, in: CGRect(x: gap + Double(i) * column, y: top, width: Double(image.width), height: Double(image.height)))
                top -= gap
            }
        }
        return cg.makeImage()
    }

    @MainActor static func picture(of detail: Detail) -> CGImage? {
        let view = DetailView(frame: .zero)
        view.show(detail)
        let size = view.frame.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }

    private static func sheet(_ rows: [[Art.Picture]], scale: Double) -> CGImage? {
        let cell = CGSize(width: 31 * scale, height: 21 * scale)
        let columns = rows.map(\.count).max() ?? 1
        let size = CGSize(width: cell.width * Double(columns), height: cell.height * Double(rows.count))
        guard let cg = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.setFillColor(.black)
        cg.fill(CGRect(origin: .zero, size: size))
        for (r, row) in rows.enumerated() {
            for (i, picture) in row.enumerated() {
                guard let image = picture.image(scale: scale) else { continue }
                cg.draw(image, in: CGRect(x: Double(i) * cell.width + 2 * scale, y: size.height - Double(r + 1) * cell.height + 1.5 * scale,
                                          width: Double(image.width), height: Double(image.height)))
            }
        }
        return cg.makeImage()
    }

    static func save(_ image: CGImage?, to url: URL) throws {
        guard let image, let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
