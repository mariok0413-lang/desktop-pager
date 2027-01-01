import SwiftUI

@main
struct DesktopPagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: PagerModel?
    private var edge: SidePanel?
    private var desktop: DesktopWindow?
    private var icon: MenuBarIcon?
    private let real = RealIcons()
    private var showing: ShowDesktop?
    private var finderDrag: FinderDrag?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        _ = Self.isQuiet // 起動の知らせは、この間しか読めない
        ActionLog.start()
        let model = Self.makeModel(), edge = SidePanel(model: model)
        self.model = model
        self.edge = edge
        desktop = DesktopWindow(model: model, edge: edge)
        icon = MenuBarIcon(model: model, edge: edge)
        Task {
            await model.start()
            // 自分で開いた時はパネルも出す。ログインした時や更新の確かめでは出さない
            if model.access == .denied || !Self.isQuiet { edge.open() }
            edge.updater.checkIfDue()
            edge.reviews.refresh()
        }
        followIcons()
        showing = ShowDesktop(isShowing: { [weak self] in self?.model?.isShowing == true }, isActive: { [weak self] in self?.model?.isShowing == true && self?.real.clickShowsDesktop == true })
        showing?.onMenu = { [weak self] in self?.desktop?.openMenu(at: $0) }
        desktop?.desk.onPress = { [weak self] in self?.showing?.press() }
        desktop?.desk.onClick = { [weak self] in self?.showing?.click() }
        finderDrag = FinderDrag(model: model)
        showing?.onReveal = { [weak self] in
            self?.desktop?.yields = $0
            self?.real.lendsClick = $0
        }
        // 右クリックの「サービス」に、ファイルを渡せるようにする
        NSApp.registerServicesMenuSendTypes([.fileURL, .init("NSFilenamesPboardType")], returnTypes: [])
        #if DEBUG
        // 確認用。クリックの代わりに、外から同じ動きを起こす
        DistributedNotificationCenter.default().addObserver(forName: .init("DesktopPager.toggle"), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.showing?.press(); self?.showing?.toggle() } }
        #endif
        // Mac の設定で本物を表示に戻されると二重に見えるので、時々見直す
        let check = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.model?.isShowing == true { DeskPaper.shared.refresh(); self?.hideIcons() } }
        }
        check.tolerance = 2
        RunLoop.main.add(check, forMode: .common)
    }

    /// 壁紙の下敷きがあれば本物は見えないので、Mac の設定は変えない。
    /// 変えると、macOS 27.3 では次に「デスクトップを表示」をするまで反映されず、最初のページに戻ってもアイコンが出ないことがある
    private func hideIcons() { if DeskPaper.shared.source == .none { real.hide() } else { real.restore() } }

    /// 自前のアイコンを出している間だけ、本物を隠す
    private func followIcons() {
        let shows = withObservationTracking { _ = DeskPaper.shared.source; return model?.isShowing ?? false } onChange: { [weak self] in
            Task { @MainActor in self?.followIcons() }
        }
        DeskPaper.shared.show(shows)
        if shows { hideIcons() } else { showing?.handBack(isPaging: model?.isPaging == true); real.restore() }
    }

    /// ログイン項目から始まった時や、--quiet を付けて開いた時
    private static let isQuiet: Bool = {
        if CommandLine.arguments.contains("--quiet") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }()

    private static func makeModel() -> PagerModel {
        #if DEBUG
        // 開発中は、作り物のフォルダで試せる
        if let path = ProcessInfo.processInfo.environment["DESKTOPPAGER_FOLDER"] {
            let url = URL(filePath: path)
            return PagerModel(folder: DesktopFolder(url: url, includesDisks: false), store: BoardStore(file: url.deletingLastPathComponent().appending(path: "pages.json")))
        }
        #endif
        return PagerModel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { edge?.open(); return false }
    func applicationWillTerminate(_ notification: Notification) { showing?.finish(); real.restore(); ActionLog.write("終了"); ActionLog.flush() }
}

/// メニューバーの「‹ ページ名 ›」。左右の矢印でページを替え、名前を押すとパネルと矢印を出し入れする。右クリックでメニューを出す。
/// ページ分けがオフの間は、アイコンだけにする。
@MainActor
final class MenuBarIcon: NSObject {
    private static let arrow: CGFloat = 24
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: PagerModel
    private let edge: SidePanel

    init(model: PagerModel, edge: SidePanel) {
        self.model = model
        self.edge = edge
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageOnly
        item.button?.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "前のページ") { [model] in model.step(-1); return true },
            NSAccessibilityCustomAction(name: "次のページ") { [model] in model.step(1); return true },
        ])
        update()
    }

    private func update() {
        let (name, image) = withObservationTracking {
            let board = model.board
            return model.isPaging ? (board.page.name, Self.selector(board.page.name, among: board.pages.map(\.name))) : (nil, Self.mark)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        item.button?.image = image
        item.button?.toolTip = name.map { "DesktopPager：\($0)" } ?? "DesktopPager"
        item.button?.setAccessibilityLabel(item.button?.toolTip)
    }

    /// 1枚の画面と、左右の矢印
    private static let mark: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let page = NSBezierPath(roundedRect: NSRect(x: 6, y: 3, width: 8, height: 12), xRadius: 1.8, yRadius: 1.8)
            page.lineWidth = 1.5
            page.stroke()
            chevron(x: 3.6, by: -1.9, height: 2.3, line: 1.5)
            chevron(x: 16.4, by: 1.9, height: 2.3, line: 1.5)
            return true
        }
        image.isTemplate = true
        return image
    }()

    private static func chevron(x: CGFloat, by d: CGFloat, height: CGFloat, line: CGFloat) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: 9 - height)); path.line(to: NSPoint(x: x + d, y: 9)); path.line(to: NSPoint(x: x, y: 9 + height))
        path.lineWidth = line; path.lineCapStyle = .round; path.lineJoinStyle = .round
        path.stroke()
    }

    /// メニューバーは場所が限られるので、長い名前は途中までにする。
    /// 続けて押しても矢印が動かないように、幅は一番長い名前に合わせる。ページが1つだけの間は、替える先がないので矢印を薄くする。
    private static func selector(_ name: String, among names: [String]) -> NSImage {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let text = NSAttributedString(string: name, attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: NSColor.black, .paragraphStyle: style])
        let size = text.size()
        let widest = names.map { ($0 as NSString).size(withAttributes: [.font: NSFont.menuBarFont(ofSize: 0)]).width }.max() ?? size.width
        let width = min(ceil(widest) + 1, 110)
        let image = NSImage(size: NSSize(width: width + arrow * 2, height: 18), flipped: true) { r in
            NSColor.black.withAlphaComponent(names.count > 1 ? 1 : 0.3).setStroke()
            chevron(x: 14, by: -4.5, height: 4.5, line: 1.8)
            chevron(x: r.maxX - 14, by: 4.5, height: 4.5, line: 1.8)
            text.draw(with: NSRect(x: arrow, y: (18 - size.height) / 2, width: width, height: size.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func clicked() {
        guard let button = item.button else { return edge.clickedIcon() }
        // 出来事の種類や場所の伝わり方は macOS の版で違うので、実際に押されているボタンと、画面の上のマウスの位置から決める
        let event = NSApp.currentEvent, mouse = NSEvent.mouseLocation
        let frame = button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) } ?? .zero
        ActionLog.write("メニューバーを押した 種類=\(event.map { Int($0.type.rawValue) } ?? -1) 横=\(Int(mouse.x - frame.minX))/\(Int(frame.width))")
        let isRight = [.rightMouseDown, .rightMouseUp].contains(event?.type) || NSEvent.pressedMouseButtons & 2 != 0
        if isRight || NSEvent.modifierFlags.contains(.control) { return showMenu() }
        let side = (frame.width - (button.image?.size.width ?? 0)) / 2 + Self.arrow
        if model.isPaging, frame.minX...frame.maxX ~= mouse.x {
            if mouse.x < frame.minX + side { return model.step(-1) }
            if mouse.x > frame.maxX - side { return model.step(1) }
        }
        edge.clickedIcon()
    }

    private var menuWait: Timer?

    private func openMenu() {
        let menu = NSMenu()
        for (n, page) in model.board.pages.enumerated() {
            let row = ActionItem(title: page.name) { [model] in model.go(to: n) }
            row.image = PageColor.dot(page.color)
            row.state = model.board.isOn && n == model.board.current ? .on : .off
            menu.addItem(row)
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem(title: model.board.isOn ? "ページ分けをオフ" : "ページ分けをオン") { [model] in model.setOn(!model.board.isOn) })
        menu.addItem(ActionItem(title: "終了") { NSApp.terminate(nil) })
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func showMenu() {
        // 押した出来事の処理が終わってから開く。途中で開くと、ボタンがマウスを放すのを待ち続け、次のクリックを1回飲み込んでしまう
        let limit = Date.now.addingTimeInterval(0.3)
        menuWait?.invalidate()
        let wait = Timer(timeInterval: 0.015, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons == 0 || Date.now > limit else { return }
                self.menuWait?.invalidate()
                self.openMenu()
            }
        }
        RunLoop.main.add(wait, forMode: .common)
        menuWait = wait
    }
}
