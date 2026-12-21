import AppKit

func drawIcon(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 100
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat,
              _ start: NSColor, _ end: NSColor) {
        let path = NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                                xRadius: radius, yRadius: radius)
        NSGradient(starting: start, ending: end)!.draw(in: path, angle: -65)
    }
    let ink = NSColor(srgbRed: 0.025, green: 0.08, blue: 0.19, alpha: 1)
    let mint = NSColor(srgbRed: 0.35, green: 1, blue: 0.82, alpha: 1)
    let blue = NSColor(srgbRed: 0.15, green: 0.43, blue: 1, alpha: 1)
    tile(9, 9, 82, 82, 19, .init(srgbRed: 0.14, green: 0.24, blue: 0.38, alpha: 1), ink)
    tile(22, 40, 47, 32, 5, .white, mint)
    tile(25, 43, 41, 26, 3, mint, blue)
    tile(37, 30, 44, 32, 6, ink, ink)
    tile(39, 32, 40, 28, 4, .white, .white)
    tile(42, 35, 34, 22, 2, blue, .init(srgbRed: 0.24, green: 0.16, blue: 0.8, alpha: 1))
    tile(35, 26, 48, 4, 2, .white, .lightGray)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let path = ".build/Reframe.iconset/icon_\(size)x\(size)\(suffix).png"
        try drawIcon(size * scale).write(to: URL(fileURLWithPath: path))
    }
}
