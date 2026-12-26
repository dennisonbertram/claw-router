// Draws the app icon: separate streams that leave as one flow.  swift icon.swift <out.png>
import AppKit
let S = 1024.0, inset = 100.0, box = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let c = NSGraphicsContext.current!.cgContext
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func fade(_ a: CGColor, _ b: CGColor) -> CGGradient { CGGradient(colorsSpace: nil, colors: [a, b] as CFArray, locations: [0, 1])! }
let tile = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
c.addPath(tile); c.setFillColor(rgb(0.04, 0.14, 0.18)); c.fillPath(); c.restoreGState()
c.saveGState(); c.addPath(tile); c.clip()
c.drawLinearGradient(fade(rgb(0.07, 0.27, 0.33), rgb(0.02, 0.08, 0.12)), start: CGPoint(x: 300, y: 924), end: CGPoint(x: 700, y: 100), options: [])
let streams: [(Double, Double, CGColor)] = [(800, 92, rgb(0.35, 0.66, 0.98)), (590, 31, rgb(0.13, 0.76, 0.64)), (400, -31, rgb(0.98, 0.74, 0.36)), (210, -92, rgb(0.95, 0.46, 0.30))]
for (y, out, color) in streams {
    let p = CGMutablePath(); p.move(to: CGPoint(x: 40, y: y)); 
    p.addCurve(to: CGPoint(x: 660, y: 512 + out), control1: CGPoint(x: 380, y: y), control2: CGPoint(x: 400, y: 512 + out)); p.addLine(to: CGPoint(x: 1000, y: 512 + out))
    c.setLineWidth(50); c.setLineCap(.butt)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: rgb(0, 0, 0, 0.45))
    c.addPath(p); c.setStrokeColor(color); c.strokePath(); c.restoreGState()
    var up = CGAffineTransform(translationX: 0, y: 14)
    c.addPath(p.copy(using: &up)!); c.setLineWidth(8); c.setStrokeColor(rgb(1, 1, 1, 0.4)); c.strokePath()
}
c.restoreGState()
// The light edge of the glass.
c.addPath(CGPath(roundedRect: box.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil)); c.setLineWidth(6)
c.replacePathWithStrokedPath(); c.clip()
c.drawLinearGradient(fade(rgb(1, 1, 1, 0.65), rgb(1, 1, 1, 0.06)), start: CGPoint(x: 350, y: 924), end: CGPoint(x: 600, y: 300), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
