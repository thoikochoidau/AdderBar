// Draws the app icon: swift Packaging/icon.swift <output.iconset>
import AppKit
let folder = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let green = NSColor(srgbRed: 0.27, green: 0.84, blue: 0.17, alpha: 1)
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(white: 0.20, alpha: 1), ending: NSColor(white: 0.07, alpha: 1))!.draw(in: plate, angle: -90)
    // Mouse seen from above, slightly wider at the palm.
    let body = NSBezierPath()
    body.move(to: NSPoint(x: 512, y: 800))
    body.curve(to: NSPoint(x: 676, y: 610), controlPoint1: NSPoint(x: 630, y: 800), controlPoint2: NSPoint(x: 676, y: 730))
    body.curve(to: NSPoint(x: 512, y: 224), controlPoint1: NSPoint(x: 676, y: 470), controlPoint2: NSPoint(x: 716, y: 224))
    body.curve(to: NSPoint(x: 348, y: 610), controlPoint1: NSPoint(x: 308, y: 224), controlPoint2: NSPoint(x: 348, y: 470))
    body.curve(to: NSPoint(x: 512, y: 800), controlPoint1: NSPoint(x: 348, y: 730), controlPoint2: NSPoint(x: 394, y: 800))
    body.close()
    NSGradient(starting: NSColor(white: 0.97, alpha: 1), ending: NSColor(white: 0.78, alpha: 1))!.draw(in: body, angle: -90)
    NSColor(white: 0.12, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: 506, y: 560, width: 12, height: 240)).fill()
    NSBezierPath(roundedRect: NSRect(x: 472, y: 590, width: 80, height: 150), xRadius: 40, yRadius: 40).fill()
    green.setFill()
    NSBezierPath(roundedRect: NSRect(x: 490, y: 612, width: 44, height: 106), xRadius: 22, yRadius: 22).fill()
    NSBezierPath(ovalIn: NSRect(x: 462, y: 330, width: 100, height: 100)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(folder)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(s)x\(s)@2x.png"))
}
