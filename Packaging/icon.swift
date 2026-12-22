// Renders the app icon from its vector drawings: swift Packaging/icon.swift <output.iconset>
import AppKit
let folder = CommandLine.arguments[1]
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
let full = NSImage(contentsOf: source.appending(path: "icon.svg"))!
let small = NSImage(contentsOf: source.appending(path: "icon-small.svg"))!
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    (px <= 32 ? small : full).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(folder)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(s)x\(s)@2x.png"))
}
