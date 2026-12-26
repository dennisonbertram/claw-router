import AppKit
for n in ["claude","codex","devin","cursor","gemini","grok","opencode"] {
  let i = NSImage(contentsOfFile: CommandLine.arguments[1] + "/\(n).svg")!; let S = 512
  let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: S, pixelsHigh: S, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
  let k = 290.0 / max(i.size.width, i.size.height); let w = i.size.width*k, h = i.size.height*k
  i.draw(in: NSRect(x: (512-w)/2, y: (512-h)/2, width: w, height: h))
  try! r.representation(using: .png, properties: [:])!.write(to: URL(filePath: "ui/logo-\(n).png"))
}
