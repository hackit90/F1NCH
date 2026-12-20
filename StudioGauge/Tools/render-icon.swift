import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let markURL = URL(fileURLWithPath: "Resources/FluxfinchMark.png")
guard let mark = NSImage(contentsOf: markURL) else { fatalError("Could not read FluxfinchMark.png") }
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let sky = NSColor(srgbRed: 0.075, green: 0.156, blue: 0.224, alpha: 1)
let ink = NSColor(srgbRed: 0.026, green: 0.053, blue: 0.102, alpha: 1)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!
        context.imageInterpolation = .high
        context.cgContext.scaleBy(x: CGFloat(pixels) / 128, y: CGFloat(pixels) / 128)
        let plate = NSBezierPath(roundedRect: CGRect(x: 6, y: 6, width: 116, height: 116), xRadius: 26, yRadius: 26)
        NSGradient(starting: sky, ending: ink)!.draw(in: plate, angle: -65)
        mark.draw(in: CGRect(x: 5, y: 6, width: 117, height: 117), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
