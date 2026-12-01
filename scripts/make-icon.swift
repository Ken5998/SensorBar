// Draws the SensorBar app icon into an .iconset folder.
// Usage: swift scripts/make-icon.swift <output>.iconset
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(2)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func render(pixels: Int) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    bitmap.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // Design on a 1024 grid, following the macOS icon template (824 pt body).
    let scale = CGFloat(pixels) / 1024
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * scale, y: y * scale) }

    let body = NSRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * scale, yRadius: 185 * scale)

    // Soft drop shadow.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale)
    shadow.shadowBlurRadius = 24 * scale
    shadow.set()
    color(0x101826).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: color(0x26354D), ending: color(0x0E1522))?.draw(in: shape, angle: -90)

    // Subtle grid lines, like a monitoring graph.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    color(0xFFFFFF, alpha: 0.06).setStroke()
    for row in stride(from: 260, through: 780, by: 130) {
        let line = NSBezierPath()
        line.move(to: p(100, CGFloat(row)))
        line.line(to: p(924, CGFloat(row)))
        line.lineWidth = 6 * scale
        line.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    // Pulse line.
    let points: [(CGFloat, CGFloat)] = [(190, 470), (380, 470), (445, 340), (530, 690), (610, 300), (668, 470), (834, 470)]
    let pulse = NSBezierPath()
    pulse.move(to: p(points[0].0, points[0].1))
    for point in points.dropFirst() {
        pulse.line(to: p(point.0, point.1))
    }
    pulse.lineWidth = 58 * scale
    pulse.lineJoinStyle = .round
    pulse.lineCapStyle = .round
    color(0x3DDC84).setStroke()
    pulse.stroke()

    // Alarm badge.
    let badgeRect = NSRect(x: 676 * scale, y: 676 * scale, width: 190 * scale, height: 190 * scale)
    let badge = NSBezierPath(ovalIn: badgeRect)
    color(0xFF3B30).setFill()
    badge.fill()
    color(0x0E1522).setStroke()
    badge.lineWidth = 22 * scale
    badge.stroke()

    return bitmap.representation(using: .png, properties: [:])
}

let variants: [(pixels: Int, name: String)] = [
    (16, "16x16"), (32, "16x16@2x"),
    (32, "32x32"), (64, "32x32@2x"),
    (128, "128x128"), (256, "128x128@2x"),
    (256, "256x256"), (512, "256x256@2x"),
    (512, "512x512"), (1024, "512x512@2x"),
]

for variant in variants {
    guard let data = render(pixels: variant.pixels) else {
        FileHandle.standardError.write(Data("could not render \(variant.name)\n".utf8))
        exit(1)
    }
    try data.write(to: output.appendingPathComponent("icon_\(variant.name).png"))
}
print("wrote \(variants.count) images to \(output.path)")
