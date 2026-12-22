import AppKit

/// Значок в строке меню: приглашение командной строки и волны от него, те же, что в design/icon.svg.
enum Glyph {
    /// Когда ни одна папка не включена, вместо волн курсор: `>_`.
    static func image(onAir: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            // Координаты из design/icon.svg, поле 564 вокруг центра рисунка (518, 512).
            let transform = NSAffineTransform()
            transform.scale(by: rect.width / 564)
            transform.translateX(by: -236, yBy: -230)
            transform.concat()

            let prompt = NSBezierPath()
            prompt.move(to: NSPoint(x: 300, y: 652))
            prompt.line(to: NSPoint(x: 440, y: 512))
            prompt.line(to: NSPoint(x: 300, y: 372))
            var paths = [prompt]
            if onAir {
                for (x, radius) in [(444.0, 150.0), (473.5, 262.0)] {
                    let wave = NSBezierPath()
                    wave.appendArc(withCenter: NSPoint(x: x, y: 512), radius: radius, startAngle: -44, endAngle: 44)
                    paths.append(wave)
                }
            } else {
                let cursor = NSBezierPath()
                cursor.move(to: NSPoint(x: 540, y: 372))
                cursor.line(to: NSPoint(x: 736, y: 372))
                paths.append(cursor)
            }
            NSColor.black.setStroke()
            for path in paths {
                path.lineWidth = 62
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
