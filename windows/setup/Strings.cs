using System.Globalization;

namespace DesktopPagerSetup;

/// <summary>OSの表示言語で日本語／英語を切り替える（StowBoardのセットアップと同じ方式）。</summary>
public static class Strings
{
    private static bool Ja => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ja";

    public static string SetupTitle => Ja ? "DesktopPager セットアップ" : "DesktopPager Setup";
    public static string VersionLabel => Ja ? "バージョン" : "Version";
    public static string InstallHeading => Ja ? "DesktopPager をインストールします" : "Install DesktopPager";
    public static string Description => Ja
        ? "DesktopPager は、デスクトップのアイコンを名前付きのページに分けて切り替えるアプリです。画面右下のトレイアイコンから、右端のパネルを開いて操作できます。"
        : "DesktopPager sorts your desktop icons into named pages you can switch between. Open the right-edge panel from the tray icon.";
    public static string InstallLocationLabel => Ja ? "インストール先" : "Install location";
    public static string AutoStart => Ja ? "ログイン時に自動で起動" : "Start automatically when you log in";
    public static string StartMenu => Ja ? "スタートメニューに登録する" : "Add to the Start menu";
    public static string Install => Ja ? "インストール" : "Install";
    public static string Installing => Ja ? "インストール中…" : "Installing…";
    public static string CompleteHeading => Ja ? "インストールが終わりました" : "Installation complete";
    public static string CompleteHint => Ja ? "右下のトレイアイコンから開けます" : "Open it from the tray icon";
    public static string LaunchNow => Ja ? "今すぐ起動する" : "Launch now";
    public static string Done => Ja ? "完了" : "Done";
    public static string Ready => Ja ? "準備完了" : "Ready";
    public static string InstallingStatus => Ja ? "インストールしています…" : "Installing…";
    public static string CompleteStatus => Ja ? "完了しました" : "Done";
    public static string ErrorStatus => Ja ? "エラーが起きました" : "An error occurred";
    public static string Failed => Ja ? "失敗しました" : "Failed";
    public static string UninstallHeading => Ja ? "DesktopPager をアンインストールしますか？" : "Uninstall DesktopPager?";
    public static string UninstallBody => Ja
        ? "アプリ本体を削除します。デスクトップのファイルとページの設定は残ります。"
        : "The app itself will be removed. Your desktop files and page settings will be kept.";
    public static string Uninstall => Ja ? "アンインストール" : "Uninstall";
    public static string Cancel => Ja ? "キャンセル" : "Cancel";
    public static string UninstallingStatus => Ja ? "アンインストールしています…" : "Uninstalling…";
    public static string UninstallDone => Ja ? "アンインストールしました" : "Uninstalled";

    public static string StepStopApp => Ja ? "アプリを終了し、デスクトップのアイコンを元に戻しました" : "Closed the app and restored the desktop icons";
    public static string StepPrepare => Ja ? "インストール先を準備しました" : "Prepared the install folder";
    public static string StepPayload => Ja ? "アプリ本体を置きました" : "Placed the app";
    public static string StepUninstaller => Ja ? "アンインストーラーを置きました" : "Placed the uninstaller";
    public static string StepShortcut => Ja ? "スタートメニューに登録しました" : "Registered in the Start menu";
    public static string StepAutoStart => Ja ? "自動起動の設定をしました" : "Set the auto-start option";
    public static string StepRegister => Ja ? "アンインストールの登録をしました" : "Registered the uninstall entry";
}
