import AppKit

/// ファイルへの操作。Finder と同じように、直前の操作を ⌘Z で取り消せる。
@MainActor
enum FileWork {
    private enum Step {
        case moved([(from: URL, to: URL)]) // from にある物を to へ戻す
        case made([URL])                   // 作った物を片付ける
    }
    private static var undos: [Step] = [], redos: [Step] = []
    private static let fm = FileManager.default

    static func label(_ url: URL) -> String { fm.displayName(atPath: url.path(percentEncoded: false)) }
    private static func subject(_ urls: [URL]) -> String { urls.count == 1 ? "「\(label(urls[0]))」" : "\(urls.count)項目" }
    private static func remember(_ step: Step) { redos = []; undos.append(step); if undos.count > 50 { undos.removeFirst() } }

    static func undo() {
        guard let step = undos.popLast() else { return NSSound.beep() }
        attempt("取り消せませんでした") { redos.append(try reverse(step)) }
    }

    static func redo() {
        guard let step = redos.popLast() else { return NSSound.beep() }
        attempt("やり直せませんでした") { undos.append(try reverse(step)) }
    }

    /// 逆の操作をして、それをまた逆にするための記録を返す
    private static func reverse(_ step: Step) throws -> Step {
        switch step {
        case .moved(let pairs):
            for p in pairs { try fm.moveItem(at: p.from, to: p.to) }
            return .moved(pairs.reversed().map { ($0.to, $0.from) })
        case .made(let urls):
            return .moved(try urls.filter { (try? $0.checkResourceIsReachable()) == true }.map { url in
                var gone: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &gone)
                return ((gone as URL?) ?? url, url)
            })
        }
    }

    /// 上書きしないで元の場所へ戻す
    private static func moveBack(_ pairs: [(from: URL, to: URL)]) { remember(.moved(pairs)) }
    /// 作った物を片付ける
    private static func removeLater(_ made: [URL]) { remember(.made(made)) }

    static func trash(_ urls: [URL]) {
        NSWorkspace.shared.recycle(urls) { moved, error in
            Task { @MainActor in
                if !moved.isEmpty { moveBack(moved.map { ($0.value, $0.key) }) }
                if let error { show(error, "\(subject(urls))をゴミ箱に入れられませんでした") }
            }
        }
    }

    static func duplicate(_ urls: [URL]) {
        NSWorkspace.shared.duplicate(urls) { made, error in
            Task { @MainActor in
                if !made.isEmpty { removeLater(Array(made.values)) }
                if let error { show(error, "\(subject(urls))を複製できませんでした") }
            }
        }
    }

    static func aliases(_ urls: [URL]) {
        attempt("エイリアスを作成できませんでした") {
            for url in urls {
                let data = try url.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
                let to = free(url.lastPathComponent + "のエイリアス", "", in: url.deletingLastPathComponent())
                try URL.writeBookmarkData(data, to: to)
                removeLater([to])
            }
        }
    }

    static func eject(_ url: URL) { attempt("「\(label(url))」を取り出せませんでした") { try NSWorkspace.shared.unmountAndEjectDevice(at: url) } }

    static func copyNames(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    static var copied: [URL] { NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    static func paste(into folder: URL, moves: Bool) {
        if !copied.isEmpty { return bring(copied, into: folder, moves: moves) }
        guard let part = copiedPart, let data = part.data() else { return NSSound.beep() }
        attempt("ペーストできませんでした") {
            let to = free("ペースト \(Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current)))", part.ext, in: folder)
            try data.write(to: to, options: .withoutOverwriting)
            removeLater([to])
        }
    }

    /// メニューに出す名前。ペーストできる物がない時は nil
    static var pasteTitle: String? {
        let count = copied.count
        if count > 1 { return "\(count)項目をペースト" }
        return count == 1 || copiedPart != nil ? "項目をペースト" : nil
    }

    /// コピーした画像・リンク・文字。Finder と同じように、1つのファイルとして置ける
    private static var copiedPart: (ext: String, data: () -> Data?)? {
        let board = NSPasteboard.general, types = Set(board.types ?? [])
        // パスワード管理アプリが「隠す物」と印を付けた文字は、ファイルに残さない
        guard !types.contains(.init("org.nspasteboard.ConcealedType")) else { return nil }
        for (type, ext) in [(NSPasteboard.PasteboardType.png, ".png"), (.init("public.jpeg"), ".jpeg"), (.init("public.heic"), ".heic"), (.pdf, ".pdf"), (.tiff, ".tiff")] where types.contains(type) { return (ext, { board.data(forType: type) }) }
        if types.contains(.URL) {
            return (".webloc", { board.string(forType: .URL).flatMap { try? PropertyListSerialization.data(fromPropertyList: ["URL": $0], format: .xml, options: 0) } })
        }
        if types.contains(.rtf) { return (".rtf", { board.data(forType: .rtf) }) }
        return types.contains(.string) ? (".txt", { board.string(forType: .string).map { Data($0.utf8) } }) : nil
    }

    static func info(_ urls: [URL]) {
        let board = NSPasteboard(name: .init("DesktopPager.info"))
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        if !NSPerformService("Finder/Show Info", board) { NSSound.beep() }
    }

    /// 選んだ物を、新しいフォルダにまとめる
    static func gather(_ urls: [URL], in folder: URL, _ done: (URL) -> Void) {
        attempt("新規フォルダを作成できませんでした") {
            let made = free("項目の入った新規フォルダ", "", in: folder)
            try fm.createDirectory(at: made, withIntermediateDirectories: false)
            removeLater([made])
            var moved: [(from: URL, to: URL)] = []
            defer { if !moved.isEmpty { moveBack(moved) } }
            for url in urls {
                let to = made.appending(path: url.lastPathComponent)
                try fm.moveItem(at: url, to: to)
                moved.append((to, url))
            }
            done(made)
        }
    }

    static func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map { $0.path(percentEncoded: false) }.joined(separator: "\n"), forType: .string)
    }

    /// まとめて名前を変える。1つでもぶつかる時は、何も変えない
    static func renameAll(_ urls: [URL], _ make: (String, Int) -> String) {
        let pairs = urls.enumerated().map { n, url -> (from: URL, to: URL) in
            let ext = url.hasDirectoryPath || url.pathExtension.isEmpty ? "" : "." + url.pathExtension
            let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            return (url, url.deletingLastPathComponent().appending(path: make(stem, n).replacing("/", with: ":") + ext))
        }.filter { $0.from.lastPathComponent != $0.to.lastPathComponent }
        attempt("名前を変更できませんでした") {
            let names = pairs.map { $0.to.lastPathComponent.lowercased() }
            guard Set(names).count == names.count, !names.contains(where: { $0.isEmpty || $0.hasPrefix(".") }), !pairs.contains(where: { (try? $0.to.checkResourceIsReachable()) == true }) else { throw CocoaError(.fileWriteFileExists) }
            var done: [(from: URL, to: URL)] = []
            defer { if !done.isEmpty { moveBack(done) } }
            for p in pairs { try fm.moveItem(at: p.from, to: p.to); done.append((p.to, p.from)) }
        }
    }

    static func setTags(_ tags: [String], _ urls: [URL]) { attempt("タグを変更できませんでした") { for url in urls { try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey) } } }

    /// iPhone や iPad で撮った物を保存する
    static func save(_ board: NSPasteboard, in folder: URL) -> Bool {
        let kinds: [(NSPasteboard.PasteboardType, String)] = [(.pdf, ".pdf"), (.init("public.jpeg"), ".jpeg"), (.init("public.heic"), ".heic"), (.png, ".png"), (.tiff, ".tiff")]
        guard let (data, ext) = kinds.lazy.compactMap({ k in board.data(forType: k.0).map { ($0, k.1) } }).first else { return false }
        attempt("保存できませんでした") {
            let to = free(ext == ".pdf" ? "書類" : "写真", ext, in: folder)
            try data.write(to: to, options: .withoutOverwriting)
            removeLater([to])
        }
        return true
    }

    static func newFolder(in folder: URL, _ done: (URL) -> Void) {
        attempt("新規フォルダを作成できませんでした") {
            let made = free("名称未設定フォルダ", "", in: folder)
            try fm.createDirectory(at: made, withIntermediateDirectories: false)
            removeLater([made])
            done(made)
        }
    }

    /// 変えられた時は、新しい場所を返す
    @discardableResult
    static func rename(_ url: URL, to text: String) -> URL? {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 「/」は Finder での見え方と、保存される時の文字が違う
        let to = url.deletingLastPathComponent().appending(path: new.replacing("/", with: ":"))
        guard !new.isEmpty, to.lastPathComponent != url.lastPathComponent else { return nil }
        do {
            // 先頭の「.」は、見えなくなるので使わせない
            guard !new.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
            try fm.moveItem(at: url, to: to)
            moveBack([(to, url)])
            return to
        } catch {
            show(error, "名前を変更できませんでした")
            return nil
        }
    }

    /// 別の場所へ移す・写す。同じ名前の物があれば、上書きせずに番号を付ける
    static func bring(_ files: [URL], into folder: URL, moves: Bool) {
        Task {
            var done: [(from: URL, to: URL)] = []
            for file in files {
                let here = file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL
                if moves, here { continue }
                let isFolder = file.hasDirectoryPath, ext = isFolder ? "" : file.pathExtension, stem = ext.isEmpty ? file.lastPathComponent : file.deletingPathExtension().lastPathComponent
                let to = free(here ? stem + "のコピー" : stem, ext.isEmpty ? "" : "." + ext, in: folder)
                // 大きなファイルでも画面が止まらないように、別の所で写す
                let failure = await Task.detached { () -> String? in do { moves ? try FileManager.default.moveItem(at: file, to: to) : try FileManager.default.copyItem(at: file, to: to); return nil } catch { return error.localizedDescription } }.value
                if let failure { show(CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: failure]), "「\(file.lastPathComponent)」を\(moves ? "移動" : "コピー")できませんでした"); break }
                done.append((to, file))
            }
            guard !done.isEmpty else { return }
            if moves { moveBack(done) } else { removeLater(done.map(\.from)) }
        }
    }

    static func compress(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let folder = first.deletingLastPathComponent(), to = free(urls.count == 1 ? first.lastPathComponent : "アーカイブ", ".zip", in: folder), title = "\(subject(urls))を圧縮できませんでした"
        let work = Process()
        if urls.count == 1 {
            work.executableURL = URL(filePath: "/usr/bin/ditto")
            work.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path(percentEncoded: false), to.path(percentEncoded: false)]
        } else {
            work.executableURL = URL(filePath: "/usr/bin/zip")
            work.currentDirectoryURL = folder
            work.arguments = ["-r", "-q", "-y", to.lastPathComponent, "--"] + urls.map { "./" + $0.lastPathComponent }
        }
        work.terminationHandler = { p in
            let isDone = p.terminationStatus == 0
            if !isDone { try? FileManager.default.removeItem(at: to) } // 途中までの物を残さない
            Task { @MainActor in if isDone { removeLater([to]) } else { show(nil, title) } }
        }
        attempt(title) { try work.run() }
    }

    /// 全部に付いているタグだけを「付いている」とみなし、押すと付け外しする
    static func hasTag(_ tag: String, _ urls: [URL]) -> Bool { urls.allSatisfy { tags($0).contains(tag) } }
    static func tags(_ url: URL) -> [String] { var url = url; url.removeAllCachedResourceValues(); return (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? [] }
    static func toggleTag(_ tag: String, _ urls: [URL]) {
        let adds = !hasTag(tag, urls)
        attempt("タグを変更できませんでした") {
            for url in urls {
                let rest = tags(url).filter { $0 != tag }
                try (url as NSURL).setResourceValue(adds ? rest + [tag] : rest, forKey: .tagNamesKey)
            }
        }
    }

    /// 同じ名前の物があれば「名前 2」のように番号を付ける
    static func free(_ name: String, _ ext: String, in folder: URL) -> URL {
        for n in 1... {
            let u = folder.appending(path: (n == 1 ? name : "\(name) \(n)") + ext)
            if (try? u.checkResourceIsReachable()) != true { return u }
        }
        return folder
    }

    private static func attempt(_ title: String, _ work: () throws -> Void) { do { try work() } catch { show(error, title) } }

    private static func show(_ error: Error?, _ title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error?.localizedDescription ?? ""
        NSApp.activate()
        alert.runModal()
    }
}
