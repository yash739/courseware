import AppKit
// An open book with a play mark, drawn at every size macOS asks for.
let dir = CommandLine.arguments[1]
for (px, name) in [
    (16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"), (256, "256x256"),
    (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x"),
] {
    let r = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    NSColor(red: 0.09, green: 0.27, blue: 0.30, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
    func page(_ s: CGFloat, _ c: NSColor) {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 512, y: 300))
        p.curve(
            to: NSPoint(x: 512 + s * 300, y: 330), controlPoint1: NSPoint(x: 512 + s * 90, y: 360),
            controlPoint2: NSPoint(x: 512 + s * 200, y: 365))
        p.line(to: NSPoint(x: 512 + s * 300, y: 700))
        p.curve(
            to: NSPoint(x: 512, y: 670), controlPoint1: NSPoint(x: 512 + s * 200, y: 735),
            controlPoint2: NSPoint(x: 512 + s * 90, y: 730))
        p.close()
        c.setFill()
        p.fill()
    }
    page(-1, NSColor(white: 0.97, alpha: 1))
    page(1, NSColor(white: 0.88, alpha: 1))
    let q = NSBezierPath()
    q.move(to: NSPoint(x: 445, y: 400))
    q.line(to: NSPoint(x: 445, y: 620))
    q.line(to: NSPoint(x: 630, y: 510))
    q.close()
    NSColor(red: 0.91, green: 0.42, blue: 0.20, alpha: 1).setFill()
    q.fill()
    NSGraphicsContext.restoreGraphicsState()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(name).png"))
}
