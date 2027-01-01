// 素早く続けてクリックした時の、Mac 本来の動き。本物の壁紙を n 回押して、最後にウインドウが出ているかを見る
import AppKit
let screen = NSScreen.main!.frame
func pause(_ s: Double) { RunLoop.main.run(until: .now + s) }
func out() -> Bool { !(CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).contains { w in
    guard w[kCGWindowOwnerName as String] as? String == "Calculator", w[kCGWindowLayer as String] as? Int == 0, let r = CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! NSDictionary) else { return false }
    let v = r.intersection(screen); return v.width > 100 && v.height > 100 } }
func click(_ p: CGPoint, _ count: Int) { for t in [CGEventType.leftMouseDown, .leftMouseUp] { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: Int64(count)); e.post(tap: .cghidEventTap); pause(0.03) } }
let p = CGPoint(x: 330, y: screen.height * 0.82)
print("始め 電卓が見える", !out())
for gap in [0.12, 0.25, 0.4, 0.8] { for n in [1, 2, 3, 4, 5] {
    if out() { click(p, 1); pause(1.5) }; if out() { print("戻らない"); continue }
    var seen: [String] = []
    for k in 1...n { click(p, gap < 0.45 ? k : 1); pause(gap - 0.06); seen.append(out() ? "出" : "戻") }
    pause(1.5); print("間", gap, "回数", n, "最後", out() ? "デスクトップ" : "ウインドウ", seen.joined())
} }
