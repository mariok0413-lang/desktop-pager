import AppKit
import Observation
import SwiftUI

/// 右端から出るパネルと、画面の両端の矢印、ドラッグ中だけ上に出すページの一覧。
@MainActor @Observable
final class SidePanel {
    static let width: CGFloat = 300
    enum Page { case settings, review }
    private(set) var isOpen = false
    /// パネルの中で開いている画面。なければページの一覧
    private(set) var page: Page?
    let updater = Updater()
    let reviews = ReviewDesk()

    @ObservationIgnored private let model: PagerModel
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var arrows: [NSPanel] = []
    @ObservationIgnored private var strip: NSPanel?
    /// ドラッグを始めたのが最初のページで、まだほかのページを開いていない
    @ObservationIgnored private var startedAtHome: Bool?
    @ObservationIgnored private var monitors: [Any] = []
    /// アイコンを押したことが「外を押した」とも数えられた時に、すぐ開き直さないための時刻
    @ObservationIgnored private var closedByClick = Date.distantPast

    init(model: PagerModel) {
        self.model = model
        followDrag()
        followTheme()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, let screen = NSScreen.screens.first else { return }
                self.place(on: screen)
            }
        }
    }

    /// アイコンを持っている間は、パネルを開いていなくても、上の一覧と両端の矢印を出す
    private func followDrag() {
        let (isDragging, isShowing) = withObservationTracking { (!model.dragging.isEmpty, model.isShowing) } onChange: { [weak self] in
            Task { @MainActor in self?.followDrag() }
        }
        guard isDragging, let screen = NSScreen.screens.first else { startedAtHome = nil; return tidy() }
        // 最初のページでは、端に本物のアイコンが並んでいる。矢印を重ねると、そこへ落とせなくなる
        if startedAtHome == nil { startedAtHome = !isShowing } else if isShowing { startedAtHome = false }
        if panel == nil { build() }
        placeArrows(on: screen, panelOpen: isOpen)
        let top = screen.frame.maxY - screen.visibleFrame.maxY, height = StripGeometry.height(menuBar: top, notch: screen.safeAreaInsets.top)
        // ページ名のある所だけを覆う。画面の幅いっぱいに出すと、一番上の段のフォルダやディスクに落とせなくなる
        let width = min(CGFloat(model.board.pages.count) * 188 + 16, screen.frame.width)
        strip?.setFrame(CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height), display: true)
        ((startedAtHome == true && !isOpen ? [] : arrows) + [strip].compactMap(\.self)).forEach { $0.orderFrontRegardless() }
    }

    private func followTheme() {
        let look = withObservationTracking { Contrast.shared.theme } onChange: { [weak self] in
            Task { @MainActor in self?.followTheme() }
        }
        ([panel, strip].compactMap(\.self) + arrows).forEach { $0.appearance = look.appearance }
    }

    /// 引っ込む動きが終わってから、使っていない土台を片付ける。残すと、透明でもクリックの邪魔になる
    private func tidy() {
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            if model.dragging.isEmpty { strip?.orderOut(nil) }
            if model.dragging.isEmpty, !isOpen { arrows.forEach { $0.orderOut(nil) } }
            if !isOpen { panel?.orderOut(nil); page = nil }
        }
    }

    func clickedIcon() {
        if !isOpen, Date.now.timeIntervalSince(closedByClick) < 0.4 { return }
        toggle()
    }

    func toggle() { isOpen ? close() : open() }

    func show(_ page: Page?) {
        if page != nil { reviews.clearMessage() } // 送った後のお礼は、一覧に戻ってから見せる
        model.editing = nil
        withAnimation(Motion.glide) { self.page = page }
    }

    func open() {
        updater.checkIfDue()
        reviews.refresh()
        guard !isOpen, let screen = NSScreen.screens.first else { return }
        if panel == nil { build() }
        place(on: screen)
        panel?.orderFrontRegardless()
        arrows.forEach { $0.orderFrontRegardless() }
        panel?.makeKey()
        watch()
        isOpen = true
        ActionLog.write("パネルを開いた")
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        ActionLog.write("パネルを閉じた")
        reviews.clearMessage()
        model.editing = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        tidy()
    }

    private func build() {
        panel = Self.window(FirstClickHost(rootView: PagesPanel(model: model, edge: self)), takesKeys: true)
        strip = Self.window(FirstClickHost(rootView: DragStrip(model: model)))
        strip?.level = .popUpMenu // メニューバーの項目より上
        arrows = [-1, 1].map { step in Self.window(FirstClickHost(rootView: ArrowButton(model: model, edge: self, step: step))) }
    }

    private static func window<Content: View>(_ view: FirstClickHost<Content>, takesKeys: Bool = false) -> NSPanel {
        view.sizingOptions = [] // 大きさは、いつもこちらで決める
        let panel = (takesKeys ? KeyPanel.self : NSPanel.self).init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = view
        panel.appearance = Contrast.shared.theme.appearance
        panel.becomesKeyOnlyIfNeeded = !takesKeys
        return panel
    }

    private func place(on screen: NSScreen) {
        let v = screen.visibleFrame, w = Self.width + 28
        panel?.setFrame(CGRect(x: v.maxX - w, y: v.minY, width: w, height: v.height), display: true)
        placeArrows(on: screen, panelOpen: true)
    }

    private func placeArrows(on screen: NSScreen, panelOpen: Bool) {
        let v = screen.visibleFrame
        for (arrow, x) in zip(arrows, [v.minX, v.maxX - 62 - (panelOpen ? Self.width + 16 : 0)]) {
            arrow.setFrame(CGRect(x: x, y: v.midY - 60, width: 62, height: 120), display: true)
        }
    }

    private func watch() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DESKTOPPAGER_STAY_OPEN"] != nil { return }
        #endif
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closedByClick = .now
                self?.close()
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let key = event.keyCode
            let used = MainActor.assumeIsolated { self?.press(key) ?? false }
            return used ? nil : event
        }) { monitors.append(m) }
    }

    /// 名前を入力している間は、文字の入力と変換に任せる
    private func press(_ key: UInt16) -> Bool {
        guard panel?.isKeyWindow == true, model.editing == nil, page == nil else { return false }
        switch key {
        case 53: close()
        case 123: model.step(-1)
        case 124: model.step(1)
        default: return false
        }
        return true
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
