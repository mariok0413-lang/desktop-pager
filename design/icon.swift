// アプリのアイコンを描く。使い方：swift design/icon.swift <書き出し先.png> <mac|win>
import AppKit

let isMac = CommandLine.arguments[2] == "mac", side = 1024.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func color(_ hex: Int, _ alpha: Double = 1) -> NSColor { NSColor(deviceRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha) }
func shadow(_ blur: Double, _ y: Double, _ alpha: Double) { let s = NSShadow(); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: y); s.shadowColor = color(0x0B1B33, alpha); s.set() }

// Mac は決まりの余白を空け、Windows はほぼいっぱいに描く
let inset = isMac ? 100.0 : 24.0, tile = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2), k = tile.width / 824
let back = NSBezierPath(roundedRect: tile, xRadius: 186 * k, yRadius: 186 * k)
NSGraphicsContext.saveGraphicsState()
if isMac { shadow(24, -10, 0.3) }
color(0x3F6FC0).setFill(); back.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: color(0x7FB2EE), ending: color(0x3D66B8))!.draw(in: back, angle: -80)

func at(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: side / 2 + x * k, y: side / 2 + y * k) }
func card(_ x: Double, _ w: Double, _ h: Double, _ fill: NSColor) {
    NSGraphicsContext.saveGraphicsState()
    shadow(34 * k, -12 * k, 0.28)
    fill.setFill()
    let o = at(x - w / 2, -h / 2)
    NSBezierPath(roundedRect: NSRect(x: o.x, y: o.y, width: w * k, height: h * k), xRadius: 46 * k, yRadius: 46 * k).fill()
    NSGraphicsContext.restoreGraphicsState()
}
// 後ろに隣のページ、手前に開いているページ
card(-150, 300, 380, color(0xC9DDF8)); card(150, 300, 380, color(0xC9DDF8))
card(0, 380, 480, color(0xFFFFFF))
for (n, c) in [0x5B8FD6, 0x8A78C9, 0x4F9D86, 0xE0A04F].enumerated() {
    let o = at(n % 2 == 0 ? -128 : 18, n < 2 ? 42 : -104)
    color(c).setFill()
    NSBezierPath(roundedRect: NSRect(x: o.x, y: o.y, width: 110 * k, height: 110 * k), xRadius: 28 * k, yRadius: 28 * k).fill()
}
// 両端の矢印
for d in [-1.0, 1.0] {
    let p = NSBezierPath()
    p.move(to: at(d * 322, 52)); p.line(to: at(d * 368, 0)); p.line(to: at(d * 322, -52))
    p.lineWidth = 34 * k; p.lineCapStyle = .round; p.lineJoinStyle = .round
    color(0xFFFFFF).setStroke(); p.stroke()
}
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
