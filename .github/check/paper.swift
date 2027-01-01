// 画面収録の許可なしで、壁紙の絵をもらえるかの試し
import AppKit
let out = ProcessInfo.processInfo.environment["PAPER_OUT"] ?? "/tmp/paper"
var text = "許可 \(CGPreflightScreenCaptureAccess())\n"
typealias Make = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
if let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
    let make = unsafeBitCast(s, to: Make.self)
    for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]] where (w[kCGWindowLayer as String] as! Int) < -2_000_000_000 {
        let id = w[kCGWindowNumber as String] as! UInt32, image = make(.null, 8, id, 1)?.takeRetainedValue()
        var tone = "なし"
        if let image { let b = NSBitmapImageRep(cgImage: image); tone = "\(b.pixelsWide)x\(b.pixelsHigh) " + [0.2, 0.5, 0.8].map { x in b.colorAt(x: Int(Double(b.pixelsWide) * x), y: b.pixelsHigh / 2).map { String(format: "%.2f/%.2f", $0.redComponent, $0.alphaComponent) } ?? "-" }.joined(separator: " ") }
        text += "\(w[kCGWindowOwnerName as String] ?? "") \(w[kCGWindowLayer as String]!) \(tone)\n"
    }
} else { text += "関数なし\n" }
try! text.write(toFile: out, atomically: true, encoding: .utf8)
