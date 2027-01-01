import AppKit
import ImageIO
import Observation
import PhotosUI
import UniformTypeIdentifiers

/// 壁紙と同じ絵の下敷き。本物のアイコンと同じ高さに置くと、普段は Mac がその上に覆いをかけるので見えない。
/// 「デスクトップを表示」で Mac が覆いを外した時だけ出て、後ろの本物のアイコンを隠す。Mac の動きは何も止めない。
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
    /// Mac の「デスクトップを表示」の最中か
    @ObservationIgnored var isOut: () -> Bool = { false }
    /// 自前のアイコンの画面
    @ObservationIgnored var desk: () -> NSWindow? = { nil }
    @ObservationIgnored private var watch: Timer?
    @ObservationIgnored private var isLifted = false
    @ObservationIgnored private var closedAt: Date?
    @ObservationIgnored private var windows: [NSWindow] = []
    @ObservationIgnored private var wants = false
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var laid: [Plan] = []
    @ObservationIgnored private var kept: (plans: [Plan], images: [CGImage])?
    @ObservationIgnored private var picker: NSWindow?
    @ObservationIgnored private var shades: [any NSObjectProtocol] = []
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
        refresh()
    }

    /// 壁紙が変わっていないかを見て、変わっていれば敷き直す
    func refresh() {
        let plans = NSScreen.screens.map(Self.plan), next: Source = plans.contains { $0 == nil } || plans.isEmpty ? .none : plans.contains { $0?.isPicked == true } ? .picked : .auto
        if source != next { source = next; ActionLog.write("壁紙の下敷き：\(next)") }
        guard wants, next != .none else { return clear() }
        let ready = plans.compactMap { $0 }
        guard ready != laid || !isLaid else { return }
        turn += 1
        // 前に読んだ絵のままなら、ページを替えた瞬間から敷ける
        if let kept, kept.plans == ready { laid = ready; return lay(zip(ready, kept.images).map { ($0, $1) }) }
        let now = turn
        Task {
            let images = await Task.detached { ready.map(Self.load) }.value
            guard now == turn, wants else { return }
            guard !images.contains(where: { $0 == nil }) else { source = .none; return clear() }
            let found = images.compactMap { $0 }
            kept = (ready, found)
            lay(zip(ready, found).map { ($0, $1) })
            laid = ready
        }
    }

    private func clear() {
        turn += 1
        (isLaid, laid) = (false, [])
        windows.forEach { $0.orderOut(nil) }
        windows = []
        settle()
    }

    private func lay(_ sheets: [(Plan, CGImage)]) {
        let old = windows
        shades.forEach(NotificationCenter.default.removeObserver)
        shades = []
        windows = sheets.map { plan, image in
            let window = NSWindow(contentRect: plan.frame, styleMask: .borderless, backing: .buffered, defer: false), view = NSView(frame: CGRect(origin: .zero, size: plan.frame.size))
            window.isReleasedWhenClosed = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.animationBehavior = .none
            window.level = Self.low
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
            window.orderFrontRegardless()
            // 覆いが外れると見えるようになるので、「デスクトップを表示」が始まったことと終わったことが分かる
            shades.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    let isVisible = window.occlusionState.contains(.visible)
                    ActionLog.write("デスクトップを表示：下敷きが\(isVisible ? "出た" : "隠れた")")
                    if isVisible { self?.follow() }
                }
            })
            return window
        }
        old.forEach { $0.orderOut(nil) }
        isLaid = true
        if isLifted { lift() }
    }

    /// 閉じる時、Mac は壁紙を読み込むまで黒い覆いを出すことがある。
    /// デスクトップが出ている間に下敷きを覆いより手前へ移し、閉じ終わって覆いに壁紙が出てから元へ戻す
    private func follow() {
        guard watch == nil else { return }
        closedAt = .now
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func check() {
        if isOut() {
            closedAt = nil
            if !isLifted { lift() }
        } else if closedAt == nil {
            closedAt = .now
        } else if let closedAt, Date.now.timeIntervalSince(closedAt) > 1 {
            let wasLifted = isLifted
            settle()
            if wasLifted { windows.forEach { $0.level = Self.low; $0.orderFrontRegardless() } }
        }
    }

    private func lift() {
        guard let desk = desk() else { return }
        isLifted = true
        windows.forEach { $0.level = desk.level; $0.order(.below, relativeTo: desk.windowNumber) }
    }

    private func settle() {
        watch?.invalidate()
        (watch, isLifted, closedAt) = (nil, false, nil)
    }

    private static let low = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)))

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
