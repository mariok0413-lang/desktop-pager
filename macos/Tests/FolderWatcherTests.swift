import Foundation
import Testing

@MainActor
struct FolderWatcherTests {
    @Test func tellsAboutTheFolderButNotDeeper() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString), deep = dir.appending(path: "中/奥")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = dir.appending(path: "a.txt")
        try Data("1".utf8).write(to: file)
        try await Task.sleep(for: .seconds(1.5)) // 作った時の知らせが後から届くのを待つ
        var count = 0
        let watcher = try #require(FolderWatcher(dir) { _ in count += 1 })
        try await Task.sleep(for: .seconds(1))
        count = 0
        try Data("2".utf8).write(to: deep.appending(path: "b.txt"))
        try await Task.sleep(for: .seconds(1.5))
        #expect(count == 0)
        let handle = try FileHandle(forWritingTo: file) // 名前も数も変わらない書き換え
        try handle.write(contentsOf: Data("33".utf8))
        try handle.close()
        try await Task.sleep(for: .seconds(1.5))
        #expect(count > 0)
        count = 0
        try (dir.appending(path: "中") as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey) // フォルダに色を付ける
        try await Task.sleep(for: .seconds(1.5))
        #expect(count > 0)
        withExtendedLifetime(watcher) {}
    }
}
