import CoreGraphics

/// アイコンの並べ方。座標は左上が原点で、右上から下へ並べる。
struct Grid: Equatable, Sendable {
    static let cell = CGSize(width: 104, height: 112)
    var size: CGSize
    /// 並べきれない時は、入るまで小さくする
    private(set) var scale: CGFloat = 1

    /// Finder の「表示オプション」で選んだアイコンの大きさに合わせる割合。大きくしても、下の名前までマスに収まるようにする
    static func scale(iconSize: CGFloat) -> CGFloat { min(max(1 + (iconSize / 64 - 1) * 0.6, 0.6), 1.8) }

    init(size: CGSize, count: Int = 0, scale: CGFloat = 1) {
        self.size = size
        self.scale = scale
        while columns * rows < count, self.scale > 0.4 { self.scale -= 0.05 }
    }

    var step: CGSize { CGSize(width: Self.cell.width * scale, height: Self.cell.height * scale) }
    var columns: Int { max(1, Int(size.width / step.width)) }
    var rows: Int { max(1, Int(size.height / step.height)) }
    var capacity: Int { columns * rows }

    func frame(_ c: Cell) -> CGRect {
        CGRect(x: size.width - CGFloat(c.column + 1) * step.width, y: CGFloat(c.row) * step.height, width: step.width, height: step.height)
    }

    /// その点にいちばん近いマス
    func cell(at p: CGPoint) -> Cell {
        Cell(column: min(max(Int(((size.width - p.x) / step.width).rounded(.down)), 0), columns - 1),
             row: min(max(Int((p.y / step.height).rounded(.down)), 0), rows - 1))
    }

    /// 覚えている場所を守り、重なった物・はみ出した物・まだ決まっていない物を空きへ入れる
    func places(of items: [Item]) -> [String: Cell] {
        var used = Set<Cell>(), result: [String: Cell] = [:]
        for item in items {
            if let c = item.cell, c.column >= 0, c.row >= 0, c.column < columns, c.row < rows, used.insert(c).inserted { result[item.name] = c }
        }
        var next = 0
        for item in items where result[item.name] == nil {
            var c: Cell
            repeat { c = Cell(column: next / rows, row: next % rows); next += 1 } while !used.insert(c).inserted
            result[item.name] = c
        }
        return result
    }
}

/// ドラッグ中だけ、画面の上に出すページの一覧
enum StripGeometry {
    static let chip: CGFloat = 38
    /// 名前はメニューバーのすぐ下に並べる。画面の一番上まで物を運ぶと、Mac がミッションコントロールを開いてしまうため。
    static func height(menuBar: CGFloat, notch: CGFloat) -> CGFloat {
        max(notch, menuBar, 24) + chip + 12
    }
}

/// デスクトップに置くバーの場所
enum DockSpace {
    /// 画面の下の縁から空けておく高さ。自動で隠している時も、出てきた時の大きさの分を空ける。
    static func bottom(screen: CGRect, visible: CGRect, isAtBottom: Bool, hides: Bool, tile: CGFloat) -> CGFloat {
        let shown = max(visible.minY - screen.minY, 0)
        return isAtBottom && hides ? max(shown, tile + 28) : shown
    }

    /// 使える範囲からはみ出さない所に収める
    static func barFrame(center: CGPoint, size: CGSize, in area: CGRect) -> CGRect {
        let area = area.insetBy(dx: 6, dy: 0)
        return CGRect(x: max(area.minX, min(center.x - size.width / 2, area.maxX - size.width)).rounded(),
                      y: max(area.minY, min(center.y - size.height / 2, area.maxY - size.height)).rounded(), width: size.width, height: size.height)
    }
}
