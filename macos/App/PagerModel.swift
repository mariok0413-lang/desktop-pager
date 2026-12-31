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
    /// 今ドラッグしているアイコン
    var dragging: String?
    /// デスクトップにも切り替えバーを出すか。Mac はメニューバーから切り替えられるので、最初は出さない
    var showsBar = UserDefaults.standard.bool(forKey: "showsBar") { didSet { UserDefaults.standard.set(showsBar, forKey: "showsBar") } }
    /// 画面の大きさから決まる並べ方
    var area = CGSize(width: 1200, height: 700) { didSet { if area != oldValue, access == .ready { reloadSoon() } } }

    @ObservationIgnored let folder: DesktopFolder
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private var watcher: FolderWatcher?
    /// 前の分け方を読めなかった時は、上書きしない
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var readings = 0
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var pictureDates: [String: Date?] = [:]

    init(folder: DesktopFolder = DesktopFolder(), store: BoardStore = .standard) {
        self.folder = folder
        self.store = store
        do { board = try store.load() } catch { (board, canSave, saveFailed) = (Board(), false, true) }
    }

    /// ページ分けをして、デスクトップに自前のアイコンを出している間
    var isShowing: Bool { access == .ready && board.isOn }
    func items(of page: Page) -> [Item] { page.items.filter { entries[$0.name] != nil } }
    func grid(for page: Page) -> Grid { Grid(size: area, count: items(of: page).count) }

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
            access = .denied
            reloadSoon(after: .seconds(5))
            return
        }
        // 急に全部なくなって見えた時は、フォルダの置き換わりかもしれないので、前の分け方を控えておく
        if read.allSatisfy({ $0.file.name.hasPrefix("/") }), board.pages.contains(where: { $0.items.contains { !$0.isDisk } }) { store.keepCopy() }
        entries = Dictionary(read.map { ($0.file.name, $0) }, uniquingKeysWith: { a, _ in a })
        change { [area] in $0.sync(read.map(\.file), capacity: Grid(size: area).capacity) }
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
            if pictures[name] != nil, pictureDates[name] == entry.changed { continue }
            let made = await DesktopFolder.picture(entry)
            guard entries[name] != nil else { continue }
            pictures[name] = made
            pictureDates[name] = entry.changed
        }
    }

    // MARK: 操作

    private func change(_ work: (inout Board) -> Void) {
        var next = board
        work(&next)
        for page in next.pages where page.items.contains(where: { $0.cell == nil }) { next.settle(grid: Grid(size: area, count: page.items.count)) }
        guard next != board else { return }
        board = next
        guard canSave else { return }
        do { try store.save(next); saveFailed = false } catch { saveFailed = true }
    }

    func go(to index: Int) { change { $0.isOn = true; $0.go(to: index) } }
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
    func move(_ name: String, to id: UUID) { change { $0.move(name, to: id) } }

    /// ページや矢印の上に落とした。その場でドラッグを終わりにして、「重ねて待つとページが開く」が後から動かないようにする
    func drop(_ name: String, to id: UUID) {
        dragging = nil
        move(name, to: id)
    }

    func put(_ name: String, at cell: Cell) {
        let grid = grid(for: board.page)
        change { $0.put(name, at: cell, grid: grid) }
    }

    func open(_ name: String) {
        guard let url = entries[name]?.url else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ name: String) {
        guard let url = entries[name]?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
