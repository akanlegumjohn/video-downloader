// Draws the app icon as a 1024×1024 PNG: a clean blue tile with a white
// download arrow and tray.   Usage: swift make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(deviceRed: r, green: g, blue: b, alpha: a)
}

// Tile (standard macOS icon proportions) with a soft drop shadow
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let tile = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = c(0, 0, 0, 0.30)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
c(0.20, 0.45, 0.95).setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()

// Gentle top-to-bottom blue gradient
NSGraphicsContext.saveGraphicsState()
tile.addClip()
NSGradient(starting: c(0.33, 0.62, 1.00), ending: c(0.15, 0.36, 0.90))!.draw(in: body, angle: -90)
// faint highlight along the top edge
NSGradient(starting: c(1, 1, 1, 0.18), ending: c(1, 1, 1, 0))!
    .draw(in: NSRect(x: 100, y: 640, width: 824, height: 284), angle: -90)
NSGraphicsContext.restoreGraphicsState()

// White glyph: arrow + tray, thick rounded strokes
let glyph = NSBezierPath()
let cx: CGFloat = 512
glyph.move(to: NSPoint(x: cx, y: 740))          // shaft
glyph.line(to: NSPoint(x: cx, y: 410))
glyph.move(to: NSPoint(x: cx - 150, y: 560))    // arrow head
glyph.line(to: NSPoint(x: cx, y: 410))
glyph.line(to: NSPoint(x: cx + 150, y: 560))
glyph.move(to: NSPoint(x: cx - 235, y: 420))    // tray
glyph.line(to: NSPoint(x: cx - 235, y: 285))
glyph.line(to: NSPoint(x: cx + 235, y: 285))
glyph.line(to: NSPoint(x: cx + 235, y: 420))
glyph.lineWidth = 66
glyph.lineCapStyle = .round
glyph.lineJoinStyle = .round

NSGraphicsContext.saveGraphicsState()
let gs = NSShadow()
gs.shadowColor = c(0.05, 0.15, 0.45, 0.30)
gs.shadowBlurRadius = 18
gs.shadowOffset = NSSize(width: 0, height: -8)
gs.set()
c(1, 1, 1).setStroke()
glyph.stroke()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
