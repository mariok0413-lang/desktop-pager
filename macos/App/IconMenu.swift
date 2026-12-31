import AppKit
import QuickLookUI

/// アイコンの右クリックメニュー。Finder のメニューはほかのアプリから出せないので、同じ名前の項目を自前で用意する。
@MainActor
enum IconMenu {
    static func fill(_ menu: NSMenu, url: URL, isDisk: Bool, reveal: @escaping @MainActor () -> Void) {
        func add(_ title: String, _ run: @escaping @MainActor () -> Void) { menu.addItem(ActionItem(title: title, run: run)) }
        add("開く") { NSWorkspace.shared.open(url) }
        if !isDisk, let apps = openWith(url) {
            let item = menu.addItem(withTitle: "このアプリケーションで開く", action: nil, keyEquivalent: "")
            item.submenu = apps
        }
        menu.addItem(.separator())
        if isDisk {
            add("取り出す") { attempt("「\(label(url))」を取り出せませんでした") { try NSWorkspace.shared.unmountAndEjectDevice(at: url) } }
        } else {
            add("ゴミ箱に入れる") {
                NSWorkspace.shared.recycle([url]) { _, error in if let error { Task { @MainActor in show(error, "「\(label(url))」をゴミ箱に入れられませんでした") } } }
            }
        }
        menu.addItem(.separator())
        if !isDisk {
            add("名前を変更…") { rename(url) }
            add("“\(label(url))”を圧縮") { compress(url) }
            add("複製") {
                NSWorkspace.shared.duplicate([url]) { _, error in if let error { Task { @MainActor in show(error, "「\(label(url))」を複製できませんでした") } } }
            }
            add("エイリアスを作成") { attempt("エイリアスを作成できませんでした") { try alias(url) } }
        }
        add("クイックルック") { Preview.shared.open(url) }
        menu.addItem(.separator())
        add("“\(label(url))”をコピー") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
        }
        menu.addItem(NSSharingServicePicker(items: [url]).standardShareMenuItem)
        menu.addItem(.separator())
        add("Finderに表示", reveal)
    }

    private static func label(_ url: URL) -> String { FileManager.default.displayName(atPath: url.path(percentEncoded: false)) }

    private static func openWith(_ url: URL) -> NSMenu? {
        let space = NSWorkspace.shared, normal = space.urlForApplication(toOpen: url)
        var seen = Set<String>()
        // 同じアプリが何か所かにある時は1つにまとめ、いつものアプリを一番上にする
        let apps = ([normal].compactMap(\.self) + space.urlsForApplications(toOpen: url)).filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
        guard !apps.isEmpty else { return nil }
        let menu = NSMenu()
        for (n, app) in apps.enumerated() {
            let item = ActionItem(title: label(app).replacing(/\.app$/, with: "") + (app == normal ? "（デフォルト）" : "")) { space.open([url], withApplicationAt: app, configuration: .init()) }
            let icon = space.icon(forFile: app.path(percentEncoded: false))
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
            if n == 0, app == normal, apps.count > 1 { menu.addItem(.separator()) }
        }
        return menu
    }

    fileprivate static func rename(_ url: URL) {
        let alert = NSAlert(), old = url.lastPathComponent, field = NSTextField(string: old)
        alert.messageText = "名前を変更"
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "変更")
        alert.addButton(withTitle: "キャンセル")
        alert.window.initialFirstResponder = field
        alert.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        // Finder と同じように、拡張子を除いた部分を選んでおく
        Task { @MainActor in field.currentEditor()?.selectedRange = NSRange(location: 0, length: ((url.hasDirectoryPath ? old : (old as NSString).deletingPathExtension) as NSString).length) }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let new = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return }
        attempt("名前を変更できませんでした") {
            // 「/」は Finder での見え方と、保存される時の文字が違う。先頭の「.」は、見えなくなるので使わせない
            let name = new.replacing("/", with: ":")
            guard !name.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: name))
        }
    }

    /// 同じ名前の物があれば「名前 2」のように番号を付ける
    fileprivate static func free(_ name: String, _ ext: String, in folder: URL) -> URL {
        for n in 1... {
            let u = folder.appending(path: (n == 1 ? name : "\(name) \(n)") + ext)
            if (try? u.checkResourceIsReachable()) != true { return u }
        }
        return folder
    }

    private static func alias(_ url: URL) throws {
        let data = try url.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(data, to: free(url.lastPathComponent + "のエイリアス", "", in: url.deletingLastPathComponent()))
    }

    private static func compress(_ url: URL) {
        let to = free(url.lastPathComponent, ".zip", in: url.deletingLastPathComponent()), name = label(url)
        let work = Process()
        work.executableURL = URL(filePath: "/usr/bin/ditto")
        work.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path(percentEncoded: false), to.path(percentEncoded: false)]
        work.terminationHandler = { p in
            guard p.terminationStatus != 0 else { return }
            try? FileManager.default.removeItem(at: to) // 途中までの物を残さない
            Task { @MainActor in show(nil, "「\(name)」を圧縮できませんでした") }
        }
        attempt("「\(name)」を圧縮できませんでした") { try work.run() }
    }

    fileprivate static func attempt(_ title: String, _ work: () throws -> Void) { do { try work() } catch { show(error, title) } }

    private static func show(_ error: Error?, _ title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error?.localizedDescription ?? ""
        NSApp.activate()
        alert.runModal()
    }
}

/// 壁紙の右クリックメニュー。本物のアイコンを隠している間は Mac のメニューが出ないので、よく使う項目を自前で用意する。
@MainActor
enum DeskMenu {
    static func make(folder: URL, sort: @escaping @MainActor (PagerModel.Order) -> Void, placed: @escaping @MainActor (URL) -> Void) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, to menu: NSMenu, _ run: @escaping @MainActor () -> Void) { menu.addItem(ActionItem(title: title, run: run)) }
        add("新規フォルダ", to: menu) {
            IconMenu.attempt("新規フォルダを作成できませんでした") {
                let made = IconMenu.free("名称未設定フォルダ", "", in: folder)
                try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
                placed(made)
                IconMenu.rename(made)
            }
        }
        let copied = (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
        if !copied.isEmpty {
            add(copied.count == 1 ? "項目をペースト" : "\(copied.count)項目をペースト", to: menu) { paste(copied, into: folder) }
        }
        menu.addItem(.separator())
        add("情報を見る", to: menu) {
            let board = NSPasteboard(name: .init("DesktopPager.info"))
            board.clearContents()
            board.writeObjects([folder as NSURL])
            if !NSPerformService("Finder/Show Info", board) { NSSound.beep() }
        }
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

    private static func paste(_ files: [URL], into folder: URL) {
        Task {
            for file in files {
                let ext = file.pathExtension, stem = ext.isEmpty || file.hasDirectoryPath ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
                let to = IconMenu.free(stem, file.hasDirectoryPath || ext.isEmpty ? "" : "." + ext, in: folder)
                // 大きなファイルでも画面が止まらないように、別の所で写す
                let failure = await Task.detached { () -> String? in do { try FileManager.default.copyItem(at: file, to: to); return nil } catch { return error.localizedDescription } }.value
                if let failure { return IconMenu.attempt("「\(file.lastPathComponent)」をペーストできませんでした") { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: failure]) } }
            }
        }
    }
}

/// クイックルックの画面に、見せるファイルを渡す
@MainActor
final class Preview: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = Preview()
    private var url: URL?

    func open(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        NSApp.activate()
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}
