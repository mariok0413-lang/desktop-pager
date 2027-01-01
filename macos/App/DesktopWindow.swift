import AppKit
import Observation
import SwiftUI

/// 壁紙のすぐ上に置く、アイコンの画面。何もない所のクリックは、後ろの本物のデスクトップへそのまま届く。
@MainActor
final class DesktopWindow {
    private let model: PagerModel
    private let edge: SidePanel
    private let window: NSWindow
    private var isMenuOpen = false
    private var menuWait: Timer?
    let desk: DeskView

    init(model: PagerModel, edge: SidePanel) {
        self.model = model
        self.edge = edge
        desk = DeskView(model: model) { edge.toggle() }
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = desk
        window.title = "DesktopPager"
        place()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        update()
    }

    /// 本物のアイコンが出ている間、二重に見えないように引っ込める
    var yields = false {
        didSet {
            window.ignoresMouseEvents = yields
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; window.animator().alphaValue = yields ? 0 : 1 }
        }
    }

    /// 壁紙の右クリックメニュー。mouse は画面全体での場所
    func openMenu(at mouse: NSPoint) {
        guard model.isShowing, !yields, !isMenuOpen else { return }
        isMenuOpen = true
        let before = NSWorkspace.shared.frontmostApplication
        // ほかのアプリが前にあると、メニューがすぐに閉じてしまう。Finder と同じように、先に自分が前に出る
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        let limit = Date.now.addingTimeInterval(0.3)
        // Task の中でメニューや確認の画面を開くと、閉じるまでほかの Task が全部止まるので、タイマーから開く
        let wait = Timer(timeInterval: 0.015, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard NSApp.isActive || Date.now > limit else { return }
                self?.menuWait?.invalidate()
                self?.popMenu(at: mouse, before: before)
            }
        }
        RunLoop.main.add(wait, forMode: .common)
        menuWait = wait
    }

    private func popMenu(at mouse: NSPoint, before: NSRunningApplication?) {
        defer { isMenuOpen = false }
        let point = desk.convert(window.convertPoint(fromScreen: mouse), from: nil)
        let isChosen = desk.deskMenu(at: point).popUp(positioning: nil, at: point, in: desk)
        // 何も選ばずに閉じた時は、使っていたアプリに戻す
        if !isChosen, NSApp.activationPolicy() != .regular { before?.activate() }
    }

    /// メニューバーのある画面に合わせる
    func place() {
        guard let screen = NSScreen.screens.first else { return }
        window.setFrame(screen.frame, display: true)
        desk.fit(screen: screen.frame, visible: screen.visibleFrame)
    }

    private func update() {
        withObservationTracking {
            desk.show(panelOpen: edge.isOpen)
            desk.showsBar = model.showsBar
            desk.theme = Contrast.shared.theme
            if model.isShowing { window.orderFrontRegardless() } else { window.orderOut(nil) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }
}

/// マウスを受け取れる、ほとんど見えない色。完全に透明だと、クリックが後ろへ抜けてしまう。
private let catching = NSColor.black.withAlphaComponent(0.01).cgColor

@MainActor
final class DeskView: NSView, NSDraggingSource {
    static let side: CGFloat = 52
    static let barHeight: CGFloat = 38

    private let model: PagerModel
    private var pageViews: [UUID: PageView] = [:]
    private var shownID: UUID?
    private var shownIndex = 0
    private var bar: FirstClickHost<SwitchBar>!
    /// ドラッグで決めたバーの真ん中。画面の大きさに対する割合で覚える。決めていない間は、下の真ん中に置く
    private var barPlace: CGPoint? = {
        guard let v = UserDefaults.standard.array(forKey: "barPlace") as? [Double], v.count == 2 else { return nil }
        return CGPoint(x: v[0], y: v[1])
    }()
    private var barGrab: CGSize?
    var showsBar = false { didSet { bar.isHidden = !showsBar } }
    /// テーマは切り替えバーにだけ効かせる。アイコンは Finder と同じ見た目のまま
    var theme = AppTheme.system { didSet { bar.appearance = theme.appearance } }
    private var top: CGFloat = 0
    private var bottom: CGFloat = 0
    private var shift: CGFloat = 0
    /// 横に置いたドックの分
    private var left: CGFloat = 0
    private var right: CGFloat = 0
    var selected: String? { didSet { pageViews.values.forEach { $0.select(selected) } } }

    init(model: PagerModel, openPanel: @escaping () -> Void) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        bar = FirstClickHost(rootView: SwitchBar(model: model, open: openPanel, drag: { [weak self] in self?.dragBar(ended: $0) }, reset: { [weak self] in self?.resetBar() }))
        addSubview(bar)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// メニューバー、ドック、両端の矢印、下のページ名を避けた範囲に並べる
    func fit(screen: CGRect, visible: CGRect) {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        top = screen.maxY - visible.maxY + 6
        bottom = DockSpace.bottom(screen: screen, visible: visible, isAtBottom: dock?.string(forKey: "orientation") ?? "bottom" == "bottom",
                                  hides: dock?.bool(forKey: "autohide") ?? false, tile: dock?.object(forKey: "tilesize") as? CGFloat ?? 48) + 14
        left = visible.minX - screen.minX
        right = screen.maxX - visible.maxX
        setFrameSize(screen.size)
        model.area = CGSize(width: visible.width - Self.side * 2, height: screen.height - top - bottom - Self.barHeight - 12)
        needsLayout = true
    }

    private var origin: CGPoint { CGPoint(x: left + Self.side - shift, y: top) }

    override func layout() {
        super.layout()
        if barGrab == nil { bar.frame = barFrame }
        for view in pageViews.values where view.superview != nil { view.frame.size = bounds.size }
    }

    private var barFrame: CGRect {
        let size = CGSize(width: bar.fittingSize.width, height: Self.barHeight)
        let place = barPlace ?? .zero
        let center = barPlace == nil ? CGPoint(x: (left + bounds.width - right - shift) / 2, y: bounds.height - bottom - size.height / 2)
            : CGPoint(x: place.x * bounds.width, y: place.y * bounds.height)
        return DockSpace.barFrame(center: center, size: size, in: CGRect(x: left, y: top, width: bounds.width - left - right - shift, height: bounds.height - top - bottom + 8))
    }

    /// バーは自分も動くので、画面の上のマウスの位置から計算する
    private func dragBar(ended: Bool) {
        guard let window else { return }
        let mouse = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let grab = barGrab ?? CGSize(width: mouse.x - bar.frame.midX, height: mouse.y - bar.frame.midY)
        barGrab = ended ? nil : grab
        barPlace = CGPoint(x: (mouse.x - grab.width) / max(bounds.width, 1), y: (mouse.y - grab.height) / max(bounds.height, 1))
        bar.frame = barFrame
        guard ended else { return }
        // 画面の外まで引っ張った時は、止まった場所を覚える
        barPlace = CGPoint(x: bar.frame.midX / bounds.width, y: bar.frame.midY / bounds.height)
        UserDefaults.standard.set([barPlace!.x, barPlace!.y].map(Double.init), forKey: "barPlace")
    }

    private func resetBar() {
        barPlace = nil
        UserDefaults.standard.removeObject(forKey: "barPlace")
        needsLayout = true
    }

    func show(panelOpen: Bool) {
        let board = model.board, page = board.page
        let slides = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && window?.isVisible == true
        for (id, view) in pageViews where !board.pages.contains(where: { $0.id == id }) { view.removeFromSuperview(); pageViews[id] = nil }

        let newShift = panelOpen ? SidePanel.width + 8 : 0
        if newShift != shift {
            shift = newShift
            if slides {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.4
                    bar.animator().frame = barFrame
                }
            } else {
                needsLayout = true
            }
        }

        let view = pageViews[page.id] ?? PageView(desk: self)
        pageViews[page.id] = view
        view.fill(page, model: model, origin: origin, animated: slides && shownID == page.id)
        view.select(selected)
        guard shownID != page.id else { needsLayout = true; return }
        let old = shownID.flatMap { pageViews[$0] }
        // 最後のページから最初へ回る時も、押した向きに動いて見えるように
        let count = board.pages.count, step = board.current - shownIndex
        let forward = count > 2 && abs(step) == count - 1 ? step < 0 : step > 0
        shownID = page.id
        shownIndex = board.current
        view.frame = bounds
        addSubview(view, positioned: .below, relativeTo: bar)
        guard slides, let old else { old?.removeFromSuperview(); view.alphaValue = 1; needsLayout = true; return }
        let far = bounds.width * 0.45 * (forward ? 1 : -1)
        view.setFrameOrigin(CGPoint(x: far, y: 0))
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.25, 1)
            view.animator().setFrameOrigin(.zero)
            view.animator().alphaValue = 1
            old.animator().setFrameOrigin(CGPoint(x: -far, y: 0))
            old.animator().alphaValue = 0
        } completionHandler: { [weak self, weak old] in
            MainActor.assumeIsolated {
                guard let self, let old, let id = self.shownID, self.pageViews[id] !== old else { return }
                old.removeFromSuperview()
            }
        }
        needsLayout = true
    }

    // MARK: ドラッグ

    /// アイコンを持っている間は、何もない所でも受け取れるようにする
    func drag(_ icon: IconView, with event: NSEvent) {
        guard let entry = model.entries[icon.name] else { return }
        let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
        item.setDraggingFrame(icon.pictureFrame, contents: icon.picture.image)
        model.dragging = icon.name
        layer?.backgroundColor = catching
        icon.beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : [.copy, .link, .generic, .move, .delete]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        layer?.backgroundColor = nil
        model.dragging = nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { model.dragging == nil ? [] : .move }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { model.dragging == nil ? [] : .move }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let name = model.dragging else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        model.put(name, at: model.grid(for: model.board.page).cell(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y)))
        return true
    }

    // MARK: クリック

    func open(_ name: String) { model.open(name) }

    func deskMenu(at p: CGPoint) -> NSMenu {
        let cell = model.grid(for: model.board.page).cell(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y))
        return DeskMenu.make(folder: model.folder.url, sort: { [model] in model.arrange(by: $0) }, placed: { [model] in model.placeNew($0, at: cell) })
    }

    func menu(for name: String) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, to menu: NSMenu, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
            let item = ActionItem(title: title, run: run)
            menu.addItem(item)
            return item
        }
        if let url = model.url(name) { IconMenu.fill(menu, url: url, isDisk: name.hasPrefix("/")) { [model] in model.reveal(name) } }
        let others = model.board.pages.filter { $0.id != model.board.page.id }
        if !others.isEmpty {
            menu.addItem(.separator())
            let move = menu.addItem(withTitle: "ページに移動", action: nil, keyEquivalent: "")
            let list = NSMenu()
            for page in others {
                add(page.name, to: list) { [model] in model.move(name, to: page.id) }.image = PageColor.dot(page.color)
            }
            move.submenu = list
        }
        return menu
    }
}

final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void
    init(title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(pressed), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func pressed() { let run = run; MainActor.assumeIsolated { run() } }
}

/// 1ページ分のアイコン
final class PageView: NSView {
    private unowned let desk: DeskView
    private var icons: [String: IconView] = [:]

    init(desk: DeskView) {
        self.desk = desk
        super.init(frame: desk.bounds)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func fill(_ page: Page, model: PagerModel, origin: CGPoint, animated: Bool) {
        let items = model.items(of: page), grid = model.grid(for: page), places = grid.places(of: items)
        let names = Set(items.map(\.name))
        for (name, icon) in icons where !names.contains(name) { icon.removeFromSuperview(); icons[name] = nil }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.35 : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.25, 1)
            for item in items {
                guard let entry = model.entries[item.name], let cell = places[item.name] else { continue }
                let frame = grid.frame(cell).offsetBy(dx: origin.x, dy: origin.y)
                let icon = icons[item.name]
                if let icon {
                    if animated { icon.animator().frame = frame } else { icon.frame = frame }
                    icon.set(label: entry.label, image: model.pictures[item.name], scale: grid.scale)
                } else {
                    let made = IconView(name: item.name, desk: desk)
                    made.frame = frame
                    made.set(label: entry.label, image: model.pictures[item.name], scale: grid.scale)
                    icons[item.name] = made
                    addSubview(made)
                }
            }
        }
    }

    func select(_ name: String?) { for (n, icon) in icons { icon.isSelected = n == name } }
}

final class IconView: NSView {
    let name: String
    let picture = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private unowned let desk: DeskView
    private var scale: CGFloat = 1
    private var start: NSPoint?

    init(name: String, desk: DeskView) {
        self.name = name
        self.desk = desk
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = catching
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.unregisterDraggedTypes()
        label.alignment = .center
        label.textColor = .white
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        label.isSelectable = false
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.75)
        shadow.shadowBlurRadius = 2.5
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        label.shadow = shadow
        addSubview(picture)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // 中の絵や文字ではなく、いつもこのアイコン全体で受け取る
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    var isSelected = false {
        didSet { paint() }
    }
    private var isHovered = false { didSet { paint() } }

    private func paint() {
        layer?.backgroundColor = isSelected ? NSColor.white.withAlphaComponent(0.24).cgColor : isHovered ? NSColor.white.withAlphaComponent(0.12).cgColor : catching
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    var pictureFrame: CGRect { picture.frame }

    func set(label text: String, image: NSImage?, scale: CGFloat) {
        if label.stringValue != text { label.stringValue = text; toolTip = text; setAccessibilityLabel(text) }
        if picture.image !== image { picture.image = image }
        self.scale = scale
        label.font = .systemFont(ofSize: max(12 * scale, 9), weight: .medium)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = 64 * scale
        picture.frame = CGRect(x: (bounds.width - side) / 2, y: 6 * scale, width: side, height: side)
        label.frame = CGRect(x: 2, y: side + 9 * scale, width: bounds.width - 4, height: bounds.height - side - 9 * scale)
    }

    override func mouseDown(with event: NSEvent) {
        desk.selected = name
        start = event.locationInWindow
        if event.modifierFlags.contains(.control) { showMenu(event) } else if event.clickCount == 2 { start = nil; desk.open(name) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = start, hypot(event.locationInWindow.x - from.x, event.locationInWindow.y - from.y) > 4 else { return }
        start = nil
        desk.drag(self, with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        desk.selected = name
        showMenu(event)
    }

    private func showMenu(_ event: NSEvent) {
        start = nil
        NSMenu.popUpContextMenu(desk.menu(for: name), with: event, for: self)
    }

    override func accessibilityPerformPress() -> Bool { desk.open(name); return true }
}

/// ほかのアプリを使っている時でも、1回目のクリックで動く
final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
