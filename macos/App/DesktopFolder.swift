import AppKit
import QuickLookThumbnailing

/// デスクトップにある物の読み取り。中身は読まず、名前とアイコンだけを使う。
struct DesktopFolder: Sendable {
    struct Entry: Sendable {
        var url: URL
        var label: String
        var file: DesktopFile
        /// 中身か見た目（タグ、色、付けたアイコン）が変わった時刻
        var changed: Date?
        var showsPreview: Bool
        var tags: [String] = []
        var isInCloud = false
    }

    var url = URL.desktopDirectory
    var includesDisks = true

    private static let keys: Set<URLResourceKey> = [
        .localizedNameKey, .fileIdentifierKey, .attributeModificationDateKey, .isRegularFileKey, .isAliasFileKey, .isHiddenKey, .tagNamesKey, .ubiquitousItemDownloadingStatusKey,
    ]

    /// 許可がない時や読めない時は、エラーにする（空のデスクトップと取り違えないように）
    func read() throws -> [Entry] {
        let fm = FileManager.default
        var entries = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(Self.keys), options: .skipsHiddenFiles)
            .map { Self.entry($0, name: $0.lastPathComponent) }
            .sorted { $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending }
        if includesDisks { entries = disks() + entries }
        return entries
    }

    /// Finder の設定でデスクトップに出すことになっているディスク
    private func disks() -> [Entry] {
        let finder = UserDefaults(suiteName: "com.apple.finder")
        func shows(_ key: String, _ normal: Bool) -> Bool { finder?.object(forKey: key) as? Bool ?? normal }
        let keys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []).compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let wanted = if v.volumeIsLocal == false { shows("ShowMountedServersOnDesktop", false) }
                else if v.volumeIsInternal == true, v.volumeIsEjectable != true { shows("ShowHardDrivesOnDesktop", false) }
                else if v.volumeIsRemovable == true, v.volumeIsInternal != false { shows("ShowRemovableMediaOnDesktop", true) }
                else { shows("ShowExternalHardDrivesOnDesktop", true) }
            return wanted ? Self.entry(url, name: url.path(percentEncoded: false)) : nil
        }
    }

    static func isInCloud(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .notDownloaded }

    /// 「情報を見る」で、自分のアイコンを貼り付けてあるか。その時は中身の縮小ではなく、そのアイコンを出す
    private static func hasOwnIcon(_ url: URL) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        return getxattr(url.path(percentEncoded: false), "com.apple.FinderInfo", &info, 32, 0, 0) >= 10 && info[8] & 0x04 != 0
    }

    private static func entry(_ url: URL, name: String) -> Entry {
        let v = try? url.resourceValues(forKeys: keys)
        return Entry(url: url, label: v?.localizedName ?? url.lastPathComponent, file: DesktopFile(name: name, number: v?.fileIdentifier),
                     changed: v?.attributeModificationDate, showsPreview: v?.isRegularFile == true && v?.isAliasFile != true && !hasOwnIcon(url), tags: v?.tagNames ?? [], isInCloud: v?.ubiquitousItemDownloadingStatus == .notDownloaded)
    }

    /// 写真などは中身の縮小、ほかはいつものアイコン。時間がかかることがあるので、画面を動かす所とは別に読む。
    @concurrent static func picture(_ entry: Entry, side: CGFloat = 64) async -> NSImage {
        #if DEBUG
        // GitHub の Mac ではアイコンの読み込みが止まるので、確認の時だけ色の付いた四角で代わりにする
        if ProcessInfo.processInfo.environment["DESKTOPPAGER_PLAIN_ICONS"] != nil {
            let hue = Double(entry.label.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 12) / 12
            return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
                NSColor(hue: hue, saturation: 0.45, brightness: 0.9, alpha: 1).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 8, dy: 4), xRadius: 8, yRadius: 8).fill()
                return true
            }
        }
        #endif
        if entry.showsPreview {
            let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
            if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { return made.nsImage }
        }
        return NSWorkspace.shared.icon(forFile: entry.url.path(percentEncoded: false))
    }
}
