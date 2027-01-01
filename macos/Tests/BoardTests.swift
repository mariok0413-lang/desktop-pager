import CoreGraphics
import Foundation
import Testing

private func file(_ name: String, _ number: UInt64? = nil) -> DesktopFile { DesktopFile(name: name, number: number) }
private func names(_ page: Page) -> [String] { page.items.map(\.name) }

struct BoardTests {
    private let grid = Grid(size: CGSize(width: 1040, height: 560)) // 10列5段

    private func board(_ pages: [String]...) -> Board {
        var b = Board()
        for (n, items) in pages.enumerated() {
            if n > 0 { b.addPage(name: "P\(n)") }
            b.sync(b.pages.flatMap { $0.items.map { file($0.name) } } + items.map { file($0) }, capacity: 100)
        }
        return b
    }

    @Test func newFilesGoToTheOpenPage() {
        var b = board(["a"], ["b"])
        b.go(to: 0)
        b.sync([file("a"), file("b"), file("c")], capacity: 100)
        #expect(b.pages.map(names) == [["a", "c"], ["b"]])
    }

    /// 最初のページは本物のデスクトップなので、いくつでも入る
    @Test func overflowGoesBackToTheFirstPage() {
        var b = Board()
        b.sync((0..<25).map { file("f\($0)") }, capacity: 10)
        #expect(b.pages.map(\.items.count) == [25])
        b.addPage()
        b.sync((0..<40).map { file("f\($0)") }, capacity: 10)
        #expect(b.pages.map(\.items.count) == [30, 10])
    }

    @Test func puttingSeveralKeepsTheirShape() {
        var b = board(["a", "b", "c", "d"])
        b.settle(grid: grid)
        b.put(["b", "c"], lead: "b", at: Cell(column: 3, row: 2), grid: grid)
        let places = grid.places(of: b.page.items)
        #expect(places["b"] == Cell(column: 3, row: 2) && places["c"] == Cell(column: 3, row: 3))
        #expect(places["a"] == Cell(column: 0, row: 0) && places["d"] == Cell(column: 0, row: 3))
        // 先に別の物がある所や、画面の外になる所は、近くの空きへ
        b.put(["b", "c"], lead: "b", at: Cell(column: 0, row: 4), grid: grid)
        let next = grid.places(of: b.page.items)
        #expect(next["b"] == Cell(column: 0, row: 4) && next["a"] == Cell(column: 0, row: 0) && next["d"] == Cell(column: 0, row: 3))
        #expect(Set(next.values).count == 4 && next.values.allSatisfy { $0.row < 5 && $0.column < 10 })
    }

    @Test func removedFilesDisappearAndRenamedOnesStay() {
        var b = Board()
        b.sync([file("a", 1), file("b", 2), file("c", 3)], capacity: 100)
        b.settle(grid: grid)
        let place = b.page.items[1].cell
        b.addPage()
        b.sync([file("a", 1), file("新しい名前", 2)], capacity: 100)
        #expect(names(b.pages[0]) == ["a", "新しい名前"])
        #expect(b.pages[0].items[1].cell == place)
        #expect(b.pages[1].items.isEmpty)
    }

    @Test func disksComeBackToTheirPage() {
        var b = board(["a"], ["/Volumes/USB"])
        b.go(to: 0)
        b.sync([file("a")], capacity: 100)
        b.sync([file("a"), file("/Volumes/USB")], capacity: 100)
        #expect(names(b.pages[1]) == ["/Volumes/USB"])
    }

    @Test func anotherDiskWithTheSameNumberDoesNotTakeThePlace() {
        var b = board(["a"], ["/Volumes/USB"])
        b.sync([file("a"), file("/Volumes/USB", 2)], capacity: 100)
        b.go(to: 0)
        b.sync([file("a"), file("/Volumes/別", 2)], capacity: 100)
        #expect(names(b.pages[0]) == ["a", "/Volumes/別"] && names(b.pages[1]) == ["/Volumes/USB"])
    }

    @Test func pagesWrapAround() {
        var b = board(["a"], ["b"], ["c"])
        b.go(to: 3); #expect(b.current == 0)
        b.go(to: -1); #expect(b.current == 2)
    }

    @Test(arguments: [(0, 0, [["a"], ["b"], ["c"]], 0), (1, 1, [["a", "b"], ["c"]], 0), (2, 0, [["a", "c"], ["b"]], 0), (2, 2, [["a", "c"], ["b"]], 1)])
    func removingAPageKeepsItsIcons(remove: Int, open: Int, expected: [[String]], current: Int) {
        var b = board(["a"], ["b"], ["c"])
        b.go(to: open)
        b.removePage(b.pages[remove].id)
        #expect(b.pages.map(names) == expected)
        #expect(b.current == current)
    }

    @Test func theLastPageStays() {
        var b = board(["a"])
        b.removePage(b.page.id)
        #expect(b.pages.map(names) == [["a"]])
    }

    @Test func reorderingKeepsTheOpenPage() {
        var b = board(["a"], ["b"], ["c"])
        b.go(to: 1)
        b.movePage(b.pages[2].id, to: 0)
        #expect(b.pages.map(names) == [["a"], ["c"], ["b"]])
        #expect(names(b.page) == ["b"])
        b.movePage(b.pages[0].id, to: 2)
        #expect(b.pages.map(names) == [["a"], ["c"], ["b"]])
    }

    @Test func editing() {
        var b = Board()
        b.edit(b.page.id, name: "  仕事 ", color: 99)
        #expect(b.page.name == "仕事" && b.page.color == Board.colors - 1)
        b.edit(b.page.id, name: " ", color: 1)
        #expect(b.page.name == "仕事" && b.page.color == 1)
    }

    @Test func puttingOnAnotherIconSwapsThem() {
        var b = board(["a", "b", "c"])
        b.settle(grid: grid)
        b.put("a", at: Cell(column: 0, row: 2), grid: grid)
        #expect(grid.places(of: b.page.items) == ["a": Cell(column: 0, row: 2), "b": Cell(column: 0, row: 1), "c": Cell(column: 0, row: 0)])
    }

    @Test func puttingFromAnotherPageKeepsEveryPlaceUnique() {
        var b = board(["a", "b"], ["c"])
        b.go(to: 0)
        b.put("c", at: Cell(column: 0, row: 0), grid: grid)
        #expect(names(b.page) == ["a", "b", "c"])
        #expect(b.pages[1].items.isEmpty)
        #expect(Set(b.page.items.compactMap(\.cell)).count == 3)
        #expect(b.page.items[2].cell == Cell(column: 0, row: 0))
    }

    @Test func arrangingFillsFromTheTopRight() {
        var board = Board()
        board.sync(["a", "b", "c"].map { DesktopFile(name: $0, number: nil) }, capacity: 10)
        let grid = Grid(size: CGSize(width: 208, height: 224))
        board.put("a", at: Cell(column: 1, row: 1), grid: grid)
        board.arrange(["c", "a", "b"], grid: grid)
        let places = grid.places(of: board.page.items)
        #expect(places["c"] == Cell(column: 0, row: 0) && places["a"] == Cell(column: 0, row: 1) && places["b"] == Cell(column: 1, row: 0))
    }

    @Test func savingAndDamagedFiles() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = BoardStore(file: dir.appending(path: "pages.json"))
        #expect(try store.load().pages.count == 1)
        var b = board(["a"], ["b"])
        b.isOn = false
        try store.save(b)
        #expect(try store.load() == b)
        try Data("{".utf8).write(to: store.file)
        #expect(try store.load().pages.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasPrefix("pages-damaged-") })
        try Data(#"{"pages":[],"current":4,"isOn":true}"#.utf8).write(to: store.file)
        #expect(try store.load().pages.count == 1)
        // 読めないだけの時は、新しい物と取り違えない
        try FileManager.default.createDirectory(at: store.file, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try store.load() }
    }
}

struct GridTests {
    @Test func startsAtTheTopRightAndGoesDown() {
        let g = Grid(size: CGSize(width: 1040, height: 560))
        #expect(g.columns == 10 && g.rows == 5)
        #expect(g.frame(Cell(column: 0, row: 0)).maxX == 1040)
        for c in [Cell(column: 0, row: 0), Cell(column: 9, row: 4), Cell(column: 3, row: 2)] {
            let f = g.frame(c)
            #expect(g.cell(at: CGPoint(x: f.midX, y: f.midY)) == c)
        }
        #expect(g.cell(at: CGPoint(x: -50, y: 9999)) == Cell(column: 9, row: 4))
    }

    @Test func shrinksWhenThereAreTooMany() {
        let g = Grid(size: CGSize(width: 1040, height: 560), count: 80)
        #expect(g.scale < 1 && g.capacity >= 80)
    }

    @Test func placesOutsideTheScreenComeBack() {
        let g = Grid(size: CGSize(width: 208, height: 224)) // 2列2段
        let items = [Item(name: "a", cell: Cell(column: 8, row: 0)), Item(name: "b", cell: Cell(column: 0, row: 0)), Item(name: "c", cell: Cell(column: 0, row: 0))]
        let places = g.places(of: items)
        #expect(Set(places.values).count == 3)
        #expect(places["b"] == Cell(column: 0, row: 0))
        #expect(places.values.allSatisfy { $0.column < 2 && $0.row < 2 })
    }

    @Test func theNameStaysAboveAHiddenDock() {
        let s = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let shown = CGRect(x: 0, y: 80, width: 1000, height: 690), hidden = CGRect(x: 0, y: 0, width: 1000, height: 770)
        #expect(DockSpace.bottom(screen: s, visible: shown, isAtBottom: true, hides: false, tile: 52) == 80)
        #expect(DockSpace.bottom(screen: s, visible: hidden, isAtBottom: true, hides: true, tile: 52) == 80)
        #expect(DockSpace.bottom(screen: s, visible: hidden, isAtBottom: false, hides: true, tile: 52) == 0)
    }

    @Test func theBarStaysInside() {
        let area = CGRect(x: 0, y: 30, width: 1000, height: 700), size = CGSize(width: 200, height: 38)
        #expect(DockSpace.barFrame(center: CGPoint(x: 500, y: 300), size: size, in: area) == CGRect(x: 400, y: 281, width: 200, height: 38))
        #expect(DockSpace.barFrame(center: CGPoint(x: 9999, y: 9999), size: size, in: area) == CGRect(x: 794, y: 692, width: 200, height: 38))
        #expect(DockSpace.barFrame(center: CGPoint(x: -9, y: -9), size: size, in: area) == CGRect(x: 6, y: 30, width: 200, height: 38))
    }

    @Test func theStripAvoidsTheNotch() {
        #expect(StripGeometry.height(menuBar: 30, notch: 0) == 80)
        #expect(StripGeometry.height(menuBar: 38, notch: 38) == 88)
    }

    @Test func iconSizeFollowsFinder() {
        #expect(Grid.scale(iconSize: 64) == 1)
        #expect(Grid.scale(iconSize: 128) == 1.6)
        #expect(Grid(size: CGSize(width: 1000, height: 1000), count: 1, scale: 1.6).columns == 6)
    }
}
