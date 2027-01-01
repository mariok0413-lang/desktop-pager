import ServiceManagement
import SwiftUI

/// パネルの中で開く設定。項目・並び・最初の値は Windows 版と同じ。
struct SettingsView: View {
    let updater: Updater
    let close: () -> Void
    @State private var login = SMAppService.mainApp.status
    @State private var loginFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("戻る", systemImage: "chevron.left", action: close).labelStyle(.iconOnly).buttonStyle(.borderless).help("戻る")
                Text("設定").font(.headline).title()
                Spacer()
            }
            .bandIcon()
            .padding(.horizontal, 16).frame(height: 50)
            Band()
            Form {
                Section("起動") {
                    Toggle("ログイン時に自動で起動", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: { setLogin($0) }))
                    if login == .requiresApproval {
                        LabeledContent("Mac の「ログイン項目」で許可すると有効になります") {
                            Button("開く") { SMAppService.openSystemSettingsLoginItems() }
                        }
                        .font(.callout)
                    }
                    if loginFailed {
                        Label("設定できませんでした。「アプリケーション」に入れてからお試しください", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Contrast.warning)
                    }
                }
                Section("外観") {
                    Choice("テーマ", selection: Binding { Contrast.shared.theme } set: { Contrast.shared.theme = $0 }, options: AppTheme.allCases, label: \.label)
                }
                UpdateSettings(updater: updater)
            }
            .scrollContentBackground(.hidden)
            .controlSize(.small)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            login = SMAppService.mainApp.status // Mac の設定で変えて戻ってきた時
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister()
            loginFailed = false
        } catch {
            loginFailed = SMAppService.mainApp.status != .requiresApproval
        }
        login = SMAppService.mainApp.status
    }
}
