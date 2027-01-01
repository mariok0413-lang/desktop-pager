import AppKit

/// 動作ログ。うまく動かなかった時に、何がどの順に起きたかを後から確かめるための記録。
/// 普段は何も書かない。設定でオンにした間だけ書く。
/// このコンピューターの中だけに残し、どこにも送らない。ファイル・ページ・アプリの名前や、打った文字は書かない
enum ActionLog {
    static let file: URL = {
        #if DEBUG
        // 確認用のフォルダで動かしている時は、本当の記録を汚さない
        if let folder = ProcessInfo.processInfo.environment["DESKTOPPAGER_FOLDER"] { return URL(filePath: folder + "-log.txt") }
        #endif
        return URL.applicationSupportDirectory.appending(path: "DesktopPager/log.txt")
    }()
    private static let key = "actionLog"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key); if newValue { start() } }
    }
    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
    private static let limit = 200_000
    private static let stamp = Date.ISO8601FormatStyle(dateSeparator: .dash, dateTimeSeparator: .space, timeSeparator: .colon, timeZoneSeparator: .omitted, includingFractionalSeconds: true, timeZone: .current)
    private static let queue = DispatchQueue(label: "log", qos: .utility)

    static func write(_ text: String) {
        #if DEBUG
        NSLog("%@", "動作：" + text)
        #endif
        guard isOn else { return }
        let now = Date.now
        queue.async {
            let line = Data("\(now.formatted(stamp)) \(text)\n".utf8)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let handle = try? FileHandle(forWritingTo: file) else { return _ = try? line.write(to: file) }
            defer { try? handle.close() }
            guard let end = try? handle.seekToEnd() else { return }
            try? handle.write(contentsOf: line)
            // 大きくなったら、古い方の半分を消す
            guard end > limit, let all = try? Data(contentsOf: file) else { return }
            let rest = all.suffix(limit / 2), start = rest.firstIndex(of: 10).map { rest.index(after: $0) } ?? rest.startIndex
            try? rest[start...].write(to: file, options: .atomic)
        }
    }

    /// 何の版で、どの Mac で書き始めたか
    static func start() {
        let info = Bundle.main.infoDictionary
        write("記録を開始 \(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? "")) \(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    /// 終わる直前に、書き残しがないようにする
    static func flush() { queue.sync {} }

    /// Finder で見せる
    static func reveal() {
        flush()
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}
