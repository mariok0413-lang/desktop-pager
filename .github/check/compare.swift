// 使い捨ての Mac の上で、デスクトップの操作を同じ手順で行い、結果を書き出す。
// 「入れる前」「最初のページ」「2ページ目」の3つで動かし、表にして比べる。ファイルは全部作り物
import AppKit
let mode = CommandLine.arguments[1], out = CommandLine.arguments[2], exe = CommandLine.arguments[3], only = CommandLine.arguments.dropFirst(4).first ?? "" // before / home / page
setvbuf(stdout, nil, _IONBF, 0)
let desk = NSHomeDirectory() + "/Desktop", box = "/tmp/box", fm = FileManager.default
func pause(_ s: Double) { usleep(UInt32(s * 1e6)) }
@discardableResult func sh(_ c: String) -> String {
    let p = Process(), o = Pipe(); p.executableURL = URL(filePath: "/bin/zsh"); p.arguments = ["-c", c]; p.standardOutput = o; p.standardError = FileHandle.nullDevice; try? p.run()
    let end = Date.now.addingTimeInterval(8); while p.isRunning, Date.now < end { usleep(20_000) }; if p.isRunning { p.terminate() }
    return String(decoding: o.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func finder(_ s: String) -> String { sh("osascript -e 'tell application \"Finder\" to \(s)'") }
var held: CGEventFlags = []
func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int64 = 1) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: t == .rightMouseDown || t == .rightMouseUp ? .right : .left)
    e?.flags = held; e?.setIntegerValueField(.mouseEventClickState, value: clicks); e?.post(tap: .cghidEventTap); pause(0.05)
}
func click(_ p: CGPoint, wait: Double = 0.5) { mouse(.mouseMoved, p); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); pause(wait) }
func double(_ p: CGPoint) { mouse(.mouseMoved, p); for n in 1...2 { mouse(.leftMouseDown, p, clicks: Int64(n)); mouse(.leftMouseUp, p, clicks: Int64(n)) }; pause(1.5) }
func right(_ p: CGPoint) { mouse(.mouseMoved, p); mouse(.rightMouseDown, p); mouse(.rightMouseUp, p); pause(1) }
func drag(_ a: CGPoint, _ b: CGPoint, hold: Double = 0.4) {
    mouse(.mouseMoved, a); mouse(.leftMouseDown, a); pause(0.15)
    for i in 1...24 { let t = Double(i) / 24; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
    let end = Date.now.addingTimeInterval(hold); while Date.now < end { mouse(.leftMouseDragged, CGPoint(x: b.x + 1, y: b.y)); mouse(.leftMouseDragged, b) }
    mouse(.leftMouseUp, b); pause(1.6)
}
func key(_ c: CGKeyCode, _ f: CGEventFlags = []) { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: d); e?.flags = f; e?.post(tap: .cghidEventTap); pause(0.04) }; pause(0.35) }
struct W { var name: String, layer: Int, frame: CGRect }
func windows() -> [W] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).map { W(name: $0["kCGWindowOwnerName"] as? String ?? "", layer: $0["kCGWindowLayer"] as? Int ?? 0, frame: CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!) } }
var shots = 0
func shot(_ n: String) { shots += 1; sh("screencapture -x \(out)/\(mode)-\(String(format: "%02d", shots))-\(n).png") }
func there(_ n: String) -> Bool { fm.fileExists(atPath: n.hasPrefix("/") ? n : desk + "/" + n) }
func list() -> Set<String> { Set(((try? fm.contentsOfDirectory(atPath: desk)) ?? []).filter { !$0.hasPrefix(".") }) }

if CGDisplayBounds(CGMainDisplayID()).width < 1900, let m = (CGDisplayCopyAllDisplayModes(CGMainDisplayID(), nil) as? [CGDisplayMode])?.first(where: { $0.width == 1920 && $0.height == 1080 }) { CGDisplaySetDisplayMode(CGMainDisplayID(), m, nil); pause(4) }
let screen = CGDisplayBounds(CGMainDisplayID()), blank = CGPoint(x: 420, y: 760)
let store = NSHomeDirectory() + "/pages.json"
let names = ["apple.txt", "bear.txt", "cat.txt", "dog.txt", "folder1", "zebra.txt"]
var app: Process?
func board() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: store)))) as? [String: Any] ?? [:] }
func cells() -> [String: (Int, Int)] {
    var all: [String: (Int, Int)] = [:]
    for i in (board()["pages"] as? [[String: Any]])?[1]["items"] as? [[String: Any]] ?? [] { if let c = i["cell"] as? [String: Int], let n = i["name"] as? String { all[n] = (c["column"]!, c["row"]!) } }
    return all
}
func at(_ n: String) -> CGPoint {
    if mode == "page" {
        let v = NSScreen.screens[0], top = v.frame.maxY - v.visibleFrame.maxY + 6, c = cells()[n] ?? (9, 6)
        return CGPoint(x: screen.maxX - 52 - (CGFloat(c.0) + 0.5) * 104, y: top + (CGFloat(c.1) + 0.35) * 112)
    }
    let v = finder("get desktop position of item \"\(n)\" of desktop").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    return v.count == 2 ? CGPoint(x: v[0], y: v[1]) : .zero
}
/// 名前の書いてある所
func label(_ n: String) -> CGPoint {
    let p = at(n); guard mode != "page" else { return CGPoint(x: p.x, y: p.y + 48) }
    return CGPoint(x: p.x, y: p.y + 45)
}
func reset() {
    for _ in 0..<2 { key(53) }
    _ = finder("close windows"); sh("pkill -x Calculator TextEdit Preview")
    for n in list() where n != "Macintosh HD" { try? fm.removeItem(atPath: desk + "/" + n) }
    try? fm.removeItem(atPath: box); try? fm.createDirectory(atPath: box, withIntermediateDirectories: true)
    pause(0.6)
    for n in names { if n.hasPrefix("folder") { try? fm.createDirectory(atPath: desk + "/" + n, withIntermediateDirectories: false) } else { try? n.write(toFile: desk + "/" + n, atomically: false, encoding: .utf8) } }
    let end = Date.now.addingTimeInterval(5)
    if mode == "page" { while Date.now < end, !names.allSatisfy({ cells()[$0] != nil }) { pause(0.1) }; pause(0.8) } else { _ = finder("update desktop"); while Date.now < end, at("zebra.txt") == .zero { pause(0.2) }; pause(1) }
    NSPasteboard.general.clearContents()
}
func copied() -> [String] { NSPasteboard.general.clearContents(); key(8, .maskCommand); pause(0.3); return ((NSPasteboard.general.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? []).map(\.lastPathComponent).sorted() }
func ax(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
/// 今出ているメニューの項目
func menu() -> [String] {
    guard let w = windows().first(where: { $0.layer == 101 && $0.frame.width < 500 }) else { return [] }
    var hit: AXUIElement?; AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(w.frame.midX), Float(w.frame.minY + 18), &hit)
    var e = hit; for _ in 0..<4 { guard let now = e else { break }; if ax(now, kAXRoleAttribute) as? String == "AXMenu" { return (ax(now, kAXChildrenAttribute) as? [AXUIElement] ?? []).map { ax($0, kAXTitleAttribute) as? String ?? "" }.filter { !$0.isEmpty } }; e = ax(now, kAXParentAttribute).map { $0 as! AXUIElement } }
    return ["読めない"]
}
func finderWindows() -> Int { windows().filter { $0.name == "Finder" && $0.layer == 0 && $0.frame.height > 60 }.count }
/// 電卓の窓が出てくるまで待つ
func calc() { sh("open -a Calculator"); let end = Date.now.addingTimeInterval(9); while Date.now < end, !center("Calculator") { pause(0.2) }; pause(1) }
func center(_ n: String) -> Bool { windows().contains { $0.name == n && $0.layer == 0 && $0.frame.height > 60 && screen.insetBy(dx: 60, dy: 60).intersects($0.frame) } }
func yes(_ b: Bool) -> String { b ? "できる" : "できない" }

let tests: [(String, () -> String)] = [
    ("余白の右クリック", { right(blank); shot("blank-menu"); let m = menu(); key(53); return m.joined(separator: "、") }),
    ("ファイルの右クリック", { right(at("apple.txt")); shot("file-menu"); let m = menu(); key(53); return m.joined(separator: "、") }),
    ("フォルダの右クリック", { right(at("folder1")); let m = menu(); key(53); return m.joined(separator: "、") }),
    ("囲んで選択", { let a = at("apple.txt"), b = at("bear.txt"); mouse(.mouseMoved, CGPoint(x: screen.maxX - 6, y: min(a.y, b.y) - 45)); drag(CGPoint(x: screen.maxX - 6, y: max(min(a.y, b.y) - 45, 34)), CGPoint(x: min(a.x, b.x) - 20, y: max(a.y, b.y) + 5)); shot("band"); let n = copied(); return yes(n.contains("apple.txt") && n.contains("bear.txt")) }),
    ("⌘クリックで追加", { click(at("apple.txt")); held = .maskCommand; click(at("dog.txt")); held = []; return yes(copied() == ["apple.txt", "dog.txt"]) }),
    ("⇧クリックで追加", { click(at("apple.txt")); held = .maskShift; click(at("dog.txt")); held = []; let n = copied(); return yes(n.contains("apple.txt") && n.contains("dog.txt")) }),
    ("⌘Aですべて選択", { click(at("apple.txt")); key(0, .maskCommand); return yes(copied().count == names.count) }),
    ("矢印キーで移動", { click(at("bear.txt")); key(125); let a = copied(); key(126); let b = copied(); return yes(a.count == 1 && a != ["bear.txt"] && b == ["bear.txt"]) }),
    ("文字を打って選択", { click(at("apple.txt")); key(6); return yes(copied() == ["zebra.txt"]) }),
    ("Returnで名前の変更", { click(at("apple.txt")); key(36); pause(0.4); shot("rename"); key(7); key(7); key(36); pause(1); return yes(there("xx.txt") && !there("apple.txt")) }),
    ("名前をゆっくりクリックして変更", { click(label("apple.txt"), wait: 1.5); click(label("apple.txt"), wait: 1.8); shot("slow"); key(7); key(7); key(36); pause(1); return yes(there("xx.txt")) }),
    ("ダブルクリックで開く", { double(at("folder1")); return yes(finderWindows() == 1) }),
    ("⌘Oで開く", { click(at("folder1")); key(31, .maskCommand); pause(1.2); return yes(finderWindows() == 1) }),
    ("⌘↓で開く", { click(at("folder1")); key(125, .maskCommand); pause(1.2); return yes(finderWindows() == 1) }),
    ("スペースでクイックルック", { click(at("apple.txt")); let n = windows().filter { $0.layer >= 0 && $0.frame.width > 200 && $0.frame.height > 100 }.count; key(49); pause(1.5); shot("quicklook"); let m = windows().filter { $0.layer >= 0 && $0.frame.width > 200 && $0.frame.height > 100 }.count; key(49); pause(1); let k = windows().filter { $0.layer >= 0 && $0.frame.width > 200 && $0.frame.height > 100 }.count; return "開く：" + yes(m > n) + "、もう一度で閉じる：" + yes(k == n) }),
    ("⌘Iで情報", { click(at("apple.txt")); let n = finderWindows(); key(34, .maskCommand); pause(1.5); let ok = finderWindows() > n; _ = finder("close information windows"); return yes(ok) }),
    ("⌘Dで複製", { click(at("apple.txt")); key(2, .maskCommand); pause(1.5); return yes(list().count == names.count + 1) }),
    ("⌘⌫でゴミ箱、⌘Zで戻す", { click(at("apple.txt")); key(51, .maskCommand); pause(1.2); let gone = !there("apple.txt"); key(6, .maskCommand); pause(1.5); return "捨てる：" + yes(gone) + "、戻す：" + yes(there("apple.txt")) }),
    ("⌘C・⌘Vで貼り付け", { click(at("apple.txt")); try? "x".write(toFile: "/tmp/paste.txt", atomically: true, encoding: .utf8); NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([URL(filePath: "/tmp/paste.txt") as NSURL]); key(9, .maskCommand); pause(1.5); return yes(there("paste.txt")) }),
    ("⌥⌘Vで移動", { click(at("apple.txt")); try? "x".write(toFile: "/tmp/move.txt", atomically: true, encoding: .utf8); NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([URL(filePath: "/tmp/move.txt") as NSURL]); key(9, [.maskCommand, .maskAlternate]); pause(1.5); return yes(there("move.txt") && !there("/tmp/move.txt")) }),
    ("⇧⌘Nで新規フォルダ", { click(at("apple.txt")); key(45, [.maskCommand, .maskShift]); pause(1.2); shot("new-folder"); key(7); key(7); key(36); pause(1); return "作る：" + yes(list().count == names.count + 1) + "、続けて名前を付ける：" + yes(there("xx")) }),
    ("フォルダの中へドラッグ", { drag(at("apple.txt"), at("folder1")); return yes(there("folder1/apple.txt") && !there("apple.txt")) }),
    ("フォルダを別のフォルダへドラッグ", { try? fm.createDirectory(atPath: desk + "/folder2", withIntermediateDirectories: false); pause(mode == "page" ? 1.5 : 4); drag(at("folder2"), at("folder1")); return yes(there("folder1/folder2") && !there("folder2")) }),
    ("⌘を押しながらフォルダへ（移動）", { let a = at("apple.txt"), b = at("folder1"); held = .maskCommand; drag(a, b); held = []; return yes(there("folder1/apple.txt") && !there("apple.txt")) }),
    ("⌥を押しながらフォルダへ（コピー）", { let a = at("apple.txt"), b = at("folder1"); held = .maskAlternate; sh("true"); drag(a, b); held = []; return yes(there("folder1/apple.txt") && there("apple.txt")) }),
    ("まとめてフォルダへ", { click(at("apple.txt")); held = .maskCommand; click(at("bear.txt")); held = []; drag(at("bear.txt"), at("folder1")); return yes(there("folder1/apple.txt") && there("folder1/bear.txt")) }),
    ("フォルダの上で待つと開く", { drag(at("apple.txt"), at("folder1"), hold: 3.5); return yes(finderWindows() == 1) }),
    ("ゴミ箱へドラッグ", { var t = CGPoint.zero; if let d = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first { let l = (ax(AXUIElementCreateApplication(d.processIdentifier), kAXChildrenAttribute) as? [AXUIElement])?.first; for i in l.flatMap({ ax($0, kAXChildrenAttribute) as? [AXUIElement] }) ?? [] where ax(i, kAXSubroleAttribute) as? String == "AXTrashDockItem" { var p = CGPoint.zero, s = CGSize.zero; if let a = ax(i, kAXPositionAttribute), let b = ax(i, kAXSizeAttribute) { AXValueGetValue(a as! AXValue, .cgPoint, &p); AXValueGetValue(b as! AXValue, .cgSize, &s); t = CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2) } } }; guard t != .zero else { return "ゴミ箱が見つからない" }; drag(at("apple.txt"), t, hold: 0.8); return yes(!there("apple.txt")) }),
    ("⇧⌘Zでやり直す", { click(at("apple.txt")); key(51, .maskCommand); pause(1.2); key(6, .maskCommand); pause(1.5); let back = there("apple.txt"); key(6, [.maskCommand, .maskShift]); pause(1.5); return yes(back && !there("apple.txt")) }),
    ("アプリの上へドラッグして開く", { sh("ln -s /System/Applications/TextEdit.app ~/Desktop/TextEdit.app"); pause(3); drag(at("apple.txt"), at("TextEdit.app")); pause(2.5); let ok = windows().contains { $0.name == "TextEdit" && $0.layer == 0 && $0.frame.height > 60 }; return yes(ok && there("apple.txt")) }),
    ("余白のクリックで選択を外す", { click(at("apple.txt")); let a = copied(); click(blank); let b = copied(); return yes(a == ["apple.txt"] && b.isEmpty) }),
    ("選択項目から新規フォルダ", { click(at("apple.txt")); held = .maskCommand; click(at("bear.txt")); held = []; key(45, [.maskCommand, .maskControl]); pause(1.5); key(7); key(7); key(36); pause(1.2); return yes(there("xx/apple.txt") && there("xx/bear.txt")) }),
    ("⌥⌘Cでパス名をコピー", { click(at("apple.txt")); key(8, [.maskCommand, .maskAlternate]); pause(0.4); return yes(NSPasteboard.general.string(forType: .string)?.hasSuffix("/Desktop/apple.txt") == true) }),
    ("まとめて右クリック", { click(at("apple.txt")); held = .maskCommand; click(at("bear.txt")); held = []; right(at("bear.txt")); shot("many-menu"); let m = menu(); key(53); return m.joined(separator: "、") }),
    ("ウィンドウへドラッグ", { sh("open \(box)"); pause(1.5); _ = finder("set bounds of window 1 to {300, 150, 900, 550}"); pause(0.5); drag(at("apple.txt"), CGPoint(x: 700, y: 450)); return yes(there(box + "/apple.txt") && !there("apple.txt")) }),
    ("ウィンドウからドラッグ", { try? "x".write(toFile: box + "/inside.txt", atomically: true, encoding: .utf8); sh("open \(box)"); pause(1.5); _ = finder("set bounds of window 1 to {300, 150, 900, 550}"); _ = finder("set current view of window 1 to icon view"); pause(1); shot("window"); drag(CGPoint(x: 543, y: 247), CGPoint(x: 1150, y: 700)); return yes(there("inside.txt")) }),
    ("アイコンを動かす", { let a = at("dog.txt"); drag(a, CGPoint(x: 900, y: 500)); pause(0.5); let b = at("dog.txt"); return yes(hypot(b.x - 900, b.y - 500) < 130) }),
    ("壁紙のクリックでデスクトップを表示", { calc(); let a = center("Calculator"); click(blank, wait: 2); let b = center("Calculator"); shot("click"); click(blank, wait: 2); let c = center("Calculator"); return yes(a && !b && c) + (a && !b && c ? "" : " \(a)\(b)\(c)") }),
    ("キーでデスクトップを表示", { calc(); typealias D = @convention(c) (CFString, Int32) -> Int32; let d = unsafeBitCast(dlsym(dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY), "CoreDockSendNotification"), to: D.self); let a = center("Calculator"); _ = d("com.apple.showdesktop.awake" as CFString, 0); pause(2.2); let b = center("Calculator"); shot("spread"); _ = d("com.apple.showdesktop.awake" as CFString, 0); pause(2.2); let c = center("Calculator"); return yes(a && !b && c) + (a && !b && c ? "" : " \(a)\(b)\(c)") }),
    ("ミッションコントロール", { calc(); sh("open -a 'Mission Control'"); pause(1.8); let a = windows().contains { $0.name == "WindowManager" && $0.layer == 19 }; key(53); pause(1.5); return yes(a && !windows().contains { $0.name == "WindowManager" && $0.layer == 19 } && center("Calculator")) }),
    ("項目の情報が読み上げ機能に伝わる", { var e: AXUIElement?; let p = at("apple.txt"); AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e); guard let e else { return "できない" }; let t = [kAXTitleAttribute, kAXDescriptionAttribute, kAXFilenameAttribute].compactMap { ax(e, $0) as? String }; return yes(t.contains { $0.contains("apple") }) }),
]
reset()
if mode != "before" {
    let pages: [[String: Any]] = [["id": UUID().uuidString, "name": "デスクトップ", "color": 0, "items": []], ["id": UUID().uuidString, "name": "ページ 2", "color": 1, "items": mode == "page" ? names.map { ["name": $0] } : []]]
    try! JSONSerialization.data(withJSONObject: ["pages": pages, "current": mode == "page" ? 1 : 0, "isOn": true]).write(to: URL(filePath: store))
    let p = Process(); p.executableURL = URL(filePath: exe); p.arguments = ["--quiet"]; p.environment = ProcessInfo.processInfo.environment.merging(["DESKTOPPAGER_FOLDER": desk, "DESKTOPPAGER_PLAIN_ICONS": "1"]) { $1 }
    try! p.run(); app = p; pause(6)
}
shot("start")
// 「1/2」のように渡すと、その分だけを動かす（何台かで分けて、同時に進める）
let part = (CommandLine.arguments.dropFirst(5).first ?? "1/1").split(separator: "/").compactMap { Int($0) }
var result: [[String]] = []
for (n, (name, run)) in tests.enumerated() where n * part[1] / tests.count == part[0] - 1 && (only.isEmpty || name.range(of: only, options: .regularExpression) != nil) {
    if let app, !app.isRunning { print("アプリが落ちた：", name); break }
    reset(); let r = autoreleasepool { run() }; held = []
    print(name, "→", r); result.append([name, r])
    if r.contains("できない") { shot("ng") }
}
try! JSONSerialization.data(withJSONObject: result).write(to: URL(filePath: "\(out)/\(mode)-\(part[0]).json"))
app?.terminate(); pause(1); exit(0)
