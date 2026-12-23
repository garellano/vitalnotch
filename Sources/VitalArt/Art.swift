import CoreGraphics
import VitalCore

/// Every picture the notch can show. Each one is a pure function of its value, so the app
/// redraws only when the value changes and there is never a running animation.
public enum Art {
    /// Design height. Everything else scales from it.
    public static let height = 32.0

    public struct Picture {
        public let width: Double
        let draw: (Canvas) -> Void

        /// `scale` is pixels per design point.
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

    /// A chip seen from above. Each cell is a core that lights up with its load.
    public static func cpu(_ sample: CPUSampler.Sample) -> Picture {
        Picture(width: 44) { c in
            for x in stride(from: 6.5, to: 38, by: 5.1) {
                c.rect(x, 1.2, 1.7, 3.4, Ink.steel)
                c.rect(x, 27.4, 1.7, 3.4, Ink.steel)
            }
            for y in [7, 12.5, 18, 23] {
                c.rect(0, y, 3.4, 1.7, Ink.steel)
                c.rect(40, y, 3.4, 1.7, Ink.steel)
            }
            c.rect(3.2, 4.5, 37, 23, 0x1B292E, radius: 2.5)
            c.frame(3.2, 4.5, 37, 23, Ink.steel, width: 1.1, radius: 2.5)

            let count = max(sample.cores.count, 1)
            let columns = max(4, Int((Double(count) / 3).rounded(.up)))
            let rows = Int((Double(count) / Double(columns)).rounded(.up))
            let stepX = 32.8 / Double(columns), stepY = 20.7 / Double(rows)
            for (i, load) in sample.cores.enumerated() {
                let x = 6 + Double(i % columns) * stepX, y = 7 + Double(i / columns) * stepY
                let h = (stepY - 1.2) * (i >= sample.performanceCores ? 0.77 : 1)
                c.rect(x, y, stepX - 1.2, h, 0x33474D, radius: 1)
                c.rect(x, y, stepX - 1.2, h, color(.core(percent: load)), 0.12 + 0.88 * load / 100, radius: 1)
            }
        }
    }

    // MARK: Memory

    /// A memory module whose four chips fill up and change color.
    public static func memory(percent: Double, level: Level) -> Picture {
        Picture(width: 47) { c in
            let critical = level == .critical
            c.rect(0, 5, 47, 17.5, critical ? 0x7C2B2B : 0x2F8A66, radius: 1.5)
            for i in 0..<4 {
                let fill = min(1, max(0, percent / 25 - Double(i)))
                let x = 3.2 + Double(i) * 10.6
                c.rect(x, 7.6, 8.6, 11.6, critical ? 0x2E0D0D : 0x0D3426, radius: 1)
                c.rect(x, 19.2 - 11.6 * fill, 8.6, 11.6 * fill, color(level), radius: 1)
            }
            for i in 0..<11 where i != 4 { c.rect(1.2 + Double(i) * 4.1, 22.8, 2.9, 5, Ink.amber, radius: 0.6) }
        }
    }

    // MARK: Weekly Claude usage

    /// Twelve rays that light up as the week is spent. `nil` means "not known yet": all rays dim.
    public static func burst(percent: Double?) -> Picture {
        Picture(width: 32) { c in
            let used = percent ?? 0
            let level = Level.weeklyUsage(percent: used), critical = level == .critical
            let ink = level < .caution ? Ink.claude : color(level)
            let reach = 9.5 + 4 * used / 100
            for i in 0..<12 {
                let lit = min(1, max(0, used / 100 * 12 - Double(i)))
                let long = i % 2 == 0
                let end = reach * (critical ? (long ? 1.1 : 0.62) : (long ? 1 : 0.86)), start = reach * 0.26
                let angle = Double(i) * .pi / 6, dx = sin(angle), dy = -cos(angle)
                func ray(to r: Double, _ alpha: Double) {
                    c.line([(16 + dx * start, 16 + dy * start), (16 + dx * r, 16 + dy * r)], ink, alpha,
                           width: critical ? 3.4 : 2.7, cap: critical ? .butt : .round)
                }
                ray(to: end, 0.24)
                if lit > 0.05 { ray(to: start + (end - start) * lit, 1) }
            }
            if critical { c.circle(16, 16, 4, Ink.red) }
        }
    }

    static func color(_ level: Level) -> UInt32 {
        switch level {
        case .light: Ink.mint
        case .fine: Ink.cream
        case .caution: Ink.amber
        case .critical: Ink.red
        }
    }
}
