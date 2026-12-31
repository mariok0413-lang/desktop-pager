using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Microsoft.Win32;

namespace DesktopPager;

public partial class App : Application
{
    private PagerModel _model = null!;
    private Edge _edge = null!;
    private Desk _desk = null!;
    private TrayIcon _tray = null!;
    private Native.WinEvent? _onForeground;
    private bool _isHidden, _isQuitting;

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime life)
        {
            // パネルを閉じてもアプリは終わらない。終了はトレイの「終了」だけ
            life.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            life.ShutdownRequested += (_, _) => Restore(); // サインアウトや再起動の時も、先に本物のアイコンを戻す
            life.Exit += (_, _) => Restore();
            RealIcons.StartGuard();
            _model = new();
            _edge = new(_model);
            _desk = new(_model, _edge);
            _tray = new() { ToolTipText = "DesktopPager", Icon = Mark(), IsVisible = true, Menu = [] };
            _tray.Clicked += (_, _) => _edge.ClickedIcon();
            TrayIcon.SetIcons(this, [_tray]);
            ActualThemeVariantChanged += (_, _) => _tray.Icon = Mark();
            _model.Changed += Update;
            _ = Begin();
        }
        base.OnFrameworkInitializationCompleted();
    }

    private async Task Begin()
    {
        await _model.Start();
        Update();
        if (!Program.Quiet) _edge.Open();
        new Thread(() => { while (true) { Program.ShowPanel.WaitOne(); Dispatcher.UIThread.Post(_edge.Open); } }) { IsBackground = true }.Start();
        // ほかのアプリが前に出たら、アイコンの画面をいちばん後ろへ戻す（「デスクトップの表示」の後など）
        _onForeground = (_, _, h, _, _, _, _) => { _desk.Lower(h); _edge.Outside(h); };
        Native.SetWinEventHook(3, 3, 0, _onForeground, 0, 0, 0);
        // エクスプローラーが動き直すと、隠したアイコンも元に戻ってしまうので、時々確かめる
        DispatcherTimer.Run(() => { if (_isHidden) { RealIcons.Hide(true); _desk.Keep(); } return true; }, TimeSpan.FromSeconds(3));
    }

    private string _menu = "";

    private void Update()
    {
        if (_isQuitting) return;
        if (_model.IsShowing != _isHidden) { _isHidden = _model.IsShowing; RealIcons.Hide(_isHidden); }
        var board = _model.Board;
        var signature = string.Join("\n", board.Pages.Select(p => p.Name)) + board.Current + board.IsOn;
        if (signature == _menu) return;
        _menu = signature;
        _tray.ToolTipText = board.IsOn ? $"DesktopPager：{board.Page.Name}" : "DesktopPager";
        _tray.Menu!.Items.Clear();
        for (var n = 0; n < board.Pages.Count; n++)
        {
            var i = n;
            Add(board.Pages[n].Name, () => _model.Go(i), board.IsOn && n == board.Current);
        }
        _tray.Menu.Items.Add(new NativeMenuItemSeparator());
        Add(board.IsOn ? "ページ分けをオフ" : "ページ分けをオン", () => _model.SetOn(!_model.Board.IsOn));
        Add("終了", () => (ApplicationLifetime as IClassicDesktopStyleApplicationLifetime)?.Shutdown());
    }

    private void Add(string title, Action run, bool? check = null)
    {
        var item = new NativeMenuItem(title.Replace("_", "__"));
        if (check == true) { item.ToggleType = NativeMenuItemToggleType.CheckBox; item.IsChecked = true; }
        item.Click += (_, _) => run();
        _tray.Menu!.Items.Add(item);
    }

    private void Restore()
    {
        _isQuitting = true;
        _tray.IsVisible = false;
        _desk.Hide();
        RealIcons.Hide(false);
    }

    /// <summary>1枚の画面と、左右の矢印。タスクバーの明るさに合わせて、白か黒で描く。</summary>
    private static WindowIcon Mark()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        var color = key?.GetValue("SystemUsesLightTheme") is 1 ? Color.Parse("#1D1D1F") : Avalonia.Media.Colors.White;
        var pen = new Pen(new SolidColorBrush(color), 3, lineCap: PenLineCap.Round, lineJoin: PenLineJoin.Round);
        var image = new RenderTargetBitmap(new PixelSize(32, 32));
        using (var c = image.CreateDrawingContext())
        {
            c.DrawRectangle(null, pen, new Rect(9.5, 5.5, 13, 21), 3, 3);
            c.DrawGeometry(null, pen, Geometry.Parse("M5,12 L2,16 L5,20 M27,12 L30,16 L27,20"));
        }
        return new(image);
    }
}
