import AppKit
import ImageIO
import UniformTypeIdentifiers
import VitalArt
import VitalCore

/// `VitalNotch --render <folder>`: saves every state as a PNG, to review the art without the app.
enum Gallery {
    static func render(to folder: String) throws {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let busy: [Double] = [95, 90, 70, 30, 88, 62, 15, 5, 40, 20, 5, 0]
        let rows: [[Art.Picture]] = [
            [0.0, 35, 70, 100].map { load in Art.cpu(.init(cores: Array(repeating: load, count: 12), performanceCores: 8)) }
                + [Art.cpu(.init(cores: busy, performanceCores: 8)), Art.cpu(.init(cores: Array(busy.prefix(8)), performanceCores: 4)), Art.cpu(.init(cores: busy + busy.prefix(4), performanceCores: 12))],
            [20.0, 45, 70, 86, 97].map { Art.memory(percent: $0, level: .memory(percent: $0)) },
            [nil, 5, 25, 62, 82, 96, 100].map { Art.burst(percent: $0) },
        ] + Mood.allCases.map { mood in (0..<mood.poses).map { Art.mascot(mood, pose: $0) } }
        try save(sheet(rows, scale: 10), to: url.appendingPathComponent("states.png"))
    }

    private static func sheet(_ rows: [[Art.Picture]], scale: Double) -> CGImage? {
        let cell = CGSize(width: 31 * scale, height: 21 * scale)
        let columns = rows.map(\.count).max() ?? 1
        let size = CGSize(width: cell.width * Double(columns), height: cell.height * Double(rows.count))
        guard let cg = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.setFillColor(.black)
        cg.fill(CGRect(origin: .zero, size: size))
        for (r, row) in rows.enumerated() {
            for (i, picture) in row.enumerated() {
                guard let image = picture.image(scale: scale) else { continue }
                cg.draw(image, in: CGRect(x: Double(i) * cell.width + 2 * scale, y: size.height - Double(r + 1) * cell.height + 1.5 * scale,
                                          width: Double(image.width), height: Double(image.height)))
            }
        }
        return cg.makeImage()
    }

    private static func save(_ image: CGImage?, to url: URL) throws {
        guard let image, let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
