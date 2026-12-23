import AppKit
import VitalArt
import VitalCore

/// Draws a `Detail`. Every view paints itself on demand and nothing is animated.
final class DetailView: NSView {
    static let width = 380.0
    private static let inset = 16.0

    var onAction: ((Action) -> Void)?
    private(set) var detail: Detail?

    override var isFlipped: Bool { true }

    /// Lays out the new content and resizes itself to fit it.
    func show(_ new: Detail) {
        guard new != detail else { return }
        detail = new
        subviews.forEach { $0.removeFromSuperview() }
        let width = Self.width - 2 * Self.inset
        var y = 13.0
        func add(_ view: NSView, height: Double, gap: Double) {
            y += gap
            view.frame = CGRect(x: Self.inset, y: y, width: width, height: height)
            addSubview(view)
            y += height
        }
        func add(_ label: Label, gap: Double) {
            add(label, height: label.height(for: width + 2 * Label.padding), gap: gap)
            label.frame = label.frame.insetBy(dx: -Label.padding, dy: 0)
        }

        add(Label(new.title, size: 16.5, weight: .bold, color: new.tone.color), gap: 0)
        var previous: Detail.Block?
        for block in new.blocks {
            switch block {
            case .text(let text):
                add(Label(text, size: 13, color: Shade.soft), gap: previous == nil ? 2 : 9)
            case .code(let text):
                let code = CodeView(text)
                add(code, height: code.height(for: width), gap: 9)
            case .bar(let segments):
                add(BarView(segments), height: 38, gap: previous?.isText == true ? 6 : 11)
            case .cores(let sample, let history):
                add(CoresView(sample, history), height: 60, gap: 12)
            case .meter(let name, let note, let percent, let tone, let mark):
                add(MeterView(name: name, note: note, percent: percent, color: tone.color, mark: mark), height: 34, gap: 11)
            case .row(let row):
                let follows = previous?.isRow == true
                add(RowView(row) { [weak self] in self?.onAction?($0) }, height: 29, gap: follows ? 0 : 11)
            case .buttons(let buttons):
                let line = ButtonsView(buttons, width: width) { [weak self] in self?.onAction?($0) }
                add(line, height: line.frame.height, gap: 13)
            }
            previous = block
        }
        setFrameSize(CGSize(width: Self.width, height: y + 15))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 15, yRadius: 15).fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: Colors

private enum Shade {
    static let soft = NSColor(ink: 0xC3D3D3), line = NSColor.white.withAlphaComponent(0.14)
    static let ink = NSColor(ink: 0x08191D), track = NSColor.white.withAlphaComponent(0.15)
}

private extension NSColor {
    convenience init(ink: UInt32) { self.init(cgColor: .hex(ink))! }
}

private extension Detail.Tone {
    var color: NSColor {
        switch self {
        case .plain: .white
        case .good: NSColor(ink: Ink.mint)
        case .caution: NSColor(ink: Ink.amber)
        case .critical: NSColor(ink: Ink.red)
        }
    }
}

private extension Detail.Segment.Role {
    var fill: NSColor {
        switch self {
        case .tests, .followed: NSColor(ink: 0xFF9A80)
        case .claude: NSColor(ink: 0xE8B27A)
        case .app: NSColor(ink: 0x8FC7E8)
        case .other: NSColor(ink: 0xA9B9BA)
        case .free: NSColor(ink: 0x33474D)
        case .dimmed: NSColor(ink: 0x26363B)
        }
    }
    var text: NSColor { self == .free || self == .dimmed ? NSColor(ink: 0xDBE7E7) : Shade.ink }
}

private extension Detail.Block {
    var isText: Bool { if case .text = self { true } else { false } }
    var isRow: Bool { if case .row = self { true } else { false } }
}

private func text(_ string: String, _ size: Double, _ weight: NSFont.Weight = .regular, _ color: NSColor) -> NSAttributedString {
    NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
}

// MARK: Pieces

private final class Label: NSTextField {
    /// Text fields keep this much space on each side of the text.
    static let padding = 2.0

    convenience init(_ string: String, size: Double, weight: NSFont.Weight = .regular, color: NSColor) {
        self.init(wrappingLabelWithString: string)
        font = .systemFont(ofSize: size, weight: weight)
        textColor = color
        isSelectable = false
        keepOrder()
    }

    /// Hebrew or Arabic names would swap places around a `>` or a space, and change what a command says.
    func keepOrder() {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lineBreakMode
        style.baseWritingDirection = .leftToRight
        let override = NSWritingDirection.leftToRight.rawValue | NSWritingDirectionFormatType.override.rawValue
        attributedStringValue = NSAttributedString(string: stringValue, attributes: [
            .font: font ?? .systemFont(ofSize: 12), .foregroundColor: textColor ?? .white, .paragraphStyle: style, .writingDirection: [override],
        ])
    }

    func height(for width: Double) -> Double {
        (cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0).rounded(.up)
    }
}

private final class CodeView: NSView {
    private static let margin = CGSize(width: 10, height: 8)
    private let label: Label

    init(_ string: String) {
        label = Label(string, size: 12, color: .white)
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        label.lineBreakMode = .byCharWrapping
        label.keepOrder()
        super.init(frame: .zero)
        addSubview(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func height(for width: Double) -> Double { label.height(for: width - 2 * Self.margin.width) + 2 * Self.margin.height }

    override func layout() {
        super.layout()
        label.frame = bounds.insetBy(dx: Self.margin.width, dy: Self.margin.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.11).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
}

/// Who has what, side by side. A name that does not fit is left out; the number stays longer.
private final class BarView: NSView {
    private let segments: [Detail.Segment]

    init(_ segments: [Detail.Segment]) {
        self.segments = segments
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        let everyone = segments.map { "\($0.name) \($0.value)" }.joined(separator: ", ")
        setAccessibilityLabel(everyone)
        toolTip = everyone
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let gap = 2.0, total = Double(segments.reduce(0) { $0 + $1.value })
        let width = bounds.width - gap * Double(segments.count - 1)
        var x = 0.0
        for segment in segments {
            let frame = CGRect(x: x, y: 0, width: width * Double(segment.value) / total, height: bounds.height)
            segment.role.fill.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3).fill()
            let name = text(segment.name, 12, .semibold, segment.role.text), value = text("\(segment.value)", 12, .semibold, segment.role.text)
            func put(_ line: NSAttributedString, _ y: Double) {
                line.draw(at: CGPoint(x: frame.midX - line.size().width / 2, y: y))
            }
            if name.size().width + 6 <= frame.width {
                put(name, 4)
                put(value, 18)
            } else if value.size().width + 2 <= frame.width {
                put(value, 11)
            }
            x += frame.width + gap
        }
    }
}

/// The same cores as the chip in the notch, larger, next to the last five minutes.
private final class CoresView: NSView {
    private let sample: CPUSampler.Sample, history: [Double?]

    init(_ sample: CPUSampler.Sample, _ history: [Double?]) {
        self.sample = sample
        self.history = history
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Load of each core and of the last 5 minutes")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let columns = max(4, Int((Double(sample.cores.count) / 3).rounded(.up))), rows = max(1, (sample.cores.count + columns - 1) / columns)
        let side = 128.0, gap = 4.0
        let size = CGSize(width: (side - gap * Double(columns - 1)) / Double(columns), height: (bounds.height - gap * Double(rows - 1)) / Double(rows))
        for (i, load) in sample.cores.enumerated() {
            let frame = CGRect(x: Double(i % columns) * (size.width + gap), y: Double(i / columns) * (size.height + gap), width: size.width, height: size.height)
            let path = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
            NSColor(ink: 0x33474D).setFill()
            path.fill()
            NSColor(ink: Art.color(.core(percent: load))).withAlphaComponent(0.1 + 0.9 * load / 100).setFill()
            path.fill()
        }
        let left = side + 16, title = text("Last 5 min", 12, .regular, Shade.soft)
        title.draw(at: CGPoint(x: left, y: 0))
        let top = 18.0, step = (bounds.width - left + 2) / Double(history.count)
        for (i, load) in history.enumerated() {
            let height = max(2, (bounds.height - top) * (load ?? 0) / 100)
            (load.map { NSColor(ink: Art.color(.core(percent: $0))) } ?? Shade.track).setFill()
            CGRect(x: left + Double(i) * step, y: bounds.height - height, width: step - 2, height: height).fill()
        }
    }
}

private final class MeterView: NSView {
    private let name: String, note: String, percent: Double, color: NSColor, mark: Double?

    init(name: String, note: String, percent: Double, color: NSColor, mark: Double?) {
        (self.name, self.note, self.percent, self.color, self.mark) = (name, note, percent, color, mark)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(name): \(note)")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        text(name, 13, .semibold, .white).draw(at: .zero)
        let right = text(note, 13, .regular, Shade.soft)
        right.draw(at: CGPoint(x: bounds.width - right.size().width, y: 0))
        let track = CGRect(x: 0, y: 21, width: bounds.width, height: 10)
        Shade.track.setFill()
        NSBezierPath(roundedRect: track, xRadius: 4, yRadius: 4).fill()
        color.setFill()
        let filled = CGRect(x: 0, y: track.minY, width: track.width * min(100, max(0, percent)) / 100, height: track.height)
        NSBezierPath(roundedRect: filled, xRadius: 4, yRadius: 4).fill()
        if let mark {
            let line = CGRect(x: (track.width * mark / 100).rounded() - 1, y: track.minY - 3, width: 2, height: track.height + 6)
            NSColor.black.setFill()
            line.insetBy(dx: -1, dy: 0).fill()
            NSColor.white.setFill()
            line.fill()
        }
    }
}

private final class RowView: NSView {
    private let row: Detail.Row, perform: (Action) -> Void
    private var isPressed = false { didSet { needsDisplay = true } }

    init(_ row: Detail.Row, perform: @escaping (Action) -> Void) {
        self.row = row
        self.perform = perform
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(row.action == nil ? .staticText : .button)
        setAccessibilityLabel("\(row.title), \(row.note)")
        if row.action != nil { toolTip = row.isSelected ? "Show everyone again" : "Show only what this session uses" }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Shade.line.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        if row.isSelected || isPressed {
            NSColor(ink: 0xFF9A80).withAlphaComponent(isPressed ? 0.4 : 0.28).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: -6, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        var x = 0.0
        if let mood = row.mood {
            let scale = window?.backingScaleFactor ?? 2
            if let image = Art.mascot(mood, pose: 0).image(scale: scale) {
                let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
                NSImage(cgImage: image, size: size).draw(in: CGRect(origin: CGPoint(x: 0, y: 6), size: size), from: .zero, operation: .sourceOver,
                                                         fraction: 1, respectFlipped: true, hints: nil)
            }
            x = 34
        }
        let note = text(row.note, 13, .regular, Shade.soft), noteWidth = note.size().width
        note.draw(at: CGPoint(x: bounds.width - noteWidth, y: 7))
        let title = NSMutableAttributedString(attributedString: text(row.title, 13, .semibold, .white))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
        title.draw(with: CGRect(x: x, y: 7, width: bounds.width - x - noteWidth - 10, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if row.action != nil { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseDown(with event: NSEvent) { if row.action != nil { isPressed = true } }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = accessibilityPerformPress() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let action = row.action else { return false }
        perform(action)
        return true
    }
}

private final class ButtonsView: NSView {
    init(_ buttons: [Detail.Button], width: Double, perform: @escaping (Action) -> Void) {
        super.init(frame: .zero)
        var x = 0.0, y = 0.0
        for button in buttons {
            let pill = PillButton(button, perform: perform), size = CGSize(width: pill.attributedTitle.size().width.rounded(.up) + 26, height: 29)
            if x > 0, x + size.width > width { (x, y) = (0, y + size.height + 7) }
            pill.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            addSubview(pill)
            x += size.width + 8
        }
        setFrameSize(CGSize(width: width, height: y + 29))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
}

private final class PillButton: NSButton {
    private let isPrimary: Bool, perform: (Action) -> Void, choice: Action

    init(_ button: Detail.Button, perform: @escaping (Action) -> Void) {
        isPrimary = button.isPrimary
        choice = button.action
        self.perform = perform
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        attributedTitle = text(button.title, 13, .semibold, isPrimary ? NSColor(ink: 0x0A343D) : .white)
        isEnabled = button.isEnabled
        target = self
        action = #selector(press)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func press() { perform(choice) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isPrimary ? NSColor(ink: Ink.cream) : NSColor.white.withAlphaComponent(0.17)
        (isHighlighted ? fill.blended(withFraction: 0.3, of: .white) ?? fill : fill).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        super.draw(dirtyRect)
    }
}
