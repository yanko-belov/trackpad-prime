import AppKit

// Resample the selected artwork without drawing, recoloring, cropping, or
// flattening it. Each icon size is rendered directly from the original PNG.
func fail(_ message: String) -> Never {
    fputs("make-icon: \(message)\n", stderr)
    exit(1)
}

guard CommandLine.arguments.count == 3 else {
    fail("Usage: swift scripts/make-icon.swift <source.png> <output-directory>")
}
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputURL = URL(fileURLWithPath: CommandLine.arguments[2])
let destination = outputURL.appendingPathComponent("AppIcon.iconset", isDirectory: true)
guard let data = try? Data(contentsOf: sourceURL),
      let sourceRepresentation = NSBitmapImageRep(data: data),
      let sourceImage = sourceRepresentation.cgImage else {
    fail("Cannot decode the selected icon at \(sourceURL.path).")
}
guard sourceImage.width == sourceImage.height, sourceImage.width >= 1024 else {
    fail("The selected artwork must be square and at least 1024 × 1024 pixels.")
}

do {
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            guard let representation = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixels,
                pixelsHigh: pixels,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ), let graphics = NSGraphicsContext(bitmapImageRep: representation) else {
                fail("Cannot allocate the \(pixels)-pixel icon representation.")
            }
            graphics.imageInterpolation = .high
            let context = graphics.cgContext
            let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
            context.clear(bounds)
            context.interpolationQuality = .high
            context.setBlendMode(.copy)
            context.draw(sourceImage, in: bounds)
            // Store logical dimensions consistently for the 1x and 2x files.
            representation.size = NSSize(width: size, height: size)
            guard let png = representation.representation(using: .png, properties: [:]) else {
                fail("Cannot encode the \(pixels)-pixel icon representation.")
            }
            let suffix = scale == 2 ? "@2x" : ""
            let filename = "icon_\(size)x\(size)\(suffix).png"
            try png.write(to: destination.appendingPathComponent(filename), options: .atomic)
        }
    }
    print("Created 10 icon representations from \(sourceURL.lastPathComponent).")
} catch {
    fail(error.localizedDescription)
}
