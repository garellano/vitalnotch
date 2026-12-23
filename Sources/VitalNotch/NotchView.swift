import AppKit
import VitalArt
import VitalCore

/// Black shape with four pictures on top. Each picture is a layer whose image is swapped only
/// when its value changes; nothing is ever animated.
final class NotchView: NSView {
    private struct MascotKey: Hashable { let mood: Mood, pose: Int }

    private let cpu = CALayer(), memory = CALayer(), mascot = CALayer(), burst = CALayer()
    private let pixelsPerPoint: Double
    private var shown: Scene?
    private var mascotCache: [MascotKey: CGImage] = [:]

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
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit VitalNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
