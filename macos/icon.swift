import AppKit

let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let bg = NSBezierPath(
  roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 190, yRadius: 190)
NSGradient(
  starting: .init(srgbRed: 0.14, green: 0.2, blue: 0.3, alpha: 1),
  ending: .init(srgbRed: 0.035, green: 0.06, blue: 0.12, alpha: 1))!.draw(in: bg, angle: -90)
let accent = NSColor(srgbRed: 0.29, green: 0.93, blue: 0.77, alpha: 1)
for i in 0..<3 {
  let y = CGFloat(370 + i * 138)
  let path = NSBezierPath()
  path.move(to: NSPoint(x: 236, y: y))
  path.line(to: NSPoint(x: 512, y: y - 156))
  path.line(to: NSPoint(x: 788, y: y))
  if i == 2 {
    path.line(to: NSPoint(x: 512, y: y + 156))
    path.close()
  }
  path.lineWidth = 52
  path.lineJoinStyle = .round
  path.lineCapStyle = .round
  accent.withAlphaComponent(0.42 + Double(i) * 0.29).setStroke()
  path.stroke()
}
image.unlockFocus()
let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(
  using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
