// Draws the Tuck app icon at 1024px. Usage: icon <out.png>
import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Squircle body with the standard macOS margin.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
NSColor.black.setFill(); shape.fill()
ctx.restoreGState()

ctx.saveGState()
shape.addClip()
let top = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.27, alpha: 1)
let bottom = NSColor(srgbRed: 0.05, green: 0.06, blue: 0.10, alpha: 1)
NSGradient(starting: top, ending: bottom)!.draw(in: body, angle: -90)
// Soft glow behind the glyph.
let glow = NSGradient(colors: [NSColor(srgbRed: 0.40, green: 0.55, blue: 1.0, alpha: 0.38), NSColor(srgbRed: 0.40, green: 0.55, blue: 1.0, alpha: 0)])!
glow.draw(fromCenter: CGPoint(x: 640, y: 512), radius: 0, toCenter: CGPoint(x: 640, y: 512), radius: 430, options: [])
ctx.restoreGState()

// Thin inner highlight on the top edge.
ctx.saveGState()
shape.addClip()
NSColor.white.withAlphaComponent(0.10).setStroke()
let rim = NSBezierPath(roundedRect: body.insetBy(dx: 3, dy: 3), xRadius: 183, yRadius: 183)
rim.lineWidth = 6; rim.stroke()
ctx.restoreGState()

// Three dots fading away to the left: icons being tucked out of sight.
let cy: CGFloat = 512
let dots: [(CGFloat, CGFloat, CGFloat)] = [(262, 30, 0.22), (372, 38, 0.48), (492, 46, 0.85)]
for (x, r, a) in dots {
    NSColor.white.withAlphaComponent(a).setFill()
    NSBezierPath(ovalIn: CGRect(x: x - r, y: cy - r, width: r * 2, height: r * 2)).fill()
}

// Chevron on the right.
let chevron = NSBezierPath()
chevron.move(to: CGPoint(x: 740, y: cy + 150))
chevron.line(to: CGPoint(x: 610, y: cy))
chevron.line(to: CGPoint(x: 740, y: cy - 150))
chevron.lineWidth = 78
chevron.lineCapStyle = .round
chevron.lineJoinStyle = .round
NSColor.white.setStroke()
chevron.stroke()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
