import AppKit

/// 壁紙のクリックでアプリを隠してデスクトップを出し、もう一度クリックすると全部戻す。
/// Mac の同じ機能は、隠してある本物のアイコンまで出してしまうので、使っている間だけ代わりに行う。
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
    private var isOut = false
    private var outSince = Date.distantPast
    private var hiding: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var cover: CGWindowID?
    private var sawCover = false
    private var isRevealed = false

    init(isShowing: @escaping () -> Bool, isActive: @escaping () -> Bool) {
        self.isShowing = isShowing
        self.isActive = isActive
        // ほかのアプリや壁紙へのクリックだけが届く。自分のアイコンやパネルのクリックは入らない
        for (mask, work) in [(NSEvent.EventTypeMask.leftMouseDown, { [weak self] in self?.down($0) }), (.leftMouseUp, { [weak self] in self?.up($0) }), (.rightMouseDown, { [weak self] in self?.right($0) })] as [(NSEvent.EventTypeMask, (NSEvent) -> Void)] {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in MainActor.assumeIsolated { work(event) } }) { monitors.append(m) }
        }
        follow()
        let check = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watch() } }
        check.tolerance = 0.05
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
        guard isActive(), event.clickCount == 1, keys.isEmpty, isOnWallpaper() else { return }
        pressed = NSEvent.mouseLocation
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
        let point = CGPoint(x: mouse.x, y: main.frame.maxY - mouse.y), windows = Self.windows()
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
        guard hypot(mouse.x - start.x, mouse.y - start.y) < 4 else { return } // 囲んで選ぶ動き
        toggle()
    }

    func toggle() {
        // 壁紙をクリックすると Finder が前に出て、隠した Finder のウィンドウだけ先に戻ることがある。それは「まだ出ている物」に数えない
        let others = Self.apps().filter { $0.bundleIdentifier != Self.finder || !hidden.contains($0) }
        if isOut, others.isEmpty { showAll() } else { hideAll() }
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
        guard !apps.isEmpty else { return }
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
                if NSApp.isActive || turn > 6 { rest.forEach { $0.hide() } } else { NSApp.activate(ignoringOtherApps: true) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// raises は、一番手前だったアプリを前に出すか。ほかの操作スペースへ移った後に前へ出すと、元のスペースに引き戻される
    func showAll(raises: Bool = true) {
        guard isOut else { return }
        let apps = hidden
        hiding?.cancel()
        (hidden, isOut) = ([], false)
        // 奥の物から戻して、重なりの順を保つ
        apps.reversed().forEach { $0.unhide() }
        if raises { apps.first?.activate() }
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

    // MARK: Mac の機能で出た時

    /// 本物のアイコンを隠している間は、Mac がその手前に1枚の覆いを置く。それが消えたら、本物が出ている
    private func watch() {
        guard isShowing() else { (cover, sawCover) = (nil, false); return set(false) }
        if let cover, let w = (CGWindowListCreateDescriptionFromArray([NSNumber(value: cover)] as CFArray) as? [[String: Any]])?.first, w[kCGWindowIsOnscreen as String] as? Bool == true { return set(false) }
        let windows = Self.windows()
        cover = windows.first { $0.owner == "WindowManager" && $0.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) }?.id
        if cover != nil { sawCover = true }
        // ミッションコントロールの間も覆いは消えるが、本物は出ない
        set(cover == nil && sawCover && !Self.isMission(windows))
    }

    private func set(_ on: Bool) {
        guard on != isRevealed else { return }
        isRevealed = on
        onReveal(on)
    }
}
