import CoreGraphics
import VitalCore

extension Mood {
    /// Poses per second. Zero means the picture is still and the app sets no timer at all.
    public var posesPerSecond: Double {
        switch self {
        case .sleeping: 0
        case .overloaded: 4
        case .thinking, .working, .waiting, .done: 2
        }
    }

    /// Number of different poses before the cycle repeats.
    public var poses: Int {
        switch self {
        case .sleeping: 1
        case .thinking: 4
        case .working, .overloaded: 6
        case .waiting, .done: 2
        }
    }
}

extension Art {
    /// The mascot is a flip book: each pose is a still picture, and poses are cached.
    public static func mascot(_ mood: Mood, pose: Int) -> Picture {
        Picture(width: 48) { c in Mascot(c: c, mood: mood, pose: pose).draw() }
    }
}

private struct Mascot {
    /// One "pixel" of the mascot: 3 device pixels on a Retina screen, so its edges stay crisp.
    static let unit = 1.5

    let c: Canvas
    let mood: Mood
    let pose: Int
    var odd: Bool { pose % 2 == 1 }

    var top: Double {
        switch mood {
        case .sleeping: 15
        case .done: odd ? 8 : 11.5
        case .overloaded: odd ? 10.5 : 11.5
        default: 11.5
        }
    }

    func draw() {
        let skin = mood == .sleeping ? Ink.petAsleep : Ink.pet
        body(3, 0, 12, 8, skin)
        if mood != .sleeping {
            for x in [4.0, 6, 11, 13] { body(x, 8, 1, mood == .done && odd ? 3 : 2) }
        }
        switch mood {
        case .sleeping: sleeping()
        case .thinking: thinking()
        case .working: typing()
        case .overloaded: typing(); helmet()
        case .waiting: waiting()
        case .done: celebrating()
        }
    }

    /// Rectangle in mascot pixels, relative to the head.
    func body(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UInt32 = Ink.pet) {
        let u = Self.unit
        c.rect(x * u, top + y * u, w * u, h * u, color)
    }

    /// Rectangle with mascot-pixel x, but fixed y and height in points.
    func prop(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UInt32) {
        c.rect(x * Self.unit, y, w * Self.unit, h, color)
    }

    func eyes(shift: Double, y: Double, height: Double) {
        body(5 + shift, y, 1, height, Ink.dark)
        body(12 + shift, y, 1, height, Ink.dark)
    }

    func sleeping() {
        body(1.5, 5.5, 15, 1.7, Ink.petAsleep)
        body(4.4, 3.6, 2.4, 0.7, Ink.dark)
        body(11.4, 3.6, 2.4, 0.7, Ink.dark)
        letterZ(x: 26.5, y: 9.5, size: 4.6, 0xB7C9CA, width: 1.5)
        letterZ(x: 32.5, y: 4.5, size: 3.4, 0x7F9698, width: 1.2)
    }

    func letterZ(x: Double, y: Double, size s: Double, _ color: UInt32, width: Double) {
        c.line([(x, y), (x + s, y), (x, y + s * 1.1), (x + s, y + s * 1.1)], color, width: width)
    }

    func thinking() {
        body(1, 4, 16, 2)
        eyes(shift: 0.5, y: 1, height: 2)
        for i in 0..<3 {
            let n = Double(i)
            c.circle((17.8 + n * 3) * Self.unit, 9 - n * 0.8, 1.4 + n * 0.35, Ink.cream, i <= pose % 4 ? 1 : 0.18)
        }
    }

    func typing() {
        body(1, odd ? 2.6 : 4, 2, 2)
        body(15, odd ? 4 : 5.4, 2.6, 2)
        eyes(shift: 1, y: 2.4, height: 2)
        prop(18, 26, 7.5, 1.8, 0xC4D2D4)
        c.line([(25 * Self.unit, 26), (27.4 * Self.unit, 15.5)], 0xC4D2D4, width: 1.7, cap: .butt)
        prop(18.4 + Double(pose % 3) * 2, 24.2, 1.6, 1, Ink.mint)
    }

    func helmet() {
        body(4, -2.6, 10, 2.4, Ink.amber)
        body(2.6, -0.5, 12.8, 1.1, Ink.amber)
        body(8.2, -3.4, 1.6, 1.4, Ink.amber)
        prop(odd ? 0.6 : 0, odd ? 8.5 : 13, 1.2, 2.4, 0x8FD6F2)
        prop(odd ? 21 : 20, odd ? 17 : 13, 1.1, 1.6, Ink.amber)
        prop(odd ? 23 : 22.6, odd ? 12 : 18, 1.1, 1.6, Ink.amber)
    }

    func waiting() {
        body(1, 4, 2, 2)
        eyes(shift: 0, y: 2, height: 2.4)
        body(15, odd ? -2.4 : 0, 1.8, odd ? 5.4 : 4.4)
        let x = 20.5 * Self.unit
        c.rect(x, 4, 10.5, 17, Ink.amber, radius: 3)
        c.rect(x + 4.2, 7, 2.1, 7, Ink.dark)
        c.rect(x + 4.2, 15.6, 2.1, 2.1, Ink.dark)
    }

    func celebrating() {
        body(1.2, odd ? -1.6 : 1, 1.8, 5)
        body(15, odd ? -1.6 : 1, 1.8, 5)
        let u = Self.unit
        for x in [4.6, 11.6] {
            let y = top + 3.6 * u
            c.line([(x * u, y), ((x + 1.1) * u, y - 1.3 * u), ((x + 2.2) * u, y)], Ink.dark, width: 1.3)
        }
        c.line([(19.6 * u, 14), (19.6 * u + 3, 17.4), (19.6 * u + 9, 10)], Ink.mint, width: 2.6)
    }
}
