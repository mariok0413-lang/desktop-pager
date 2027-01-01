// 「デスクトップを表示」で本物のアイコンが出てくる様子を、細かく測る試し
import AppKit
func sh(_ s: String) { let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", s]; try! p.run(); p.waitUntilExit() }
func say(_ s: String) { print(s); fflush(stdout) }
typealias Dock = @convention(c) (CFString, Int32) -> Int32
let dock = unsafeBitCast(dlsym(dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY), "CoreDockSendNotification"), to: Dock.self)
func toggle() { _ = dock("com.apple.showdesktop.awake" as CFString, 0) }
struct W { var id: CGWindowID, owner: String, layer: Int, alpha: Double, frame: CGRect }
func list() -> [W] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).map { W(id: $0[kCGWindowNumber as String] as! CGWindowID, owner: $0[kCGWindowOwnerName as String] as? String ?? "", layer: $0[kCGWindowLayer as String] as! Int, alpha: $0[kCGWindowAlpha as String] as! Double, frame: CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary)!) } }
let icon = Int(CGWindowLevelForKey(.desktopIconWindow))
setbuf(stdout, nil)
for w in list() where w.layer <= icon + 1 { say("奥の窓 \(w.owner) \(w.layer) \(w.alpha) \(w.frame)") }
func follow(_ name: String, _ work: () -> Void) {
    let t = Date.now, calc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").first?.processIdentifier
    var last = ""; work(); var n = 0
    while Date.now.timeIntervalSince(t) < 1.6 {
        let all = list(), c = all.first { $0.owner == "WindowManager" && $0.layer == icon }, ring = all.contains { $0.owner == "WindowManager" && $0.layer == 18 }
        let w = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).first { $0[kCGWindowOwnerPID as String] as? pid_t == calc && $0[kCGWindowLayer as String] as? Int == 0 }.map { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary)! }
        let now = "覆い=\(c.map { String(format: "%.2f", $0.alpha) } ?? "なし") 枠=\(ring) 電卓=\(w.map { "\(Int($0.minX)),\(Int($0.minY))" } ?? "なし")"
        if now != last { say(String(format: "%@ %.3f ", name, Date.now.timeIntervalSince(t)) + now); last = now }
        n += 1; usleep(4000)
    }
    say("\(name) 見た回数 \(n)")
}
sh("open -a Calculator; sleep 3")
follow("出す") { toggle() }; sh("screencapture -x \(CommandLine.arguments[1])/out.png; sleep 1")
follow("閉じる") { toggle() }; sleep(1)
// 出た直後にすぐ閉じる
for wait in [0.05, 0.15, 0.3] { follow("すぐ閉じる\(wait)") { toggle(); usleep(UInt32(wait * 1e6)); toggle() }; sleep(1); say("その後の枠 \(list().contains { $0.owner == "WindowManager" && $0.layer == 18 })"); if list().contains(where: { $0.owner == "WindowManager" && $0.layer == 18 }) { toggle(); sleep(1) } }
