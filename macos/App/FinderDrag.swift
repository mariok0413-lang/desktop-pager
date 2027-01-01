import AppKit

/// 最初のページでは、本物のデスクトップのアイコンをドラッグする。その間も上の一覧を出して、ほかのページへ移せるようにする。
@MainActor
final class FinderDrag {
    private let model: PagerModel
    private var monitors: [Any] = []
    private var before: Int?
    private var wait: Timer?

    init(model: PagerModel) {
        self.model = model
        for (mask, work) in [(NSEvent.EventTypeMask.leftMouseDown, { [weak self] in self?.down() }), (.leftMouseDragged, { [weak self] in self?.dragged() })] as [(NSEvent.EventTypeMask, () -> Void)] {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in MainActor.assumeIsolated { work() } }) { monitors.append(m) }
        }
    }

    private func down() {
        let isReal = model.isPaging && !model.isShowing && model.board.pages.count > 1
        before = isReal && Self.isOnDesktop() ? NSPasteboard(name: .drag).changeCount : nil
    }

    /// 囲んで選ぶ動きでは、ドラッグ用の置き場所が変わらない
    private func dragged() {
        guard let before, model.dragging.isEmpty, NSPasteboard(name: .drag).changeCount != before else { return }
        self.before = nil
        let names = model.names(in: NSPasteboard(name: .drag))
        guard !names.isEmpty else { return }
        model.dragging = names
        // ほかのアプリのドラッグが終わった知らせは来ないので、ボタンを離すまで見る
        wait?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
                self?.wait?.invalidate()
                self?.wait = nil
                // 落とした先の処理が終わってから片付ける
                Task { try? await Task.sleep(for: .milliseconds(300)); self?.model.dragging = [] }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        wait = timer
    }

    /// マウスの下に、ほかのウィンドウがないか
    private static func isOnDesktop() -> Bool {
        guard let main = NSScreen.screens.first else { return false }
        let p = CGPoint(x: NSEvent.mouseLocation.x, y: main.frame.maxY - NSEvent.mouseLocation.y)
        let id = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        let top = (CGWindowListCreateDescriptionFromArray([NSNumber(value: id)] as CFArray) as? [[String: Any]])?.first
        return main.frame.contains(NSEvent.mouseLocation) && p.y >= 0 && (top?[kCGWindowLayer as String] as? Int ?? -1) < 0
    }
}
