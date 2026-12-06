// Draws the 1024×1024 DisplayKeep master icon. Run via scripts/make_icon.sh.
import AppKit

let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// Transparent canvas; the visible tile follows the macOS Big Sur icon grid
// (824 pt tile centred in 1024 pt, corner radius ≈ 185 pt).
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()

let tile = NSBezierPath(
    roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
    xRadius: 185,
    yRadius: 185
)
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.36, green: 0.58, blue: 0.99, alpha: 1),
    NSColor(srgbRed: 0.13, green: 0.33, blue: 0.82, alpha: 1),
])!
gradient.draw(in: tile, angle: -90)

// Soft highlight at the top of the tile.
NSGraphicsContext.current?.saveGraphicsState()
tile.addClip()
NSGradient(colors: [
    NSColor(white: 1, alpha: 0.22),
    NSColor(white: 1, alpha: 0),
])!.draw(in: NSRect(x: 100, y: 620, width: 824, height: 304), angle: -90)
NSGraphicsContext.current?.restoreGraphicsState()

// Monitor outline.
let monitor = NSRect(x: 252, y: 372, width: 520, height: 330)
let screen = NSBezierPath(roundedRect: monitor, xRadius: 52, yRadius: 52)
screen.lineWidth = 34
NSColor.white.setStroke()
screen.stroke()

// Stand.
let stand = NSBezierPath()
stand.move(to: NSPoint(x: 512, y: 374))
stand.line(to: NSPoint(x: 512, y: 300))
stand.move(to: NSPoint(x: 404, y: 292))
stand.line(to: NSPoint(x: 620, y: 292))
stand.lineWidth = 34
stand.lineCapStyle = .round
NSColor.white.setStroke()
stand.stroke()

// Lightning bolt inside the screen.
let bolt = NSBezierPath()
bolt.move(to: NSPoint(x: 570, y: 648))
bolt.line(to: NSPoint(x: 452, y: 512))
bolt.line(to: NSPoint(x: 522, y: 512))
bolt.line(to: NSPoint(x: 484, y: 424))
bolt.line(to: NSPoint(x: 604, y: 562))
bolt.line(to: NSPoint(x: 532, y: 562))
bolt.close()
NSColor.white.setFill()
bolt.fill()

// Inner screen tint for depth.
NSGraphicsContext.current?.saveGraphicsState()
let inner = NSBezierPath(
    roundedRect: NSRect(x: 292, y: 412, width: 440, height: 250),
    xRadius: 30,
    yRadius: 30
)
NSColor(white: 1, alpha: 0.14).setFill()
inner.fill()
NSGraphicsContext.current?.restoreGraphicsState()

image.unlockFocus()

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("Failed to render icon\n".utf8))
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
