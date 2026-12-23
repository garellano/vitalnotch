import CoreGraphics

/// A small drawing surface: y grows downwards, colors as hex.
public struct Canvas {
    let cg: CGContext

    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UInt32, _ alpha: Double = 1, radius: Double = 0) {
        guard w > 0, h > 0 else { return }
        cg.setFillColor(.hex(color, alpha))
        let frame = CGRect(x: x, y: y, width: w, height: h)
        // Plain rectangles are several times cheaper than paths, and most shapes are plain.
        if radius > 0 {
            let r = min(radius, w / 2, h / 2)
            cg.addPath(CGPath(roundedRect: frame, cornerWidth: r, cornerHeight: r, transform: nil))
            cg.fillPath()
        } else {
            cg.fill(frame)
        }
    }

    func circle(_ x: Double, _ y: Double, _ r: Double, _ color: UInt32, _ alpha: Double = 1) {
        cg.setFillColor(.hex(color, alpha))
        cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    func line(_ points: [(Double, Double)], _ color: UInt32, _ alpha: Double = 1, width: Double, cap: CGLineCap = .round) {
        guard let first = points.first else { return }
        cg.setStrokeColor(.hex(color, alpha))
        cg.setLineWidth(width)
        cg.setLineCap(cap)
        cg.setLineJoin(.round)
        cg.move(to: CGPoint(x: first.0, y: first.1))
        for p in points.dropFirst() { cg.addLine(to: CGPoint(x: p.0, y: p.1)) }
        cg.strokePath()
    }
}

public extension CGColor {
    static func hex(_ rgb: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255,
                blue: Double(rgb & 0xFF) / 255, alpha: alpha)
    }
}

public enum Ink {
    public static let cream: UInt32 = 0xF9ECD2
    public static let amber: UInt32 = 0xFFC94D
    public static let red: UInt32 = 0xFF5A52
    public static let mint: UInt32 = 0x8FE6CF
    public static let steel: UInt32 = 0x9FB3B8
    public static let claude: UInt32 = 0xE8895F
    public static let pet: UInt32 = 0xD97757
    public static let petAsleep: UInt32 = 0xA85F47
    public static let dark: UInt32 = 0x1A0D08
}
