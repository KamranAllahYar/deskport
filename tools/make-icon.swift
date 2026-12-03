// Draws Deskport's app icon and writes assets/Deskport.icns.
// Usage: swift tools/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = root.appendingPathComponent("build/Deskport.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func draw(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024  // design on a 1024 grid

    // Background tile (macOS icon grid: 824pt tile, centred).
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.62, blue: 0.62, alpha: 1),
                        NSColor(srgbRed: 0.16, green: 0.24, blue: 0.62, alpha: 1)])!
        .draw(in: tilePath, angle: -60)
    NSGraphicsContext.restoreGraphicsState()

    // Desktop screen (16:9) with a taskbar.
    let screen = NSRect(x: 196 * s, y: 380 * s, width: 632 * s, height: 356 * s)
    NSColor.white.withAlphaComponent(0.95).setFill()
    NSBezierPath(roundedRect: screen, xRadius: 36 * s, yRadius: 36 * s).fill()
    let inner = screen.insetBy(dx: 22 * s, dy: 22 * s)
    NSGradient(colors: [NSColor(srgbRed: 0.83, green: 0.93, blue: 0.95, alpha: 1),
                        NSColor(srgbRed: 0.70, green: 0.80, blue: 0.93, alpha: 1)])!
        .draw(in: NSBezierPath(roundedRect: inner, xRadius: 18 * s, yRadius: 18 * s), angle: -90)
    // Two app windows on the desktop.
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 262 * s, y: 470 * s, width: 210 * s, height: 200 * s), xRadius: 14 * s, yRadius: 14 * s).fill()
    NSBezierPath(roundedRect: NSRect(x: 500 * s, y: 500 * s, width: 260 * s, height: 190 * s), xRadius: 14 * s, yRadius: 14 * s).fill()
    // Taskbar.
    NSColor(srgbRed: 0.16, green: 0.24, blue: 0.62, alpha: 0.85).setFill()
    NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: 40 * s), xRadius: 10 * s, yRadius: 10 * s).fill()
    // Stand.
    NSColor.white.withAlphaComponent(0.95).setFill()
    NSBezierPath(rect: NSRect(x: 482 * s, y: 312 * s, width: 60 * s, height: 70 * s)).fill()
    NSBezierPath(roundedRect: NSRect(x: 392 * s, y: 292 * s, width: 240 * s, height: 30 * s), xRadius: 15 * s, yRadius: 15 * s).fill()

    // Phone in front, bottom-left.
    let phone = NSRect(x: 214 * s, y: 196 * s, width: 170 * s, height: 320 * s)
    NSGraphicsContext.saveGraphicsState()
    let phoneShadow = NSShadow()
    phoneShadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    phoneShadow.shadowBlurRadius = 18 * s
    phoneShadow.shadowOffset = NSSize(width: 6 * s, height: -8 * s)
    phoneShadow.set()
    NSColor(srgbRed: 0.08, green: 0.10, blue: 0.20, alpha: 1).setFill()
    NSBezierPath(roundedRect: phone, xRadius: 30 * s, yRadius: 30 * s).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(srgbRed: 0.22, green: 0.80, blue: 0.70, alpha: 1),
                        NSColor(srgbRed: 0.25, green: 0.50, blue: 0.95, alpha: 1)])!
        .draw(in: NSBezierPath(roundedRect: phone.insetBy(dx: 12 * s, dy: 12 * s), xRadius: 20 * s, yRadius: 20 * s), angle: -70)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(String, CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in sizes {
    let png = draw(size: size).representation(using: .png, properties: [:])!
    try! png.write(to: iconset.appendingPathComponent("\(name).png"))
}
print(iconset.path)
