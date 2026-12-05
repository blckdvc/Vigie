// Draws the app icon (1024 px) and the menu bar glyph (template, 36 px).
// usage: swift tools/make-icon.swift <icon.png> <menu.png>
import AppKit

func pulse(in r: CGRect) -> CGPath {
    // A heartbeat line across the rectangle.
    let p = CGMutablePath()
    let y = r.midY
    let pts: [(CGFloat, CGFloat)] = [(0, 0), (0.26, 0), (0.34, 0.16), (0.43, -0.42), (0.54, 0.50), (0.63, -0.12), (0.70, 0), (1, 0)]
    for (i, pt) in pts.enumerated() {
        let q = CGPoint(x: r.minX + pt.0 * r.width, y: y + pt.1 * r.height)
        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
    }
    return p
}

func png(size: Int, draw: (CGContext) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    draw(ctx.cgContext)
    return rep.representation(using: .png, properties: [:])!
}

let icon = png(size: 1024) { c in
    let square = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: square, cornerWidth: 186, cornerHeight: 186, transform: nil)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(shape)
    c.setFillColor(CGColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 1))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(shape)
    c.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let gradient = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.09, green: 0.20, blue: 0.34, alpha: 1),
        CGColor(red: 0.03, green: 0.07, blue: 0.14, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // The platter.
    let center = CGPoint(x: 512, y: 512)
    c.setStrokeColor(CGColor(red: 0.62, green: 0.74, blue: 0.86, alpha: 0.95))
    c.setLineWidth(30)
    c.strokeEllipse(in: CGRect(x: center.x - 270, y: center.y - 270, width: 540, height: 540))
    c.setStrokeColor(CGColor(red: 0.62, green: 0.74, blue: 0.86, alpha: 0.28))
    c.setLineWidth(10)
    c.strokeEllipse(in: CGRect(x: center.x - 196, y: center.y - 196, width: 392, height: 392))

    // The pulse, on a band that hides the platter behind it.
    c.setBlendMode(.normal)
    let band = pulse(in: CGRect(x: 100, y: 512 - 190, width: 824, height: 380))
    c.addPath(band)
    c.setStrokeColor(CGColor(red: 0.05, green: 0.12, blue: 0.21, alpha: 1))
    c.setLineWidth(84)
    c.setLineJoin(.round)
    c.strokePath()
    c.addPath(band)
    c.setStrokeColor(CGColor(red: 0.25, green: 0.92, blue: 0.62, alpha: 1))
    c.setLineWidth(36)
    c.setLineJoin(.round)
    c.setLineCap(.round)
    c.setShadow(offset: .zero, blur: 30, color: CGColor(red: 0.25, green: 0.92, blue: 0.62, alpha: 0.7))
    c.strokePath()
    c.restoreGState()
}

let menu = png(size: 36) { c in
    c.setStrokeColor(CGColor(gray: 0, alpha: 1))
    c.setLineWidth(3)
    c.strokeEllipse(in: CGRect(x: 4, y: 4, width: 28, height: 28))
    c.setBlendMode(.clear)
    let line = pulse(in: CGRect(x: 0, y: 18 - 11, width: 36, height: 22))
    c.addPath(line)
    c.setLineWidth(8)
    c.strokePath()
    c.setBlendMode(.normal)
    c.addPath(line)
    c.setLineWidth(3)
    c.setLineJoin(.round)
    c.setLineCap(.round)
    c.strokePath()
}

try! icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
try! menu.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
