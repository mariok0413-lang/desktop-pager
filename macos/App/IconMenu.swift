import AppKit
import QuickLookUI
import UniformTypeIdentifiers

/// アイコンの右クリックメニュー。Finder のメニューはほかのアプリから出せないので、同じ名前の項目を自前で用意する。
@MainActor
enum IconMenu {
    static func make(_ urls: [URL], hasDisk: Bool, desk: DeskView, name: String) -> NSMenu {
        let menu = NSMenu()
        @discardableResult func add(_ title: String, _ symbol: String? = nil, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
            let item = ActionItem(title: title, run: run)
            if let symbol { item.show(NSImage(systemSymbolName: symbol, accessibilityDescription: nil)) }
            menu.addItem(item)
            return item
        }
        guard let first = urls.first else { return menu }
        let only = urls.count == 1 ? first : nil, folder = only.flatMap { $0.hasDirectoryPath && !NSWorkspace.shared.isFilePackage(atPath: $0.path(percentEncoded: false)) ? $0 : nil }
        if urls.count > 1, !hasDisk { add("選択項目（\(urls.count)項目）から新規フォルダ") { desk.gather() } }
        add("開く") { urls.forEach { NSWorkspace.shared.open($0) } }
        if !hasDisk, folder == nil { menu.addItem(withTitle: "このアプリケーションで開く", action: nil, keyEquivalent: "").submenu = openWith(urls) }
        if let only, (try? only.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true {
            add("オリジナルを表示") { if let to = try? URL(resolvingAliasFileAt: only) { NSWorkspace.shared.activateFileViewerSelecting([to]) } else { NSSound.beep() } }
        }
        let waiting = urls.filter(DesktopFolder.isInCloud)
        if !waiting.isEmpty { add("今すぐダウンロード") { waiting.forEach { try? FileManager.default.startDownloadingUbiquitousItem(at: $0) } } }
        let count = FileWork.copied.count
        if let folder, count > 0 { add(count == 1 ? "項目をペースト" : "\(count)項目をペースト") { FileWork.paste(into: folder, moves: false) } }
        menu.addItem(.separator())
        if !hasDisk { add("ゴミ箱に入れる", "trash") { FileWork.trash(urls) } } else if let only { add("取り出す") { FileWork.eject(only) } }
        menu.addItem(.separator())
        add("情報を見る") { FileWork.info(urls) }
        if !hasDisk {
            if let only {
                add("名称変更") { desk.rename(name) }
                add("“\(FileWork.label(only))”を圧縮") { FileWork.compress(urls) }
            } else {
                add("名称変更…") { BulkRename.open(urls) }
                add("圧縮") { FileWork.compress(urls) }
            }
            add("複製") { FileWork.duplicate(urls) }
            add("エイリアスを作成") { FileWork.aliases(urls) }
        }
        add("クイックルック") { Preview.shared.open(urls) }
        add("コピー") { FileWork.copyNames(urls) }
        // Option を押している間だけ、上の項目と入れ替わる
        let paths = add(only.map { "“\(FileWork.label($0))”のパス名をコピー" } ?? "\(urls.count)項目のパス名をコピー") { FileWork.copyPaths(urls) }
        (paths.isAlternate, paths.keyEquivalentModifierMask) = (true, .option)
        menu.addItem(.separator())
        menu.addItem(NSSharingServicePicker(items: urls).standardShareMenuItem)
        menu.addItem(.separator())
        // 並びは Finder と同じ。名前を変えている人には、変えた後の名前が出る
        let names = NSWorkspace.shared.fileLabels, colors = NSWorkspace.shared.fileLabelColors, shown = [6, 7, 5, 2, 4, 3, 1].filter { $0 < names.count && $0 < colors.count }
        let dots = NSMenu.palette(colors: shown.map { colors[$0] }, titles: shown.map { names[$0] }) { _ in }
        dots.selectionMode = .selectAny
        for (item, n) in zip(dots.items, shown) {
            item.state = FileWork.hasTag(names[n], urls) ? .on : .off
        }
        let before = dots.items.map(\.state), row = NSMenuItem()
        row.submenu = dots
        menu.addItem(row)
        let watcher = MenuCloser { for (k, item) in dots.items.enumerated() where item.state != before[k] { FileWork.toggleTag(names[shown[k]], urls) } }
        menu.delegate = watcher
        objc_setAssociatedObject(menu, &MenuCloser.key, watcher, .OBJC_ASSOCIATION_RETAIN)
        add("タグ…", "tag") { TagEditor.open(urls) }
        menu.addItem(.separator())
        if let folder {
            desk.importTo = folder
            menu.addItem(Self.importItem())
            add("フォルダに新規ターミナル") { terminal(folder) }
        }
        return menu
    }

    static func terminal(_ folder: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// 近くの iPhone や iPad がある時だけ、中身を Mac が用意する
    static func importItem() -> NSMenuItem {
        let item = NSMenuItem(title: "iPhoneまたはiPadから読み込む", action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        item.show(NSImage(systemSymbolName: "iphone", accessibilityDescription: nil))
        return item
    }

    /// ほかのアプリからは出せない項目。黙って消さずに、本物が使える最初のページへ案内する
    static func onFirstPage(_ titles: [String], _ open: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: "最初のページで使える項目", action: nil, keyEquivalent: ""), list = NSMenu()
        for title in titles { list.addItem(ActionItem(title: title, run: open)) }
        item.submenu = list
        item.toolTip = "最初のページを開きます。そのページで、もう一度右クリックしてください"
        return item
    }

    private static func openWith(_ urls: [URL]) -> NSMenu {
        let space = NSWorkspace.shared, url = urls[0], normal = space.urlForApplication(toOpen: url)
        var seen = Set<String>()
        // 同じアプリが何か所かにある時は1つにまとめ、いつものアプリを一番上にする
        let apps = ([normal].compactMap(\.self) + space.urlsForApplications(toOpen: url)).filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
        let menu = NSMenu()
        for (n, app) in apps.enumerated() {
            let item = ActionItem(title: FileWork.label(app).replacing(/\.app$/, with: "") + (app == normal ? "（デフォルト）" : "")) { space.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
            let icon = space.icon(forFile: app.path(percentEncoded: false))
            icon.size = NSSize(width: 16, height: 16)
            item.show(icon)
            menu.addItem(item)
            if n == 0, app == normal, apps.count > 1 { menu.addItem(.separator()) }
        }
        if !apps.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ActionItem(title: "その他…") {
            let panel = NSOpenPanel()
            (panel.directoryURL, panel.allowedContentTypes, panel.prompt, panel.message) = (.applicationDirectory, [.application], "開く", "開くアプリケーションを選択してください。")
            NSApp.activate()
            if panel.runModal() == .OK, let app = panel.url { space.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
        })
        return menu
    }
}

extension NSMenuItem {
    /// 項目に絵を付ける。macOS 27 からは、見せると指定しないと隠れる
    func show(_ picture: NSImage?) {
        image = picture
        #if compiler(>=6.4)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }
        #endif
    }
}

/// 壁紙の右クリックメニュー。本物のアイコンを隠している間は Mac のメニューが出ないので、よく使う項目を自前で用意する。
@MainActor
enum DeskMenu {
    static func make(desk: DeskView, cell: Cell) -> NSMenu {
        let menu = NSMenu(), model = desk.model, folder = model.folder.url
        func add(_ title: String, _ run: @escaping @MainActor () -> Void) { menu.addItem(ActionItem(title: title, run: run)) }
        add("新規フォルダ") { desk.newFolder(at: cell) }
        let count = FileWork.copied.count
        if count > 0 { add(count == 1 ? "項目をペースト" : "\(count)項目をペースト") { FileWork.paste(into: folder, moves: false) } }
        menu.addItem(.separator())
        add("情報を見る") { FileWork.info([folder]) }
        add("壁紙を変更…") { if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(url) } }
        menu.addItem(.separator())
        desk.importTo = folder
        menu.addItem(IconMenu.importItem())
        let list = NSMenu()
        for order in PagerModel.Order.allCases { list.addItem(ActionItem(title: order.rawValue) { model.arrange(by: order) }) }
        menu.addItem(withTitle: "整頓順序", action: nil, keyEquivalent: "").submenu = list
        add("Finderで開く") { NSWorkspace.shared.open(folder) }
        add("フォルダに新規ターミナル") { IconMenu.terminal(folder) }
        menu.addItem(.separator())
        menu.addItem(IconMenu.onFirstPage(["ウィジェットを編集…", "スタックを使用", "表示順序", "表示オプションを表示"]) { model.go(to: 0) })
        return menu
    }
}

/// メニューが閉じた時に、変えた分をまとめて行う
final class MenuCloser: NSObject, NSMenuDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0
    private let work: @MainActor () -> Void
    init(_ work: @escaping @MainActor () -> Void) { self.work = work }
    func menuDidClose(_ menu: NSMenu) { let work = work; DispatchQueue.main.async { MainActor.assumeIsolated { work() } } }
}

/// タグの追加と削除。「,」か Return で区切る
@MainActor
enum TagEditor {
    static func open(_ urls: [URL]) {
        let alert = NSAlert(), field = NSTokenField(frame: NSRect(x: 0, y: 0, width: 280, height: 48))
        field.objectValue = FileWork.tags(urls[0]).filter { FileWork.hasTag($0, urls) }
        alert.messageText = urls.count == 1 ? "“\(FileWork.label(urls[0]))”のタグ" : "\(urls.count)項目のタグ"
        alert.informativeText = "タグの名前を入力して、Returnキーで区切ります。"
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "キャンセル")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        let old = field.objectValue as? [String] ?? []
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let new = field.objectValue as? [String] ?? []
        // 一部の物だけに付いているタグは、そのまま残す
        for url in urls { FileWork.setTags(FileWork.tags(url).filter { !old.contains($0) && !new.contains($0) } + new, [url]) }
    }
}

/// まとめて名前を変える画面。Finder と同じ3通り
@MainActor
enum BulkRename {
    static func open(_ urls: [URL]) {
        let alert = NSAlert(), way = NSPopUpButton(), a = NSTextField(), b = NSTextField(), box = NSStackView(views: [way, a, b])
        way.addItems(withTitles: ["テキストを置き換える", "テキストを追加（名前の後）", "テキストを追加（名前の前）", "名前と番号にする"])
        let change = ActionItem(title: "") {
            let n = way.indexOfSelectedItem
            a.placeholderString = ["検索文字列", "追加するテキスト", "追加するテキスト", "名前"][n]
            b.placeholderString = n == 0 ? "置換文字列" : "開始番号（1）"
            b.isHidden = n == 1 || n == 2
        }
        (way.target, way.action) = (change, change.action)
        _ = change.target?.perform(change.action)
        box.orientation = .vertical
        box.frame = NSRect(x: 0, y: 0, width: 280, height: 88)
        for view in [way, a, b] { view.widthAnchor.constraint(equalToConstant: 280).isActive = true }
        alert.messageText = "\(urls.count)項目の名称変更"
        alert.accessoryView = box
        alert.addButton(withTitle: "名称変更")
        alert.addButton(withTitle: "キャンセル")
        alert.window.initialFirstResponder = a
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, !a.stringValue.isEmpty else { return }
        let n = way.indexOfSelectedItem, text = a.stringValue, other = b.stringValue, start = Int(other) ?? 1
        FileWork.renameAll(urls) { stem, k in
            switch n {
            case 0: stem.replacingOccurrences(of: text, with: other)
            case 1: stem + text
            case 2: text + stem
            default: "\(text) \(start + k)"
            }
        }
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
