import AppKit
import ImageIO
import UniformTypeIdentifiers
import VitalArt
import VitalCore

/// The pictures of the README. They use the drawing code of the app with made-up data, so they
/// always look like the real thing and never show anybody's screen.
@MainActor enum Showcase {
    static func render(to path: String) throws {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try save(logo(), folder, "logo.png")
        try save(demo(), folder, "demo.gif")

        var following = Gallery.sample(asking: false)
        following.followed = "shop"
        for (name, subject, mood, snapshot) in [
            ("panel-sessions", Subject.sessions, Mood.waiting, Gallery.sample()), ("panel-cpu", .cpu, .overloaded, Gallery.sample(asking: false)),
            ("panel-memory", .memory, .overloaded, Gallery.sample(asking: false)), ("panel-usage", .usage, .working, Gallery.sample(asking: false)),
            ("panel-follow", .sessions, .working, following),
        ] {
            var shot = Shot(scene: busy(mood), subject: subject, snapshot: snapshot, caption: nil)
            shot.size = CGSize(width: 420, height: name == "panel-follow" ? 392 : 330)
            try save(shot.image(), folder, "\(name).png")
        }
        var pill = Shot(scene: busy(.working), subject: nil, snapshot: nil, caption: nil)
        pill.size = CGSize(width: 720, height: 120)
        pill.hasNotch = false
        try save(pill.image(), folder, "pill.png")

        for mood in Mood.allCases {
            let frames = (0..<mood.poses).map { (tile(Art.mascot(mood, pose: $0)), mood.posesPerSecond > 0 ? 1 / mood.posesPerSecond : 1) }
            try save(frames, folder, "mood-\(mood.rawValue).gif")
        }
        let calm = busy(.working)
        try save(tile(Art.cpu(calm.cpu)), folder, "picture-chip.png")
        try save(tile(Art.memory(percent: calm.memoryPercent, level: calm.memoryLevel)), folder, "picture-memory.png")
        try save(tile(Art.burst(percent: calm.weekPercent)), folder, "picture-burst.png")
        try save(levels(), folder, "levels.png")
    }

    // MARK: Scenes

    private static func scene(cpu: Double, memory: Double, week: Double = 78, _ mood: Mood, pose: Int = 0) -> Scene {
        var scene = Scene()
        // A fixed pattern, because equal cores look fake and random ones change on every run.
        let spread: [Double] = [8, 2, 12, -14, 6, -8, 10, -20, -26, 0, -18, -10]
        scene.cpu = .init(cores: spread.map { min(100, max(2, cpu + $0 * (cpu > 80 ? 0.6 : 1))) }, performanceCores: 8)
        scene.memoryPercent = memory
        scene.memoryLevel = .memory(percent: memory)
        scene.weekPercent = week
        scene.mood = mood
        scene.pose = mood.poses > 0 ? pose % mood.poses : 0
        return scene
    }

    private static func busy(_ mood: Mood) -> Scene { scene(cpu: 86, memory: 84, mood, pose: 1) }

    /// One short story: calm, work, too much work, a question, an answer, and a look at each panel.
    private static func demo() -> [(CGImage?, Double)] {
        var frames: [(CGImage?, Double)] = []
        func play(_ mood: Mood, cpu: Double, memory: Double, poses: Int, _ seconds: Double, _ subject: Subject? = nil, _ snapshot: Snapshot? = nil,
                  pointer: CGPoint? = nil, say caption: String) {
            for pose in 0..<poses {
                let shake = [0.0, 5, -4, 3][pose % 4]
                var shot = Shot(scene: scene(cpu: cpu + shake, memory: memory, mood, pose: pose), subject: subject, snapshot: snapshot, caption: caption)
                shot.pointer = pointer
                frames.append((shot.image(), seconds))
            }
        }
        let asking = Gallery.sample(), calm = Gallery.sample(asking: false)
        var answered = asking
        answered.board.resolve(asking.board.waiting[0].requests[0].id)
        let allow = CGPoint(x: Shot.panelX + 62, y: Shot.panelY + 138)
        func picture(_ x: Double) -> CGPoint { CGPoint(x: Shot.notchX + x, y: Shot.bezel + 20) }

        play(.sleeping, cpu: 9, memory: 46, poses: 2, 0.8, say: "Your Mac at a glance, around the notch")
        play(.thinking, cpu: 18, memory: 52, poses: 4, 0.4, say: "Claude is thinking")
        play(.working, cpu: 48, memory: 68, poses: 6, 0.3, say: "Claude is working")
        play(.overloaded, cpu: 90, memory: 84, poses: 8, 0.25, say: "Three sessions at once, and tests on every core")
        play(.waiting, cpu: 86, memory: 84, poses: 3, 0.4, say: "Claude needs you")
        play(.waiting, cpu: 86, memory: 84, poses: 4, 0.6, .sessions, asking, say: "Read the command and answer right here")
        play(.waiting, cpu: 86, memory: 84, poses: 2, 0.5, .sessions, asking, pointer: allow, say: "Read the command and answer right here")
        play(.working, cpu: 80, memory: 84, poses: 5, 0.4, .sessions, answered, pointer: allow, say: "Allowed once. Back to work")
        play(.working, cpu: 86, memory: 84, poses: 6, 0.5, .cpu, calm, pointer: picture(17), say: "Click the chip: who keeps the Mac busy")
        play(.working, cpu: 84, memory: 84, poses: 6, 0.5, .memory, calm, pointer: picture(47), say: "Click the memory: who filled it up")
        play(.working, cpu: 82, memory: 84, poses: 6, 0.5, .usage, calm, pointer: picture(287), say: "Click the burst: will your week of Claude last?")
        play(.done, cpu: 20, memory: 58, poses: 4, 0.5, say: "Done!")
        play(.sleeping, cpu: 9, memory: 46, poses: 1, 1.2, say: "Your Mac at a glance, around the notch")
        return frames
    }

    // MARK: One picture of the top of a screen

    @MainActor struct Shot {
        static let bezel = 10.0, bar = 32.0, width = 720.0
        static let notchX = (width - Layout.leftEar - 185 - Layout.rightEar) / 2
        static let panelX = notchX + (Layout.leftEar + 185 + Layout.leftEar) / 2 - DetailView.width / 2, panelY = bezel + bar

        var scene: Scene
        var subject: Subject?
        var snapshot: Snapshot?
        var caption: String?
        var size = CGSize(width: Shot.width, height: 372)
        var hasNotch = true
        var pointer: CGPoint?

        func image() -> CGImage? {
            Showcase.paint(size) { cg in
                let screen = CGRect(x: 0, y: Self.bezel, width: size.width, height: size.height + 20)
                cg.setFillColor(.black)
                cg.fill(CGRect(origin: .zero, size: size))
                cg.saveGState()
                cg.addPath(CGPath(roundedRect: screen, cornerWidth: 10, cornerHeight: 10, transform: nil))
                cg.clip()
                wallpaper(cg)
                menuBar(cg)
                cg.restoreGState()
                notch(cg)
                if let caption {
                    let text = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: NSColor.white])
                    text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: size.height - 42))
                }
                if let pointer { arrow(cg, at: pointer) }
            }
        }

        /// Flat shapes: they compress well and leave the attention to the notch.
        private func wallpaper(_ cg: CGContext) {
            let w = size.width, h = size.height
            cg.setFillColor(.hex(0x5FB0AF))
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setFillColor(.hex(0xF9E2B8))
            cg.fillEllipse(in: CGRect(x: w * 0.8, y: h * 0.32, width: 74, height: 74))
            for (top, sway, color) in [(0.5, 26.0, 0x4BA3A6), (0.64, -22, 0x227783), (0.76, 18, 0x12525D), (0.84, -10, 0x0A343D)] as [(Double, Double, UInt32)] {
                let y = h * top
                cg.setFillColor(.hex(color))
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addCurve(to: CGPoint(x: w, y: y - sway / 2), control1: CGPoint(x: w * 0.3, y: y - 2 * sway), control2: CGPoint(x: w * 0.65, y: y + 2 * sway))
                cg.addLine(to: CGPoint(x: w, y: h))
                cg.addLine(to: CGPoint(x: 0, y: h))
                cg.fillPath()
            }
        }

        private func menuBar(_ cg: CGContext) {
            cg.setFillColor(.hex(0x0A343D, 0.45))
            cg.fill(CGRect(x: 0, y: Self.bezel, width: size.width, height: Self.bar))
            guard size.width > 500 else { return }
            func put(_ string: String, _ x: Double, _ weight: NSFont.Weight = .medium, right: Bool = false) {
                let text = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: NSColor.white])
                text.draw(at: CGPoint(x: right ? x - text.size().width : x, y: Self.bezel + 8))
            }
            put("Terminal", 18, .bold)
            put("File", 88)
            put("Edit", 124)
            put("View", 162)
            put("Wed 9:41 AM", size.width - 18, right: true)
            put("100%", size.width - 118, right: true)
        }

        private func notch(_ cg: CGContext) {
            let gap = hasNotch ? 185 : Layout.pillGap, width = Layout.leftEar + gap + Layout.rightEar, x = (size.width - width) / 2
            let isOpen = subject != nil
            cg.setFillColor(.black)
            cg.addPath(CGPath(roundedRect: CGRect(x: x, y: Self.bezel - 12, width: width, height: Self.bar + 12), cornerWidth: 9, cornerHeight: 9, transform: nil))
            cg.fillPath()
            let right = x + width - Layout.rightEar, top = Self.bezel + (Self.bar - Art.height) / 2
            for (art, left) in [(Art.cpu(scene.cpu), x + Layout.cpuX), (Art.memory(percent: scene.memoryPercent, level: scene.memoryLevel), x + Layout.memoryX),
                                (Art.mascot(scene.mood, pose: scene.pose), right + Layout.mascotX), (Art.burst(percent: scene.weekPercent), right + Layout.burstX)] {
                Showcase.put(art.image(scale: Showcase.scale), CGPoint(x: left, y: top))
            }
            guard isOpen, let subject, let snapshot else { return }
            let mark = switch subject {
            case .cpu: x + Layout.leftSplit / 2
            case .memory: x + (Layout.leftSplit + Layout.leftEar) / 2
            case .sessions: right + Layout.rightSplit / 2
            case .usage: right + (Layout.rightSplit + Layout.rightEar) / 2
            }
            cg.setFillColor(.white)
            cg.fill(CGRect(x: mark - 7, y: Self.panelY - 3, width: 14, height: 2))
            let center = x + (Layout.leftEar + width - Layout.rightEar) / 2
            Showcase.put(Gallery.picture(of: Story.tell(subject, snapshot)), CGPoint(x: min(center - DetailView.width / 2, size.width - DetailView.width - 6), y: Self.panelY))
        }

        private func arrow(_ cg: CGContext, at p: CGPoint) {
            let shape = CGMutablePath()
            shape.addLines(between: [(0, 0), (0, 17), (4, 13.4), (6.8, 19.6), (9.6, 18.4), (6.9, 12.4), (12.2, 12.2)].map { CGPoint(x: p.x + $0.0, y: p.y + $0.1) })
            shape.closeSubpath()
            cg.addPath(shape)
            cg.setFillColor(.black)
            cg.setStrokeColor(.white)
            cg.setLineWidth(1.4)
            cg.setLineJoin(.round)
            cg.drawPath(using: .fillStroke)
        }
    }

    // MARK: Small pictures

    private static func logo() -> CGImage? {
        paint(CGSize(width: 128, height: 128)) { cg in
            cg.addPath(CGPath(roundedRect: CGRect(x: 4, y: 4, width: 120, height: 120), cornerWidth: 28, cornerHeight: 28, transform: nil))
            cg.clip()
            cg.setFillColor(.hex(0x227783))
            cg.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            cg.setFillColor(.hex(0x0A343D))
            cg.fillEllipse(in: CGRect(x: -30, y: 92, width: 188, height: 90))
            cg.setFillColor(.black)
            cg.addPath(CGPath(roundedRect: CGRect(x: 34, y: -12, width: 60, height: 34), cornerWidth: 9, cornerHeight: 9, transform: nil))
            cg.fillPath()
            // Without the check mark on its right.
            let mascot = Art.mascot(.done, pose: 1).image(scale: 8)
            put(mascot?.cropping(to: CGRect(x: 0, y: 0, width: 17 * 8, height: Int(Art.height) * 8)), CGPoint(x: 28, y: 34), scale: 8 / 4.2)
        }
    }

    private static func tile(_ art: Art.Picture) -> CGImage? {
        paint(CGSize(width: 66, height: 46)) { cg in
            cg.setFillColor(.black)
            cg.fill(CGRect(x: 0, y: 0, width: 66, height: 46))
            let image = art.image(scale: 4)
            put(image, CGPoint(x: (66 - Double(image?.width ?? 0) / 2) / 2, y: 5), scale: 2)
        }
    }

    private static func levels() -> CGImage? {
        let memory = [(45.0, "Under 60%"), (70, "60 to 80%"), (86, "80 to 92%"), (97, "Over 92%")]
        let week = [(25.0, "Under 50%"), (62, "50 to 75%"), (82, "75 to 90%"), (96, "Over 90%")]
        return paint(CGSize(width: 520, height: 168)) { cg in
            cg.setFillColor(.black)
            cg.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 520, height: 168), cornerWidth: 14, cornerHeight: 14, transform: nil))
            cg.fillPath()
            func text(_ string: String, _ x: Double, _ y: Double, _ weight: NSFont.Weight, center: Bool) {
                let line = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: NSColor.white])
                line.draw(at: CGPoint(x: center ? x - line.size().width / 2 : x, y: y))
            }
            text("Memory", 22, 34, .semibold, center: false)
            text("Claude week", 22, 110, .semibold, center: false)
            for i in 0..<4 {
                let x = 172 + Double(i) * 92
                put(Art.memory(percent: memory[i].0, level: .memory(percent: memory[i].0)).image(scale: 4), CGPoint(x: x - 27, y: 20), scale: 2)
                text(memory[i].1, x, 60, .regular, center: true)
                put(Art.burst(percent: week[i].0).image(scale: 4), CGPoint(x: x - 15, y: 96), scale: 2)
                text(week[i].1, x, 136, .regular, center: true)
            }
        }
    }

    // MARK: Drawing and saving

    fileprivate static let scale = 2.0

    /// Draws with y growing downwards, at two pixels per point.
    fileprivate static func paint(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let cg = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.translateBy(x: 0, y: size.height * scale)
        cg.scaleBy(x: scale, y: -scale)
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw(cg)
        NSGraphicsContext.current = before
        return cg.makeImage()
    }

    /// `scale` is how many pixels of the image make one point here.
    fileprivate static func put(_ image: CGImage?, _ origin: CGPoint, scale: Double = Showcase.scale) {
        guard let image else { return }
        let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        NSImage(cgImage: image, size: size).draw(in: CGRect(origin: origin, size: size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func save(_ image: CGImage?, _ folder: URL, _ name: String) throws {
        try Gallery.save(image, to: folder.appendingPathComponent(name))
    }

    private static func save(_ frames: [(CGImage?, Double)], _ folder: URL, _ name: String) throws {
        let url = folder.appendingPathComponent(name) as CFURL
        guard let file = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, frames.count, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (image, seconds) in frames {
            guard let image else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(file, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: seconds, kCGImagePropertyGIFDelayTime: seconds]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
