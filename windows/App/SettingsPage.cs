using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Microsoft.Win32;

namespace DesktopPager;

/// <summary>ログイン時の自動起動。インストーラーも、同じ名前と同じ形で書く。</summary>
internal static class LoginItem
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "DesktopPager";
    /// <summary>タスクマネージャーなどでオフにすると、Windows がここに印を付ける（最初の数字が奇数ならオフ）。</summary>
    private const string Approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";

    public static bool IsOn
    {
        get
        {
            try
            {
                using var run = Registry.CurrentUser.OpenSubKey(Run);
                using var approved = Registry.CurrentUser.OpenSubKey(Approved);
                return run?.GetValue(Name) is not null && !(approved?.GetValue(Name) is byte[] { Length: > 0 } mark && mark[0] % 2 == 1);
            }
            catch { return false; }
        }
    }

    public static bool Set(bool on)
    {
        try
        {
            using var run = Registry.CurrentUser.CreateSubKey(Run);
            if (!on) { run.DeleteValue(Name, throwOnMissingValue: false); return true; }
            run.SetValue(Name, $"\"{Environment.ProcessPath}\" /autostart"); // 自動で始まった時は、パネルを出さない
            using var approved = Registry.CurrentUser.OpenSubKey(Approved, writable: true);
            approved?.DeleteValue(Name, throwOnMissingValue: false);
            return true;
        }
        catch { return false; }
    }
}

/// <summary>パネルの中で開く画面の形。上に「戻る」と題名、下に中身。</summary>
internal abstract class SubpageView : DockPanel
{
    protected void Build(string title, Action back, Control content)
    {
        var button = Look.Small(Look.Left, "戻る", back, "TitleBrush");
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Height = 50, Margin = new(8, 0), Children = { button, Look.Text(title, 15, true, "TitleBrush") } };
        var head = new Border { BorderThickness = new(0, 0, 0, 1), Child = row }.Set(Border.BorderBrushProperty, "BandBrush");
        SetDock(head, Dock.Top);
        Children.AddRange([head, new ScrollViewer { Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled }]);
    }
}

/// <summary>設定。項目・並び・最初の値は Mac版と同じ。</summary>
internal sealed class SettingsPage : SubpageView
{
    private readonly Updater _updater;
    private readonly ToggleSwitch _login, _auto, _log;
    private readonly Control _logFile;
    private readonly TextBlock _loginFailed = Look.Note("⚠ 設定できませんでした。あとでやり直してください", color: "WarningBrush");
    private readonly TextBlock _status = Look.Note(size: 14, color: "TextBrush");
    private readonly Button _action;
    private readonly ProgressBar _busy = new() { IsIndeterminate = true, MinWidth = 0, Width = 48, VerticalAlignment = VerticalAlignment.Center };
    private readonly ComboBox _theme = new() { ItemsSource = ThemeNames.Labels, Width = 168 };
    private readonly PagerModel _model;
    private bool _isFilling;

    public SettingsPage(PagerModel model, Updater updater, Action close)
    {
        (_model, _updater) = (model, updater);
        (_login, var login) = Look.Switch("ログイン時に自動で起動", on =>
        {
            if (_isFilling) return;
            _loginFailed.IsVisible = !LoginItem.Set(on);
            Fill();
        });
        (_auto, var auto) = Look.Switch("アップデートを自動で確認", on => { if (!_isFilling) updater.Automatic = on; });
        (_log, var log) = Look.Switch("動作ログを記録", on => { if (_isFilling) return; model.KeepsLog = on; Fill(); });
        _logFile = Row(Look.Text("動作ログのファイル"), Look.Push("表示", ActionLog.Reveal));
        var about = Look.Text("不具合を調べるための記録です。操作の種類と時刻だけを、このコンピューターの中に保存します。", color: "SecondaryBrush");
        about.TextWrapping = Avalonia.Media.TextWrapping.Wrap;
        _action = Look.Push("", () => _ = updater.Available is null ? updater.Check() : updater.Install());
        _action.Margin = new(8, 0, 0, 0);
        _loginFailed.IsVisible = false;

        AutomationProperties.SetName(_theme, "テーマ");
        _theme.SelectionChanged += (_, _) => { if (!_isFilling && _theme.SelectedIndex >= 0) model.Theme = (AppTheme)_theme.SelectedIndex; };

        var version = Look.Text(Updater.Current.ToString(3), color: "SecondaryBrush");
        AutomationProperties.SetName(version, $"現在のバージョン {version.Text}");
        Build("設定", close, new StackPanel
        {
            Margin = new(12, 4, 12, 16),
            Children = { Title("起動"), Group(login, _loginFailed), Title("外観"), Group(Row(Look.Text("テーマ"), _theme)), Title("アップデート"), Group(Row(Look.Text("現在のバージョン"), version), auto, Row(_status, _action, _busy)), Title("サポート"), Group(log, _logFile, about) },
        });
        updater.Changed += Fill;
        Fill();
    }

    /// <summary>開くたびに見直す。Windows の設定の側で変えていることがあるため。</summary>
    public void Opened() { _loginFailed.IsVisible = false; Fill(); }

    private void Fill()
    {
        _isFilling = true;
        _login.IsChecked = LoginItem.IsOn;
        _auto.IsChecked = _updater.Automatic;
        _log.IsChecked = _model.KeepsLog;
        _logFile.IsVisible = File.Exists(ActionLog.FilePath);
        _theme.SelectedIndex = (int)_model.Theme;
        _isFilling = false;
        _busy.IsVisible = _updater.IsBusy;
        _action.IsVisible = !_updater.IsBusy;
        _action.Content = _updater.Available is null ? "確認" : "今すぐアップデート";
        _status.Set(TextBlock.ForegroundProperty, _updater.Now == Updater.Phase.Failed ? "WarningBrush" : "TextBrush");
        _status.Text = _updater.Now switch
        {
            Updater.Phase.Checking => "アップデートを確認中…",
            Updater.Phase.Installing => "アップデート中…（完了後に自動で再起動します）",
            Updater.Phase.Failed => $"⚠ {_updater.Message}",
            _ when _updater.Available is { } update => $"アップデートが入手可能：{update.Name}",
            Updater.Phase.Latest => "最新です",
            _ => "利用可能なアップデート",
        };
    }

    private static TextBlock Title(string text)
    {
        var t = Look.Text(text, 13, true, "TitleBrush");
        t.Margin = new(4, 14, 0, 6);
        return t;
    }

    private static Control Row(Control label, params Control[] right)
    {
        var row = new DockPanel { LastChildFill = true, MinHeight = 32 };
        foreach (var c in right) { DockPanel.SetDock(c, Dock.Right); row.Children.Add(c); }
        row.Children.Add(label);
        return row;
    }

    private static Control Group(params Control[] rows)
    {
        var stack = new StackPanel { Spacing = 6 };
        stack.Children.AddRange(rows);
        return new Border { BorderThickness = new(1), Padding = new(11, 5), Child = stack }.Set(Border.BackgroundProperty, "GroupBrush").Set(Border.BorderBrushProperty, "GroupEdgeBrush").Set(Border.CornerRadiusProperty, "GroupRadius");
    }
}
