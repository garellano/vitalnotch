import AppKit
import VitalArt
import VitalCore

/// Black shape with four pictures on top. Each picture is a layer whose image is swapped only
/// when its value changes; nothing is ever animated. A clear button covers each picture.
final class NotchView: NSView {
    private struct MascotKey: Hashable { let mood: Mood, pose: Int }

    private let cpu = CALayer(), memory = CALayer(), mascot = CALayer(), burst = CALayer()
    private let pixelsPerPoint: Double
    private let underline = CALayer()
    private var areas: [Subject: CGRect] = [:]
    private var shown: Scene?
    private var mascotCache: [MascotKey: CGImage] = [:]
    var onClick: ((Subject) -> Void)?
    /// Whether Claude Code is connected right now, for the menu, and what to do about it.
    var isConnected: () -> Bool = { false }
    var onConnect: ((Bool) -> Void)?

    init(size: CGSize, pixelsPerPoint: Double) {
        self.pixelsPerPoint = pixelsPerPoint
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = .black
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let rightEar = size.width - Layout.rightEar
        for (part, x) in [(cpu, Layout.cpuX), (memory, Layout.memoryX), (mascot, rightEar + Layout.mascotX), (burst, rightEar + Layout.burstX)] {
            part.anchorPoint = .zero
            part.position = CGPoint(x: snap(x), y: snap((size.height - Art.height) / 2))
            part.contentsScale = pixelsPerPoint
            layer?.addSublayer(part)
        }
        underline.backgroundColor = .white
        underline.cornerRadius = 1
        underline.isHidden = true
        layer?.addSublayer(underline)
        let height = size.height
        areas = [
            .cpu: CGRect(x: 0, y: 0, width: Layout.leftSplit, height: height),
            .memory: CGRect(x: Layout.leftSplit, y: 0, width: Layout.leftEar - Layout.leftSplit, height: height),
            .sessions: CGRect(x: rightEar, y: 0, width: Layout.rightSplit, height: height),
            .usage: CGRect(x: rightEar + Layout.rightSplit, y: 0, width: Layout.rightEar - Layout.rightSplit, height: height),
        ]
        for subject in Subject.allCases {
            let button = PictureButton(subject) { [weak self] in self?.onClick?(subject) }
            button.frame = areas[subject]!
            addSubview(button)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func snap(_ v: Double) -> Double { (v * pixelsPerPoint).rounded() / pixelsPerPoint }

    func show(_ scene: Scene) {
        guard scene != shown else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if scene.cpu != shown?.cpu { place(draw(Art.cpu(scene.cpu)), in: cpu) }
        if scene.memoryPercent != shown?.memoryPercent || scene.memoryLevel != shown?.memoryLevel {
            place(draw(Art.memory(percent: scene.memoryPercent, level: scene.memoryLevel)), in: memory)
        }
        if shown == nil || scene.weekPercent != shown?.weekPercent { place(draw(Art.burst(percent: scene.weekPercent)), in: burst) }
        if scene.mood != shown?.mood || scene.pose != shown?.pose { place(mascotImage(scene.mood, scene.pose), in: mascot) }
        CATransaction.commit()
        shown = scene
    }

    /// Marks the picture whose panel is open.
    func mark(_ subject: Subject?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        underline.isHidden = subject == nil
        if let area = subject.flatMap({ areas[$0] }) { underline.frame = CGRect(x: area.midX - 7, y: 1, width: 14, height: 2) }
        CATransaction.commit()
    }

    private func draw(_ picture: Art.Picture) -> CGImage? { picture.image(scale: pixelsPerPoint) }

    private func mascotImage(_ mood: Mood, _ pose: Int) -> CGImage? {
        let key = MascotKey(mood: mood, pose: pose)
        if let image = mascotCache[key] { return image }
        let image = draw(Art.mascot(mood, pose: pose))
        mascotCache[key] = image
        return image
    }

    private func place(_ image: CGImage?, in layer: CALayer) {
        layer.contents = image
        layer.bounds.size = CGSize(width: Double(image?.width ?? 0) / pixelsPerPoint, height: Double(image?.height ?? 0) / pixelsPerPoint)
    }

    // MARK: Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(), isConnected = isConnected()
        let link = menu.addItem(withTitle: isConnected ? "Disconnect Claude Code" : "Connect Claude Code", action: #selector(connect(_:)), keyEquivalent: "")
        link.target = self
        link.representedObject = !isConnected
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit VitalNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    @objc private func connect(_ item: NSMenuItem) { (item.representedObject as? Bool).map { onConnect?($0) } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// An invisible button over a picture, so clicks, VoiceOver and the pressed state work as usual.
private final class PictureButton: NSButton {
    private let press: () -> Void

    init(_ subject: Subject, press: @escaping () -> Void) {
        self.press = press
        super.init(frame: .zero)
        title = ""
        isTransparent = true
        isBordered = false
        toolTip = subject.name
        setAccessibilityLabel(subject.name)
        target = self
        action = #selector(pressed)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func pressed() { press() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
}
