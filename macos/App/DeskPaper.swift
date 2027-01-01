import AppKit
import ImageIO
import Observation
import PhotosUI
import UniformTypeIdentifiers

/// 壁紙の絵の下敷き。本物のアイコンと Mac の覆いより1段上、自前のアイコンより1段下にいつも敷く。
/// 同じ段に置くと、「デスクトップを表示」のたびに Mac が本物のアイコンを手前へ並べ直して追い越すので、段を分ける。
/// 後ろで本物のアイコンや覆いがどう動いても見えず、Mac の動きは何も止めない。
@MainActor @Observable
final class DeskPaper {
    static let shared = DeskPaper()
    /// auto は、壁紙のファイルから自動で。picked は、自分で選んだ画像。none は、まだ絵が分からない
    enum Source { case auto, picked, none }
    private(set) var source = Source.none
    private(set) var pickFailed = false
    /// 下敷きを敷いてあるか
    @ObservationIgnored private(set) var isLaid = false
    /// 敷いてあるか、これから敷くところか
    var isReady: Bool { isLaid || wants && source != .none }
    @ObservationIgnored private var windows: [NSWindow] = []
    @ObservationIgnored private var wants = false
    @ObservationIgnored private var isBehind = false
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var laid: [Plan] = []
    @ObservationIgnored private var picker: NSWindow?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    private struct Plan: Equatable { var frame: CGRect, scale: CGFloat, file: URL, date: Date?, isPicked: Bool, gravity: CALayerContentsGravity, fill: CGColor? }

    /// 自分で選んだ画像の置き場所
    private static let picked = URL.applicationSupportDirectory.appending(path: "DesktopPager/wallpaper-image")

    private init() {
        let work: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        observers = [
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: work),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: work),
            DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.desktop"), object: nil, queue: .main, using: work),
        ]
    }

    /// 自前のアイコンを出している間だけ敷く
    func show(_ on: Bool) {
        wants = on
        appear() // 壁紙を調べ直すより先に、まず出し入れする
        refresh()
    }

    /// アイコンを描き替えるのと同時に出し入れする。壁紙は調べ直さない
    func flip(_ on: Bool) {
        guard wants != on else { return }
        wants = on
        appear()
    }

    /// 壁紙が変わっていないかを見て、変わっていれば敷き直す
    func refresh() {
        let plans = NSScreen.screens.map(Self.plan), next: Source = plans.contains { $0 == nil } || plans.isEmpty ? .none : plans.contains { $0?.isPicked == true } ? .picked : .auto
        if source != next { source = next; ActionLog.write("壁紙の下敷き：\(next)") }
        guard next != .none else { return clear() }
        let ready = plans.compactMap { $0 }
        // 最初のページにいる間も、透明にして敷いておく。ページを替えた瞬間に出せるので、本物のアイコンと重なって見える間がない
        guard ready != laid else { appear(); return check() }
        turn += 1
        let now = turn
        Task {
            let images = await Task.detached { ready.map(Self.load) }.value
            guard now == turn else { return }
            guard !images.contains(where: { $0 == nil }) else { source = .none; return clear() }
            lay(zip(ready, images.compactMap { $0 }).map { ($0, $1) })
            laid = ready
        }
    }

    private func appear() {
        windows.forEach { $0.alphaValue = wants ? 1 : 0 }
        isLaid = wants && !windows.isEmpty
    }

    private func clear() {
        turn += 1
        (isLaid, laid) = (false, [])
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    private func lay(_ sheets: [(Plan, CGImage)]) {
        let old = windows
        windows = sheets.map { plan, image in
            let window = NSWindow(contentRect: plan.frame, styleMask: .borderless, backing: .buffered, defer: false), view = NSView(frame: CGRect(origin: .zero, size: plan.frame.size))
            window.isReleasedWhenClosed = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.animationBehavior = .none
            window.level = Self.level
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            view.wantsLayer = true
            view.setAccessibilityElement(false)
            view.layer?.backgroundColor = plan.fill ?? .black
            view.layer?.contents = image
            view.layer?.contentsGravity = plan.gravity
            view.layer?.contentsScale = plan.scale
            view.layer?.minificationFilter = .trilinear
            view.layer?.masksToBounds = true
            window.contentView = view
            window.setFrame(plan.frame, display: true)
            window.alphaValue = wants ? 1 : 0
            window.orderFrontRegardless()
            return window
        }
        old.forEach { $0.orderOut(nil) }
        appear()
    }

    /// 本物のアイコンや覆いより後ろに回っていないかを見る。回っていたら、記録して前へ戻す
    private func check(isSure: Bool = false) {
        guard isLaid, let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        let low = Int(CGWindowLevelForKey(.desktopIconWindow)), mine = Set(windows.map(\.windowNumber))
        func number(_ w: [String: Any]) -> Int { w[kCGWindowNumber as String] as? Int ?? 0 }
        // 全画面のアプリの操作スペースでは、下敷きは画面に出ない
        guard all.contains(where: { mine.contains(number($0)) }) else { return }
        let last = all.lastIndex { mine.contains(number($0)) }, real = all.firstIndex { ($0[kCGWindowLayer as String] as? Int ?? 0) <= low && !mine.contains(number($0)) }
        let isFine = all.filter { mine.contains(number($0)) }.count == mine.count && (last ?? 0) < (real ?? .max)
        if isFine { return isBehind = false }
        // 全画面への切り替わりの途中は、並びが一時的に入れ替わって見える。少し後にもう一度見て、続いている時だけ直す
        guard isSure else {
            Task { try? await Task.sleep(for: .seconds(1)); check(isSure: true) }
            return
        }
        if !isBehind { ActionLog.write("壁紙の下敷き：本物のアイコンより後ろに回っていた") }
        isBehind = true
        windows.forEach { $0.orderFrontRegardless() }
    }

    /// 本物のアイコンの1段上。自前のアイコンの画面は、さらに1段上（DesktopWindow）
    static let level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    // MARK: 絵を決める

    private static func plan(_ screen: NSScreen) -> Plan? {
        let workspace = NSWorkspace.shared
        if let file = workspace.desktopImageURL(for: screen), isReadable(file) {
            let options = workspace.desktopImageOptions(for: screen) ?? [:], clips = options[.allowClipping] as? Bool ?? true
            let gravity: CALayerContentsGravity = switch (options[.imageScaling] as? UInt).flatMap(NSImageScaling.init(rawValue:)) {
            case .scaleAxesIndependently: .resize
            case .scaleNone: .center
            default: clips ? .resizeAspectFill : .resizeAspect
            }
            return Plan(frame: screen.frame, scale: screen.backingScaleFactor, file: file, date: date(file), isPicked: false, gravity: gravity, fill: (options[.fillColor] as? NSColor)?.cgColor)
        }
        guard FileManager.default.fileExists(atPath: picked.path) else { return nil }
        return Plan(frame: screen.frame, scale: screen.backingScaleFactor, file: picked, date: date(picked), isPicked: true, gravity: .resizeAspectFill, fill: nil)
    }

    private static func date(_ file: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date }

    /// 「写真」や動く壁紙では、Mac は本当の絵の代わりに決まった絵を返すので使わない。
    /// 読むと Mac が許可を求める場所の物も、勝手には読まない
    private static func isReadable(_ file: URL) -> Bool {
        let path = file.resolvingSymlinksInPath().path, home = NSHomeDirectory()
        // 決まった絵は別の場所への近道（リンク）になっているので、たどる前と後の両方を見る
        guard ![file.path, path].contains(where: { $0.hasPrefix("/System/Library/CoreServices/") || $0.hasPrefix("/System/Library/Wallpapers/") }), !path.hasPrefix("/Volumes/"), !["Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers"].contains(where: { path.hasPrefix("\(home)/\($0)/") }) else { return false }
        // 時刻や外観で絵が変わる壁紙は、2枚以上入っている
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) == 1
    }

    /// 画面に必要な大きさまで縮めて読む
    private nonisolated static func load(_ plan: Plan) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(plan.file as CFURL, nil), let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Double, let h = info[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return nil }
        let isTurned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4, size = isTurned ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        let need = max(plan.frame.width * plan.scale / size.width, plan.frame.height * plan.scale / size.height)
        let longest = plan.gravity == .center || need >= 1 ? max(w, h) : (max(w, h) * need).rounded(.up)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
    }

    // MARK: 自分で選ぶ

    /// Mac の写真の選択画面。選んだ1枚だけが渡されるので、写真への許可は要らない
    func pickPhoto() {
        var setup = PHPickerConfiguration()
        setup.filter = .images
        setup.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: setup)
        controller.delegate = PickerDelegate.shared
        PickerDelegate.shared.onPick = { [weak self] in self?.receive($0) }
        picker?.close()
        let window = NSWindow(contentViewController: controller)
        window.title = "壁紙と同じ写真を選択"
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 820, height: 600))
        window.center()
        picker = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "今の壁紙と同じ画像を選択してください"
        panel.prompt = "選択"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] answer in
            MainActor.assumeIsolated { if answer == .OK, let file = panel.url { self?.keep(try? Data(contentsOf: file)) } }
        }
    }

    func removePicked() {
        try? FileManager.default.removeItem(at: Self.picked)
        pickFailed = false
        refresh()
    }

    private func receive(_ results: [PHPickerResult]) {
        picker?.close()
        picker = nil
        guard let item = results.first?.itemProvider else { return }
        item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            Task { @MainActor in DeskPaper.shared.keep(data) }
        }
    }

    private func keep(_ data: Data?) {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return pickFailed = true }
        do {
            try FileManager.default.createDirectory(at: Self.picked.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: Self.picked, options: .atomic)
            pickFailed = false
        } catch { pickFailed = true }
        refresh()
    }
}

@MainActor
private final class PickerDelegate: NSObject, PHPickerViewControllerDelegate {
    static let shared = PickerDelegate()
    var onPick: ([PHPickerResult]) -> Void = { _ in }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { onPick(results) }
}
