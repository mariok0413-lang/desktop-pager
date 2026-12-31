import Foundation

/// Mac の「デスクトップに項目を表示」の設定を使って、本物のアイコンを隠したり戻したりする。
/// DesktopPager を使う前の設定を覚えておき、終わる時・急に落ちた時のどちらでも、その設定に戻す。
@MainActor
final class RealIcons {
    private static let domain = "com.apple.WindowManager" as CFString
    private static let key = "StandardHideDesktopIcons" as CFString
    private static let original = "realIconsWereHidden"
    private(set) var isHiding = false
    private var hasGuard = false

    func hide() {
        guard !isHiding, !Self.isDisabled else { return }
        let saved = UserDefaults.standard
        // 値が残っているのは、前回急に落ちた時。その時の「前の設定」をそのまま使う
        if saved.object(forKey: Self.original) == nil {
            let now = CFPreferencesCopyAppValue(Self.key, Self.domain) as? Bool ?? false
            saved.set(now, forKey: Self.original)
            saved.synchronize()
        }
        startGuard()
        Self.write(true)
        isHiding = true
    }

    func restore() {
        guard !Self.isDisabled, let before = UserDefaults.standard.object(forKey: Self.original) as? Bool else { return }
        Self.write(before)
        UserDefaults.standard.removeObject(forKey: Self.original)
        UserDefaults.standard.synchronize()
        isHiding = false
    }

    private static func write(_ hidden: Bool) {
        CFPreferencesSetAppValue(key, hidden as CFBoolean, domain)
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
            pgrep -x "$3" >/dev/null && exit
            before=$(defaults read "$2" realIconsWereHidden 2>/dev/null) || exit
            [ "$before" = 1 ] && value=true || value=false
            defaults write com.apple.WindowManager StandardHideDesktopIcons -bool $value
            defaults delete "$2" realIconsWereHidden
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
