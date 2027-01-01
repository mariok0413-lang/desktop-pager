// 「デスクトップを表示」を、公開されている方法（Mac に入っている Mission Control.app を開く）で出せるかを試す
import AppKit
func out() -> Bool { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).contains { $0[kCGWindowOwnerName as String] as? String == "WindowManager" && $0[kCGWindowLayer as String] as? Int == 18 } }
func pause(_ s: Double) { RunLoop.main.run(until: .now + s) }
func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher"); print("場所", url?.path ?? "なし")
var bad = 0
for n in 0..<12 {
    let was = out(), before = front(), setup = NSWorkspace.OpenConfiguration(); setup.arguments = ["1"]; setup.activates = false; setup.addsToRecentItems = false; setup.createsNewApplicationInstance = n % 2 == 1
    let from = Date.now; var fault = ""
    NSWorkspace.shared.openApplication(at: url!, configuration: setup) { _, e in if let e { fault = "\(e)" } }
    while out() == was, Date.now.timeIntervalSince(from) < 3 { pause(0.01) }
    let ok = out() != was; if !ok { bad += 1 }
    print(ok ? "OK" : "NG", n, was ? "閉じる" : "出す", Int(Date.now.timeIntervalSince(from) * 1000), "ミリ秒 前のアプリ", before, "→", front(), fault); pause(1.2)
}
print("だめだった数", bad)
