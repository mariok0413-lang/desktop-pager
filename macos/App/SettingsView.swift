import ServiceManagement
import SwiftUI

/// パネルの中で開く設定。項目・並び・最初の値は Windows 版と同じ。
struct SettingsView: View {
    let updater: Updater
    let close: () -> Void
    @State private var login = SMAppService.mainApp.status
    @State private var loginFailed = false
    @State private var logs = ActionLog.isOn
    @State private var hasLog = ActionLog.exists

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
                PaperSettings()
                UpdateSettings(updater: updater)
                Section("サポート") {
                    Toggle("動作ログを記録", isOn: $logs)
                        .onChange(of: logs) { ActionLog.isOn = logs; ActionLog.flush(); hasLog = ActionLog.exists }
                    if hasLog {
                        LabeledContent("動作ログのファイル") { Button("表示") { ActionLog.reveal() } }
                    }
                    Text("不具合を調べるための記録です。操作の種類と時刻だけを、このコンピューターの中に保存します。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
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

/// 「写真」から選んだ壁紙などでは、Mac から絵をもらえないので、同じ画像を選んでもらう。ファイルの壁紙では、何も出さない
private struct PaperSettings: View {
    private let paper = DeskPaper.shared

    var body: some View {
        if paper.source != .auto {
            Section("ページ 2 以降の背景") {
                LabeledContent("壁紙の画像") {
                    Menu(paper.source == .picked ? "変更" : "選択") {
                        Button("写真から選択…") { paper.pickPhoto() }
                        Button("ファイルから選択…") { paper.pickFile() }
                        if paper.source == .picked {
                            Divider()
                            Button("選択した画像を削除", role: .destructive) { paper.removePicked() }
                        }
                    }
                    .fixedSize()
                }
                Text(paper.source == .picked ? "ページ 2 以降では、選択した画像を背景に表示します。壁紙を変更した時は、ここでも変更してください。" : "今の壁紙の画像を取得できません。壁紙と同じ画像を選択すると、指を広げてデスクトップを表示した時も、開いているページのアイコンを表示します。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if paper.pickFailed {
                    Label("画像を読み込めませんでした", systemImage: "exclamationmark.triangle.fill").font(.callout)
                }
            }
        }
    }
}
