import AppKit

/// Draws the template image shown in the menu bar: a monitor with a bolt while
/// keeping the Mac awake, and a monitor with pause bars while paused.
enum StatusIcon {
    static let pointSize = NSSize(width: 22, height: 18)

    static func image(active: Bool) -> NSImage {
        let image = NSImage(size: pointSize)
        for scale in [1, 2, 3] {
            let width = Int(pointSize.width) * scale
            let height = Int(pointSize.height) * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = pointSize

            NSGraphicsContext.saveGraphicsState()
            if let context = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = context
                draw(in: NSRect(origin: .zero, size: pointSize), active: active, scale: CGFloat(scale))
            }
            NSGraphicsContext.restoreGraphicsState()

            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }

    /// Vector drawing in a 22x18 point space (origin bottom-left).
    static func draw(in rect: NSRect, active: Bool, scale: CGFloat = 1) {
        NSColor.black.setStroke()
        NSColor.black.setFill()

        let monitor = NSBezierPath(
            roundedRect: NSRect(x: 2.4, y: 6.3, width: 17.2, height: 10.4),
            xRadius: 2.1,
            yRadius: 2.1
        )
        monitor.lineWidth = 1.55
        monitor.stroke()

        let stand = NSBezierPath()
        stand.move(to: NSPoint(x: 11, y: 6.4))
        stand.line(to: NSPoint(x: 11, y: 3.6))
        stand.move(to: NSPoint(x: 7.4, y: 3.1))
        stand.line(to: NSPoint(x: 14.6, y: 3.1))
        stand.lineWidth = 1.55
        stand.lineCapStyle = .round
        stand.stroke()

        if active {
            // Filled lightning bolt inside the screen.
            let bolt = NSBezierPath()
            bolt.move(to: NSPoint(x: 12.5, y: 15.2))
            bolt.line(to: NSPoint(x: 9.1, y: 10.4))
            bolt.line(to: NSPoint(x: 11.2, y: 10.4))
            bolt.line(to: NSPoint(x: 10.3, y: 7.6))
            bolt.line(to: NSPoint(x: 13.8, y: 11.9))
            bolt.line(to: NSPoint(x: 11.7, y: 11.9))
            bolt.close()
            bolt.fill()
        } else {
            // Two pause bars inside the screen.
            for x in [9.2, 12.1] {
                let bar = NSBezierPath(
                    roundedRect: NSRect(x: x, y: 9.3, width: 1.5, height: 4.4),
                    xRadius: 0.75,
                    yRadius: 0.75
                )
                bar.fill()
            }
        }
    }
}
