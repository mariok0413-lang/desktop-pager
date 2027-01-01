// 覆いと本物のアイコンの間に、壁紙と同じ絵を敷けるかの試し
import AppKit
func sh(_ s: String) { let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", s]; try! p.run(); p.waitUntilExit() }
typealias Dock = @convention(c) (CFString, Int32) -> Int32
let dock = unsafeBitCast(dlsym(dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY), "CoreDockSendNotification"), to: Dock.self)
func toggle() { _ = dock("com.apple.showdesktop.awake" as CFString, 0) }
let icon = Int(CGWindowLevelForKey(.desktopIconWindow)), out = CommandLine.arguments[1]
func deep() -> [(Int, String)] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]).filter { ($0[kCGWindowLayer as String] as! Int) <= icon + 1 || ($0[kCGWindowLayer as String] as! Int) == 18 }.map { ($0[kCGWindowNumber as String] as! Int, "\($0[kCGWindowOwnerName as String] ?? ""):\($0[kCGWindowLayer as String]!)") } }
func say(_ n: String) { print(n, deep().map { "\($0.0)=\($0.1)" }); fflush(stdout) }
func wait(_ s: Double) { RunLoop.main.run(until: .now + s) }
func click(_ p: CGPoint) { for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); wait(0.06) } }
final class Top: NSView { override func mouseDown(with e: NSEvent) { say("  押した 枠=\(deep().contains { $0.1 == "WindowManager:18" })") }; override func mouseUp(with e: NSEvent) { say("  放した 枠=\(deep().contains { $0.1 == "WindowManager:18" })") }; override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }
let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.finishLaunching()
let screen = NSScreen.main!
print("壁紙", NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? "なし", NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
func make(_ level: Int, _ view: NSView) -> NSWindow { let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false); w.level = .init(level); w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.isReleasedWhenClosed = false; w.contentView = view; return w }
say("はじめ")
let sheet = NSView(); sheet.wantsLayer = true; sheet.layer!.contents = NSImage(contentsOf: NSWorkspace.shared.desktopImageURL(for: screen)!)!.cgImage(forProposedRect: nil, context: nil, hints: nil); sheet.layer!.contentsGravity = .resizeAspectFill
// どこにあるか分かるように、左上にだけ赤い印を付ける
let mark = NSView(frame: NSRect(x: 40, y: screen.frame.height - 140, width: 60, height: 60)); mark.wantsLayer = true; mark.layer!.backgroundColor = NSColor.red.cgColor; sheet.addSubview(mark)
let under = make(icon, sheet); under.ignoresMouseEvents = true
if let cover = deep().first(where: { $0.1 == "WindowManager:\(icon)" }) { under.order(.below, relativeTo: cover.0) } else { print("覆いなし") }
let top = Top(); top.wantsLayer = true; top.layer!.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
let desk = make(icon + 1, top); desk.orderFrontRegardless(); wait(1); say("敷いた後"); sh("screencapture -x \(out)/u1.png")
sh("open -a Calculator"); wait(3)
for n in 1...2 { toggle(); wait(0.35); sh("screencapture -x \(out)/u2-\(n).png"); wait(1.2); say("出した\(n)"); sh("screencapture -x \(out)/u3-\(n).png"); toggle(); wait(1.5); say("閉じた\(n)") }
sh("screencapture -x \(out)/u4.png")
let spot = CGPoint(x: 300, y: screen.frame.height * 0.8)
toggle(); wait(1.5); say("出して、自分の窓をクリック"); click(spot); wait(1.5); say("クリック後"); click(spot); wait(1.5); say("2回目のクリック後")
sh("open -a Calculator"); wait(2); click(spot); wait(0.1); toggle(); wait(1.5); say("クリックしてから出す"); click(spot); wait(0.1); let isOut = deep().contains { $0.1 == "WindowManager:18" }; print("まだ出ている", isOut); if isOut { toggle() }; wait(1.5); say("クリックで閉じる"); sh("screencapture -x \(out)/u5.png")
