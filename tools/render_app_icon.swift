import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else {
    fputs("Usage: render_app_icon <input.png|input.icns> <output.png>\n", stderr)
    exit(1)
}
let inputURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])

func loadSourceBitmap(from url: URL) -> NSBitmapImageRep? {
    if let data = try? Data(contentsOf: url),
       let direct = NSBitmapImageRep(data: data),
       direct.pixelsWide > 0, direct.pixelsHigh > 0 {
        return direct
    }
    guard let image = NSImage(contentsOf: url),
          let best = image.representations.max(by: { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }) else {
        return nil
    }
    let w = max(best.pixelsWide, Int(image.size.width))
    let h = max(best.pixelsHigh, Int(image.size.height))
    guard w > 0, h > 0,
          let rep = NSBitmapImageRep(
              bitmapDataPlanes: nil,
              pixelsWide: w,
              pixelsHigh: h,
              bitsPerSample: 8,
              samplesPerPixel: 4,
              hasAlpha: true,
              isPlanar: false,
              colorSpaceName: .deviceRGB,
              bytesPerRow: 0,
              bitsPerPixel: 0
          ) else {
        return nil
    }
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)
    ctx?.imageInterpolation = .high
    NSGraphicsContext.current = ctx
    best.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func findBounds(in rep: NSBitmapImageRep, minAlpha: Int) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
    let w = rep.pixelsWide
    let h = rep.pixelsHigh
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h {
        for x in 0..<w {
            guard let color = rep.colorAt(x: x, y: y) else { continue }
            let a = Int((color.alphaComponent * 255.0).rounded())
            if a >= minAlpha {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }
    guard maxX >= minX, maxY >= minY else { return nil }
    return (minX, maxX, minY, maxY)
}

guard let sourceRep = loadSourceBitmap(from: inputURL) else {
    fputs("Failed to load icon image from \(inputURL.path)\n", stderr)
    exit(1)
}

let w = sourceRep.pixelsWide
let h = sourceRep.pixelsHigh
let size = 1024

let bounds = findBounds(in: sourceRep, minAlpha: 220)
    ?? findBounds(in: sourceRep, minAlpha: 128)
    ?? (minX: 0, maxX: w - 1, minY: 0, maxY: h - 1)

let gearCenterX = Double(bounds.minX + bounds.maxX) / 2.0
let gearCenterYBottomUp = Double(h - 1) - Double(bounds.minY + bounds.maxY) / 2.0
let gearSpan = max(Double(bounds.maxX - bounds.minX + 1), Double(bounds.maxY - bounds.minY + 1))
let targetGearSpan = Double(size) * 0.78
let scale = targetGearSpan / gearSpan

let drawRect = NSRect(
    x: Double(size) / 2.0 - gearCenterX * scale,
    y: Double(size) / 2.0 - gearCenterYBottomUp * scale,
    width: Double(w) * scale,
    height: Double(h) * scale
)

guard let outRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate output bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: outRep)
ctx?.imageInterpolation = .high
NSGraphicsContext.current = ctx
NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()
sourceRep.draw(
    in: drawRect,
    from: .zero,
    operation: .sourceOver,
    fraction: 1.0,
    respectFlipped: false,
    hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
)
NSGraphicsContext.restoreGraphicsState()

guard let png = outRep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: outputURL)
