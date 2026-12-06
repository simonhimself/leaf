// Draws Leaf's app icon and writes Resources/Leaf.icns.
// Run from the repo root:  swift scripts/make-icon.swift
// (Drawn in code rather than generated so it stays crisp at every size and is easy to tweak.)
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let px = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: size / 1024, y: size / 1024) // draw on a 1024 grid

    // --- Tile (Apple's grid: 824pt body, centred) ---
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    color(0xFBFAF7).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    NSGradient(starting: color(0xFFFEFB), ending: color(0xEFE8DC))!.draw(in: tile, angle: -90)

    // Faint "lines of text" on the paper.
    color(0xDDD5C7).setFill()
    let lines: [(CGFloat, CGFloat, CGFloat)] = [(232, 730, 300), (232, 676, 420), (232, 622, 250),
                                                (232, 300, 380), (232, 246, 220)]
    for (x, y, w) in lines {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 22), xRadius: 11, yRadius: 11).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // --- The leaf, tilted ---
    ctx.saveGState()
    ctx.translateBy(x: 505, y: 495)
    ctx.rotate(by: 0.62)

    // Leaf outline: tip at top, base at bottom, plump middle.
    let leaf = NSBezierPath()
    leaf.move(to: NSPoint(x: 0, y: -250))                       // base
    leaf.curve(to: NSPoint(x: 0, y: 270),                       // tip
               controlPoint1: NSPoint(x: -300, y: -170), controlPoint2: NSPoint(x: -190, y: 170))
    leaf.curve(to: NSPoint(x: 0, y: -250),
               controlPoint1: NSPoint(x: 190, y: 170), controlPoint2: NSPoint(x: 300, y: -170))
    leaf.close()

    // Stem with a little curl.
    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 0, y: -240))
    stem.curve(to: NSPoint(x: 46, y: -352), controlPoint1: NSPoint(x: 0, y: -300), controlPoint2: NSPoint(x: 8, y: -340))
    stem.curve(to: NSPoint(x: 84, y: -318), controlPoint1: NSPoint(x: 74, y: -362), controlPoint2: NSPoint(x: 92, y: -340))
    stem.lineWidth = 22
    stem.lineCapStyle = .round
    color(0x4E7F4A).setStroke()
    stem.stroke()

    NSGraphicsContext.saveGraphicsState()
    let leafShadow = NSShadow()
    leafShadow.shadowColor = color(0x2F4A2C, 0.30)
    leafShadow.shadowOffset = NSSize(width: 0, height: -14)
    leafShadow.shadowBlurRadius = 26
    leafShadow.set()
    color(0x7DB06F).setFill()
    leaf.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    leaf.addClip()
    NSGradient(colors: [color(0xA9D48F), color(0x7DB06F), color(0x5C9455)],
               atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
        .draw(in: NSRect(x: -260, y: -260, width: 520, height: 540), angle: -60)
    // Soft highlight on the upper-left.
    color(0xFFFFFF, 0.16).setFill()
    NSBezierPath(ovalIn: NSRect(x: -128, y: 70, width: 70, height: 150)).fill()
    // Midrib, fading toward the tip.
    let rib = NSBezierPath()
    rib.move(to: NSPoint(x: 0, y: -235))
    rib.curve(to: NSPoint(x: 0, y: 210), controlPoint1: NSPoint(x: 14, y: -60), controlPoint2: NSPoint(x: 10, y: 100))
    rib.lineWidth = 9
    rib.lineCapStyle = .round
    color(0xE9F5DE, 0.32).setStroke()
    rib.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // --- Face (drawn upright so it reads cleanly) ---
    ctx.rotate(by: -0.62)
    let faceY: CGFloat = -40
    color(0x23301F).setFill()
    for x: CGFloat in [-62, 62] {
        NSBezierPath(ovalIn: NSRect(x: x - 17, y: faceY, width: 34, height: 42)).fill()
        // Eye sparkle.
        color(0xFFFFFF, 0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 7, y: faceY + 22, width: 12, height: 12)).fill()
        color(0x23301F).setFill()
    }
    // Rosy cheeks (Paper's terracotta).
    color(0xF28B82, 0.62).setFill()
    for x: CGFloat in [-104, 104] {
        NSBezierPath(ovalIn: NSRect(x: x - 26, y: faceY - 36, width: 52, height: 30)).fill()
    }
    // Smile.
    let smile = NSBezierPath()
    smile.move(to: NSPoint(x: -26, y: faceY - 22))
    smile.curve(to: NSPoint(x: 26, y: faceY - 22), controlPoint1: NSPoint(x: -14, y: faceY - 50), controlPoint2: NSPoint(x: 14, y: faceY - 50))
    smile.lineWidth = 11
    smile.lineCapStyle = .round
    color(0x23301F).setStroke()
    smile.stroke()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = FileManager.default.currentDirectoryPath
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Leaf.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let png = drawIcon(size: CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try! png.write(to: iconset.appendingPathComponent(name))
    }
}
try! drawIcon(size: 1024).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: root + "/Resources/icon-1024.png"))

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", root + "/Resources/Leaf.icns"]
try! task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote Resources/Leaf.icns" : "iconutil failed")
