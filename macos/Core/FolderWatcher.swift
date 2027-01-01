import Foundation

/// フォルダのすぐ下で、物が増えた・減った・中身が変わったことを知らせる。もっと奥の変化は知らせない。
/// すぐ下のフォルダに色やタグ、アイコンを付けた時は、そのフォルダの名前で知らせが届くので、それも受け取る。
@MainActor
final class FolderWatcher {
    private let root: String
    private let changed: (_ isReplaced: Bool) -> Void
    private nonisolated(unsafe) var stream: FSEventStreamRef?

    init?(_ folder: URL, changed: @escaping (_ isReplaced: Bool) -> Void) {
        guard let real = realpath(folder.path(percentEncoded: false), nil) else { return nil }
        defer { free(real) }
        root = String(cString: real)
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            let flags = (0..<count).map { flags[$0] }, address = UInt(bitPattern: info)
            MainActor.assumeIsolated {
                Unmanaged<FolderWatcher>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeUnretainedValue().receive(paths, flags)
            }
        }, &context, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, FSEventStreamCreateFlags(flags))
        guard let stream else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else { return nil }
    }

    private func receive(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        let isReplaced = flags.contains { Int($0) & kFSEventStreamEventFlagRootChanged != 0 }
        let isLost = flags.contains { Int($0) & kFSEventStreamEventFlagMustScanSubDirs != 0 }
        if isReplaced || isLost || paths.contains(where: isNear) { changed(isReplaced) }
    }

    private func isNear(_ path: String) -> Bool {
        let path = path.hasSuffix("/") ? String(path.dropLast()) : path
        return path == root || (path as NSString).deletingLastPathComponent == root
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
