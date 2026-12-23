import CoreGraphics
import VitalCore

/// Every picture the notch can show. Each one is a pure function of its value, so the app
/// redraws only when the value changes and there is never a running animation.
public enum Art {
    /// Same height as the icons macOS puts in the menu bar. Shapes sit on whole points where
    /// they can, so they stay sharp on screens that are not Retina.
    public static let height = 18.0

    public struct Picture {
        public let width: Double
        let draw: (Canvas) -> Void

        /// `scale` is pixels per point.
        public func image(scale: Double) -> CGImage? {
            let w = Int((width * scale).rounded()), h = Int((Art.height * scale).rounded())
            guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return nil }
            cg.translateBy(x: 0, y: Double(h))
            cg.scaleBy(x: scale, y: -scale)
            draw(Canvas(cg: cg))
            return cg.makeImage()
        }
    }

    // MARK: CPU

    /// A chip seen from above. Each cell is a core that lights up with its load; efficiency
    /// cores get shorter cells in their own rows.
    public static func cpu(_ sample: CPUSampler.Sample) -> Picture {
        Picture(width: 25) { c in
            for x in [4.0, 8, 12, 16, 20] {
                c.rect(x, 0, 1, 2, Ink.steel)
                c.rect(x, 16, 1, 2, Ink.steel)
            }
            for y in [4.0, 7, 10, 13] {
                c.rect(0, y, 2, 1, Ink.steel)
                c.rect(23, y, 2, 1, Ink.steel)
            }
            c.rect(2, 2, 21, 14, Ink.steel, radius: 2)
            c.rect(2.5, 2.5, 20, 13, 0x16232A, radius: 1.5)

            let fast = sample.performanceCores, slow = sample.cores.count - fast
            let columns = max(4, Int((Double(sample.cores.count) / 3).rounded(.up)))
            let fastRows = (fast + columns - 1) / columns, slowRows = (slow + columns - 1) / columns
            guard fastRows + slowRows > 0 else { return }
            let width = (19 - Double(columns - 1)) / Double(columns)
            let height = (12 - Double(fastRows + slowRows - 1)) / (Double(fastRows) + Double(slowRows) / 2)
            for (i, load) in sample.cores.enumerated() {
                let isFast = i < fast, index = isFast ? i : i - fast
                let row = Double(index / columns)
                let y = isFast ? 3 + row * (height + 1) : 3 + Double(fastRows) * (height + 1) + row * (height / 2 + 1)
                let x = 3 + Double(index % columns) * (width + 1), h = isFast ? height : height / 2
                c.rect(x, y, width, h, 0x33474D)
                c.rect(x, y, width, h, color(.core(percent: load)), 0.1 + 0.9 * load / 100)
            }
        }
    }

    // MARK: Memory

    /// A memory module whose four chips fill up and change color.
    public static func memory(percent: Double, level: Level) -> Picture {
        Picture(width: 27) { c in
            let critical = level == .critical
            c.rect(0, 3, 27, 10, critical ? 0x7C2B2B : 0x2F8A66, radius: 1.5)
            for i in 0..<4 {
                let fill = min(1, max(0, percent / 25 - Double(i)))
                let x = 2 + Double(i) * 6
                c.rect(x, 5, 5, 6, critical ? 0x2E0D0D : 0x0D3426)
                c.rect(x, 11 - 6 * fill, 5, 6 * fill, color(level))
            }
            for i in 0..<9 where i != 3 { c.rect(1 + Double(i) * 3, 13, 2, 2, Ink.amber) }
        }
    }

    // MARK: Weekly Claude usage

    /// Twelve rays that light up as the week is spent. `nil` means "not known yet": all rays dim.
    public static func burst(percent: Double?) -> Picture {
        Picture(width: 15) { c in
            let used = percent ?? 0
            let level = Level.weeklyUsage(percent: used), critical = level == .critical
            let ink = level < .caution ? Ink.claude : color(level)
            let reach = 4.7 + 1.5 * used / 100
            for i in 0..<12 {
                let lit = min(1, max(0, used / 100 * 12 - Double(i)))
                let long = i % 2 == 0
                let end = reach * (critical ? (long ? 1.1 : 0.62) : (long ? 1 : 0.86)), start = reach * 0.28
                let angle = Double(i) * .pi / 6, dx = sin(angle), dy = -cos(angle)
                func ray(to r: Double, _ alpha: Double) {
                    c.line([(7.5 + dx * start, 9 + dy * start), (7.5 + dx * r, 9 + dy * r)], ink, alpha,
                           width: critical ? 1.6 : 1.3, cap: critical ? .butt : .round)
                }
                if lit < 1 { ray(to: end, 0.28) }
                if lit > 0.05 { ray(to: start + (end - start) * lit, 1) }
            }
            if critical { c.circle(7.5, 9, 2, Ink.red) }
        }
    }

    public static func color(_ level: Level) -> UInt32 {
        switch level {
        case .light: Ink.mint
        case .fine: Ink.cream
        case .caution: Ink.amber
        case .critical: Ink.red
        }
    }
}
