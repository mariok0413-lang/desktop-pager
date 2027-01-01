// 使い捨ての Mac の上で、DesktopPager を実際にクリックやドラッグで動かして確かめる
import AppKit
let out = CommandLine.arguments[1], exe = CommandLine.arguments[2], root = CommandLine.arguments[3]
// 2つに分けて、2台で同時に進める。1：まとめて選ぶ・広げる・最初のページ　2：壁紙のクリック・ミッションコントロール・右クリック
let part = CommandLine.arguments.dropFirst(4).first ?? "1"
setvbuf(stdout, nil, _IONBF, 0)
func pause(_ s: Double) { usleep(UInt32(s * 1e6)) }
@discardableResult func sh(_ c: String) -> String {
    let p = Process(), o = Pipe(); p.executableURL = URL(filePath: "/bin/zsh"); p.arguments = ["-c", c]; p.standardOutput = o; try? p.run()
    let end = Date.now.addingTimeInterval(8); while p.isRunning, Date.now < end { usleep(30_000) }
    if p.isRunning { p.terminate(); print("打ち切り", c.prefix(50)) }
    return String(decoding: o.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int64 = 1) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: t == .rightMouseDown || t == .rightMouseUp ? .right : .left)
    e?.setIntegerValueField(.mouseEventClickState, value: clicks); e?.post(tap: .cghidEventTap); pause(0.06)
}
func click(_ p: CGPoint) { mouse(.mouseMoved, p); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); pause(0.9) }
func right(_ p: CGPoint) { mouse(.mouseMoved, p); mouse(.rightMouseDown, p); mouse(.rightMouseUp, p); pause(0.9) }
func drag(_ a: CGPoint, _ b: CGPoint, hold: Double = 0.3) {
    mouse(.mouseMoved, a); mouse(.leftMouseDown, a)
    for i in 1...20 { let t = Double(i) / 20; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
    pause(hold); mouse(.leftMouseDragged, CGPoint(x: b.x + 1, y: b.y)); mouse(.leftMouseUp, b); pause(1)
}
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: d); e?.flags = flags; e?.post(tap: .cghidEventTap); pause(0.05) }; pause(0.6) }
var shots = 0
func self_key(_ c: CGKeyCode) { key(c); pause(0.1) }
func shot(_ n: String) { shots += 1; sh("screencapture -x \(out)/\(String(format: "%02d", shots))-\(n).png") }
func board() -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: root + "/pages.json")))) as? [String: Any] ?? [:] }
func pages() -> [[String: Any]] { board()["pages"] as? [[String: Any]] ?? [] }
func state() -> String {
    let list: [String] = pages().map { p in let n = p["name"] as? String ?? ""; let c = (p["items"] as? [Any])?.count ?? 0; return "\(n)[\(c)]" }
    let b = board(); let cur = b["current"] as? Int ?? -1; let on = b["isOn"] as? Bool ?? false
    return "開いている=\(cur) \(list.joined(separator: " ")) オン=\(on)"
}
func items(_ p: Int) -> [[String: Any]] { let all = pages(); return p < all.count ? (all[p]["items"] as? [[String: Any]] ?? []) : [] }
func item(_ n: String) -> (Int, [String: Any])? {
    for i in pages().indices { for f in items(i) where f["name"] as? String == n { return (i, f["cell"] as? [String: Any] ?? [:]) } }
    return nil
}
func named(_ page: Int, _ column: Int, _ row: Int) -> String {
    for f in items(page) { let c = f["cell"] as? [String: Any] ?? [:]; if c["column"] as? Int == column, c["row"] as? Int == row { return f["name"] as? String ?? "" } }
    return ""
}
func place(_ n: String) -> [Int] { guard let (p, c) = item(n) else { return [] }; return [p, c["column"] as? Int ?? -1, c["row"] as? Int ?? -1] }
func windows() -> [[String: Any]] {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return all.filter { ($0[kCGWindowOwnerName as String] as? String ?? "") == "DesktopPager" }
}
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
func hidden() -> String { sh("defaults read com.apple.WindowManager StandardHideDesktopIcons 2>/dev/null") }
var failed = 0
func until(_ seconds: Double, _ ok: () -> Bool) -> Bool { let t = Date.now; while Date.now.timeIntervalSince(t) < seconds { if ok() { print("  かかった時間", (Date.now.timeIntervalSince(t) * 10).rounded() / 10); return true }; pause(0.1) }; return false }
func check(_ n: String, _ ok: Bool, _ more: String = "") { if !ok { failed += 1 }; print(ok ? "OK " : "NG ", n, more) }

// 小さい画面で始まる Mac があるので、いつも同じ広さにする
if CGDisplayBounds(CGMainDisplayID()).width < 1900 {
    let modes = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), nil) as? [CGDisplayMode] ?? []
    print("選べる広さ", Set(modes.map { "\($0.width)x\($0.height)" }).sorted().joined(separator: " "))
    if let m = modes.first(where: { $0.width == 1920 && $0.height == 1080 }) ?? modes.filter({ $0.width >= 1600 }).min(by: { $0.width < $1.width }) { print("広さを変える", CGDisplaySetDisplayMode(CGMainDisplayID(), m, nil).rawValue); pause(4) }
}
let screen = CGDisplayBounds(CGMainDisplayID())
// ミッションコントロールの様子を見る道具
struct Shown { var name: String, layer: Int, frame: CGRect, alpha = 1.0 }
func shown() -> [Shown] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).map { Shown(name: $0[kCGWindowOwnerName as String] as? String ?? "", layer: $0[kCGWindowLayer as String] as? Int ?? 0, frame: rect($0), alpha: $0[kCGWindowAlpha as String] as? Double ?? 1) } }
/// 本物のアイコンが見えないか。Mac の設定で隠しているか、下敷きが手前にあるか
func veiled() -> Bool { let all = shown(), icon = Int(CGWindowLevelForKey(.desktopIconWindow)); return hidden() == "1" || (all.firstIndex { $0.name == "DesktopPager" && $0.layer == icon + 1 && $0.frame.width >= screen.width && $0.alpha > 0.99 }).map { m in all.indices.filter { all[$0].layer <= icon }.allSatisfy { $0 > m } } == true }
func inMission() -> Bool { shown().contains { $0.name == "WindowManager" && $0.layer == 19 || $0.name == "Dock" && $0.layer == 18 } }
func mission() -> Bool { sh("open -a 'Mission Control'"); let end = Date.now.addingTimeInterval(4); while !inMission(), Date.now < end { pause(0.1) }; pause(1); return inMission() }
func appWindows() -> [Shown] { shown().filter { $0.layer == 0 && $0.name != "DesktopPager" && $0.frame.width > 60 && $0.frame.height > 60 } }
func order() -> [String] { appWindows().map { "\($0.name)\(Int($0.frame.width))x\(Int($0.frame.height))" } }
shot("before")
// 最初のページは本物のデスクトップ。2ページ目に40個、3ページ目に14個を入れた所から始める
do {
    func page(_ n: String, _ c: Int, _ r: ClosedRange<Int>?) -> [String: Any] { ["id": UUID().uuidString, "name": n, "color": c, "items": r.map { $0.map { ["name": "sample file \($0).txt"] } } ?? []] }
    try! JSONSerialization.data(withJSONObject: ["pages": [page("デスクトップ", 0, 55...150), page("ページ 2", 1, 1...40), page("ページ 3", 2, 41...54)], "current": 1, "isOn": true]).write(to: URL(filePath: root + "/pages.json"))
}
let mode = CommandLine.arguments.last ?? ""
func spread() {
    let setup = NSWorkspace.OpenConfiguration(); setup.arguments = ["1"]; setup.activates = false; setup.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: URL(filePath: "/System/Applications/Mission Control.app"), configuration: setup)
}
func paper(_ white: Double) {
    let gray = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: gray); NSGradient(starting: NSColor(white: white - 0.1, alpha: 1), ending: NSColor(white: white + 0.1, alpha: 1))!.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080), angle: 0); NSGraphicsContext.current = nil
    let file = URL(filePath: root + "/gray\(white).png"); try! gray.representation(using: .png, properties: [:])!.write(to: file)
    do { try NSWorkspace.shared.setDesktopImageURL(file, for: NSScreen.main!, options: [:]) } catch { print("壁紙", error) }
}
/// 絵が2枚入った壁紙。時刻で変わる壁紙などと同じで、どちらが出ているか分からない
func doublePaper() {
    paper(0.3); pause(1); let source = CGImageSourceCreateWithURL(URL(filePath: root + "/gray0.3.png") as CFURL, nil)!, image = CGImageSourceCreateImageAtIndex(source, 0, nil)!, file = URL(filePath: root + "/double.tiff")
    let to = CGImageDestinationCreateWithURL(file as CFURL, "public.tiff" as CFString, 2, nil)!; CGImageDestinationAddImage(to, image, nil); CGImageDestinationAddImage(to, image, nil); print("2枚の絵", CGImageDestinationFinalize(to))
    do { try NSWorkspace.shared.setDesktopImageURL(file, for: NSScreen.main!, options: [:]) } catch { print("壁紙", error) }
}
if ["1", "4", "5", "8", "11", "13"].contains(mode) { paper(0.3); pause(2) }
// 壁紙の画像を自分で選んだ時
if mode == "9" {
    doublePaper(); pause(2); let to = URL.applicationSupportDirectory.appending(path: "DesktopPager"); try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
    try! FileManager.default.copyItem(at: URL(filePath: root + "/gray0.3.png"), to: to.appending(path: "wallpaper-image"))
}
if ["2", "6", "12"].contains(mode) { doublePaper(); pause(2) }
// 「写真」などの壁紙で、Mac が代わりに返す決まった絵
if mode == "7" { do { try NSWorkspace.shared.setDesktopImageURL(URL(filePath: "/System/Library/CoreServices/DefaultDesktop.heic"), for: NSScreen.main!, options: [:]) } catch { print("壁紙", error) }; pause(3) }
print("壁紙のファイル", NSWorkspace.shared.desktopImageURL(for: NSScreen.main!)?.path ?? "なし")
let app = Process(); app.executableURL = URL(filePath: exe)
app.environment = ProcessInfo.processInfo.environment.merging(["DESKTOPPAGER_FOLDER": root + "/Desktop", "DESKTOPPAGER_PLAIN_ICONS": "1", "DESKTOPPAGER_REVIEW_URL": "http://127.0.0.1:8765/"].merging(mode == "10" ? ["DESKTOPPAGER_BROKEN_SHOW": "1"] : [:]) { $1 }) { $1 }
// 動作ログは、3番では切ったまま（最初の設定）、ほかではオンにして調べる
app.arguments = ["--quiet"] + (mode == "3" ? [] : ["-actionLog", "YES"])
func checkLog() {
    let text = (try? String(contentsOfFile: root + "/Desktop-log.txt", encoding: .utf8)) ?? ""
    if mode == "3" { return check("最初の設定では、動作ログを書かない", text.isEmpty) }
    try? text.write(toFile: out + "/action-log.txt", atomically: true, encoding: .utf8)
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/Desktop")) ?? []).filter { $0.count > 3 } + ((board()["pages"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.filter { $0.count > 2 && !$0.hasPrefix("ページ") && $0 != "デスクトップ" } + ["Calculator", "計算機"]
    if ["5", "6", "1", "2", "11", "12"].contains(mode) { print("動作ログ\n" + text) }
    check("動作ログに出来事が残る", text.contains("記録を開始") && text.contains("ページ "), "\(text.split(separator: "\n").count)行")
    check("動作ログに名前が入らない", !names.contains { text.contains($0) }, "\(names.filter { text.contains($0) })")
}
try! app.run(); pause(7)
shot("start"); print(state()); // 壁紙の絵が分かる時は、Mac の設定を変えない
if ["2", "6", "7", "12"].contains(mode) { check("起動で本物を隠す", until(15) { hidden() == "1" }, hidden()) } else { pause(4); check("絵が分かる時は、Mac の設定を変えない", hidden() == "" && sh("defaults read com.apple.WindowManager EnableStandardClickToShowDesktop 2>/dev/null") == "", hidden()) }
for w in windows() { print("窓", w[kCGWindowLayer as String]!, rect(w)) }
check("ページに入れていない物は最初のページ", pages().count == 3 && items(1).count == 40 && items(0).count >= 96, state())
// メニューバーのアイコンは、別の持ち主の窓に描かれることがあるので、読み上げ用の情報からも探す
var icon: CGPoint?
for w in windows() { let r = rect(w); if r.minY < 5, r.height < 45, r.width < 260 { icon = CGPoint(x: r.midX, y: r.midY); print("メニューバーの幅", r) } }
func trayRect() -> CGRect {
    for w in windows() { let r = rect(w); if r.minY < 5, r.height < 45, r.width < 260 { return r } }
    let me = AXUIElementCreateApplication(app.processIdentifier); var v: CFTypeRef?, c: CFTypeRef?
    guard AXUIElementCopyAttributeValue(me, "AXExtrasMenuBar" as CFString, &v) == .success, let bar = v else { return .zero }
    AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &c)
    guard let e = (c as? [AXUIElement])?.first else { return .zero }
    var p: CFTypeRef?, s: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p); AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s)
    var r = CGRect.zero; if let p, let s { AXValueGetValue(p as! AXValue, .cgPoint, &r.origin); AXValueGetValue(s as! AXValue, .cgSize, &r.size) }
    return r
}
if icon == nil, trayRect() != .zero { icon = CGPoint(x: trayRect().midX, y: trayRect().midY) }
print("メニューバー", trayRect())
// 読み上げ用の名前から、押す場所を探す
func ax(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
func find(_ name: String) -> CGPoint? {
    if let p = inMenu(name) { return p }
    func look(_ e: AXUIElement, _ depth: Int) -> CGPoint? {
        let texts = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { ax(e, $0) as? String }
        if texts.contains(name), let p = ax(e, kAXPositionAttribute), let s = ax(e, kAXSizeAttribute) {
            var a = CGPoint.zero, b = CGSize.zero; AXValueGetValue(p as! AXValue, .cgPoint, &a); AXValueGetValue(s as! AXValue, .cgSize, &b)
            return CGPoint(x: a.x + b.width / 2, y: a.y + b.height / 2)
        }
        guard depth < 14 else { return nil }
        for c in ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let f = look(c, depth + 1) { return f } }
        return nil
    }
    return look(AXUIElementCreateApplication(app.processIdentifier), 0)
}
func running(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
func onScreen(_ id: String) -> Bool {
    guard let pid = running(id)?.processIdentifier else { return false }
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return all.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 && { let r = rect($0).intersection(screen); return r.width > 40 && r.height > 40 }($0) }
}
// いろいろな操作をばらばらの順番で続けて、元のアイコンが重なって見える瞬間がないかを探す
if ["8", "9"].contains(mode) {
    let wall = CGPoint(x: 330, y: screen.height * 0.82), icon = Int(CGWindowLevelForKey(.desktopIconWindow))
    func hasFrame() -> Bool { shown().contains { $0.layer == 18 && $0.name == "WindowManager" } }
    func page() -> Int { board()["current"] as? Int ?? 0 }
    func hides() -> Bool { let all = shown(); guard let m = all.lastIndex(where: { $0.name == "DesktopPager" && $0.layer == icon + 1 && $0.frame.width >= screen.width && $0.alpha > 0.99 }) else { return false }; return all.indices.filter { all[$0].layer <= icon }.allSatisfy { $0 > m } }
    func picture(_ n: String) -> NSBitmapImageRep { shot(n); return NSBitmapImageRep(data: try! Data(contentsOf: URL(filePath: "\(out)/\(String(format: "%02d", shots))-\(n).png")))! }
    func unlike(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Double {
        var worst = 0.0; for x in stride(from: 0.04, to: 0.5, by: 0.006) { for y in stride(from: 0.08, to: 0.8, by: 0.01) { let p = (Int(x * Double(a.pixelsWide)), Int(y * Double(a.pixelsHigh))); worst = max(worst, abs(Double(a.colorAt(x: p.0, y: p.1)!.greenComponent - b.colorAt(x: p.0, y: p.1)!.greenComponent))) } }
        return worst
    }
    var seed: UInt64 = mode == "8" ? 20270101 : 77; func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    sh("osascript -e 'tell application id \"com.apple.finder\" to close every window'"); mouse(.mouseMoved, wall); pause(1)
    while page() != 1 { click(CGPoint(x: trayRect().maxX - 14, y: 15)); pause(1) }; mouse(.mouseMoved, wall); pause(1); let clean = picture("clean")
    var looks = 0, slips: [String] = [], seen: [String] = [], slow = 0.0, trail: [String] = []; let end = Date.now.addingTimeInterval(420)
    for n in 0..<90 where Date.now < end {
        let old = page(), what = ["広げる", "壁紙", "続けて広げる", "次へ", "前へ", "ミッション", "電卓", "フォルダ", "広げて次へ"][next(9)]; trail.append("\(what)@\(old + 1)")
        func arrow(_ x: CGFloat) { let p = CGPoint(x: x, y: 15); mouse(.mouseMoved, p); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p) }
        switch what {
        case "広げる": spread()
        case "壁紙": mouse(.mouseMoved, wall); mouse(.leftMouseDown, wall); mouse(.leftMouseUp, wall)
        case "続けて広げる": spread(); pause(0.15); spread(); pause(0.15); spread()
        case "次へ": arrow(trayRect().maxX - 14)
        case "前へ": arrow(trayRect().minX + 14)
        case "ミッション": _ = mission(); key(53)
        case "電卓": sh("open -a Calculator")
        case "フォルダ": sh("open /Applications")
        default: spread(); pause(0.2); arrow(trayRect().maxX - 14)
        }
        // 最初のページから移った時に、敷かれるまでの時間
        if old == 0 { let from = Date.now; while page() == 0, Date.now.timeIntervalSince(from) < 0.8 { usleep(10_000) }; if page() != 0 { let t = Date.now; while !hides(), Date.now.timeIntervalSince(t) < 2 { usleep(10_000) }; slow = max(slow, Date.now.timeIntervalSince(t)) } }
        for _ in 0..<10 { if page() != 0 { looks += 1; if !hides(), page() != 0 { slips.append(trail.suffix(3).joined(separator: "→")) } }; pause(0.1) }
        if page() != 0, hasFrame(), !inMission(), !onScreen("com.apple.finder"), !onScreen("com.apple.calculator") { mouse(.mouseMoved, wall); pause(0.6); let d = unlike(clean, picture("n\(n)")); pause(0.3); if d > 0.03, !onScreen("com.apple.finder"), !onScreen("com.apple.calculator") { seen.append("\(n) \(trail.suffix(3).joined(separator: "→")) \((d * 1000).rounded() / 1000)") } }
    }
    print("操作", trail.count, trail.joined(separator: " ")); print("敷かれるまで最長", slow)
    check("何度操作しても、元のアイコンより手前", slips.isEmpty && looks > 200, "調べた数 \(looks) \(Set(slips))"); check("広げた時の画面に、元のアイコンが写らない", seen.isEmpty, "\(seen)"); // 下敷きは必ずアイコンより先に出るので、重なっては見えない。ここでは、切り替えが遅すぎないかを見る
    check("ページを替えてすぐ敷かれる", slow < 0.4, "\(slow)")
    check("最後まで、Mac の設定を変えない", hidden() == "")
    let text = (try? String(contentsOfFile: root + "/Desktop-log.txt", encoding: .utf8)) ?? ""; check("後ろに回った記録がない", !text.contains("後ろに回っていた"))
    print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
// 「デスクトップを表示」の間の枠を、本物（最初のページ）と自前（ページ 2）で点ごとに比べる
if CommandLine.arguments.last == "4" {
    let wall = CGPoint(x: 330, y: screen.height * 0.82)
    func hasFrame() -> Bool { shown().contains { $0.layer == 18 } }
    // 元のアイコンだけがある左側の、明るさの違い
    func unlike(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Double {
        var worst = 0.0; for x in stride(from: 0.04, to: 0.5, by: 0.006) { for y in stride(from: 0.08, to: 0.8, by: 0.01) { let p = (Int(x * Double(a.pixelsWide)), Int(y * Double(a.pixelsHigh))); worst = max(worst, abs(Double(a.colorAt(x: p.0, y: p.1)!.greenComponent - b.colorAt(x: p.0, y: p.1)!.greenComponent))) } }
        return (worst * 1000).rounded() / 1000
    }
    func picture(_ n: String) -> NSBitmapImageRep { shot(n); let f = "\(out)/\(String(format: "%02d", shots))-\(n).png"; return NSBitmapImageRep(data: try! Data(contentsOf: URL(filePath: f)))! }
    // 端からの深さごとの、明るさの残り具合
    func profile(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> [String: [Double]] {
        let w = a.pixelsWide, h = a.pixelsHigh, s = Double(w) / screen.width
        func light(_ r: NSBitmapImageRep, _ x: Int, _ y: Int) -> Double { let c = r.colorAt(x: x, y: y)!; return c.redComponent + c.greenComponent + c.blueComponent }
        func line(_ spots: [(Int, Int)]) -> Double { let p = spots.map { light(a, $0.0, $0.1) }.reduce(0, +), q = spots.map { light(b, $0.0, $0.1) }.reduce(0, +); return p > 0 ? (q / p * 1000).rounded() / 1000 : 0 }
        let depth = Array(stride(from: 0.0, to: 44, by: 1)).map { Int($0 * s) }
        return ["左": depth.map { d in line((0..<60).map { (d, h * 4 / 10 + $0 * 3) }) }, "右": depth.map { d in line((0..<60).map { (w - 1 - d, h * 8 / 10 + $0 * 2) }) },
                "上": depth.map { d in line((0..<60).map { (w * 4 / 10 + $0 * 3, d) }) }, "下": depth.map { d in line((0..<60).map { (w / 10 + $0 * 3, h - 1 - d) }) },
                "左下の角": depth.map { d in line((0..<6).map { (d + $0 % 2, h - 1 - d - $0 / 2) }) }]
    }
    func go(_ n: Int) { var c = 0; while board()["current"] as? Int != n, c < 6 { click(CGPoint(x: trayRect().maxX - 14, y: 15)); pause(1.2); c += 1 } }
    sh("osascript -e 'tell application id \"com.apple.finder\" to close every window'")
    for (look, white) in [("dark", 0.3), ("light", 0.3), ("light", 0.78)] {
        // GitHub の画面では、明るいモードと灰色の壁紙の時にメニューバーが描かれず、押せない。暗い間にページを替えてから測る
        func theme(_ dark: Bool) { sh("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)'"); pause(1.5) }
        var all: [[String: [Double]]] = []; let name = "\(look)・壁紙\(white)"
        for n in [0, 1] {
            theme(true); paper(white); pause(3); shot("menu"); go(n); check("\(name)：ページ \(n)", board()["current"] as? Int == n); theme(look == "dark"); mouse(.mouseMoved, wall); pause(1); let a = picture("\(name)-\(n)-before")
            click(wall); pause(1.2); let b = picture("\(name)-\(n)-out"); let p = profile(a, b); all.append(p)
            print("測定", name, n == 0 ? "本物" : "自前", "左", p["左"]![4], "角", p["左下の角"]![18...22], "枠の持ち主", shown().filter { $0.layer == 18 }.map(\.name))
            check("\(name)：Mac 本物の枠 \(n)", hasFrame())
            if n == 1 { check("\(name)：元のアイコンが見えない", unlike(a, b) < 0.01, "\(unlike(a, b))") } else { print("  最初のページの違い", unlike(a, b)) }
            click(wall); pause(1); let c = profile(a, picture("\(name)-\(n)-again")); check("\(name)：もう一度で枠が消える \(n)", c["左"]![4] > 0.97 && !hasFrame(), "\(c["左"]![4])")
        }
        for k in all[0].keys.sorted() { let gap = zip(all[0][k]!, all[1][k]!).map { abs($0 - $1) }; check("\(name)：枠が本物と同じ（\(k)）", gap.filter { $0 > 0.01 }.count <= (k.contains("角") ? 2 : 0), "違い \(gap.max()!) 深さ \(gap.firstIndex(of: gap.max()!)!)") }
    }
    sh("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to true'"); pause(1.5); go(1)
    // 出る途中と閉じる途中を続けて撮る
    do {
        pause(1); mouse(.mouseMoved, wall); let a = picture("burst-before"); var seen: [Double] = []
        for n in 0..<6 { let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", "sleep \(0.25 + Double(n % 3) * 0.12); screencapture -x \(out)/burst-\(n).png"]; try! p.run(); click(wall); p.waitUntilExit(); pause(1.2); seen.append(unlike(a, NSBitmapImageRep(data: try! Data(contentsOf: URL(filePath: "\(out)/burst-\(n).png")))!)) }
        check("途中でも元のアイコンが見えない", seen.allSatisfy { $0 < 0.02 }, "\(seen)")
    }
    // 下敷きが、いつも本物のアイコンと覆いより手前、自前のアイコンより後ろにあるか
    do {
        let icon = Int(CGWindowLevelForKey(.desktopIconWindow))
        func isAbove() -> Bool { let all = shown(), mine = all.indices.filter { all[$0].name == "DesktopPager" && all[$0].layer < 0 && all[$0].frame.width >= screen.width }; return mine.count == 2 && all.indices.filter { all[$0].layer <= icon && all[$0].name != "DesktopPager" }.allSatisfy { $0 > mine[1] } }
        var ok: [Bool] = [isAbove()]
        for n in 0..<8 { if n % 2 == 0 { spread() } else { click(wall) }; for _ in 0..<6 { ok.append(isAbove()); pause(0.15) }; if n == 3 { go(0); go(1) } }
        if hasFrame() { spread() }; pause(1.5)
        check("下敷きがいつも本物より手前", !ok.contains(false), "\(ok.filter { !$0 }.count)/\(ok.count) \(shown().filter { $0.layer < 0 }.map { "\($0.name)\($0.layer)" })")
    }
    // アプリの窓がある時
    let calc = "com.apple.calculator"; sh("open -a Calculator"); pause(3)
    click(wall); check("窓を隠して枠が出る", until(4) { !onScreen(calc) && hasFrame() }); pause(1); click(wall); check("戻ると枠が消える", until(4) { onScreen(calc) && !hasFrame() }); pause(1)
    // 新しい窓とミッションコントロールは、最初のページ（Mac そのまま）と同じ動きになるか
    sh("open /Applications"); pause(2); var ways: [[String]] = []
    for n in 0...1 {
        go(n); pause(1); sh("open -a Calculator"); pause(2); mouse(.mouseMoved, wall); var way: [String] = []
        func now() { way.append("枠\(hasFrame()) 計算機\(onScreen(calc)) Finder\(onScreen("com.apple.finder"))") }
        now(); spread(); pause(2); now(); sh("open /System/Applications"); pause(2.5); now()
        if hasFrame() { spread(); pause(2) }; now(); spread(); pause(2); now(); print("ミッションコントロール", mission()); now(); key(53); pause(2); now()
        if hasFrame() { spread(); pause(2) }; now(); print("ページ \(n)", way); ways.append(way)
    }
    check("新しい窓とミッションコントロールが、最初のページと同じ", ways[0] == ways[1])
    checkLog(); print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
if mode == "7" {
    pause(3); let text = (try? String(contentsOfFile: root + "/Desktop-log.txt", encoding: .utf8)) ?? ""
    check("代わりの絵を、本当の壁紙と思い込まない", text.contains("記録を開始") && !text.contains("壁紙の下敷き：auto"), text)
    print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
// 素早く続けてクリックした時も、最初のページ（Mac そのまま）と同じ結果になるか
if mode == "13" {
    let calc = "com.apple.calculator", wall = CGPoint(x: 330, y: screen.height * 0.82)
    sh("open -a Calculator"); pause(3)
    func tap(_ n: Int) { for t in [CGEventType.leftMouseDown, .leftMouseUp] { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: wall, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: Int64(n)); e.post(tap: .cghidEventTap); pause(0.03) } }
    // 1回ずつだと、たまたまのずれと本当の違いを区別できないので、Mac と自前を交互に3回ずつ試す
    let cases: [(Double, Int)] = [(0.12, 2), (0.12, 3), (0.25, 2), (0.25, 3), (0.25, 4), (0.42, 2), (0.42, 3), (0.6, 2), (0.6, 3), (0.6, 5), (0.9, 2), (0.9, 5)]
    var all = Array(repeating: Array(repeating: [Bool](), count: cases.count), count: 2)
    for _ in 0..<3 { for page in 0...1 {
        for _ in 0..<5 where board()["current"] as? Int != page { click(CGPoint(x: trayRect().maxX - 14, y: 15)); pause(1) }
        check("ページを替えられた", board()["current"] as? Int == page)
        for (c, (gap, n)) in cases.enumerated() {
            if !onScreen(calc) { spread(); pause(1.5) }; sh("open -a Calculator"); pause(0.8)
            var sent: [Double] = []
            for k in 1...n { sent.append(ProcessInfo.processInfo.systemUptime); tap(gap < 0.5 ? k : 1); pause(gap - 0.06) }
            pause(1.6); all[page][c].append(!onScreen(calc))
            print("  ページ \(page) 間\(gap)×\(n) \(all[page][c].last! ? "出る" : "戻る") 本当の間", zip(sent.dropFirst(), sent).map { String(format: "%.2f", $0 - $1) })
        }
    } }
    for (c, (gap, n)) in cases.enumerated() {
        let mac = all[0][c], own = all[1][c], text = "間\(gap)×\(n) Mac \(mac) / 自前 \(own)"
        // Mac 自身の結果が3回ともそろった所は、自前も3回中2回以上同じになること。そろわない所は参考だけ
        if Set(mac).count == 1 { check("素早いクリックが Mac と同じ", own.filter { $0 == mac[0] }.count >= 2, text); if Set(own).count > 1 { print("参考 1回だけ違った", text) } } else { print("参考 Mac もそろわない", text) }
    }
    checkLog(); print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
// デスクトップを広げたり、ページを替えたりをくり返した後も、どのページでも壁紙のクリックが効くか。12番は、壁紙の絵が分からない時
if ["11", "12"].contains(mode) {
    let calc = "com.apple.calculator", wall = CGPoint(x: 330, y: screen.height * 0.82)
    sh("open -a Calculator"); pause(3)
    func current() -> Int { board()["current"] as? Int ?? -1 }
    func go(_ n: Int) { for _ in 0..<6 where current() != n { click(CGPoint(x: trayRect().maxX - 14, y: 15)); pause(0.15); _ = until(1) { current() == n || true } } }
    func calm() { for _ in 0..<3 where !onScreen(calc) { spread(); _ = until(3) { onScreen(calc) } }; pause(0.6) }
    var bad: [String] = []
    for turn in 1...9 {
        // 広げたまま替える・広がる途中で替える・替えてすぐ広げる
        calm(); go(turn % 2 + 1); pause(0.5)
        switch turn % 3 {
        case 0: spread(); pause(1.3); go(2); pause(0.3); go(0)
        case 1: spread(); pause([0.05, 0.15, 0.3][turn / 3]); go(0)
        default: go(2); spread(); pause(0.1); go(1); spread(); pause(0.4); go(0)
        }
        for n in [0, turn % 2 + 1] {
            calm(); go(n); pause(1)
            click(wall); let hid = until(3) { !onScreen(calc) }; pause(0.9); click(wall); let back = until(3) { onScreen(calc) }; pause(0.6)
            if !hid || !back || current() != n { bad.append("\(turn)回目 ページ\(n + 1) 出る=\(hid) 戻る=\(back) 今=\(current() + 1)"); shot("stuck\(turn)-\(n)") }
        }
    }
    check("どのページでも、いつでも壁紙のクリックが効く", bad.isEmpty, "\(bad)")
    checkLog(); print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
// 同じ操作を、最初のページ（Mac そのまま）と自前のページで行って比べる。6番は、壁紙の絵が分からない時
if ["5", "6"].contains(mode) {
    let calc = "com.apple.calculator", finder = "com.apple.finder", wall = CGPoint(x: 330, y: screen.height * 0.82)
    func hasFrame() -> Bool { shown().contains { $0.layer == 18 } }
    func state(_ name: String) -> String { let f = sh("lsappinfo info -only bundleid $(lsappinfo front)").split(separator: "\n").first.map { $0.filter { $0 != "\"" }.trimmingCharacters(in: .whitespaces) } ?? ""; return "\(name):枠\(hasFrame() ? 1 : 0)計\(onScreen(calc) ? 1 : 0)F\(onScreen(finder) ? 1 : 0)前=\(f.split(separator: ".").last ?? "")" }
    var all: [[String]] = []
    for n in 0...1 {
        while board()["current"] as? Int != n { click(CGPoint(x: trayRect().minX + 14, y: 15)); pause(1) }
        sh("open /Applications"); pause(1.5); var way: [String] = []
        func start() { for _ in 0..<3 where hasFrame() || !onScreen(calc) { spread(); pause(1.5); if onScreen(calc) { break } }; sh("open -a Calculator"); pause(1.5); mouse(.mouseMoved, wall) }
        func now(_ name: String) { pause(1.3); way.append(state(name)); print(" ", n, state(name)); fflush(stdout) }
        sh("open -a Calculator"); pause(2); _ = until(25) { onScreen(calc) && onScreen(finder) }; pause(1)
        start(); now("始め"); click(wall); now("クリック"); click(wall); now("もう一度")
        start(); click(wall); pause(1.5); sh("open -a Calculator"); now("出して電卓"); start()
        click(wall); pause(1.5); drag(wall, CGPoint(x: wall.x + 200, y: wall.y + 60)); now("出して囲む"); start()
        drag(wall, CGPoint(x: wall.x + 200, y: wall.y + 60)); now("囲む"); start()
        spread(); now("広げる"); click(wall); now("広げてクリック"); start()
        spread(); pause(1.5); right(wall); pause(0.5); key(53); pause(0.5); now("広げて右"); click(wall); now("右の後クリック"); start()
        right(wall); pause(0.5); click(CGPoint(x: wall.x - 200, y: wall.y)); now("メニューを閉じる"); click(wall); now("その後クリック"); start()
        click(wall); pause(1.5); spread(); now("クリックして広げる"); start()
        print("ページ \(n)", way.joined(separator: " ")); all.append(way)
    }
    for (a, b) in zip(all[0], all[1]) { let x = a.components(separatedBy: "前=")[0], y = b.components(separatedBy: "前=")[0]; check("Mac と同じ", x == y, a == b ? a : "Mac \(a) / 自前 \(b)") }
    if mode == "6" {
        spread(); pause(1.5); check("絵が分からない壁紙では、広げている間は本物に譲る", shown().filter { $0.name == "DesktopPager" && $0.layer < 0 && $0.frame.width >= screen.width }.isEmpty || windows().filter { $0[kCGWindowOwnerName as String] as? String == "DesktopPager" && $0[kCGWindowLayer as String] as? Int ?? 0 < 0 }.allSatisfy { ($0[kCGWindowAlpha as String] as? Double ?? 1) == 0 }, "\(shown().filter { $0.name == "DesktopPager" })"); shot("yield"); spread(); pause(1.5); shot("back")
    }
    checkLog(); print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
// 壁紙の最初のクリックだけを、短く試す
if ["3", "10"].contains(mode) {
    let calc = "com.apple.calculator", wall = CGPoint(x: 330, y: screen.height * 0.82)
    func front() { sh("open -a Calculator"); pause(3) }
    func both(_ name: String) { click(wall); check("\(name)：壁紙のクリックで隠れる", until(4) { !onScreen(calc) }); pause(0.5); click(wall); check("\(name)：もう一度で戻る", until(4) { onScreen(calc) }); pause(1) }
    front(); both("そのまま")
    click(CGPoint(x: trayRect().minX + 14, y: 15)); pause(1); click(CGPoint(x: trayRect().maxX - 14, y: 15)); pause(1); front(); both("メニューバーの矢印の後")
    right(CGPoint(x: trayRect().midX, y: 15)); check("メニューバーの右クリック", find("終了") != nil); shot("tray-menu"); key(53); pause(0.5); check("Escで閉じる", find("終了") == nil); front(); both("メニューをEscで閉じた後")
    right(CGPoint(x: trayRect().midX, y: 15)); if let q = find("ページ 3") { click(q); pause(1) }; check("メニューからページ 3", board()["current"] as? Int == 2, state()); front(); both("メニューで選んだ後")
    right(CGPoint(x: trayRect().midX, y: 15)); click(CGPoint(x: wall.x, y: wall.y + 40)); pause(1); front(); both("メニューを外のクリックで閉じた後")
    // アイコンの右クリックメニューを閉じた直後のドラッグ。電卓が前にある時と、そうでない時を交互に
    while board()["current"] as? Int != 1 { click(CGPoint(x: trayRect().minX + 14, y: 15)); pause(1) }
    sh("osascript -e 'tell application id \"com.apple.calculator\" to quit'"); pause(2)
    let from = CGPoint(x: screen.width - 104, y: 82)
    for n in 1...8 {
        right(from); let opened = find("名称変更…") != nil || find("ゴミ箱に入れる") != nil; key(53); pause([0, 0.3, 0.6, 1][n % 4])
        mouse(.mouseMoved, from); mouse(.leftMouseDown, from)
        for i in 1...20 { mouse(.leftMouseDragged, CGPoint(x: from.x - Double(i) * 4, y: from.y + Double(i) * 2)) }
        pause(0.5); check("メニューを閉じた直後のドラッグ \(n)", opened && windows().contains { isStrip($0) }, "開いた=\(opened)")
        mouse(.leftMouseDragged, from); mouse(.leftMouseUp, from); pause(1)
    }
    checkLog(); print("だめだった数", failed); app.terminate(); pause(1); exit(failed == 0 ? 0 : 1)
}
/// ドラッグ中に、画面の上の真ん中に出る一覧
func isStrip(_ w: [String: Any]) -> Bool { let r = rect(w); return r.minY < 2 && r.width > 200 && r.width < screen.width && r.height > 50 && r.height < 110 && abs(r.midX - screen.midX) < 3 }
/// 開いている右クリックメニューの項目。画面の場所から、メニュー全体をたどる
func inMenu(_ name: String) -> CGPoint? {
    for w in windows() where (w[kCGWindowLayer as String] as? Int ?? 0) == 101 && rect(w).width < 500 {
        for y in [18.0, 30, 42] {
            var hit: AXUIElement?; AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(rect(w).midX), Float(rect(w).minY + y), &hit)
            var e = hit
            for _ in 0..<4 {
                guard let now = e else { break }
                if ax(now, kAXRoleAttribute) as? String == "AXMenu" {
                    for c in ax(now, kAXChildrenAttribute) as? [AXUIElement] ?? [] where ax(c, kAXTitleAttribute) as? String == name {
                        var a = CGPoint.zero, b = CGSize.zero
                        if let p = ax(c, kAXPositionAttribute), let s = ax(c, kAXSizeAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &a); AXValueGetValue(s as! AXValue, .cgSize, &b) }
                        if b.height > 4 { return CGPoint(x: a.x + b.width / 2, y: a.y + b.height / 2) }
                    }
                    break
                }
                e = ax(now, kAXParentAttribute).map { $0 as! AXUIElement }
            }
        }
    }
    return nil
}
print("アイコン", icon as Any)
guard let icon else { print("NG メニューバーのアイコンが見つからない"); app.terminate(); exit(1) }
let side = CGFloat(52), cell = CGSize(width: 104, height: 112)
let desk = windows().map(rect).first { $0.width >= screen.width }!
var top: CGFloat = 0; do { let v = NSScreen.screens[0]; top = v.frame.maxY - v.visibleFrame.maxY + 6 }
func at(_ c: Int, _ r: Int, open: Bool) -> CGPoint { CGPoint(x: desk.maxX - side - (CGFloat(c) + 0.5) * cell.width - (open ? 308 : 0), y: desk.minY + top + (CGFloat(r) + 0.4) * cell.height) }
let first = named(1, 0, 0)

click(CGPoint(x: at(1, 1, open: false).x - 48, y: at(1, 1, open: false).y)); shot("click-margin")
drag(at(0, 0, open: false), at(5, 2, open: false)); shot("dragged")
check("アイコンを空いたマスへ動かす", place(first) == [1, 5, 2], "\(first) \(place(first))")
right(at(5, 2, open: false)); shot("icon-menu"); key(53)
// メニューが残っていると、次に押した分は「メニューを閉じる」に使われて、ドラッグにならない
func menuIsOpen() -> Bool { windows().contains { ($0[kCGWindowLayer as String] as? Int ?? 0) == 101 && rect($0).width < 400 } }
do { let end = Date.now.addingTimeInterval(3); while menuIsOpen(), Date.now < end { pause(0.1) } }
check("Escで右クリックメニューが閉じる", !menuIsOpen())
// パネルを閉じたまま、ドラッグ中に上へ出る一覧に落とす
func carry(_ a: CGPoint, _ b: CGPoint, wait: Double, _ name: String, then c: CGPoint? = nil) {
    mouse(.mouseMoved, a); mouse(.leftMouseDown, a)
    func go(_ p: CGPoint, _ q: CGPoint) { for i in 1...20 { let t = Double(i) / 20; mouse(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)) } }
    go(a, CGPoint(x: a.x + 40, y: a.y + 40)); pause(0.5)
    print("ドラッグ開始", name, "一覧が出ている", windows().contains { isStrip($0) })
    let via = CGPoint(x: b.x, y: b.y + 320); go(CGPoint(x: a.x + 40, y: a.y + 40), via); go(via, b)
    let n = Int(wait / 0.05); for i in 0..<n { mouse(.leftMouseDragged, CGPoint(x: b.x + Double(i % 2), y: b.y)); pause(0.05) }
    if wait > 0.65 { shot(name) } // 撮影に時間がかかり、短い方は「待った」ことになってしまう
    if let c { go(b, c); pause(0.3) }; mouse(.leftMouseUp, c ?? b); pause(1)
}
let chip2 = CGPoint(x: screen.width / 2 + 188, y: top - 6 + 25)
let third = named(1, 1, 0), fourth = named(1, 1, 1)
carry(at(1, 0, open: false), chip2, wait: 0.1, "strip")
check("上の一覧に落とす", item(third)?.0 == 2 && board()["current"] as? Int == 1, "\(third) \(place(third)) \(state())")
carry(at(1, 1, open: false), chip2, wait: 0.9, "strip-wait", then: at(8, 3, open: false))
check("上の一覧で待つとページが開く", place(fourth) == [2, 8, 3] && board()["current"] as? Int == 2, "\(place(fourth)) \(state())")
shot("strip-after"); check("終わったら一覧と矢印を片付ける", windows().count <= 2, "\(windows().map(rect))")
key(0); click(CGPoint(x: trayRect().minX + 14, y: 15))
print(state())
click(CGPoint(x: trayRect().midX, y: 15)); pause(0.6); shot("panel")
let all = windows().map(rect); print(all)
let panel = all.first { $0.maxX > screen.maxX - 5 && $0.width > 300 && $0.width < 400 }
check("パネルが出る", panel != nil)
if let panel {
    func row(_ n: Int) -> CGPoint { CGPoint(x: panel.maxX - 200, y: panel.minY + 8 + 50 + 1 + 8 + 29 + CGFloat(n) * 60) }
    drag(at(5, 2, open: true), row(2)); shot("to-page"); check("パネルのページへ移す", item(first)?.0 == 2, "\(item(first)?.0 ?? -1)")
    let next = CGPoint(x: panel.maxX - 300 - 8 - 26, y: panel.midY); click(next); shot("next")
    check("右の矢印", board()["current"] as? Int == 2, state())
    click(CGPoint(x: 24, y: panel.midY)); check("左の矢印", board()["current"] as? Int == 1, state())
    let second = named(1, 0, 1)
    // 矢印の上で待ってページを替え、そのままデスクトップの真ん中に置く
    let a = at(0, 1, open: true), b = CGPoint(x: next.x, y: next.y), c = at(6, 3, open: true)
    mouse(.mouseMoved, a); mouse(.leftMouseDown, a)
    for i in 1...20 { let t = Double(i) / 20; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
    // ページが替わったらすぐ離れる（2ページ分進まないように）。替わらなければ2秒であきらめる
    let held = Date.now; var k = 0.0
    while board()["current"] as? Int == 1, Date.now.timeIntervalSince(held) < 2 { mouse(.leftMouseDragged, CGPoint(x: b.x + k, y: b.y)); k = 1 - k; pause(0.05) }
    print("矢印の上で待った時間", Date.now.timeIntervalSince(held))
    // ここで撮影すると時間がかかり、2ページ分進んでしまう
    for i in 1...20 { let t = Double(i) / 20; mouse(.leftMouseDragged, CGPoint(x: b.x + (c.x - b.x) * t, y: b.y + (c.y - b.y) * t)) }
    pause(0.3); mouse(.leftMouseUp, c); pause(1); shot("dropped")
    check("矢印の上で待ってページをまたぐ", place(second) == [2, 6, 3], "\(place(second)) \(state())")
    let total = pages().count
    click(CGPoint(x: panel.maxX - 8 - 8 - 34 * 3 - 15, y: panel.minY + 8 + 25)); shot("add")
    check("ページを追加", pages().count == total + 1, state())
    for k: CGKeyCode in [5, 0, 46, 14] { key(k) }; key(36); shot("named"); print(state())
    check("名前を付ける", (pages().last?["name"] as? String)?.lowercased() == "game")
    // 設定とレビュー
    let head = panel.minY + 8 + 25, back = CGPoint(x: panel.maxX - 308 + 22, y: head)
    click(CGPoint(x: panel.maxX - 16 - 34 - 15, y: head)); pause(0.6); shot("settings")
    click(back); pause(0.6)
    click(CGPoint(x: panel.maxX - 16 - 34 * 2 - 15, y: head)); pause(0.6); shot("review")
    if let star = find("星4つ") { click(star) } else { check("星が見つかる", false) }
    if let box = find("コメント（任意）") { click(box); for k: CGKeyCode in [0, 11, 123] { key(k) } } else { check("コメント欄が見つかる", false) }
    let kept = board()["current"] as? Int
    pause(0.3); shot("review-filled"); check("コメント欄の矢印キーではページが替わらない", kept == pages().count - 1, state())
    if let send = find("送信") { click(send) } else { check("送信が見つかる", false) }
    pause(2); shot("review-sent")
    let sent = (try? String(contentsOfFile: out + "/review.txt", encoding: .utf8)) ?? ""
    check("レビューの中身", sent.contains("\"stars\":4") && sent.contains("\"Mac\"") && sent.contains("DesktopPager"), sent)
    let bar0: CGPoint? = CGPoint(x: 0, y: panel.maxY - 29), power: CGPoint? = CGPoint(x: 0, y: panel.maxY - 89)
    let knob = CGPoint(x: panel.maxX - 46, y: 0)
    if let bar0 {
        click(CGPoint(x: knob.x, y: bar0.y)); shot("bar")
        let from = CGPoint(x: (screen.width - 308) / 2, y: panel.maxY - 14 - 19), was = board()["current"] as? Int
        drag(CGPoint(x: from.x, y: from.y), CGPoint(x: 500, y: 400)); shot("bar-moved")
        check("バーを動かしてもページは替わらない", board()["current"] as? Int == was, state())
        let place = sh("defaults read io.github.mariok0413-lang.DesktopPager barPlace"); check("バーの場所を覚える", place.contains("0."), place.replacingOccurrences(of: "\n", with: " "))
    } else { check("バーのスイッチ", false) }
    // テーマ：選ぶたびに、設定・一覧・レビューの見た目と、面の明るさを確かめる
    func tone(_ n: String) -> [Int] {
        shot(n)
        guard let r = NSBitmapImageRep(data: (try? Data(contentsOf: URL(filePath: "\(out)/\(String(format: "%02d", shots))-\(n).png"))) ?? Data()) else { return [0, 0, 0] }
        let k = CGFloat(r.pixelsWide) / screen.width, c = r.colorAt(x: Int((panel.maxX - 170) * k), y: Int(head * k))
        return c.map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map { Int($0 * 255) } } ?? [0, 0, 0]
    }
    for _ in 0..<9 where board()["current"] as? Int != 1 { click(CGPoint(x: 24, y: panel.midY)) }
    for (name, key) in [("ライト", "light"), ("ダーク", "dark"), ("ハイコントラスト", "contrast"), ("システムに合わせる", "system")] {
        click(CGPoint(x: panel.maxX - 16 - 34 - 15, y: head)); pause(0.6)
        let box = find("テーマ") ?? CGPoint(x: panel.maxX - 105, y: head + 186)
        click(box); pause(0.5); if key == "contrast" { shot("theme-menu") }
        if let p = find(name) { click(p) } else { print("  キーで選ぶ"); for _ in 0..<(key == "system" ? 3 : 1) { self_key(key == "system" ? 126 : 125) }; self_key(36) }; pause(0.8); let c = tone("theme-\(key)-settings")
        let saved = sh("defaults read io.github.mariok0413-lang.DesktopPager theme"), isRight = key == "light" ? c.min()! > 170 : key == "dark" ? c.max()! < 110 : key == "contrast" ? zip(c, [23, 25, 28]).allSatisfy { abs($0 - $1) < 10 } : true
        check("テーマ：\(name)", saved.contains(key) && isRight, "\(saved) \(c)")
        click(back); pause(0.6); shot("theme-\(key)-pages")
        if key == "system" { break }
        if let edit = find("編集") { click(edit); pause(0.5); shot("theme-\(key)-edit"); if let no = find("キャンセル") { click(no) } } else { check("編集が見つかる", false) }
        click(CGPoint(x: panel.maxX - 16 - 34 * 2 - 15, y: head)); pause(0.6)
        if let star = find("星3つ") { click(star) }; if let kind = find("不具合") ?? find("要望") { click(kind) }
        shot("theme-\(key)-review"); click(back); pause(0.6)
        if key != "dark", let f = pages()[board()["current"] as? Int ?? 0]["items"] as? [[String: Any]], let one = f.first, let cell = one["cell"] as? [String: Any] ?? Optional(one), let col = cell["column"] as? Int, let line = cell["row"] as? Int {
            let from = at(col, line, open: true); carry(from, CGPoint(x: screen.width / 2, y: top - 6 + 25), wait: 0.9, "theme-\(key)-strip", then: from)
        }
    }
    let py = power?.y ?? 0
    click(CGPoint(x: knob.x, y: py)); pause(3); shot("off")
    check("オフで本物に戻す", board()["isOn"] as? Bool == false && hidden() != "1", "\(state()) \(hidden())")
    click(CGPoint(x: knob.x, y: py)); pause(1)
    check("オンで隠す", board()["isOn"] as? Bool == true && veiled(), hidden())
    key(53); pause(0.6); check("Escで閉じる", !windows().map(rect).contains { $0.width > 300 && $0.width < 400 }); shot("closed")
}
var tray = trayRect()
print("メニューバー", tray)
let before = board()["current"] as? Int ?? -9, count = pages().count
click(CGPoint(x: tray.minX + 14, y: 15)); check("メニューバーの ‹", board()["current"] as? Int == (before - 1 + count) % count, state()); shot("tray-prev")
tray = trayRect()
click(CGPoint(x: tray.maxX - 14, y: 15)); check("メニューバーの ›", board()["current"] as? Int == before, state())
sh("echo x > \(root)/Desktop/new-file.txt"); pause(2); check("新しいファイルは開いているページへ", item("new-file.txt")?.0 == board()["current"] as? Int, state())
sh("mv \(root)/Desktop/new-file.txt \(root)/Desktop/renamed.txt"); pause(2); check("名前が変わっても残る", item("renamed.txt") != nil && item("new-file.txt") == nil)
right(CGPoint(x: trayRect().midX, y: 15)); shot("tray-menu"); key(53)
// 壁紙のクリックでアプリを隠し、もう一度で戻す
let calc = "com.apple.calculator", finder = "com.apple.finder"
sh("open /Applications"); pause(2); sh("open -a Calculator"); pause(3); _ = until(25) { onScreen(calc) && onScreen(finder) }
let empty = CGPoint(x: 330, y: screen.height * 0.82); shot("apps")
check("（準備）アプリの窓が出ている", onScreen(calc) && onScreen(finder))
click(empty); check("壁紙のクリックでデスクトップが出る", until(5) { !onScreen(calc) && !onScreen(finder) }); pause(0.5); shot("wallpaper-click"); check("本物のアイコンは出ない", veiled(), hidden())
click(empty); check("もう一度のクリックで全部戻る", until(5) { onScreen(calc) && onScreen(finder) }); pause(0.7); shot("wallpaper-again")
func front() -> String { pause(0.02); return NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
check("一番手前のアプリも戻る", until(3) { front() == calc }, front())
// 押してから戻るまでの間合いを変えて、くり返す
var lost: [Int] = []
for n in 1...10 { click(empty); _ = until(5) { !onScreen(calc) }; pause([0.1, 0.4, 0.8, 1.5][n % 4]); click(empty); _ = until(5) { onScreen(calc) }; if !until(3, { front() == calc }) { lost.append(n) }; pause([0.9, 1.2][n % 2]) }
check("くり返しても、使っていたアプリに戻る", lost.isEmpty, "\(lost)")
// 録画中の「スクリーンショット」のような、画面全体を覆う透明な窓があっても動くか
if part == "2" {
    NSApplication.shared.setActivationPolicy(.accessory)
    let cover = NSPanel(contentRect: NSRect(origin: .zero, size: screen.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    cover.level = .init(24); cover.isOpaque = false; cover.backgroundColor = .clear; cover.ignoresMouseEvents = true; cover.isReleasedWhenClosed = false; cover.orderFrontRegardless(); RunLoop.main.run(until: .now + 0.5)
    print("覆い", shown().contains { $0.layer == 24 && $0.frame.width >= screen.width && $0.frame.height >= screen.height })
    click(empty); check("透明な覆いがあっても隠れる", until(5) { !onScreen(calc) && !onScreen(finder) }); pause(0.5); click(empty); check("透明な覆いがあっても戻る", until(5) { onScreen(calc) && onScreen(finder) }); pause(0.5)
    cover.orderOut(nil); RunLoop.main.run(until: .now + 0.3)
}
click(empty); pause(2.2); sh("open -a Calculator"); pause(1.5); check("ほかのアプリを開くと、全部戻る", onScreen(calc) && onScreen(finder)); click(empty); check("その後のクリックでも隠れる", until(5) { !onScreen(calc) && !onScreen(finder) }); pause(0.5); click(empty); pause(1.5)
drag(empty, CGPoint(x: empty.x + 200, y: empty.y + 60)); check("囲んで選ぶ動きでは隠れない", onScreen(calc))
right(empty); pause(0.5); shot("wallpaper-menu"); print("メニューの窓", windows().map { "\($0[kCGWindowLayer as String]!) \(rect($0))" })
check("余白の右クリックでメニューが出る", menuIsOpen() && find("新規フォルダ") != nil && find("整頓順序") != nil && find("壁紙を変更…") != nil)
click(CGPoint(x: empty.x - 200, y: empty.y)); pause(1); check("メニューを閉じるクリックでは隠れない", !menuIsOpen() && onScreen(calc))
func deskChoose(_ title: String, at p: CGPoint) -> Bool { right(p); guard let q = find(title) else { shot("missing"); key(53); return false }; click(q); pause(1.5); return true }
if part == "2" {
    let first = at(6, 4, open: false); _ = onScreen(calc) ? (click(empty), pause(1.5)) : ((), ())
    if deskChoose("新規フォルダ", at: first) {
        shot("new-folder"); for k: CGKeyCode in [5, 0, 46, 14] { key(k) }; key(36); pause(2.5); shot("new-folder-named")
        check("新規フォルダ", FileManager.default.fileExists(atPath: root + "/Desktop/game"), sh("ls \(root)/Desktop | grep -v sample")); check("右クリックした所に置く", place("game").suffix(2) == [6, 4], "\(place("game"))")
    } else { check("新規フォルダの項目", false) }
    let p = at(9, 5, open: false) // 作ったフォルダを避ける
    let source = "/tmp/paste-me.txt"; sh("echo hello > \(source)"); NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([URL(filePath: source) as NSURL])
    if deskChoose("項目をペースト", at: p) { pause(1); check("ペースト", FileManager.default.fileExists(atPath: root + "/Desktop/paste-me.txt")) } else { check("ペーストの項目", false) }
    // ファイルのほかに、コピーした文字・画像・リンクも、Finder と同じように1つのファイルになる
    let tiny = NSBitmapImageRep(data: NSImage(size: NSSize(width: 20, height: 20), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    for (kind, ext, want) in [(NSPasteboard.PasteboardType.string, "txt", Data("見本の文字".utf8)), (.png, "png", tiny), (.URL, "webloc", Data("https://example.com/".utf8))] {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setData(want, forType: kind)
        let chose = deskChoose("項目をペースト", at: p); pause(1)
        let made = sh("ls \(root)/Desktop").split(separator: "\n").map(String.init).filter { $0.hasPrefix("ペースト") }
        let got = made.first.flatMap { try? Data(contentsOf: URL(filePath: "\(root)/Desktop/\($0)")) }
        let fits = ext == "webloc" ? got.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: String] } == ["URL": "https://example.com/"] : got == want
        check("\(ext) をペースト", chose && made.count == 1 && made[0].hasSuffix(".\(ext)") && fits && item(made[0])?.0 == board()["current"] as? Int, "\(chose) \(made) \(made.map(place))")
        for name in made { try? FileManager.default.removeItem(atPath: "\(root)/Desktop/\(name)") }; pause(1.5)
    }
    NSPasteboard.general.clearContents(); right(p); check("空の時は、ペーストを出さない", menuIsOpen() && find("項目をペースト") == nil); shot("blank-menu-empty"); key(53); pause(0.5)
    NSPasteboard.general.declareTypes([.string, .init("org.nspasteboard.ConcealedType")], owner: nil); NSPasteboard.general.setString("secret", forType: .string); right(p); check("隠す印の付いた文字は、ペーストを出さない", menuIsOpen() && find("項目をペースト") == nil); key(53); pause(0.5); NSPasteboard.general.clearContents()
    right(p); if let q = find("整頓順序") { mouse(.mouseMoved, q); pause(0.3); click(q); pause(0.8); shot("arrange-menu"); if let n = find("名前") { click(n); pause(1.5) } else { check("名前で整頓の項目", false); key(53); key(53) } }
    let cur = board()["current"] as? Int ?? 0; let sorted = items(cur).sorted { a, b in let x = a["cell"] as! [String: Int], y = b["cell"] as! [String: Int]; return (x["column"]!, x["row"]!) < (y["column"]!, y["row"]!) }.map { $0["name"] as! String }
    check("名前で整頓", sorted.count > 2 && sorted == sorted.sorted { $0.localizedStandardCompare($1) == .orderedAscending } && place(sorted[0]).suffix(2) == [0, 0], "\(sorted)"); shot("arranged")
    right(at(0, 0, open: false)); shot("icon-menu-marks"); key(53); pause(0.5)
    let was = shown().filter { $0.name == "Finder" && $0.layer == 0 }.count
    if deskChoose("情報を見る", at: p) { pause(1.5); shot("info"); check("情報を見る", shown().filter { $0.name == "Finder" && $0.layer == 0 }.count > was); sh("osascript -e 'tell application \"Finder\" to close information windows'") } else { check("情報の項目", false) }
    if deskChoose("壁紙を変更…", at: p) { pause(4); shot("wallpaper-settings"); check("壁紙を変更", shown().contains { $0.layer == 0 && $0.name.contains("Settings") }); sh("pkill 'System Settings'"); pause(1) } else { check("壁紙の項目", false) }
    NSRunningApplication.runningApplications(withBundleIdentifier: finder).first?.unhide(); sh("open -a Calculator"); pause(2)
}
typealias Box = (Double, Double, Double, Double)
var many: [Box] = []; for i in 0..<9 { let d = Double(i); many.append((60 + d * 130, 70 + d * 45, 430 + d * 60, 300 + d * 45)) }
let few: [Box] = [(300, 300, 420, 300)], mixed: [Box] = [(60, 80, 1500, 850), (900, 500, 420, 300), (200, 200, 700, 260), (1200, 90, 460, 800)]
let tight: [(String, [Box])] = [("1枚だけ小さい", few), ("大小まちまち", mixed), ("たくさん", many)]
for (n, (name, frames)) in tight.enumerated() where part == "2" {
    sh("osascript -e 'tell application \"Finder\" to close windows'")
    for f in frames { sh("osascript -e 'tell application \"Finder\"' -e 'set w to make new Finder window' -e 'set bounds of w to {\(Int(f.0)), \(Int(f.1)), \(Int(f.0 + f.2)), \(Int(f.1 + f.3))}' -e 'end tell'") }
    sh("open -a Calculator"); pause(1.5); let before = order(); print("窓の並び", name, before)
    guard mission() else { print("飛ばした", name, "この Mac ではミッションコントロールが開かない"); shot("mission-none"); break }
    shot("mission-\(n)"); let list = appWindows().map(\.frame)
    // 一番上の帯より下で、どの窓からも離れた所を全部集め、端・すき間・真ん中寄りの3か所を選ぶ
    var spots: [CGPoint] = []; for y in stride(from: 150.0, to: Double(screen.height) - 110, by: 20) { for x in stride(from: 12.0, to: Double(screen.width) - 12, by: 20) { let q = CGPoint(x: x, y: y); if !list.contains(where: { $0.insetBy(dx: -14, dy: -30).contains(q) }) { spots.append(q) } } }
    let middle = CGPoint(x: screen.midX, y: screen.midY), sorted = spots.sorted { hypot($0.x - middle.x, $0.y - middle.y) < hypot($1.x - middle.x, $1.y - middle.y) }
    for (k, spot) in [sorted.first, sorted.last, sorted.isEmpty ? nil : sorted[sorted.count / 2]].enumerated() {
        guard let spot else { continue }
        if k > 0, !mission() { check("もう一度開ける", false); break }
        click(spot); pause(1.8); check("余白\(k + 1)で元の画面に戻る：\(name)", !inMission() && order() == before, "\(spot) \(order())")
        if k == 0 { shot("mission-\(n)-desk") }
    }
    // 余白をじかにクリックした時は、全部隠れて、もう一度で同じ重なりに戻る
    var covers: [CGRect] = appWindows().map(\.frame); for w in shown() where w.name == "DesktopPager" && w.layer >= 0 && w.frame.width < 600 { covers.append(w.frame) }
    var bare: CGPoint?
    for y in stride(from: 120.0, to: Double(screen.height) - 130, by: 60) { for x in stride(from: 20.0, to: Double(screen.width) - 900, by: 60) where bare == nil { let q = CGPoint(x: x, y: y); if !covers.contains(where: { $0.insetBy(dx: -12, dy: -12).contains(q) }) { bare = q } } }
    if let bare { click(bare); pause(1.8); check("壁紙で全部隠れる：\(name)", appWindows().isEmpty, "\(bare) \(order())"); click(bare); pause(1.8); check("重なりの順のまま戻る：\(name)", order() == before, "\(order())") } else { print("壁紙が見えない並び", name) }
    if mission(), let w = appWindows().map(\.frame).last { click(CGPoint(x: w.midX, y: w.midY)); pause(1.8); check("並んだ窓を押した時は隠れない：\(name)", !inMission() && appWindows().count == before.count, "\(order())") }
    if mission() { mouse(.mouseMoved, CGPoint(x: 400, y: 300)); click(CGPoint(x: 300, y: 50)); pause(1.2); let still = inMission(); if still { key(53); pause(1.2) }; check("上の帯を押した時は隠れない：\(name)", appWindows().count == before.count, "開いたまま=\(still)") }
}
sh("osascript -e 'tell application \"Finder\" to close windows'")
sh("pkill Calculator"); click(CGPoint(x: trayRect().minX + 14, y: 15)); click(CGPoint(x: trayRect().maxX - 14, y: 15)); print(state())
// 囲んでまとめて選ぶ。右の余白から左下へ、2列2段を囲む
func press(_ a: CGPoint, _ path: [CGPoint], _ name: String? = nil) {
    mouse(.mouseMoved, a); mouse(.leftMouseDown, a); var p = a
    for q in path { for i in 1...16 { let t = Double(i) / 16; mouse(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)) }; p = q }
    if let name { shot(name) }; mouse(.leftMouseUp, p); pause(1)
}
func inCell(_ c: Int, _ r: Int) -> String { named(board()["current"] as? Int ?? 0, c, r) }
func lasso() { press(CGPoint(x: desk.maxX - 20, y: desk.minY + top + 8), [at(1, 1, open: false)], "lasso") }
if part == "1" {
    // まとめて囲めるように、名前の順に並べておく
    _ = deskChoose("新規フォルダ", at: at(6, 4, open: false)); key(36); pause(1); right(at(9, 5, open: false)); if let q = find("整頓順序") { mouse(.mouseMoved, q); pause(0.3); click(q); pause(0.8); if let n = find("名前") { click(n); pause(1.5) } }
    let four = [inCell(0, 0), inCell(0, 1), inCell(1, 0), inCell(1, 1)]; print("囲む物", four)
    lasso(); right(at(1, 1, open: false)); shot("lasso-menu"); check("4つまとめて選べる", find("選択項目（4項目）から新規フォルダ") != nil && find("圧縮") != nil); key(53)
    press(at(1, 1, open: false), [at(10, 3, open: false)], "lasso-drag")
    check("まとめて動かすと並びの形が残る", four.map { Array(place($0).suffix(2)) } == [[9, 2], [9, 3], [10, 2], [10, 3]], "\(four.map(place))"); shot("lasso-moved")
    // 選んだままなので、もう一度つかんで上の一覧へ
    let n = CGFloat(pages().count), chip = CGPoint(x: screen.width / 2 + (2 - (n - 1) / 2) * 188, y: top - 6 + 25)
    press(at(10, 3, open: false), [CGPoint(x: chip.x, y: 400), chip], "lasso-strip"); check("まとめて別のページへ", four.allSatisfy { item($0)?.0 == 2 }, "\(four.map(place)) \(state())")
    key(51, .maskCommand); pause(1.5); check("移した後の削除キーで、見えないファイルを消さない", four.allSatisfy { FileManager.default.fileExists(atPath: root + "/Desktop/" + $0) })
    // ⌘を押しながら1つずつ
    for (c, r) in [(2, 0), (3, 1)] { let q = at(c, r, open: false); for t: CGEventType in [.leftMouseDown, .leftMouseUp] { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: q, mouseButton: .left); e?.flags = .maskCommand; e?.setIntegerValueField(.mouseEventClickState, value: 1); e?.post(tap: .cghidEventTap); pause(0.1) } }
    right(at(3, 1, open: false)); check("⌘クリックで足せる", find("選択項目（2項目）から新規フォルダ") != nil); key(53)
    sh("open -a Calculator"); pause(2); click(empty); check("ほかのアプリを使っていた時は、選択が残っていても1回で隠れる", until(4) { !onScreen(calc) }); click(empty); pause(1); right(empty); shot("blank-menu-calc"); check("電卓を使っている時も余白の右クリック", menuIsOpen() && find("新規フォルダ") != nil); key(53); pause(0.5)
}
// 指で広げる・F11 と同じ「デスクトップを表示」
func covered() -> Bool { veiled() || shown().contains { $0.name == "WindowManager" && $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) } }
func ours() -> Double { windows().first { $0[kCGWindowLayer as String] as? Int != 18 && rect($0).width >= screen.width && rect($0).height >= screen.height }?[kCGWindowAlpha as String] as? Double ?? 0 }
if part == "1" {
    sh("open /Applications"); pause(1.5); sh("open -a Calculator"); pause(1.5)
    for turn in 1...4 {
        spread(); pause(1.5); let gone = !onScreen(calc) && !onScreen(finder); if turn < 3 { shot("spread-\(turn)") }
        check(turn % 2 == 1 ? "広げるとデスクトップが出て、自前のアイコンも残る" : "もう一度で全部戻る", ours() == 1 && gone == (turn % 2 == 1), "隠れている=\(gone) \(order())")
    }
    spread(); pause(2); let cur = board()["current"] as? Int ?? 0; click(CGPoint(x: trayRect().maxX - 14, y: 15)); check("広げている間もページを替えられる", board()["current"] as? Int == cur + 1 && !onScreen(calc), state()); click(CGPoint(x: trayRect().minX + 14, y: 15))
    right(empty); check("広げている間も余白の右クリック", menuIsOpen()); key(53); pause(1.5); print("Esc で閉じたか（Mac も同じ）", onScreen(calc)); if onScreen(calc) { spread(); pause(1.5) }; click(empty); pause(1.5); check("広げた後、壁紙のクリックで戻る", onScreen(calc) && onScreen(finder), "\(order())")
    // 全画面のアプリでは、何もしない
    sh("osascript -e 'tell application \"System Events\" to tell process \"Finder\" to set value of attribute \"AXFullScreen\" of window 1 to true'"); pause(4); shot("fullscreen"); let full = order(); print("全画面", full, shown().filter { $0.name == "WindowManager" }.map { "\($0.layer)" }); pause(3)
    check("全画面のアプリをじゃましない", order() == full && !full.isEmpty, "\(order())")
    sh("osascript -e 'tell application \"System Events\" to tell process \"Finder\" to set value of attribute \"AXFullScreen\" of window 1 to false'"); pause(3)
}
if part == "2" {
    sh("open -a Calculator"); pause(2); if !onScreen(calc) { click(empty); pause(1.5) }
    spread(); pause(1.5); shot("no-picture"); check("絵が分からない壁紙では、広げている間は本物に譲る", !onScreen(calc) && ours() == 0, "濃さ \(ours())")
    click(empty); pause(1.5); let back = onScreen(calc); print("壁紙のクリックで閉じたか", back); if !back { spread(); pause(1.5) }
    check("閉じると自前に戻る", onScreen(calc) && ours() == 1, "濃さ \(ours())")
}
// 最初のページは、本物のデスクトップ
if part == "1" {
    sh("osascript -e 'tell application \"Finder\" to close windows'"); sh("pkill Calculator"); pause(1)
    func realSpot(_ n: String) -> CGPoint? { let v = sh("osascript -e 'tell application \"Finder\" to get desktop position of item \"\(n)\" of desktop'").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }; return v.count == 2 ? CGPoint(x: v[0], y: v[1]) : nil }
    func finderMenu() -> Bool { shown().contains { $0.name == "Finder" && $0.layer == 101 } }
    while board()["current"] as? Int != 0 { click(CGPoint(x: trayRect().minX + 14, y: 15)) }; pause(1.5); shot("home")
    check("最初のページで本物が出る", hidden() != "1" && !covered(), hidden())
    right(empty); pause(0.5); shot("home-menu"); check("最初のページの右クリックは Finder のメニュー", finderMenu()); key(53); pause(0.5)
    press(CGPoint(x: empty.x, y: empty.y), [CGPoint(x: empty.x + 200, y: empty.y + 50)]); check("最初のページで囲んでも一覧は出ない", !windows().contains { isStrip($0) })
    let n = "sample file 60.txt"; if let p = realSpot(n) {
        print("本物の場所", n, p); let c = CGFloat(pages().count), chip = CGPoint(x: screen.width / 2 + (2 - (c - 1) / 2) * 188, y: top - 6 + 25)
        let drags = NSPasteboard(name: .drag).changeCount, there = (1...150).map { "sample file \($0).txt" }.filter { item($0)?.0 == 2 }
        press(p, [CGPoint(x: p.x - 60, y: p.y + 20), CGPoint(x: chip.x, y: 420), chip], "home-strip")
        // アイコンが重なっていると、上の物をつかむ。実際につかんだ物で見る
        let held = (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.lastPathComponent)
        check("本物のアイコンを別のページへ", NSPasteboard(name: .drag).changeCount != drags && !held.isEmpty && held.allSatisfy { item($0)?.0 == 2 && !there.contains($0) }, "つかんだ物 \(held) \(held.map(place)) \(state())"); pause(0.6)
        check("終わったら一覧を片付ける", !windows().contains { isStrip($0) })
    } else { check("本物のアイコンの場所", false) }
    // ドラッグ中に少し長く待つと、そのページが開く。次の試しは最初のページから始める
    for _ in 0..<5 where board()["current"] as? Int != 0 { click(CGPoint(x: trayRect().minX + 14, y: 15)); pause(0.8) }
    for turn in 0..<2 { let t = Date.now; mouse(.mouseMoved, CGPoint(x: trayRect().maxX - 14, y: 15)); mouse(.leftMouseDown, CGPoint(x: trayRect().maxX - 14, y: 15)); var on = 0.0; while Date.now.timeIntervalSince(t) < 2 { if on == 0, covered() { on = Date.now.timeIntervalSince(t) }; pause(0.01) }; mouse(.leftMouseUp, CGPoint(x: trayRect().maxX - 14, y: 15)); print("本物が隠れるまで", on); check("2ページ目へ替えると本物が隠れる", on > 0 && board()["current"] as? Int == 1, state()); if turn == 0 { click(CGPoint(x: trayRect().minX + 14, y: 15)); pause(1) } }
    let m = inCell(2, 1), c = CGFloat(pages().count), chip = CGPoint(x: screen.width / 2 - (c - 1) / 2 * 188, y: top - 6 + 25)
    carry(at(2, 1, open: false), chip, wait: 1.2, "to-home", then: CGPoint(x: 500, y: 700)); pause(1); shot("to-home-after"); check("最初のページへ戻す", item(m)?.0 == 0 && board()["current"] as? Int == 0 && files0(m), "\(m) \(place(m))")
    click(CGPoint(x: trayRect().maxX - 14, y: 15)); sh("open -a Calculator"); pause(1.5)
}
func files0(_ n: String) -> Bool { FileManager.default.fileExists(atPath: root + "/Desktop/" + n) }
sh("pkill Calculator"); sh("osascript -e 'tell application \"Finder\" to close windows'")
// アイコンの右クリックメニュー
let now = board()["current"] as? Int ?? 0, target = named(now, 0, 2), spot = at(0, 2, open: false); sh("osascript -e 'tell application \"Finder\" to close windows'")
func choose(_ title: String) -> Bool { right(spot); guard let p = find(title) else { shot("missing"); key(53); return false }; click(p); pause(1.5); return true }
func exists(_ n: String) -> Bool { FileManager.default.fileExists(atPath: "\(root)/Desktop/\(n)") }
func files() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: root + "/Desktop")) ?? []) }
var was = files()
if part == "2" {
print("対象", target); right(spot); shot("icon-menu-full"); key(53)
was = files(); if choose("複製") { check("複製", files().subtracting(was).count == 1, "\(files().subtracting(was))") } else { check("複製の項目", false) }
was = files(); if choose("エイリアスを作成") { check("エイリアス", files().subtracting(was).count == 1, "\(files().subtracting(was))") } else { check("エイリアスの項目", false) }
was = files(); if choose("“\(target)”を圧縮") { check("圧縮", exists(target + ".zip"), "\(files().subtracting(was))") } else { check("圧縮の項目", false) }
if choose("コピー") { check("コピー", (NSPasteboard.general.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.lastPathComponent == target) } else { check("コピーの項目", false) }
if choose("クイックルック") { shot("quicklook"); key(53) } else { check("クイックルックの項目", false) }
let spotCell = place(target)
if choose("名称変更") { shot("rename"); for k: CGKeyCode in [5, 0, 46, 14] { key(k); print("  入力欄", (ax(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute).flatMap { ax($0 as! AXUIElement, kAXValueAttribute) } as? String) ?? "なし") }; key(36); pause(1.5); if exists(target) { sh("sample \(app.processIdentifier) 1 -file \(out)/stuck.txt"); for w in windows() { print("  窓", w[kCGWindowLayer as String]!, rect(w)) } }; check("名前を変更", !exists(target) && files().contains { $0.lowercased() == "game.txt" }, "\(files().filter { $0.lowercased().contains("game") })"); check("変更しても同じ場所", files().first { $0.lowercased() == "game.txt" }.map { place($0) == spotCell } ?? false) } else { check("名前を変更の項目", false) }
let renamed = files().first { $0.lowercased() == "game.txt" } ?? target
if choose("ゴミ箱に入れる") { check("ゴミ箱", !exists(renamed) && FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.Trash/" + renamed)) } else { check("ゴミ箱の項目", false) }
}
// 隠している最中に終了したら、アプリも本物のアイコンも戻る
sh("open -a Calculator"); pause(3); click(CGPoint(x: 20, y: screen.height * 0.5)); let hid = until(5) { !onScreen(calc) }; pause(0.3); NSRunningApplication(processIdentifier: app.processIdentifier)?.terminate(); pause(3)
check("終了すると、隠したアプリと設定が戻る", hid && onScreen(calc) && hidden() != "1" && sh("defaults read com.apple.WindowManager EnableStandardClickToShowDesktop 2>/dev/null") == "", "\(hid) \(hidden())")
let app2 = Process(); app2.executableURL = app.executableURL; app2.environment = app.environment; app2.arguments = app.arguments; try! app2.run(); pause(6)
kill(app2.processIdentifier, SIGKILL); pause(6); shot("killed"); check("急に落ちても本物に戻る", hidden() != "1", hidden())
checkLog(); print("だめだった数", failed); exit(failed == 0 ? 0 : 1)
