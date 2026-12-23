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
        Picture(width: 27) { c in Mascot(c: c, mood: mood, pose: pose).draw() }
    }
}

/// Pixel art on a one-point grid, so every edge is sharp on any screen.
private struct Mascot {
    let c: Canvas
    let mood: Mood
    let pose: Int
    var odd: Bool { pose % 2 == 1 }

    /// Where the head starts. Hopping is just a different `top`.
    var top: Double {
        switch mood {
        case .sleeping: 7
        case .done: odd ? 3 : 5
        case .overloaded: odd ? 4 : 5
        default: 5
        }
    }

    func draw() {
        body(3, 0, 12, 8, mood == .sleeping ? Ink.petAsleep : Ink.pet)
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

    /// Rectangle relative to the head, so it hops with it.
    func body(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UInt32 = Ink.pet) {
        c.rect(x, top + y, w, h, color)
    }

    func eyes(_ x: Double, y: Double, height: Double) {
        body(x, y, 1, height, Ink.dark)
        body(x + 7, y, 1, height, Ink.dark)
    }

    func sleeping() {
        body(1, 6, 16, 2, Ink.petAsleep)
        body(4, 4, 3, 1, Ink.dark)
        body(11, 4, 3, 1, Ink.dark)
        letterZ(x: 17.5, y: 4.5, size: 3.5, 0xB7C9CA, width: 1.1)
        letterZ(x: 22.5, y: 1, size: 2.5, 0x7F9698, width: 0.9)
    }

    func letterZ(x: Double, y: Double, size s: Double, _ color: UInt32, width: Double) {
        c.line([(x, y), (x + s, y), (x, y + s * 1.1), (x + s, y + s * 1.1)], color, width: width)
    }

    func thinking() {
        body(1, 4, 16, 2)
        eyes(6, y: 1, height: 2)
        for (i, dot) in [(18.5, 5.5, 1.0), (21.5, 4.5, 1.25), (25, 3.5, 1.5)].enumerated() {
            c.circle(dot.0, dot.1, dot.2, Ink.cream, i <= pose % 4 ? 1 : 0.2)
        }
    }

    func typing() {
        body(1, odd ? 3 : 4, 2, 2)
        body(15, odd ? 4 : 5, 3, 2)
        eyes(6, y: 2, height: 2)
        c.rect(18, 14, 7, 1, 0xC4D2D4)
        c.line([(24.8, 14.5), (26.2, 8)], 0xC4D2D4, width: 1.1, cap: .butt)
        c.rect(18 + Double(pose % 3) * 2, 13, 1, 1, Ink.mint)
    }

    func helmet() {
        body(8, -4, 2, 1, Ink.amber)
        body(4, -3, 10, 2, Ink.amber)
        body(2, -1, 14, 1, Ink.amber)
        c.rect(0, odd ? 4 : 7, 1, 2, 0x8FD6F2)
        c.rect(odd ? 21 : 20, odd ? 9 : 6, 1, 1, Ink.amber)
        c.rect(odd ? 22 : 23, odd ? 5 : 10, 1, 1, Ink.amber)
    }

    func waiting() {
        body(1, 4, 2, 2)
        eyes(5, y: 2, height: 2)
        body(15, odd ? -2 : 0, 2, odd ? 5 : 4)
        c.rect(20, 3, 6, 12, Ink.amber, radius: 1.5)
        c.rect(22, 5, 2, 5, Ink.dark)
        c.rect(22, 11, 2, 2, Ink.dark)
    }

    func celebrating() {
        body(1, odd ? -2 : 1, 2, 5)
        body(15, odd ? -2 : 1, 2, 5)
        for x in [4.5, 11.0] {
            c.line([(x, top + 4), (x + 1.25, top + 2.5), (x + 2.5, top + 4)], Ink.dark, width: 1)
        }
        c.line([(19.5, 9), (21.5, 11.2), (25.5, 6)], Ink.mint, width: 1.7)
    }
}
