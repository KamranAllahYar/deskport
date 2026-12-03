// Draws the DMG window background and writes assets/dmg-background.png (660×420)
// and assets/dmg-background@2x.png. make-dmg.sh combines them into one HiDPI TIFF.
// Usage: swift tools/make-dmg-background.swift [project-root]
//
// Layout (points, origin top-left, must match make-dmg.sh):
//   window 660×420, app icon centred at (170, 200), Applications at (490, 200), icon size 128.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let assets = root.appendingPathComponent("assets")
try! FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

let width: CGFloat = 660, height: CGFloat = 420
let appCenter = CGPoint(x: 170, y: 200), applicationsCenter = CGPoint(x: 490, y: 200)

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)   // draw in points
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Flip so the layout reads top-left like Finder's icon positions.
    let flip = NSAffineTransform()
    flip.translateX(by: 0, yBy: height)
    flip.scaleX(by: 1, yBy: -1)
    flip.concat()

    // Background: soft light gradient with a faint brand tint.
    NSGradient(colors: [NSColor(srgbRed: 0.97, green: 0.98, blue: 1.00, alpha: 1),
                        NSColor(srgbRed: 0.88, green: 0.93, blue: 0.97, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)

    // Faint 16:9 "desktop" frames echoing the app icon.
    NSColor(srgbRed: 0.16, green: 0.24, blue: 0.62, alpha: 0.05).setFill()
    NSBezierPath(roundedRect: NSRect(x: 420, y: 300, width: 300, height: 169), xRadius: 18, yRadius: 18).fill()
    NSBezierPath(roundedRect: NSRect(x: -60, y: -40, width: 240, height: 135), xRadius: 18, yRadius: 18).fill()

    func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerY: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        let str = NSAttributedString(string: string, attributes: attrs)
        let h = str.size().height
        // Text draws upright in a flipped context only when the context says it's flipped.
        NSGraphicsContext.saveGraphicsState()
        let unflip = NSAffineTransform()
        unflip.translateX(by: 0, yBy: centerY + h / 2)
        unflip.scaleX(by: 1, yBy: -1)
        unflip.concat()
        str.draw(in: NSRect(x: 0, y: 0, width: width, height: h))
        NSGraphicsContext.restoreGraphicsState()
    }

    let ink = NSColor(srgbRed: 0.12, green: 0.18, blue: 0.40, alpha: 1)
    text("Install Deskport", size: 22, weight: .semibold, color: ink, centerY: 52)
    text("Drag Deskport onto the Applications folder", size: 13, weight: .regular,
         color: ink.withAlphaComponent(0.65), centerY: 80)

    // Arrow between the two icons.
    let startX = appCenter.x + 84, endX = applicationsCenter.x - 84, y = appCenter.y
    let arrow = NSBezierPath()
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.setLineDash([2, 13], count: 2, phase: 0)
    arrow.move(to: CGPoint(x: startX, y: y))
    arrow.line(to: CGPoint(x: endX - 30, y: y))
    let accent = NSColor(srgbRed: 0.13, green: 0.50, blue: 0.62, alpha: 0.85)
    accent.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: CGPoint(x: endX, y: y))
    head.line(to: CGPoint(x: endX - 22, y: y - 14))
    head.line(to: CGPoint(x: endX - 22, y: y + 14))
    head.close()
    accent.setFill()
    head.fill()

    // Footer note.
    text("Works over USB or Wi-Fi · Nothing to install on the phone", size: 11, weight: .regular,
         color: ink.withAlphaComponent(0.45), centerY: 380)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try! render(scale: 1).write(to: assets.appendingPathComponent("dmg-background.png"))
try! render(scale: 2).write(to: assets.appendingPathComponent("dmg-background@2x.png"))
print("wrote assets/dmg-background.png and @2x")
