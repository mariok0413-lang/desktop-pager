import AppKit
import Observation

@MainActor @Observable
final class PagerModel {
    enum Access { case checking, denied, ready }

    private(set) var board: Board
    private(set) var entries: [String: DesktopFolder.Entry] = [:]
    private(set) var pictures: [String: NSImage] = [:]
    private(set) var access = Access.checking
    private(set) var saveFailed = false
    /// 名前と色を編集中のページ
    var editing: UUID?
    /// 今ドラッグしているアイコン。先頭が、つかんでいる物
    var dragging: [String] = []
    /// デスクトップにも切り替えバーを出すか。Mac はメニューバーから切り替えられるので、最初は出さない
    var showsBar = UserDefaults.standard.bool(forKey: "showsBar") { didSet { UserDefaults.standard.set(showsBar, forKey: "showsBar") } }
    /// 画面の大きさから決まる並べ方
    var area = CGSize(width: 1200, height: 700) { didSet { if area != oldValue, access == .ready { reloadSoon() } } }

    private(set) var iconScale = PagerModel.finderScale()

    @ObservationIgnored let folder: DesktopFolder
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private var watcher: FolderWatcher?
    /// 前の分け方を読めなかった時は、上書きしない
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var readings = 0
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var pictureDates: [String: Date?] = [:]
    @ObservationIgnored private var pictureScale: CGFloat = 1

    init(folder: DesktopFolder = DesktopFolder(), store: BoardStore = .standard) {
        self.folder = folder
        self.store = store
        do { board = try store.load() } catch { (board, canSave, saveFailed) = (Board(), false, true) }
    }

    /// ページ分けをしている間
    var isPaging: Bool { access == .ready && board.isOn }
    /// 自前のアイコンを出している間。最初のページでは、本物のデスクトップをそのまま見せる
    var isShowing: Bool { isPaging && board.current > 0 }
    /// 最初のページには、ほかのページに入れた物も見える
    func count(of page: Page) -> Int { page.id == board.pages[0].id ? entries.count : items(of: page).count }
    func items(of page: Page) -> [Item] { page.items.filter { entries[$0.name] != nil } }
    func grid(for page: Page) -> Grid { Grid(size: area, count: items(of: page).count, scale: iconScale) }

    func start() async {
        await reload()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadSoon() }
            })
        }
    }

    func reload() async {
        let folder = folder
        readings += 1
        let turn = readings
        let read = await Task.detached { try? folder.read() }.value
        guard turn == readings else { return } // 後から始めた読み込みの方が新しい
        guard let read else {
            // 使っている途中で読めなくなった時も、分け方は消さずに待つ。許可されたら自分で気づく
            if access != .denied { ActionLog.write("デスクトップを読めない") }
            access = .denied
            reloadSoon(after: .seconds(5))
            return
        }
        // 急に全部なくなって見えた時は、フォルダの置き換わりかもしれないので、前の分け方を控えておく
        if read.allSatisfy({ $0.file.name.hasPrefix("/") }), board.pages.contains(where: { $0.items.contains { !$0.isDisk } }) { store.keepCopy() }
        entries = Dictionary(read.map { ($0.file.name, $0) }, uniquingKeysWith: { a, _ in a })
        change { [area] in $0.sync(read.map(\.file), capacity: Grid(size: area).capacity) }
        if access != .ready { ActionLog.write("デスクトップを読めた \(read.count)個") }
        access = .ready
        watch()
        await loadPictures(read)
    }

    private func reloadSoon(after wait: Duration = .milliseconds(250)) {
        reading?.cancel()
        reading = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            await reload()
        }
    }

    private func watch() {
        guard watcher == nil else { return }
        watcher = FolderWatcher(folder.url) { [weak self] isReplaced in
            if isReplaced { self?.watcher = nil } // フォルダごと替わった時は、読み直してから見張り直す
            self?.reloadSoon()
        }
    }

    private func loadPictures(_ read: [DesktopFolder.Entry]) async {
        pictures = pictures.filter { entries[$0.key] != nil }
        let open = Set(board.page.items.map(\.name))
        // 今見えているページから先に読む
        for entry in read.sorted(by: { open.contains($0.file.name) && !open.contains($1.file.name) }) {
            let name = entry.file.name
            if pictures[name] != nil, pictureDates[name] == entry.changed, pictureScale == iconScale { continue }
            let made = await DesktopFolder.picture(entry, side: 64 * max(1, iconScale))
            guard entries[name] != nil else { continue }
            pictures[name] = made
            pictureDates[name] = entry.changed
        }
        pictureScale = iconScale
    }

    // MARK: 操作

    private func change(_ work: (inout Board) -> Void) {
        var next = board
        work(&next)
        for page in next.pages where page.items.contains(where: { $0.cell == nil }) { next.settle(grid: Grid(size: area, count: page.items.count, scale: iconScale)) }
        guard next != board else { return }
        if next.current != board.current || next.isOn != board.isOn || next.pages.count != board.pages.count { ActionLog.write("ページ \(next.current + 1)/\(next.pages.count) ページ分け=\(next.isOn)") }
        board = next
        guard canSave else { return }
        do { try store.save(next); saveFailed = false } catch { saveFailed = true; ActionLog.write("分け方を保存できなかった") }
    }

    /// Finder で選んだアイコンの大きさ。2ページ目からのアイコンも同じにする
    private static func finderScale() -> CGFloat {
        CFPreferencesAppSynchronize("com.apple.finder" as CFString)
        let view = CFPreferencesCopyAppValue("DesktopViewSettings" as CFString, "com.apple.finder" as CFString) as? [String: Any]
        return Grid.scale(iconSize: ((view?["IconViewSettings"] as? [String: Any])?["iconSize"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 64)
    }

    func followFinder() {
        let new = Self.finderScale()
        if new != iconScale { iconScale = new; reloadSoon() }
    }

    func go(to index: Int) { followFinder(); change { $0.isOn = true; $0.go(to: index) } }
    func step(_ by: Int) { go(to: board.current + by) }
    func setOn(_ on: Bool) { change { $0.isOn = on } }

    func addPage() {
        change { $0.isOn = true; $0.addPage() }
        editing = board.page.id
    }

    func edit(_ id: UUID, name: String, color: Int) {
        change { $0.edit(id, name: name, color: color) }
        editing = nil
    }

    func removePage(_ id: UUID) {
        change { $0.removePage(id) }
        editing = nil
    }

    func movePage(_ id: UUID, to place: Int) { change { $0.movePage(id, to: place) } }
    func move(_ names: [String], to id: UUID) { change { for name in names { $0.move(name, to: id) } } }

    /// ページや矢印の上に落とした。その場でドラッグを終わりにして、「重ねて待つとページが開く」が後から動かないようにする
    func drop(to id: UUID) {
        let names = dragging
        dragging = []
        move(names, to: id)
    }

    func put(_ names: [String], at cell: Cell) {
        guard let lead = names.first else { return }
        let grid = grid(for: board.page)
        change { $0.put(names, lead: lead, at: cell, grid: grid) }
    }

    enum Order: String, CaseIterable { case name = "名前", kind = "種類", changed = "変更日", created = "作成日", size = "サイズ" }

    /// 開いているページのアイコンを、右上から順に並べ直す
    func arrange(by order: Order) {
        let keys: Set<URLResourceKey> = [.localizedTypeDescriptionKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]
        let list = items(of: board.page).compactMap { item in entries[item.name].map { ($0, try? $0.url.resourceValues(forKeys: keys)) } }
        func byName(_ a: DesktopFolder.Entry, _ b: DesktopFolder.Entry) -> Bool { a.label.localizedStandardCompare(b.label) == .orderedAscending }
        func newer(_ a: Date?, _ b: Date?) -> Bool? { a == b ? nil : (a ?? .distantPast) > (b ?? .distantPast) }
        let sorted = list.sorted { a, b in
            let isFirst: Bool? = switch order {
            case .name: nil
            case .kind: a.1?.localizedTypeDescription == b.1?.localizedTypeDescription ? nil : (a.1?.localizedTypeDescription ?? "").localizedStandardCompare(b.1?.localizedTypeDescription ?? "") == .orderedAscending
            case .changed: newer(a.1?.contentModificationDate, b.1?.contentModificationDate)
            case .created: newer(a.1?.creationDate, b.1?.creationDate)
            case .size: a.1?.fileSize == b.1?.fileSize ? nil : (a.1?.fileSize ?? -1) > (b.1?.fileSize ?? -1)
            }
            return isFirst ?? byName(a.0, b.0)
        }
        let grid = grid(for: board.page)
        change { $0.arrange(sorted.map(\.0.file.name), grid: grid) }
    }

    /// 壁紙のメニューで作ったフォルダを、右クリックした所へ置く。先に別の物があれば、空いている所のままにする
    func placeNew(_ url: URL, at cell: Cell?, then: @escaping @MainActor (String) -> Void = { _ in }) {
        Task {
            await reload()
            let name = url.lastPathComponent
            guard let item = board.page.items.first(where: { $0.name == name || $0.number != nil && $0.number == (try? url.resourceValues(forKeys: [.fileIdentifierKey]))?.fileIdentifier }) else { return }
            defer { then(item.name) }
            guard let cell, !grid(for: board.page).places(of: items(of: board.page)).values.contains(cell) else { return }
            put([item.name], at: cell)
        }
    }

    func url(_ name: String) -> URL? { entries[name]?.url }

    /// ドラッグされてきた物のうち、デスクトップにある物の名前
    func names(in board: NSPasteboard) -> [String] {
        let urls = Set((board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map { $0.standardizedFileURL.path(percentEncoded: false) })
        return urls.isEmpty ? [] : entries.filter { urls.contains($0.value.url.standardizedFileURL.path(percentEncoded: false)) }.map(\.key).sorted()
    }

    func open(_ names: [String]) { names.compactMap(url).forEach { NSWorkspace.shared.open($0) } }

}
