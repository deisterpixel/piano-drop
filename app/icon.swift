// Draws the app icon: swift app/icon.swift out.png
import AppKit
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
tile.addClip()
NSColor(white: 0.97, alpha: 1).setFill(); tile.fill()
NSColor(white: 0.1, alpha: 1).setFill()
NSRect(x: 100, y: 740, width: 824, height: 184).fill()
for i in 1..<4 { NSRect(x: 100 + 206 * i - 4, y: 100, width: 8, height: 640).fill() }
for i in 1..<4 {
    NSBezierPath(roundedRect: NSRect(x: 100 + 206 * i - 62, y: 380, width: 124, height: 400), xRadius: 18, yRadius: 18).fill()
}
NSColor(red: 0.95, green: 0.35, blue: 0.2, alpha: 1).setFill()
for (x, y, w) in [(170, 850, 180), (390, 800, 250), (690, 850, 150)] {
    NSBezierPath(roundedRect: NSRect(x: x, y: y - 14, width: w, height: 28), xRadius: 14, yRadius: 14).fill()
}
try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
