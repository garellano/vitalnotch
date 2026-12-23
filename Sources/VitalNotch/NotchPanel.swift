import AppKit
import VitalArt

/// A window that hugs the notch, or a pill in the middle of the menu bar on screens without one.
final class NotchPanel: NSPanel {
    let notchView: NotchView
    /// Middle of the notch, or of the pill, measured from the left edge of this window.
    let centerX: Double

    init(screen: NSScreen) {
        let frame: CGRect
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let height = screen.safeAreaInsets.top
            frame = CGRect(x: left.maxX - Layout.leftEar, y: screen.frame.maxY - height,
                           width: right.minX - left.maxX + Layout.leftEar + Layout.rightEar, height: height)
        } else {
            // With an auto-hiding menu bar there is no bar to measure, so use its usual height.
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            let height = max(bar > 0 ? min(bar, 32) : NSStatusBar.system.thickness, Art.height)
            let width = Layout.leftEar + Layout.pillGap + Layout.rightEar
            frame = CGRect(x: (screen.frame.midX - width / 2).rounded(), y: screen.frame.maxY - height, width: width, height: height)
        }
        centerX = (Layout.leftEar + frame.width - Layout.rightEar) / 2
        notchView = NotchView(size: frame.size, pixelsPerPoint: screen.backingScaleFactor)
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
