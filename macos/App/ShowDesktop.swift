import AppKit

/// 壁紙のクリックでデスクトップを出し、もう一度クリックすると全部戻す。
/// 壁紙と同じ絵の下敷き（DeskPaper）がある時は、Mac の「デスクトップを表示」をそのまま使う。
/// 下敷きがない時に Mac の機能を使うと、隠してある本物のアイコンまで出てしまうので、クリックの分だけ代わりに行う。
@MainActor
final class ShowDesktop {
    /// Mac の機能そのもの（キーやホットコーナーなど）でデスクトップが出ている間。本物のアイコンが見えているので、自前の方を引っ込める
    var onReveal: (Bool) -> Void = { _ in }
    /// 壁紙の上で右クリックした。本物のアイコンを隠している間は、Mac がメニューも出さなくなるため
    var onMenu: (NSPoint) -> Void = { _ in }
    private let isShowing: () -> Bool
    private let isActive: () -> Bool
    private var monitors: [Any] = []
    private var timer: Timer?
    private var pressed: NSPoint?
    /// 隠したアプリ。手前にあった順
    private var hidden: [NSRunningApplication] = []
    /// アプリを隠して、デスクトップを出している間
    private var isOut = false { didSet { border.set(isOut) } }
    private let border = DesktopFrame()
    /// 隠し終わった時に残っていたウィンドウ。この後に増えた物だけを「新しく開いた」と数える
    private var settled: Set<CGWindowID>?
    private var opened = 0
    private var outSince = Date.distantPast
    private var hiding: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var cover: CGWindowID?
    private var sawCover = false
    private var isRevealed = false
    private var bareSince: Date?
    /// 押した時に、Mac の機能でデスクトップが出ていたか
    private var wasOut = false
    /// 壁紙を押す前に使っていたアプリ
    private var before: NSRunningApplication?
    /// 最後に前に出ていた、ほかのアプリ。押したとたんに自分が前に出て、押した時にはもう分からないことがある
    private var recent: (app: NSRunningApplication, time: Date)?
    /// 壁紙のクリックから、Mac の機能でデスクトップを出してある間
    private var isLent = false
    private var pace = ClickPace()
    /// Mac に頼んだばかりで、まだ画面に表れていないかもしれない結果
    private var asked: (isOut: Bool, time: Date)?
    private var turns = 0

    init(isShowing: @escaping () -> Bool, isActive: @escaping () -> Bool) {
        self.isShowing = isShowing
        self.isActive = isActive
        // ほかのアプリや壁紙へのクリックだけが届く。自分のアイコンやパネルのクリックは入らない
        for (mask, work) in [(NSEvent.EventTypeMask.leftMouseDown, { [weak self] in self?.down($0) }), (.leftMouseUp, { [weak self] in self?.up($0) }), (.rightMouseDown, { [weak self] in self?.right($0) })] as [(NSEvent.EventTypeMask, (NSEvent) -> Void)] {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in MainActor.assumeIsolated { work(event) } }) { monitors.append(m) }
        }
        follow()
        let check = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.remember(); self?.watch() } }
        check.tolerance = 0.02
        RunLoop.main.add(check, forMode: .common)
        timer = check
    }

    private struct Window { var id: CGWindowID, pid: pid_t, owner: String, layer: Int, frame: CGRect }

    /// 手前から順に並んだ、見えているウィンドウ。名前や中身は読まない
    private static func windows() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t, let layer = w[kCGWindowLayer as String] as? Int,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return Window(id: id, pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "", layer: layer, frame: frame)
        }
    }

    private static func isMission(_ windows: [Window]) -> Bool {
        windows.contains { $0.owner == "WindowManager" && $0.layer == 19 || $0.owner == "Dock" && $0.layer == 18 }
    }

    // MARK: クリック

    private func down(_ event: NSEvent) {
        pressed = nil
        let keys = event.modifierFlags.intersection([.control, .command, .option, .shift])
        if keys == .control { return right(event) }
        guard isActive(), keys.isEmpty, isOnWallpaper() else { return }
        pressed = NSEvent.mouseLocation
        press()
    }

    private func right(_ event: NSEvent) {
        guard isShowing(), isOnWallpaper() else { return }
        let mouse = NSEvent.mouseLocation
        // この出来事の処理が終わってから開く
        DispatchQueue.main.async { [weak self] in self?.onMenu(mouse) }
    }

    /// マウスの下に、壁紙しかないか。ミッションコントロールの間は Mac に任せる
    private func isOnWallpaper() -> Bool {
        let mouse = NSEvent.mouseLocation
        guard !isRevealed, let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }), let main = NSScreen.screens.first else { return false }
        let point = CGPoint(x: mouse.x, y: main.frame.maxY - mouse.y), own = border.ids, windows = Self.windows().filter { !own.contains($0.id) }
        // メニューを閉じるためのクリックでは動かない
        guard !Self.isMission(windows), !windows.contains(where: { $0.layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) }) else { return false }
        let isCovered = windows.contains { w in
            guard w.layer >= 0, w.frame.contains(point) else { return false }
            guard w.frame.width >= screen.frame.width, w.frame.height >= screen.frame.height else { return true }
            // 画面全体を覆う、見えない部品は数えない。画面を収録している間の「スクリーンショット」なども、そのようなウィンドウを出している
            return w.layer == 0 ? !["Dock", "WindowManager", "Window Server"].contains(w.owner) : NSRunningApplication(processIdentifier: w.pid)?.activationPolicy == .regular
        }
        return !isCovered && screen.visibleFrame.contains(mouse) && !Self.isOnDock(mouse, screen, windows)
    }

    /// 自動で隠れるドックが出ている時は、その帯を避ける
    private static func isOnDock(_ p: NSPoint, _ screen: NSScreen, _ windows: [Window]) -> Bool {
        guard windows.contains(where: { $0.owner == "Dock" && $0.layer == Int(CGWindowLevelForKey(.dockWindow)) }) else { return false }
        let dock = UserDefaults(suiteName: "com.apple.dock"), depth = CGFloat(dock?.object(forKey: "tilesize") as? Double ?? 64) + 30, f = screen.frame
        guard dock?.bool(forKey: "autohide") == true else { return false }
        switch dock?.string(forKey: "orientation") {
        case "left": return p.x < f.minX + depth
        case "right": return p.x > f.maxX - depth
        default: return p.y < f.minY + depth
        }
    }

    private func up(_ event: NSEvent) {
        guard let start = pressed else { return }
        pressed = nil
        let mouse = NSEvent.mouseLocation
        guard hypot(mouse.x - start.x, mouse.y - start.y) < 4, pace.acts(event.timestamp) else { return } // 囲んで選ぶ動きと、続けて押した2回目
        toggle()
    }

    /// 自前の画面の、何もない所が押された。押しただけで Mac が先に閉じることがあるので、その前の様子を覚える
    func press() {
        wasOut = soon ?? Self.isSystemOut(Self.windows())
        guard !wasOut else { return }
        remember()
        before = recent.flatMap { Date.now.timeIntervalSince($0.time) < 0.5 ? $0.app : nil }
    }

    /// 素早く続けて押した時は、画面の様子より、頼んだ結果の方が正しい
    private var soon: Bool? { asked.flatMap { Date.now.timeIntervalSince($0.time) < 0.45 ? $0.isOut : nil } }

    private func remember() {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { recent = (front, .now) }
    }

    /// Mac の「デスクトップを表示」の間だけ出る枠（macOS 27）。全画面のアプリやミッションコントロールの時は出ない
    static func isSystemOut() -> Bool { isSystemOut(windows()) }

    private static func isSystemOut(_ windows: [Window]) -> Bool { windows.contains { $0.owner == "WindowManager" && $0.layer == 18 } && !isMission(windows) }

    /// 自前の画面の、何もない所がクリックされた
    func click() { if isActive() { toggle() } }

    /// 最初のページ（本物のデスクトップ）へ替わった。デスクトップを出している途中なら、続きは Mac の機能に任せる
    func handBack(isPaging: Bool) {
        guard isOut else { return }
        showAll(raises: false)
        if isPaging { Task { try? await Task.sleep(for: .milliseconds(450)); System.showDesktop() } }
    }

    func toggle() {
        if isOut { return showAll() }
        let isNow = soon ?? Self.isSystemOut(Self.windows())
        turns += 1
        if DeskPaper.shared.isLaid && !System.isBroken || wasOut || isNow {
            ActionLog.write("デスクトップを表示：Mac の機能で切り替え 押した時=\(wasOut) 今=\(isNow)")
            // 出ている時に押して、もう閉じていれば、何もしない
            if wasOut == isNow {
                System.showDesktop()
                asked = (!wasOut, .now)
                if !wasOut { confirm() }
            }
            isLent = !wasOut
            if wasOut { giveBack() }
            return wasOut = false
        }
        ActionLog.write("デスクトップを表示：アプリを隠して出す")
        hideAll()
    }

    /// Mac の機能で出なかった時に、何も起きないままにしない。この後は、アプリを隠す方法に替える
    private func confirm() {
        let before = Self.seen()
        let turn = turns
        guard !before.isEmpty else { return } // ウインドウがないと、出たかどうかを見分けられない
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard turn == turns, !isOut, isLent, !Self.isSystemOut(Self.windows()), Self.seen() == before else { return }
            ActionLog.write("デスクトップを表示：Mac の機能で出なかったので、アプリを隠して出す")
            System.isBroken = true
            isLent = false
            hideAll()
        }
    }

    /// 画面に見えているウインドウ。「デスクトップを表示」で端によけられた物は数えない
    private static func seen() -> Set<CGWindowID> {
        let main = NSScreen.screens.first?.frame.maxY ?? 0, screens = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: main - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        return Set(windows().filter { w in w.layer == 0 && w.pid != ProcessInfo.processInfo.processIdentifier && screens.contains { let r = $0.intersection(w.frame); return r.width > 100 && r.height > 100 } }.map(\.id))
    }

    /// アプリを終える時は、壁紙のクリックで出してあったデスクトップも閉じる
    func finish() {
        showAll()
        if isLent, Self.isSystemOut(Self.windows()) { System.showDesktop(waits: true) }
    }

    /// デスクトップを閉じた後に、前に使っていたアプリでそのままキー操作ができるようにする
    private func giveBack() {
        guard let app = before, !app.isTerminated else { return }
        before = nil
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            // Mac が閉じ終わるまでの時間は、その時の忙しさで変わる。一度で移らないこともあるので、移るまで確かめる
            for _ in 0..<20 {
                guard NSApp.isActive, !isLent, !isOut, !app.isTerminated else { return }
                if !Self.isSystemOut(Self.windows()) {
                    NSApp.yieldActivation(to: app)
                    app.activate()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            ActionLog.write("デスクトップを表示：前のアプリに戻せなかった")
        }
    }

    /// デスクトップを出している間に、ほかのアプリへ切り替えた。Mac は、前に出ていたのが普通のアプリでないと、これを見落として出したままにする。
    /// Mac が自分で閉じるのを待ってから、残っている時だけ閉じる
    private func closeIfLeft(_ app: NSRunningApplication) {
        guard isLent, app != .current, app.bundleIdentifier != Self.finder, app.activationPolicy == .regular else { return }
        isLent = false
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard Self.isSystemOut(Self.windows()), NSWorkspace.shared.frontmostApplication == app else { return }
            ActionLog.write("デスクトップを表示：ほかのアプリへ切り替えたので閉じる")
            System.showDesktop()
        }
    }

    private static let finder = "com.apple.finder"

    /// ウィンドウが見えているアプリ。手前にある順
    private static func apps() -> [NSRunningApplication] {
        var seen = Set<pid_t>()
        let front = windows().filter { $0.layer == 0 && $0.frame.width > 40 && $0.frame.height > 40 }.map(\.pid).filter { seen.insert($0).inserted }
        return front.compactMap(NSRunningApplication.init(processIdentifier:)).filter { $0.activationPolicy == .regular && !$0.isHidden && $0 != .current }
    }

    private func hideAll() {
        let apps = Self.apps()
        (settled, opened) = (nil, 0)
        // ウィンドウが1つもない時も、Mac と同じように枠だけは出す
        guard !apps.isEmpty else { return (isOut, outSince) = (true, .distantPast) }
        hidden = (apps + hidden.filter { old in !apps.contains(old) }).filter { !$0.isTerminated }
        (isOut, outSince) = (true, .now)
        // Mac は、普通のアプリを1つも残さずに隠すことを断り、別のアプリを前に出してしまう。
        // デスクトップを出している間だけ自分が「普通のアプリ」になって前に出て、それを待ってから隠す
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        hiding?.cancel()
        hiding = Task { [weak self] in
            for turn in 0..<24 {
                guard let self, self.isOut, !Task.isCancelled else { return }
                let rest = Self.apps().filter(self.hidden.contains)
                // 「普通のアプリ」になったことが Mac に伝わる前に隠そうとすると、断られて別のアプリが前に出る。少し待ち、前に出ているのを確かめてから隠す
                if NSWorkspace.shared.frontmostApplication != .current { NSApp.activate(ignoringOtherApps: true) }
                if turn > 2, NSWorkspace.shared.frontmostApplication == .current || turn > 12 { rest.forEach { $0.hide() } }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// raises は、一番手前だったアプリを前に出すか。ほかの操作スペースへ移った後に前へ出すと、元のスペースに引き戻される
    func showAll(raises: Bool = true) {
        guard isOut else { return }
        let apps = hidden
        ActionLog.write("デスクトップを表示：隠したアプリを戻す \(apps.count)個")
        hiding?.cancel()
        (hidden, isOut) = ([], false)
        // 奥の物から戻して、重なりの順を保つ
        apps.reversed().forEach { $0.unhide() }
        if raises, let first = apps.first { NSApp.yieldActivation(to: first); first.activate() }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !self.isOut { NSApp.setActivationPolicy(.accessory) }
        }
    }

    /// ほかのアプリを開いた時や、操作スペースを替えた時は、Mac の機能と同じように全部戻す
    private func follow() {
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    if let app { self?.closeIfLeft(app) }
                    guard let self, self.isOut, let app, app != .current, app.bundleIdentifier != Self.finder, app.activationPolicy == .regular else { return }
                    // 隠している途中に、Mac が順番に前へ出した分は数えない
                    if Date.now.timeIntervalSince(self.outSince) > 1.5 { self.showAll(raises: false) }
                }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showAll(raises: false) }
            },
        ]
    }

    /// デスクトップを出している間に新しいウィンドウが開いたら、Mac の機能と同じように終わる。ミッションコントロールの間は枠を引っ込める
    private func follow(_ windows: [Window]) {
        guard !Self.isMission(windows), !Self.isSystemOut(windows) else { return border.set(false) }
        border.set(true)
        guard Date.now.timeIntervalSince(outSince) > 1.5, NSEvent.pressedMouseButtons == 0 else { return opened = 0 }
        let shown = Set(windows.filter { w in
            w.layer == 0 && w.frame.width > 40 && w.frame.height > 40 && NSRunningApplication(processIdentifier: w.pid).map { $0.activationPolicy == .regular && $0 != .current } == true
        }.map(\.id))
        guard let settled else { return settled = shown }
        // クリックの途中で一瞬だけ出る物と区別するため、しばらく続いてから
        opened = shown.isSubset(of: settled) ? 0 : opened + 1
        if opened > 5 { showAll(raises: false) }
    }

    // MARK: Mac の機能で出た時

    /// 下敷きがない時に、キーやトラックパッド、ホットコーナーで「デスクトップを表示」にすると、隠してある本物のアイコンが出てくる。
    /// Mac の動きは止めずに、二重に見えないよう自前の方を引っ込める。
    /// 普段は、Mac が本物のアイコンの手前に覆いを置いている。それがある間は、何も調べなくてよい
    private func watch() {
        let windows = isOut ? Self.windows() : []
        if isOut {
            follow(windows)
            if Self.isSystemOut(windows) { overlapped() }
        }
        guard isShowing(), !DeskPaper.shared.isReady else { (cover, sawCover, bareSince) = (nil, false, nil); return set(false) }
        if let cover, let w = (CGWindowListCreateDescriptionFromArray([NSNumber(value: cover)] as CFArray) as? [[String: Any]])?.first, w[kCGWindowIsOnscreen as String] as? Bool == true { bareSince = nil; return set(false) }
        let all = isOut ? windows : Self.windows()
        cover = all.first { $0.owner == "WindowManager" && $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) }?.id
        if cover != nil { (sawCover, bareSince) = (true, nil); return set(false) }
        if Self.isSystemOut(all) { bareSince = nil; return set(true) }
        // 動きの途中でも覆いは消えるので、しばらく続いた時だけ譲る
        let isBare = sawCover && !Self.isMission(all) && all.contains { $0.owner == "Finder" && $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) }
        if !isBare { bareSince = nil } else if bareSince == nil { bareSince = .now }
        set(bareSince.map { Date.now.timeIntervalSince($0) > 1 } ?? false)
    }

    /// 自前で出している間に、指を広げるなどで Mac の機能も始まった。もう一度で閉じる時と同じなので、両方とも終わらせる
    private func overlapped() {
        showAll(raises: false)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if Self.isSystemOut(Self.windows()) { System.showDesktop() }
        }
    }

    private func set(_ on: Bool) {
        guard on != isRevealed else { return }
        isRevealed = on
        ActionLog.write("デスクトップを表示：元のアイコンに譲る=\(on)")
        onReveal(on)
    }
}

/// Mac の「デスクトップを表示」を出す・閉じる。公開されていない機能は使わず、Mac に入っている Mission Control.app を開いて頼む
@MainActor
private enum System {
    /// 頼んでも出なかった。次からはアプリを隠す方法を使う
    static var isBroken = false
    private static let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher")

    /// waits は、アプリを終える時のように、頼み終わるまで待つか
    static func showDesktop(waits: Bool = false) {
        guard let app else { return isBroken = true }
        #if DEBUG
        if ProcessInfo.processInfo.environment["DESKTOPPAGER_BROKEN_SHOW"] != nil { return } // 確認用。Mac の機能が効かない時
        #endif
        let setup = NSWorkspace.OpenConfiguration()
        setup.arguments = ["1"] // 1 は「デスクトップを表示」
        setup.activates = false
        setup.addsToRecentItems = false
        // 前に開いた分がまだ終わっていないと、指定が届かない
        setup.createsNewApplicationInstance = true
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: app, configuration: setup) { @Sendable _, _ in done.signal() }
        if waits { _ = done.wait(timeout: .now() + 1) }
    }
}
