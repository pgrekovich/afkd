// Рисует Resources/AppIcon.icns: swift scripts/make-icon.swift
import AppKit

let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()
    // Сетка Apple: плашка 824 на поле 1024.
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.16, green: 0.20, blue: 0.33, alpha: 1),
               ending: NSColor(red: 0.07, green: 0.09, blue: 0.16, alpha: 1))!.draw(in: plate, angle: -90)
    // Точка состояния и волны от неё в обе стороны.
    NSColor(red: 0.30, green: 0.85, blue: 0.46, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 442, y: 442, width: 140, height: 140)).fill()
    for (radius, alpha) in [(180.0, 1.0), (290.0, 0.6)] {
        NSColor.white.withAlphaComponent(alpha).setStroke()
        for middle in [0.0, 180.0] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 512, y: 512), radius: radius, startAngle: middle - 42, endAngle: middle + 42)
            arc.lineWidth = 52
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: iconset.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: iconset.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
