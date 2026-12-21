// Draws the app icon: swift app/icon.swift out.png
import AppKit
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
tile.addClip()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
let dark = rgb(18, 20, 28), orange = rgb(242, 100, 58), amber = rgb(247, 178, 103), blue = rgb(122, 162, 247)
dark.setFill(); tile.fill()
// Falling notes: x, bottom, height.
for (x, y, h, color) in [(132, 560, 190, blue), (338, 700, 150, blue), (544, 480, 230, orange), (750, 640, 170, amber)] {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 142, height: h), xRadius: 34, yRadius: 34).fill()
}
// Keyboard.
rgb(244, 241, 234).setFill(); NSRect(x: 100, y: 100, width: 824, height: 310).fill()
dark.setFill()
for i in 1..<4 { NSRect(x: 100 + 206 * i - 4, y: 100, width: 8, height: 310).fill() }
for i in 1..<4 { NSRect(x: 100 + 206 * i - 58, y: 240, width: 116, height: 170).fill() }
orange.setFill(); NSRect(x: 100, y: 404, width: 824, height: 22).fill()
try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
