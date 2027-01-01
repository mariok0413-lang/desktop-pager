import Foundation

/// アイコンを置くマス。Mac の並びに合わせて、右上から数える。
struct Cell: Codable, Hashable, Sendable {
    var column: Int
    var row: Int
}

/// デスクトップにある1つのファイル。名前が変わっても同じ物だと分かるように、番号も持つ。
struct DesktopFile: Equatable, Sendable {
    /// デスクトップの物は名前だけ、つないだディスクは「/Volumes/…」
    var name: String
    var number: UInt64?
}

struct Item: Codable, Equatable, Sendable {
    var name: String
    var number: UInt64?
    var cell: Cell?

    /// 外したディスクは、次につないだ時に同じページへ戻せるように覚えておく
    var isDisk: Bool { name.hasPrefix("/") }
}

struct Page: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var color: Int
    var items: [Item] = []
}

/// アイコンの分け方。最初のページは本物のデスクトップで、全部のアイコンが見える。ほかのページに入れた物だけを、そのページに覚える。
/// 最初のページの items は「どのページにも入れていない物」。覚えておくのは「どのページに見せるか」だけで、ファイルそのものは動かさない。
struct Board: Codable, Equatable, Sendable {
    static let colors = 6
    static let nameLimit = 20

    private(set) var pages: [Page]
    private(set) var current = 0
    var isOn = true

    init() { pages = [Page(name: "デスクトップ", color: 0)] }

    var page: Page { pages[current] }

    /// 書き換えられたり壊れたりした中身でも、動く形に直してから使う
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pages = try values.decode([Page].self, forKey: .pages)
        guard !pages.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .pages, in: values, debugDescription: "ページがない")
        }
        current = min(max(try values.decode(Int.self, forKey: .current), 0), pages.count - 1)
        isOn = try values.decode(Bool.self, forKey: .isOn)
    }

    // MARK: ページ

    /// 端まで行ったら、反対側へ回る
    mutating func go(to index: Int) {
        current = ((index % pages.count) + pages.count) % pages.count
    }

    @discardableResult
    mutating func addPage(name: String = "新しいページ") -> Page {
        let page = Page(name: name, color: pages.count % Self.colors)
        pages.append(page)
        current = pages.count - 1
        return page
    }

    mutating func edit(_ id: UUID, name: String, color: Int) {
        guard let n = index(of: id) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { pages[n].name = String(name.prefix(Self.nameLimit)) }
        pages[n].color = min(max(color, 0), Self.colors - 1)
    }

    /// 中身は最初のページに戻す。最初のページは消せない。
    mutating func removePage(_ id: UUID) {
        guard let n = index(of: id), n > 0 else { return }
        let shown = pages[current].id
        let neighbor = pages[n - 1].id
        let items = pages.remove(at: n).items.map { Item(name: $0.name, number: $0.number) }
        pages[0].items += items
        current = index(of: shown == id ? neighbor : shown) ?? 0
    }

    /// 最初のページは、いつも一番上
    mutating func movePage(_ id: UUID, to place: Int) {
        guard let n = index(of: id), n > 0 else { return }
        let shown = pages[current].id
        let page = pages.remove(at: n)
        pages.insert(page, at: min(max(place, 1), pages.count))
        current = index(of: shown) ?? 0
    }

    // MARK: アイコン

    /// 今あるファイルに合わせる。新しい物は開いているページへ、いっぱいなら最初のページへ入れる。
    mutating func sync(_ files: [DesktopFile], capacity: Int) {
        let capacity = max(capacity, 1)
        var left = Dictionary(files.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var gone: [(page: Int, item: Int)] = []
        for p in pages.indices {
            for i in pages[p].items.indices {
                if let file = left.removeValue(forKey: pages[p].items[i].name) {
                    pages[p].items[i].number = file.number
                } else {
                    gone.append((p, i))
                }
            }
        }
        // 名前だけが変わった物は、同じ場所に残す。ディスクの番号は別の物とも重なるので使わない
        var byNumber = Dictionary(left.values.filter { !$0.name.hasPrefix("/") }.compactMap { f in f.number.map { ($0, f.name) } }, uniquingKeysWith: { a, _ in a })
        var lost: [Int: Set<Int>] = [:]
        for (p, i) in gone {
            let item = pages[p].items[i]
            if !item.isDisk, let number = item.number, let name = byNumber.removeValue(forKey: number) {
                left[name] = nil
                pages[p].items[i].name = name
            } else if !item.isDisk {
                lost[p, default: []].insert(i)
            }
        }
        for (p, items) in lost {
            pages[p].items = pages[p].items.enumerated().filter { !items.contains($0.offset) }.map(\.element)
        }
        for file in files where left[file.name] != nil {
            left[file.name] = nil
            pages[current > 0 && pages[current].items.count >= capacity ? 0 : current].items.append(Item(name: file.name, number: file.number))
        }
    }

    mutating func move(_ name: String, to id: UUID) {
        guard let from = pages.firstIndex(where: { $0.items.contains { $0.name == name } }),
              let to = index(of: id), from != to, let i = pages[from].items.firstIndex(where: { $0.name == name }) else { return }
        var item = pages[from].items.remove(at: i)
        item.cell = nil
        pages[to].items.append(item)
    }

    /// 開いているページのマスへ置く。先に別の物があれば、場所を入れ替える。
    mutating func put(_ name: String, at cell: Cell, grid: Grid) {
        let old = grid.places(of: page.items)[name]
        move(name, to: page.id)
        // 今見えている並びを、そのまま覚える
        for (n, c) in grid.places(of: page.items) {
            if let i = pages[current].items.firstIndex(where: { $0.name == n }) { pages[current].items[i].cell = c }
        }
        guard let i = pages[current].items.firstIndex(where: { $0.name == name }) else { return }
        if let other = pages[current].items.firstIndex(where: { $0.cell == cell && $0.name != name }) {
            pages[current].items[other].cell = old ?? pages[current].items[i].cell
        }
        pages[current].items[i].cell = cell
    }

    /// まとめて持った物を、並びの形を保ったまま置く。lead は、つかんでいた物。先に別の物がある所は避けて、近くの空きに入れる。
    mutating func put(_ names: [String], lead: String, at cell: Cell, grid: Grid) {
        guard names.count > 1 else { return put(lead, at: cell, grid: grid) }
        let old = grid.places(of: page.items)
        for name in names { move(name, to: page.id) }
        for i in pages[current].items.indices { pages[current].items[i].cell = names.contains(pages[current].items[i].name) ? nil : old[pages[current].items[i].name] }
        var used = Set(pages[current].items.compactMap(\.cell))
        let all = (0..<grid.capacity).map { Cell(column: $0 / grid.rows, row: $0 % grid.rows) }
        for name in [lead] + names.filter({ $0 != lead }) {
            guard let i = pages[current].items.firstIndex(where: { $0.name == name }) else { continue }
            var want = cell
            if let own = old[name], let base = old[lead] { want = Cell(column: own.column + cell.column - base.column, row: own.row + cell.row - base.row) }
            func far(_ c: Cell) -> Int { (c.column - want.column) * (c.column - want.column) + (c.row - want.row) * (c.row - want.row) }
            guard let free = all.filter({ !used.contains($0) }).min(by: { far($0) < far($1) }) else { continue }
            used.insert(free)
            pages[current].items[i].cell = free
        }
    }

    /// 開いているページの物を、渡した順に右上から並べる。順に入っていない物（外したディスクなど）は、空いた所へ
    mutating func arrange(_ names: [String], grid: Grid) {
        for i in pages[current].items.indices { pages[current].items[i].cell = nil }
        for (n, name) in names.prefix(grid.capacity).enumerated() {
            if let i = pages[current].items.firstIndex(where: { $0.name == name }) { pages[current].items[i].cell = Cell(column: n / grid.rows, row: n % grid.rows) }
        }
    }

    /// 場所の決まっていない物に、空いているマスを割り当てる
    mutating func settle(grid: Grid) {
        for p in pages.indices {
            let places = grid.places(of: pages[p].items)
            for i in pages[p].items.indices where pages[p].items[i].cell == nil { pages[p].items[i].cell = places[pages[p].items[i].name] }
        }
    }

    private func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }
}
