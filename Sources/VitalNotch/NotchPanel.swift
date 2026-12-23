import AppKit
import VitalArt

/// A window that hugs the notch, or a pill in the middle of the menu bar on screens without one.
final class NotchPanel: NSPanel {
    let notchView: NotchView

    init(screen: NSScreen) {
        let frame: CGRect, unit: Double
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let height = screen.safeAreaInsets.top
            unit = height / Art.height
            let ear = Layout.ear * unit
            frame = CGRect(x: left.maxX - ear, y: screen.frame.maxY - height, width: right.minX - left.maxX + 2 * ear, height: height)
        } else {
            // With an auto-hiding menu bar there is no bar to measure, so use its usual height.
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            let height = bar > 0 ? min(bar, Art.height) : NSStatusBar.system.thickness
            unit = height / Art.height
            let width = (2 * Layout.ear * unit).rounded()
            frame = CGRect(x: (screen.frame.midX - width / 2).rounded(), y: screen.frame.maxY - height, width: width, height: height)
        }
        notchView = NotchView(size: frame.size, unit: unit, pixelsPerPoint: screen.backingScaleFactor)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = notchView
        setFrame(frame, display: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // The system pushes windows below the menu bar unless told otherwise.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
