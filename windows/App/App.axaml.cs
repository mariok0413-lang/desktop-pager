using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Platform;
using Avalonia.Styling;
using Avalonia.Threading;

namespace DesktopPager;

public partial class App : Application
{
    private PagerModel _model = null!;
    private Edge _edge = null!;
    private Updater _updater = null!;
    private ReviewDesk _reviews = null!;
    private Desk _desk = null!;
    private TrayIcon _tray = null!;
    private Native.WinEvent? _onForeground;
    private bool _isHidden, _isApplied = true, _isApplying;
    private volatile bool _isQuitting;
    private int _ticks;

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    /// <summary>「ハイコントラスト」の色の組。足りない色は Dark から取る。</summary>
    public static readonly ThemeVariant Contrast = new("Contrast", ThemeVariant.Dark);

    /// <summary>設定で選んだテーマにする。色の組は App.axaml にある。</summary>
    public void Apply(AppTheme theme)
    {
        Look.IsContrast = theme == AppTheme.Contrast;
        // スイッチなどの色。ハイコントラストでは水色、ほかは Windows の強調色のまま
        foreach (var name in new[] { "", "Dark1", "Dark2", "Dark3", "Light1", "Light2", "Light3" })
            if (Look.IsContrast) Resources["SystemAccentColor" + name] = Avalonia.Media.Color.FromUInt32(0xFF86C5D1);
            else Resources.Remove("SystemAccentColor" + name);
        RequestedThemeVariant = theme switch { AppTheme.Contrast => Contrast, AppTheme.Light => ThemeVariant.Light, AppTheme.Dark => ThemeVariant.Dark, _ => ThemeVariant.Default };
    }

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
            ActionLog.Set(_model.KeepsLog);
            Apply(_model.Theme);
            _updater = new(_model, () => life.Shutdown());
            _reviews = new(_model);
            _edge = new(_model, _updater, _reviews);
            _desk = new(_model, _edge);
            _tray = new() { ToolTipText = "DesktopPager", Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://DesktopPager/Assets/app.ico"))), IsVisible = true, Menu = [] };
            _tray.Clicked += (_, _) => _edge.ClickedIcon();
            TrayIcon.SetIcons(this, [_tray]);
            _model.Changed += Update;
            _ = Begin();
        }
        base.OnFrameworkInitializationCompleted();
    }

    private async Task Begin()
    {
        await _model.Start();
        Update();
        if (!Program.Quiet || _model.IsDenied) _edge.Open();
        _updater.CheckIfDue();
        _reviews.Refresh();
        new Thread(() => { while (true) { Program.ShowPanel.WaitOne(); Dispatcher.UIThread.Post(_edge.Open); } }) { IsBackground = true }.Start();
        // ほかのアプリが前に出たら、アイコンの画面をいちばん後ろへ戻す（「デスクトップの表示」の後など）
        _onForeground = (_, _, h, _, _, _, _) => { _desk.Lower(h); _edge.Outside(h); };
        Native.SetWinEventHook(3, 3, 0, _onForeground, 0, 0, 0);
        DispatcherTimer.Run(Check, TimeSpan.FromSeconds(3));
    }

    /// <summary>エクスプローラーが動き直すと、隠したアイコンも元に戻ってしまうので、時々確かめる。</summary>
    private bool Check()
    {
        if (_isQuitting) return false;
        if (_isHidden || !_isApplied) Apply();
        _desk.Keep();
        // 許可や場所が直ったこと、ごみ箱が空になったこと、「PC」などの表示の設定は、知らせが来ない
        if (_model.IsDenied || ++_ticks % 10 == 0) _model.ReloadSoon();
        return true;
    }

    /// <summary>本物のアイコンを隠す・戻す。エクスプローラーの返事を待つ間も画面が止まらないように、別の所で行う。</summary>
    private async void Apply()
    {
        if (_isApplying) return;
        _isApplying = true;
        bool wanted;
        do
        {
            wanted = _isHidden;
            _isApplied = await Worker.Shell.Run(() => _isQuitting || (wanted ? RealIcons.Hide() : RealIcons.Restore()));
        } while (wanted != _isHidden && !_isQuitting);
        _isApplying = false;
    }

    private string _menu = "";

    private void Update()
    {
        if (_isQuitting) return;
        if (_model.IsShowing != _isHidden) { _isHidden = _model.IsShowing; Apply(); }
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
        if (!_isQuitting) ActionLog.Write("終了");
        _isQuitting = true;
        _tray.IsVisible = false;
        _desk.Hide();
        Worker.Shell.Run(RealIcons.Restore).Wait(3000); // 隠している途中なら、終わるのを待ってから戻す
    }
}
