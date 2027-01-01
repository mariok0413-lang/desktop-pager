import AppKit
import QuickLookUI

/// アイコンの右クリックメニュー。Finder のメニューはほかのアプリから出せないので、同じ名前の項目を自前で用意する。
@MainActor
enum IconMenu {
    static func fill(_ menu: NSMenu, urls: [URL], hasDisk: Bool, rename: @escaping @MainActor () -> Void) {
        func add(_ title: String, _ run: @escaping @MainActor () -> Void) { menu.addItem(ActionItem(title: title, run: run)) }
        guard let first = urls.first else { return }
        let only = urls.count == 1 ? first : nil, what = only.map { "“\(FileWork.label($0))”" } ?? "\(urls.count)項目"
        add("開く") { urls.forEach { NSWorkspace.shared.open($0) } }
        if !hasDisk, let apps = openWith(first) {
            let item = menu.addItem(withTitle: "このアプリケーションで開く", action: nil, keyEquivalent: "")
            item.submenu = apps
        }
        menu.addItem(.separator())
        if !hasDisk { add("ゴミ箱に入れる") { FileWork.trash(urls) } } else if let only { add("取り出す") { FileWork.eject(only) } }
        menu.addItem(.separator())
        add("情報を見る") { FileWork.info(urls) }
        if !hasDisk {
            if only != nil { add("名前を変更", rename) }
            add("\(what)を圧縮") { FileWork.compress(urls) }
            add("複製") { FileWork.duplicate(urls) }
            add("エイリアスを作成") { FileWork.aliases(urls) }
        }
        add("クイックルック") { Preview.shared.open(urls) }
        menu.addItem(.separator())
        add("\(what)をコピー") { FileWork.copyNames(urls) }
        menu.addItem(NSSharingServicePicker(items: urls).standardShareMenuItem)
        menu.addItem(.separator())
        // 並びは Finder と同じ。名前を変えている人には、変えた後の名前が出る
        let names = NSWorkspace.shared.fileLabels, colors = NSWorkspace.shared.fileLabelColors, tags = NSMenu()
        for n in [6, 7, 5, 2, 4, 3, 1] where n < names.count && n < colors.count {
            let item = ActionItem(title: names[n]) { FileWork.toggleTag(names[n], urls) }
            item.state = FileWork.hasTag(names[n], urls) ? .on : .off
            item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in colors[n].setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true }
            tags.addItem(item)
        }
        menu.addItem(withTitle: "タグ", action: nil, keyEquivalent: "").submenu = tags
        menu.addItem(.separator())
        add("Finderに表示") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    private static func openWith(_ url: URL) -> NSMenu? {
        let space = NSWorkspace.shared, normal = space.urlForApplication(toOpen: url)
        var seen = Set<String>()
        // 同じアプリが何か所かにある時は1つにまとめ、いつものアプリを一番上にする
        let apps = ([normal].compactMap(\.self) + space.urlsForApplications(toOpen: url)).filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
        guard !apps.isEmpty else { return nil }
        let menu = NSMenu()
        for (n, app) in apps.enumerated() {
            let item = ActionItem(title: FileWork.label(app).replacing(/\.app$/, with: "") + (app == normal ? "（デフォルト）" : "")) { space.open([url], withApplicationAt: app, configuration: .init()) }
            let icon = space.icon(forFile: app.path(percentEncoded: false))
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
            if n == 0, app == normal, apps.count > 1 { menu.addItem(.separator()) }
        }
        return menu
    }
}

/// 壁紙の右クリックメニュー。本物のアイコンを隠している間は Mac のメニューが出ないので、よく使う項目を自前で用意する。
@MainActor
enum DeskMenu {
    static func make(folder: URL, sort: @escaping @MainActor (PagerModel.Order) -> Void, newFolder: @escaping @MainActor () -> Void) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, to menu: NSMenu, _ run: @escaping @MainActor () -> Void) { menu.addItem(ActionItem(title: title, run: run)) }
        add("新規フォルダ", to: menu, newFolder)
        let count = FileWork.copied.count
        if count > 0 { add(count == 1 ? "項目をペースト" : "\(count)項目をペースト", to: menu) { FileWork.paste(into: folder, moves: false) } }
        menu.addItem(.separator())
        add("情報を見る", to: menu) { FileWork.info([folder]) }
        add("壁紙を変更…", to: menu) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(url) }
        }
        menu.addItem(.separator())
        let list = NSMenu()
        for order in PagerModel.Order.allCases { add(order.rawValue, to: list) { sort(order) } }
        menu.addItem(withTitle: "整頓順序", action: nil, keyEquivalent: "").submenu = list
        menu.addItem(.separator())
        add("Finderで開く", to: menu) { NSWorkspace.shared.open(folder) }
        return menu
    }
}

/// クイックルックの画面に、見せるファイルを渡す
@MainActor
final class Preview: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = Preview()
    private var urls: [URL] = []

    func open(_ urls: [URL]) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        NSApp.activate()
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls.indices.contains(index) ? urls[index] as NSURL : nil }
}
