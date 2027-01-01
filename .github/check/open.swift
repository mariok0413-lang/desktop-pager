// 「デスクトップを表示」を、公開されている方法（Mac に入っている Mission Control.app を開く）で出せるかを試す
import AppKit
typealias W = [String: Any]
func list() -> [W] { CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [W] }
let screen = NSScreen.main!.frame
// 枠は macOS 27 にしかないので、電卓のウインドウが画面の端へよけられたかで見る
func out() -> Bool { !list().contains { w in guard w[kCGWindowOwnerName as String] as? String == "Calculator", w[kCGWindowLayer as String] as? Int == 0, let r = CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! NSDictionary) else { return false }; let v = r.intersection(screen); return v.width > 100 && v.height > 100 } }
func frame() -> Bool { list().contains { $0[kCGWindowOwnerName as String] as? String == "WindowManager" && $0[kCGWindowLayer as String] as? Int == 18 } }
// ミッションコントロールの画面が一瞬でも出ていないか
func mission() -> Bool { list().contains { ($0[kCGWindowOwnerName as String] as? String == "WindowManager" && $0[kCGWindowLayer as String] as? Int == 19) || ($0[kCGWindowOwnerName as String] as? String == "Dock" && $0[kCGWindowLayer as String] as? Int == 18) } }
func pause(_ s: Double) { RunLoop.main.run(until: .now + s) }
func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher"); print("場所", url?.path ?? "なし")
var bad = 0, flashes = 0
print("始め 電卓が見える", !out())
for n in 0..<12 {
    let was = out(), before = front(), setup = NSWorkspace.OpenConfiguration(); setup.arguments = ["1"]; setup.activates = false; setup.addsToRecentItems = false; setup.createsNewApplicationInstance = n % 2 == 1
    let from = Date.now; var fault = ""
    NSWorkspace.shared.openApplication(at: url!, configuration: setup) { _, e in if let e { fault = "\(e)" } }
    while out() == was, Date.now.timeIntervalSince(from) < 3 { pause(0.01); if mission() { flashes += 1 } }
    let ok = out() != was; if !ok { bad += 1 }
    print(ok ? "OK" : "NG", n, was ? "閉じる" : "出す", Int(Date.now.timeIntervalSince(from) * 1000), "ミリ秒 前のアプリ", before, "→", front(), "枠", frame(), fault); pause(1.2)
}
print("だめだった数", bad, "ミッションコントロールが出た", flashes)

// くらべるため、同じことをキーボードの F11 でも行う。ミッションコントロールの印が同じように出るなら、それは「デスクトップを表示」そのものの動き
flashes = 0; var same = 0
for _ in 0..<12 {
    let was = out(), from = Date.now
    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 103, keyDown: down); e?.flags = .maskSecondaryFn; e?.post(tap: .cghidEventTap) }
    while out() == was, Date.now.timeIntervalSince(from) < 3 { pause(0.01); if mission() { flashes += 1 } }
    if out() != was { same += 1 }; pause(1.2)
}
print("F11 で動いた数", same, "ミッションコントロールが出た", flashes)
