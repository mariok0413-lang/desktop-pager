import Foundation

/// 分け方を1つのファイルに保存する。
struct BoardStore: Sendable {
    let file: URL

    static var standard: BoardStore {
        BoardStore(file: URL.applicationSupportDirectory.appending(path: "DesktopPager/pages.json"))
    }

    /// 読めない時は、壊れたファイルを消さずに横へ残し、最初の形で始める
    /// 横へ残すこともできない時や、一時的に読めない時は、上書きで消さないようにエラーにする
    func load() throws -> Board {
        guard FileManager.default.fileExists(atPath: file.path) else { return Board() }
        let data = try Data(contentsOf: file)
        if let board = try? JSONDecoder().decode(Board.self, from: data) { return board }
        let kept = file.deletingLastPathComponent().appending(path: "pages-damaged-\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json")
        try FileManager.default.moveItem(at: file, to: kept)
        return Board()
    }

    /// 今の保存を、1つ前の物として残す
    func keepCopy() {
        guard let data = try? Data(contentsOf: file) else { return }
        try? data.write(to: file.deletingLastPathComponent().appending(path: "pages-previous.json"), options: .atomic)
    }

    func save(_ board: Board) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(board).write(to: file, options: .atomic)
    }
}
