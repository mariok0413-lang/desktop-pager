import AppKit
import Observation
import SwiftUI

/// 壁紙のすぐ上に置く、アイコンの画面。最初のページでは切り替えバーだけを出し、ほかのクリックは後ろの本物のデスクトップへそのまま届く。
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
        window = KeyWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 2) // 下敷き（DeskPaper）の1段上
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
            // window.ignoresMouseEvents は使わない。一度でも指定すると、false に戻した後は透明な所のクリックまで全部受け取り、
            // 最初のページで本物のデスクトップを押せなくなる。中身ごと隠せば、クリックは後ろへ抜ける
            desk.isHidden = yields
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
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: window.convertPoint(fromScreen: mouse), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        // 写真を受け取れる相手を Mac が見つけられるよう、先にキー操作を受け取る
        desk.takeKeys()
        let isChosen = desk.pop(desk.deskMenu(at: point), with: event)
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
        // 本物のアイコンと重なって見えないよう、出す時は下敷きを先に、しまう時は後にする
        let shows = model.isShowing
        if shows { DeskPaper.shared.flip(true) }
        defer { if !shows { DeskPaper.shared.flip(false) } }
        withObservationTracking {
            desk.show(panelOpen: edge.isOpen)
            desk.showsBar = model.showsBar
            desk.theme = Contrast.shared.theme
            if model.isPaging { window.orderFrontRegardless() } else { window.orderOut(nil) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }
}

/// 素早く続けて押した時の数え方。Mac の壁紙のクリックと同じで、最後に効いたクリックから約0.58秒の間は無視する（macOS 27 で36回測った結果）
@MainActor
struct ClickPace {
    /// 広がる動きの間は、2回目が自前の画面ではなく Mac の側に届く。どちらに届いても、続けて数える
    static var shared = ClickPace()
    private var last: TimeInterval?
    mutating func acts(_ time: TimeInterval) -> Bool {
        if let last, time - last < 0.58 { return false }
        last = time
        return true
    }
}

/// アイコンを出している間だけ、キー操作を受け取れる窓
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { contentView?.acceptsFirstResponder == true }
}

/// マウスを受け取れる、ほとんど見えない色。完全に透明だと、クリックが後ろへ抜けてしまう。
private let catching = NSColor.black.withAlphaComponent(0.01).cgColor

@MainActor
final class DeskView: NSView, NSDraggingSource, NSSpringLoadingDestination {
    static let side: CGFloat = 52
    static let barHeight: CGFloat = 38

    let model: PagerModel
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
    var selected: Set<String> = [] { didSet { pageViews.values.forEach { $0.select(selected) } } }
    /// 何もない所をクリックした
    var onClick: () -> Void = {}
    /// 余白を押した
    var onPress: () -> Void = {}
    private var press: (at: CGPoint, kept: Set<String>, moved: Bool)?
    private let box = NSView()
    /// 自分が前に出た時刻
    private var activeSince = Date.distantPast
    /// 矢印キーで動く時の、今の場所
    var anchor: String?
    /// 名前を打って選ぶ時の、続けて打った文字
    var typed: (text: String, time: TimeInterval) = ("", 0)
    /// 名前を変更しているアイコン
    weak var editing: IconView?
    /// iPhone から読み込んだ物を入れる所
    var importTo: URL?
    /// 写真を受け取れるかどうかを、Mac に聞かれたか（動作ログ用）
    var wasAsked = false
    private weak var target: IconView? { didSet { if target !== oldValue { oldValue?.isTarget = false; target?.isTarget = true } } }

    init(model: PagerModel, openPanel: @escaping () -> Void) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        bar = FirstClickHost(rootView: SwitchBar(model: model, open: openPanel, drag: { [weak self] in self?.dragBar(ended: $0) }, reset: { [weak self] in self?.resetBar() }))
        addSubview(bar)
        registerForDraggedTypes([.fileURL])
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.activeSince = .now } }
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
        // 最初のページは本物のデスクトップなので、ここには何も並べない
        let isReal = board.current == 0
        view.fill(isReal ? Page(name: "", color: 0) : page, model: model, origin: origin, animated: slides && shownID == page.id)
        layer?.backgroundColor = isReal ? nil : catching
        // 別のページへ移した物が選ばれたまま残ると、見えないファイルまで削除してしまう
        let here = isReal || shownID != page.id ? [] : selected.intersection(page.items.map(\.name))
        if selected != here { selected = here }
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

    func drag(_ icon: IconView, with event: NSEvent) {
        let names = [icon.name] + selected.filter { $0 != icon.name }.sorted()
        let items = names.compactMap { name -> NSDraggingItem? in
            guard let url = model.url(name), let view = shownID.flatMap({ pageViews[$0] })?.icon(name) else { return nil }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(icon.convert(view.pictureFrame, from: view), contents: view.picture.image)
            return item
        }
        guard !items.isEmpty else { return }
        model.dragging = names
        icon.beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .link, .generic] : [.copy, .link, .generic, .move, .delete]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let names = model.dragging
        model.dragging = []
        // ゴミ箱に落とした。ゴミ箱の側で片付けないことがあるので、残っていれば入れる
        if operation == .delete {
            let urls = names.compactMap(model.url)
            Task { try? await Task.sleep(for: .milliseconds(600)); let left = urls.filter { (try? $0.checkResourceIsReachable()) == true }; if !left.isEmpty { FileWork.trash(left) } }
        }
        // 最初のページを開いて、本物のデスクトップに落とした時は、最初のページへ戻す
        if model.isPaging, !model.isShowing, !operation.isEmpty { model.move(names, to: model.board.pages[0].id) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { target = nil }
    override func draggingEnded(_ sender: any NSDraggingInfo) { target = nil }

    /// 落とすと中に入る物（フォルダ、ディスク、アプリ）が、マウスの下にあるか
    private func receiver(_ sender: any NSDraggingInfo) -> IconView? {
        let p = convert(sender.draggingLocation, from: nil)
        guard let view = shownID.flatMap({ pageViews[$0] }), let icon = view.icon(at: p), let url = model.url(icon.name).map(Self.original), url.hasDirectoryPath, !model.dragging.contains(icon.name), !model.names(in: sender.draggingPasteboard).contains(icon.name) else { return nil }
        return url.pathExtension == "app" || !NSWorkspace.shared.isFilePackage(atPath: url.path(percentEncoded: false)) ? icon : nil
    }

    /// エイリアスなら、元のフォルダやアプリ
    private static func original(_ url: URL) -> URL {
        guard (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true else { return url }
        return (try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])) ?? url
    }

    private func isSameDisk(_ a: URL, _ b: URL) -> Bool {
        func id(_ u: URL) -> (any NSObjectProtocol)? { (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier }
        return id(a)?.isEqual(id(b)) == true
    }

    /// ほかのアプリから来た物は、Finder と同じように、同じディスクなら移動、違うディスクならコピーにする
    private func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard model.isShowing else { return [] }
        // Option を押している間は「コピー」だけ、⌘ なら「移動」を表す generic だけ、両方なら「エイリアス」だけが残る
        let mask = sender.draggingSourceOperationMask
        target = receiver(sender)
        if let url = target.flatMap({ model.url($0.name) }).map(Self.original), let first = Self.files(sender).first {
            if url.pathExtension == "app" { return mask.contains(.generic) ? .generic : mask.contains(.link) ? .link : .copy }
            return mask.contains(.move) && isSameDisk(first, url) ? .move : mask.contains(.copy) ? .copy : mask.contains(.link) ? .link : mask.contains(.generic) ? .generic : []
        }
        if !model.dragging.isEmpty || !model.names(in: sender.draggingPasteboard).isEmpty { return mask.contains(.move) ? .move : mask.contains(.copy) ? .copy : mask.contains(.link) ? .link : .generic }
        if sender.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self]) { return .copy }
        guard let first = Self.files(sender).first else { return [] }
        return isSameDisk(first, model.folder.url) && mask.contains(.move) ? .move : mask.contains(.copy) ? .copy : mask.contains(.link) ? .link : mask.contains(.generic) ? .generic : []
    }

    /// フォルダの上で少し待つと、そのフォルダが開く
    func springLoadingEntered(_ draggingInfo: any NSDraggingInfo) -> NSSpringLoadingOptions { springs(draggingInfo) }
    func springLoadingUpdated(_ draggingInfo: any NSDraggingInfo) -> NSSpringLoadingOptions { springs(draggingInfo) }
    private func springs(_ info: any NSDraggingInfo) -> NSSpringLoadingOptions { receiver(info).flatMap { model.url($0.name) }.map(Self.original)?.pathExtension == "app" || receiver(info) == nil ? .disabled : .enabled }
    func springLoadingHighlightChanged(_ draggingInfo: any NSDraggingInfo) {}
    func springLoadingActivated(_ activated: Bool, draggingInfo: any NSDraggingInfo) {
        if activated, let url = receiver(draggingInfo).flatMap({ model.url($0.name) }).map(Self.original) { NSWorkspace.shared.open(url) }
    }

    private static func files(_ sender: any NSDraggingInfo) -> [URL] { sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let way = operation(sender), p = convert(sender.draggingLocation, from: nil)
        guard !way.isEmpty else { return false }
        let files = Self.files(sender)
        if let url = target.flatMap({ model.url($0.name) }).map(Self.original), !files.isEmpty {
            target = nil
            if url.pathExtension == "app" { NSWorkspace.shared.open(files, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration()) } else { FileWork.bring(files, into: url, moves: way == .move || way == .generic) }
            return true
        }
        let cell = model.grid(for: model.board.page).cell(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y)), here = model.names(in: sender.draggingPasteboard)
        if !model.dragging.isEmpty || !here.isEmpty {
            let names = model.dragging.isEmpty ? here : model.dragging
            if way == .copy { FileWork.bring(files, into: model.folder.url, moves: false); return true }
            if way == .link { FileWork.aliases(files); return true }
            model.put(names, at: cell)
            selected = Set(names)
            return true
        }
        let folder = model.folder.url
        if let promised = sender.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promised.isEmpty {
            for one in promised { one.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .init()) { _, _ in } }
            return true
        }
        FileWork.bring(files, into: folder, moves: way == .move || way == .generic)
        return true
    }

    /// 名前を変えた後も、選んだままにする
    func follow(_ url: URL) { model.placeNew(url, at: nil) { [weak self] name in self?.selected = [name]; self?.anchor = name } }

    // MARK: クリック

    func open(_ name: String) { model.open(selected.contains(name) ? selected.sorted() : [name]) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 何もない所を押した。動かしたら囲んで選び、動かさなければ壁紙のクリックにする
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        // ほかのアプリを使っていた時は、前に選んだ物が残っていても、1回目のクリックから壁紙のクリックにする
        let isFresh = !NSApp.isActive || Date.now.timeIntervalSince(activeSince) < 0.25
        ActionLog.write("余白を押した 選択=\(selected.count) 前に出ている=\(NSApp.isActive) 直後=\(isFresh)")
        onPress()
        takeKeys()
        let adds = !event.modifierFlags.isDisjoint(with: [.command, .shift])
        press = (convert(event.locationInWindow, from: nil), adds ? selected : [], !selected.isEmpty && !isFresh || adds)
        if !adds { selected = [] }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = press else { return }
        let p = convert(event.locationInWindow, from: nil)
        if box.superview == nil {
            guard hypot(p.x - start.at.x, p.y - start.at.y) > 4 else { return }
            press?.moved = true
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
            box.layer?.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
            box.layer?.borderWidth = 1
            addSubview(box)
        }
        box.frame = CGRect(x: min(p.x, start.at.x), y: min(p.y, start.at.y), width: abs(p.x - start.at.x), height: abs(p.y - start.at.y))
        let inside = shownID.flatMap { pageViews[$0] }?.names(in: box.frame) ?? []
        if selected != start.kept.symmetricDifference(inside) { selected = start.kept.symmetricDifference(inside) }
    }

    override func mouseUp(with event: NSEvent) {
        box.removeFromSuperview()
        ActionLog.write("余白を放した 動かした=\(press?.moved ?? false) 回数=\(event.clickCount)")
        // 選んでいた物を外すためのクリックでは、アプリを隠さない
        if let press, !press.moved, ClickPace.shared.acts(event.timestamp) { onClick() }
        press = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        guard model.isShowing else { return super.rightMouseDown(with: event) }
        takeKeys()
        selected = []
        pop(deskMenu(at: convert(event.locationInWindow, from: nil)), with: event)
    }

    /// 右クリックメニューを出し、何か選ばれたかを返す。
    /// 「iPhoneまたはiPadから読み込む」は、使える機器が近くにある時だけ Mac が自動で足す。自分で足すと、灰色のまま選べない
    @discardableResult
    func pop(_ menu: NSMenu, with event: NSEvent) -> Bool {
        final class Chosen { var it = false }
        let chosen = Chosen()
        wasAsked = false
        let watch = NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil, queue: nil) { _ in chosen.it = true }
        defer { NotificationCenter.default.removeObserver(watch) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        ActionLog.write("右クリックメニューを閉じた：選んだ=\(chosen.it) 写真の受け取りを聞かれた=\(wasAsked) iPhoneの項目=\(menu.items.contains { $0.identifier == NSMenuItem.importFromDeviceIdentifier })")
        return chosen.it
    }

    /// アイコンを押した時の選び方
    func select(_ name: String, with event: NSEvent) {
        takeKeys()
        anchor = name
        if !event.modifierFlags.isDisjoint(with: [.command, .shift]) { selected.formSymmetricDifference([name]) } else if !selected.contains(name) { selected = [name] }
    }

    /// 前のアプリからキー操作を受け取る。名前の変更中なら、そこで決まる
    func takeKeys() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        window?.makeFirstResponder(self)
    }

    func rename(_ name: String) {
        takeKeys()
        shownID.flatMap { pageViews[$0] }?.icon(name)?.edit()
    }

    /// 選んだ物を、新しいフォルダにまとめる
    func gather() {
        FileWork.gather(chosenURLs, in: model.folder.url) { made in nameNew(made, at: nil) }
    }

    func newFolder(at cell: Cell?) {
        FileWork.newFolder(in: model.folder.url) { made in nameNew(made, at: cell) }
    }

    /// 作ったばかりのフォルダを選び、続けて名前を付けられるようにする
    private func nameNew(_ made: URL, at cell: Cell?) {
        model.placeNew(made, at: cell) { [weak self] name in
            self?.selected = [name]
            self?.anchor = name
            // 新しいアイコンが並ぶのを待つ
            Task { try? await Task.sleep(for: .milliseconds(120)); self?.rename(name) }
        }
    }

    func deskMenu(at p: CGPoint) -> NSMenu {
        let cell = model.grid(for: model.board.page).cell(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y))
        return DeskMenu.make(desk: self, cell: cell)
    }

    func menu(for name: String) -> NSMenu {
        let names = [name] + selected.filter { $0 != name }.sorted()
        let menu = IconMenu.make(names.compactMap(model.url), hasDisk: names.contains { $0.hasPrefix("/") }, desk: self, name: name)
        func add(_ title: String, to menu: NSMenu, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
            let item = ActionItem(title: title, run: run)
            menu.addItem(item)
            return item
        }
        let others = model.board.pages.filter { $0.id != model.board.page.id }
        if !others.isEmpty {
            menu.addItem(.separator())
            let move = menu.addItem(withTitle: "ページに移動", action: nil, keyEquivalent: "")
            let list = NSMenu()
            for page in others {
                add(page.name, to: list) { [model] in model.move(names, to: page.id) }.show(PageColor.dot(page.color))
            }
            move.submenu = list
        }
        menu.addItem(IconMenu.onFirstPage(["クイックアクション", "フォルダをカスタマイズ…", "Siriに頼む"]) { [model] in model.go(to: 0) })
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
                    icon.set(label: entry.label, tags: entry.tags, isInCloud: entry.isInCloud, image: model.pictures[item.name], scale: grid.scale)
                } else {
                    let made = IconView(name: item.name, desk: desk)
                    made.frame = frame
                    made.set(label: entry.label, tags: entry.tags, isInCloud: entry.isInCloud, image: model.pictures[item.name], scale: grid.scale)
                    icons[item.name] = made
                    addSubview(made)
                }
            }
        }
    }

    func select(_ names: Set<String>) { for (n, icon) in icons { icon.isSelected = names.contains(n) } }
    func icon(_ name: String) -> IconView? { icons[name] }
    func names(in box: CGRect) -> Set<String> { Set(icons.filter { $0.value.frame.insetBy(dx: 14, dy: 6).intersects(box) }.map(\.key)) }
    func icon(at p: CGPoint) -> IconView? { icons.values.first { $0.frame.insetBy(dx: 12, dy: 4).contains(p) } }
    /// 何もない所は、後ろの DeskView が受け取る
    override func hitTest(_ point: NSPoint) -> NSView? { let hit = super.hitTest(point); return hit === self ? nil : hit }
}

final class IconView: NSView, NSTextFieldDelegate {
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
    override func hitTest(_ point: NSPoint) -> NSView? { if let field, let hit = super.hitTest(point), hit === field || hit.isDescendant(of: field) { return hit }; return super.hitTest(point) == nil ? nil : self }

    var isSelected = false {
        didSet { paint() }
    }
    /// ドラッグしている物を、中に入れられる
    var isTarget = false { didSet { paint() } }
    private var field: NSTextField?
    private var renaming: Task<Void, Never>?
    private var wasOnly = false
    private var isHovered = false { didSet { paint() } }

    private func paint() {
        layer?.backgroundColor = isTarget ? NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor : isSelected ? NSColor.white.withAlphaComponent(0.24).cgColor : isHovered ? NSColor.white.withAlphaComponent(0.12).cgColor : catching
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    var pictureFrame: CGRect { picture.frame }

    private var shown: (text: String, tags: [String], isInCloud: Bool, scale: CGFloat) = ("", [], false, 0)

    func set(label text: String, tags: [String], isInCloud: Bool, image: NSImage?, scale: CGFloat) {
        if shown != (text, tags, isInCloud, scale) {
            shown = (text, tags, isInCloud, scale)
            let style = NSMutableParagraphStyle(), font = NSFont.systemFont(ofSize: max(12 * scale, 9), weight: .medium), all = NSMutableAttributedString()
            style.alignment = .center
            // Finder と同じように、タグの色を名前の前に出す
            for tag in tags.suffix(3) {
                guard let n = NSWorkspace.shared.fileLabels.firstIndex(of: tag) else { continue }
                all.append(NSAttributedString(string: "●", attributes: [.font: NSFont.systemFont(ofSize: max(9 * scale, 7)), .foregroundColor: NSWorkspace.shared.fileLabelColors[n]]))
            }
            if all.length > 0 { all.append(NSAttributedString(string: " ")) }
            all.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white]))
            // まだ iCloud にだけある物
            if isInCloud, let cloud = NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: "未ダウンロード")?.withSymbolConfiguration(.init(pointSize: max(9 * scale, 7), weight: .medium).applying(.init(paletteColors: [.white]))) {
                let mark = NSTextAttachment()
                mark.image = cloud
                all.append(NSAttributedString(string: " "))
                all.append(NSAttributedString(attachment: mark))
            }
            all.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: all.length))
            label.font = font
            label.attributedStringValue = all
            toolTip = text
            setAccessibilityLabel(text)
        }
        if picture.image !== image { picture.image = image }
        self.scale = scale
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = 64 * scale
        picture.frame = CGRect(x: (bounds.width - side) / 2, y: 6 * scale, width: side, height: side)
        label.frame = CGRect(x: 2, y: side + 9 * scale, width: bounds.width - 4, height: bounds.height - side - 9 * scale)
    }

    override func mouseDown(with event: NSEvent) {
        renaming?.cancel()
        wasOnly = desk.selected == [name] && window?.isKeyWindow == true && event.modifierFlags.isDisjoint(with: [.command, .shift, .control, .option])
        desk.select(name, with: event)
        start = desk.selected.contains(name) ? event.locationInWindow : nil
        if event.modifierFlags.contains(.control) { showMenu(event) } else if event.clickCount == 2 { start = nil; desk.open(name) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = start, hypot(event.locationInWindow.x - from.x, event.locationInWindow.y - from.y) > 4 else { return }
        start = nil
        desk.drag(self, with: event)
    }

    /// まとめて選んだ中の1つを、動かさずにクリックした時は、それだけを選ぶ
    override func mouseUp(with event: NSEvent) {
        if start != nil, event.modifierFlags.isDisjoint(with: [.command, .shift]) {
            desk.selected = [name]
            // 選んである物の名前の所を、もう一度ゆっくりクリックすると、名前を変更できる
            if wasOnly, event.clickCount == 1, convert(event.locationInWindow, from: nil).y > label.frame.minY {
                renaming = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                    guard let self, !Task.isCancelled, self.desk.selected == [self.name], self.desk.model.dragging.isEmpty else { return }
                    self.desk.rename(self.name)
                }
            }
        }
        start = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        desk.takeKeys()
        if !desk.selected.contains(name) { desk.selected = [name] }
        showMenu(event)
    }

    private func showMenu(_ event: NSEvent) {
        start = nil
        desk.pop(desk.menu(for: name), with: event)
    }

    // MARK: 名前の変更

    /// アイコンの下で、じかに名前を変える。Return で決まり、Esc でやめる
    func edit() {
        guard field == nil, !name.hasPrefix("/"), let url = desk.model.url(name) else { return }
        let text = NSTextField(string: FileManager.default.displayName(atPath: url.path(percentEncoded: false)))
        text.font = label.font
        text.alignment = .center
        text.delegate = self
        text.drawsBackground = true
        text.focusRingType = .exterior
        text.cell?.usesSingleLineMode = true
        text.cell?.isScrollable = true
        text.setAccessibilityLabel("名前")
        text.frame = CGRect(x: 2, y: label.frame.minY, width: bounds.width - 4, height: 22)
        addSubview(text)
        (field, label.isHidden, desk.editing) = (text, true, self)
        window?.makeFirstResponder(text)
        // Finder と同じように、拡張子を除いた部分を選んでおく
        let shown = text.stringValue, ext = url.pathExtension
        let count = !url.hasDirectoryPath && !ext.isEmpty && shown.hasSuffix("." + ext) ? (shown as NSString).length - (ext as NSString).length - 1 : (shown as NSString).length
        text.currentEditor()?.selectedRange = NSRange(location: 0, length: count)
    }

    private func finish(saves: Bool) {
        guard let text = field else { return }
        (field, label.isHidden, desk.editing) = (nil, false, nil)
        let old = desk.model.url(name), new = text.stringValue
        let returns = window?.firstResponder === text.currentEditor()
        text.removeFromSuperview()
        if returns { window?.makeFirstResponder(desk) }
        guard saves, let old, new != FileManager.default.displayName(atPath: old.path(percentEncoded: false)) else { return }
        // 拡張子を隠しているファイルは、変えた後も付けておく
        let hides = (try? old.resourceValues(forKeys: [.hasHiddenExtensionKey]))?.hasHiddenExtension == true && !old.pathExtension.isEmpty
        if let made = FileWork.rename(old, to: hides ? new + "." + old.pathExtension : new) { desk.follow(made) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): finish(saves: true)
        case #selector(NSResponder.cancelOperation(_:)): finish(saves: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) { finish(saves: true) }

    override func accessibilityPerformPress() -> Bool { desk.open(name); return true }
}

/// ほかのアプリを使っている時でも、1回目のクリックで動く
final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
