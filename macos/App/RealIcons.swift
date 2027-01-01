import Foundation

/// Mac の「デスクトップに項目を表示」の設定を使って、本物のアイコンを隠したり戻したりする。
/// DesktopPager を使う前の設定を覚えておき、終わる時・急に落ちた時のどちらでも、その設定に戻す。
@MainActor
final class RealIcons {
    private static let domain = "com.apple.WindowManager" as CFString
    /// 普段の表示、ステージマネージャを使っている時の表示、「壁紙をクリックしてデスクトップを表示」。
    /// 最後の物がオンだと、壁紙をクリックした時に、隠した本物のアイコンまで出てきて二重に見える。
    private static let settings = [("StandardHideDesktopIcons", true), ("HideDesktop", true), ("EnableStandardClickToShowDesktop", false)]
    private static let keys = settings.map(\.0)
    private static let original = "realIconsBefore"
    private(set) var isHiding = false
    private var hasGuard = false
    /// 本物のデスクトップに譲っている間。壁紙のクリックも Mac に任せて、そのまま閉じられるようにする
    var lendsClick = false { didSet { if isHiding, lendsClick != oldValue, clickShowsDesktop { hide() } else if !clickShowsDesktop { lendsClick = false } } }

    /// 使っている途中で Mac の設定が変えられていても、呼ばれるたびに隠し直す
    func hide() {
        guard !Self.isDisabled else { return }
        let saved = UserDefaults.standard
        // 値が残っているのは、前回急に落ちた時。その時の「前の設定」をそのまま使う
        if saved.string(forKey: Self.original) == nil {
            CFPreferencesAppSynchronize(Self.domain)
            // 決まっていなかった物は、戻す時に消す
            saved.set(Self.keys.map { Self.read($0).map { $0 ? "true" : "false" } ?? "none" }.joined(separator: " "), forKey: Self.original)
            saved.synchronize()
        }
        startGuard()
        let wanted = lendsClick ? [true, true, nil] : Self.settings.map(\.1)
        if zip(Self.keys, wanted).contains(where: { Self.read($0) != $1 }) { Self.write(wanted) }
        isHiding = true
    }

    /// 使う前に「壁紙をクリックしてデスクトップを表示」をオフにしていた人には、代わりの動きもしない
    var clickShowsDesktop: Bool { UserDefaults.standard.string(forKey: Self.original).map { $0.split(separator: " ").dropFirst(2).first != "false" } ?? (Self.read(Self.keys[2]) != false) }

    func restore() {
        guard !Self.isDisabled, let before = UserDefaults.standard.string(forKey: Self.original) else { return }
        Self.write(before.split(separator: " ").map { $0 == "none" ? nil : $0 == "true" })
        UserDefaults.standard.removeObject(forKey: Self.original)
        UserDefaults.standard.synchronize()
        isHiding = false
    }

    private static func read(_ key: String) -> Bool? { CFPreferencesCopyAppValue(key as CFString, domain) as? Bool }

    private static func write(_ values: [Bool?]) {
        for (key, value) in zip(keys, values) { CFPreferencesSetAppValue(key as CFString, value as CFBoolean?, domain) }
        CFPreferencesAppSynchronize(domain)
    }

    /// このアプリが急に落ちた時に、代わりに元へ戻す見張り。更新で入れ替わった時は、新しい方に任せて何もしない。
    private func startGuard() {
        guard !hasGuard, let id = Bundle.main.bundleIdentifier, let name = Bundle.main.executableURL?.lastPathComponent else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", #"""
            while kill -0 "$1" 2>/dev/null; do sleep 1; done
            sleep 2
            pgrep -U "$(id -u)" -x "$3" >/dev/null && exit
            before=$(defaults read "$2" realIconsBefore 2>/dev/null) || exit
            for key in StandardHideDesktopIcons HideDesktop EnableStandardClickToShowDesktop; do
              value=${before%% *}; before=${before#* }
              if [ "$value" = none ]; then defaults delete com.apple.WindowManager $key; else defaults write com.apple.WindowManager $key -bool "$value"; fi
            done
            defaults delete "$2" realIconsBefore
            """#, "sh", String(ProcessInfo.processInfo.processIdentifier), id, name]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        hasGuard = (try? process.run()) != nil
    }

    /// 開発中に、使っている Mac の設定へ触らずに動かすための切り替え
    private static var isDisabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["DESKTOPPAGER_KEEP_ICONS"] != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }
}
