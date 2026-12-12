// Draws the app icon and writes mac/Resources/AppIcon.icns.
// Run from the repo: swift mac/scripts/make-icon.swift
// The design: a white box truck inside an amber stopwatch ring (idle time running),
// on a deep navy rounded square that follows the macOS icon grid.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "mac")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
let output = root.appendingPathComponent("Resources/AppIcon.icns")
let preview = root.appendingPathComponent("Resources/AppIcon-1024.png")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let navyTop = color(0x24364A)
let navyBottom = color(0x111A24)
let amber = color(0xF2A23A)

let white = color(0xFFFFFF)

/// Draws the icon on a 1024-point canvas, y pointing up.
func drawIcon() {
    // Background: rounded square on the macOS grid (824 pt with 100 pt margins), with a soft shadow.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    navyBottom.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: navyTop, ending: navyBottom)!.draw(in: tilePath, angle: -90)

    let center = NSPoint(x: 512, y: 494)
    let radius: CGFloat = 272
    let ringWidth: CGFloat = 46

    // Stopwatch crown and stem, above the ring.
    amber.setFill()
    NSBezierPath(roundedRect: NSRect(x: 497, y: center.y + radius + 14, width: 30, height: 40), xRadius: 6, yRadius: 6).fill()
    NSBezierPath(roundedRect: NSRect(x: 464, y: center.y + radius + 48, width: 96, height: 34), xRadius: 14, yRadius: 14).fill()

    // Ring track, then the elapsed-time arc from 12 o'clock clockwise.
    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
    track.lineWidth = ringWidth
    white.withAlphaComponent(0.12).setStroke()
    track.stroke()

    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: -205, clockwise: true)
    arc.lineWidth = ringWidth
    arc.lineCapStyle = .round
    amber.setStroke()
    arc.stroke()

    // Truck, facing right, centred in the ring.
    let ox: CGFloat = -6, oy: CGFloat = -10
    white.setFill()
    // Cargo box.
    NSBezierPath(roundedRect: NSRect(x: 318 + ox, y: 444 + oy, width: 246, height: 184), xRadius: 20, yRadius: 20).fill()
    // Cab with a sloped windshield.
    let cab = NSBezierPath()
    cab.move(to: NSPoint(x: 578 + ox, y: 444 + oy))
    cab.line(to: NSPoint(x: 692 + ox, y: 444 + oy))
    cab.curve(to: NSPoint(x: 706 + ox, y: 460 + oy), controlPoint1: NSPoint(x: 701 + ox, y: 444 + oy), controlPoint2: NSPoint(x: 706 + ox, y: 450 + oy))
    cab.line(to: NSPoint(x: 706 + ox, y: 528 + oy))
    cab.line(to: NSPoint(x: 662 + ox, y: 592 + oy))
    cab.curve(to: NSPoint(x: 644 + ox, y: 602 + oy), controlPoint1: NSPoint(x: 657 + ox, y: 599 + oy), controlPoint2: NSPoint(x: 651 + ox, y: 602 + oy))
    cab.line(to: NSPoint(x: 590 + ox, y: 602 + oy))
    cab.curve(to: NSPoint(x: 578 + ox, y: 590 + oy), controlPoint1: NSPoint(x: 583 + ox, y: 602 + oy), controlPoint2: NSPoint(x: 578 + ox, y: 597 + oy))
    cab.close()
    cab.fill()
    // Cab window.
    navyBottom.setFill()
    let window = NSBezierPath()
    window.move(to: NSPoint(x: 600 + ox, y: 530 + oy))
    window.line(to: NSPoint(x: 680 + ox, y: 530 + oy))
    window.line(to: NSPoint(x: 646 + ox, y: 580 + oy))
    window.line(to: NSPoint(x: 600 + ox, y: 580 + oy))
    window.close()
    window.fill()

    // Wheels: a navy cut-out around each so they read apart from the body.
    for x in [394.0, 636.0] {
        let c = NSPoint(x: CGFloat(x) + ox, y: 438 + oy)
        color(0x192533).setFill() // the background colour at wheel height
        NSBezierPath(ovalIn: NSRect(x: c.x - 62, y: c.y - 62, width: 124, height: 124)).fill()
        white.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 46, y: c.y - 46, width: 92, height: 92)).fill()
        amber.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 17, y: c.y - 17, width: 34, height: 34)).fill()
    }
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try render(pixels: 1024).write(to: preview)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(output.path)")
print("Wrote \(preview.path)")
