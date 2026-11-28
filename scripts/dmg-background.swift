import AppKit

let output = CommandLine.arguments[1]
let version = CommandLine.arguments[2]
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
  bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.cgContext.scaleBy(x: 2, y: 2)
let background = NSGradient(colors: [
  NSColor(red: 0.97, green: 0.98, blue: 1, alpha: 1),
  NSColor(red: 0.90, green: 0.94, blue: 0.99, alpha: 1),
])!
background.draw(in: NSRect(x: 0, y: 0, width: 640, height: 400), angle: -30)
let ink = NSColor(red: 0.10, green: 0.15, blue: 0.23, alpha: 1)
let muted = NSColor(red: 0.35, green: 0.40, blue: 0.47, alpha: 1)
let blue = NSColor(red: 0.10, green: 0.43, blue: 0.79, alpha: 1)

func draw(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
  (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
}

for (index, offset) in [0.0, 5.0, 10.0].enumerated() {
  let curve = NSBezierPath()
  curve.move(to: NSPoint(x: 35 + offset * 0.33, y: 335 - offset * 0.32))
  curve.curve(to: NSPoint(x: 57 + offset * 0.15, y: 352 - offset),
              controlPoint1: NSPoint(x: 47 + offset * 0.4, y: 331 - offset * 0.32),
              controlPoint2: NSPoint(x: 53, y: 343))
  [ink, muted, blue][index].setStroke()
  curve.lineWidth = 2
  curve.lineCapStyle = .round
  curve.stroke()
}
let serif = NSFont.systemFont(ofSize: 30, weight: .semibold).fontDescriptor.withDesign(.serif)!
let focalFont = NSFont(descriptor: serif, size: 30)!
let wispFont = NSFont(descriptor: serif.withSymbolicTraits(.italic), size: 30)!
draw("Focal", at: NSPoint(x: 80, y: 326), font: focalFont, color: ink)
let focalWidth = ("Focal" as NSString).size(withAttributes: [.font: focalFont]).width
draw("Wisp", at: NSPoint(x: 80 + focalWidth - 1, y: 326), font: wispFont, color: ink)
draw("v\(version)", at: NSPoint(x: 520, y: 337), font: .systemFont(ofSize: 13, weight: .medium), color: muted)
draw("拖动到「应用程序」即可安装", at: NSPoint(x: 80, y: 297), font: .systemFont(ofSize: 14), color: muted)
draw("Drag FocalWisp to Applications", at: NSPoint(x: 80, y: 278), font: .systemFont(ofSize: 11), color: muted)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 286, y: 220))
arrow.line(to: NSPoint(x: 350, y: 220))
arrow.move(to: NSPoint(x: 338, y: 231))
arrow.line(to: NSPoint(x: 350, y: 220))
arrow.line(to: NSPoint(x: 338, y: 209))
blue.setStroke()
arrow.lineWidth = 2.5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.stroke()
draw("macOS 14+  ·  Apple silicon & Intel", at: NSPoint(x: 221, y: 15),
     font: .systemFont(ofSize: 11), color: muted)
NSGraphicsContext.restoreGraphicsState()
bitmap.size = NSSize(width: 640, height: 400)
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
