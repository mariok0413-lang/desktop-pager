using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace DesktopPager;

/// <summary>壁紙のすぐ上に置く、アイコンの画面。アイコンとバーのある所だけを窓の形にして、
/// 何もない所のクリックは、後ろの本物のデスクトップへそのまま届くようにする。</summary>
internal sealed partial class Desk
{
    private const double Side = 52, Top = 6, BarHeight = 38;
    private readonly PagerModel _model;
    private readonly Edge _edge;
    private readonly Panel _root = new();
    private readonly Canvas _barLayer = new();
    private readonly Bar _bar;
    private readonly Dictionary<Guid, PageView> _pages = [];
    private readonly DispatcherTimer _settle;
    private Window? _window;
    private bool _isClosed;
    /// <summary>入力の相手になるための、見えない小さな窓。アイコンの画面を前に出すと、ほかの窓に重なってしまう。</summary>
    private readonly Window _focus = Look.Glass(new Panel(), false);
    private object? _fitted;
    private DropWindow? _drop;
    private nint _handle, _progman;
    private double _scaling = 1, _bottom;
    private Rect _area;
    private Guid? _shown;
    private int _shownIndex;
    private string _shape = "";
    private (double X, double Y)? _barGrab;
    private HashSet<string> _selected = [];
    private readonly Border _band = new() { Background = Brush.Parse("#28FFFFFF"), BorderBrush = Brush.Parse("#B3FFFFFF"), BorderThickness = new(1), IsHitTestVisible = false, IsVisible = false };
    private DispatcherTimer? _bandTimer;

    public Desk(PagerModel model, Edge edge)
    {
        (_model, _edge) = (model, edge);
        _bar = new(model, edge.Toggle, DragBar, ShowBarMenu);
        _barLayer.Children.Add(_bar);
        _root.Children.Add(_barLayer);
        _root.Children.Add(new Canvas { Children = { _band }, IsHitTestVisible = false });
        _bar.SizeChanged += (_, _) => PlaceBar();
        _settle = new(TimeSpan.FromMilliseconds(480), DispatcherPriority.Normal, (_, _) => { _settle!.Stop(); Cut(); });
        _settle.Stop();
        WatchKeys();
        Build();
        model.Changed += Refresh;
        edge.Changed += PlaceBar;
        Native.WatchDesktop(p => Dispatcher.UIThread.Post(() => Pressed(p)), () => Dispatcher.UIThread.Post(Changing), p => Dispatcher.UIThread.Post(() => RightClicked(p)));
        model.Created += entry => { if (!entry.Path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) RenameWindow.Open(entry); };
        _look = new(TimeSpan.FromMilliseconds(350), DispatcherPriority.Background, (_, _) => _ = Follow());
        _look.Stop();
        _root.AddHandler(InputElement.PointerWheelChangedEvent, (_, e) =>
        {
            if (!_model.IsShowing || (e.KeyModifiers & KeyModifiers.Control) == 0 || e.Delta.Y == 0) return;
            e.Handled = true;
            Resize(Math.Clamp((int)(_model.Settings.IconPixels * (e.Delta.Y > 0 ? 1.15 : 1 / 1.15)), 32, 256));
        });
    }

    private void Build()
    {
        var window = _window = Look.Glass(_root, false);
        _isClosed = false;
        window.Closed += (_, _) => { if (_window == window) _isClosed = true; };
        window.Screens.Changed += (_, _) => { if (_window == window) Fit(); };
        Fit();
    }

    /// <summary>タスクバー、両端の矢印、切り替えバーを避けた範囲に並べる。</summary>
    private void Fit()
    {
        if (_window is null || (_window.Screens.Primary ?? _window.Screens.All.FirstOrDefault()) is not { } screen) return;
        _fitted = Room();
        _scaling = _model.Scaling = screen.Scaling;
        var (all, work) = (screen.Bounds, screen.WorkingArea);
        var (hides, atBottom, height) = Native.Taskbar();
        _bottom = BarPlace.Bottom((all.Bottom - work.Bottom) / _scaling, atBottom, hides, height / _scaling) + 14;
        (_window.Width, _window.Height) = (all.Width / _scaling, all.Height / _scaling);
        _window.Position = all.Position;
        _area = new((work.X - all.X) / _scaling + Side, (work.Y - all.Y) / _scaling + Top, work.Width / _scaling - Side * 2, 0);
        _area = _area.WithHeight(_window.Height - _area.Y - _bottom - BarHeight - 12);
        _model.SetArea(_area.Width, _area.Height);
        _shape = "";
        PlaceBar();
    }

    private object? Room() => (_window?.Screens.Primary ?? _window?.Screens.All.FirstOrDefault()) is { } s ? (s.Bounds, s.WorkingArea, s.Scaling, Native.Taskbar()) : null;

    private void Show()
    {
        if (_window is null || _isClosed || _window.IsVisible) return;
        Fit();
        ActionLog.Write("アイコンの画面を表示");
        _window.Show();
        _window.Position = _window.Screens.Primary?.Bounds.Position ?? default;
        _handle = _window.Handle();
        Native.MakeQuiet(_window);
        Native.StayBehind(_window);
        // デスクトップを持ち主にすると、「デスクトップの表示」の後も消えない
        _progman = Native.FindWindow("Progman", null);
        Native.SetWindowLongPtr(_handle, Native.Owner, _progman);
        Native.SetWindowPos(_handle, Native.Bottom, 0, 0, 0, 0, Native.Stay);
        _drop = new(_handle, _model, p =>
        {
            // 最初のページは本物のデスクトップ。落とすと、最初のページへ戻す
            if (!_model.IsShowing) return new("デスクトップ", () => _model.Move(_model.Dragging!, _model.Board.Pages[0].Id));
            var at = _root.PointToClient(p) - _area.Position;
            return new("デスクトップ", () => _model.Put(_model.Dragging!, _model.GridFor(_model.Board.Page).At(at.X, at.Y)));
        }, (p, copies) =>
        {
            // アイコンの上ならその中へ、Ctrl を押しながらや、ほかのアプリから来たものはデスクトップへ
            if (!_model.IsShowing) return null;
            var name = _shown is { } id && _pages.TryGetValue(id, out var view) ? view.Under(_root.PointToClient(p)) : null;
            return new(name is not null && _model.Dragging?.Contains(name) != true ? _model.Entries.GetValueOrDefault(name)?.Path : null, copies || _model.Dragging is null ? DesktopFolder.Mine : null);
        }, path => { foreach (var v in _pages.Values) v.Aim(path is null ? null : _model.Entries.FirstOrDefault(e => e.Value.Path == path).Key); });
        _shape = "";
    }

    // Ctrl を押しながらのホイールは、隠れている本物のデスクトップの大きさを変える。それに合わせる
    private readonly DispatcherTimer _look;
    private bool _isLooking;
    private DateTime _lookUntil;
    private (Guid Page, SortKey Key, bool Backward)? _sorted;

    private void Changing()
    {
        if (!_model.IsShowing) return;
        _lookUntil = DateTime.UtcNow.AddSeconds(3);
        _look.Start();
    }

    private async Task Follow()
    {
        if (!_model.IsShowing || DateTime.UtcNow > _lookUntil) { _look.Stop(); return; }
        if (_isLooking) return;
        _isLooking = true;
        try { _model.SetIconPixels(await Worker.Shell.Run(RealIcons.Pixels)); } finally { _isLooking = false; }
    }

    private void Resize(int pixels)
    {
        _model.SetIconPixels(pixels);
        _ = Worker.Shell.Run(() => RealIcons.Resize(pixels));
    }

    /// <summary>同じものを続けて選んだ時は、逆の順にする。</summary>
    private void Arrange(SortKey key)
    {
        var page = _model.Board.Page.Id;
        var backward = _sorted is { } s && s.Page == page && s.Key == key ? !s.Backward : key is SortKey.Size or SortKey.Changed;
        _sorted = (page, key, backward);
        _model.Arrange(key, backward);
    }

    public void Hide()
    {
        if (_isClosed || _window is not { IsVisible: true }) return;
        ActionLog.Write("アイコンの画面を非表示");
        _window.Hide();
    }

    /// <summary>ほかのアプリが前に出た時に、いちばん後ろへ戻す。</summary>
    public void Lower(nint front)
    {
        if (_window is not { IsVisible: true } || front == 0 || front == _handle || front == _focus.Handle() || Native.IsDesktop(front)) return;
        Native.SetWindowPos(_handle, Native.Bottom, 0, 0, 0, 0, Native.Stay);
        ActionLog.Write("ほかのアプリが前に出たので、アイコンの画面を後ろへ");
    }

    /// <summary>エクスプローラーが動き直して、持ち主と一緒に窓が消えた時に作り直す。</summary>
    public void Keep()
    {
        var progman = Native.FindWindow("Progman", null);
        if (!_model.IsPaging || _window is not { } old || progman == 0) return;
        if (!_isClosed && old.IsVisible && progman == _progman && Native.IsWindow(_handle))
        {
            if (!Equals(_fitted, Room())) Fit(); // タスクバーを動かした時や、自動で隠す設定を変えた時
            return;
        }
        old.Content = null;
        try { old.Close(); } catch (InvalidOperationException) { }
        Build();
        Refresh();
    }

    // 表示

    private void Refresh()
    {
        Native.TakesRight = _model.IsShowing;
        if (!_model.IsPaging) { Hide(); return; }
        Show();
        var (board, page) = (_model.Board, _model.Board.Page);
        foreach (var id in _pages.Keys.Where(k => board.Pages.All(p => p.Id != k)).ToList()) { _root.Children.Remove(_pages[id]); _pages.Remove(id); }
        if (!_pages.TryGetValue(page.Id, out var view)) _pages[page.Id] = view = new PageView(this);
        if (!_model.IsShowing || _shown != page.Id) _selected = [];
        // 別のページへ移した物が選ばれたまま残ると、見えないファイルまで削除してしまう
        else _selected.IntersectWith(page.Items.Select(i => i.Name));
        // 最初のページは本物のデスクトップなので、ここには何も並べない
        view.Fill(_model.IsShowing ? page : new(), _shown == page.Id);
        view.Select(_selected);
        _bar.Refresh();
        _bar.IsVisible = _model.ShowsBar;
        if (_shown != page.Id)
        {
            Turn(view);
            // 最初のページで大きさを変えた後かもしれないので、見直しておく
            _sorted = null;
            Changing();
        }
        Shape();
    }

    private void Turn(PageView view)
    {
        var old = _shown is { } s && _pages.TryGetValue(s, out var o) ? o : null;
        // 最後のページから最初へ回る時も、押した向きに動いて見えるように
        int count = _model.Board.Pages.Count, step = _model.Board.Current - _shownIndex;
        var forward = count > 2 && Math.Abs(step) == count - 1 ? step < 0 : step > 0;
        (_shown, _shownIndex) = (_model.Board.Page.Id, _model.Board.Current);
        var far = _root.Bounds.Width * 0.45 * (forward ? 1 : -1);
        view.Transitions = null;
        if (!_root.Children.Contains(view)) _root.Children.Insert(0, view);
        if (old is null) { (view.RenderTransform, view.Opacity) = (Look.Shift(0, 0), 1); return; }
        (view.RenderTransform, view.Opacity) = (Look.Shift(far, 0), 0);
        Dispatcher.UIThread.Post(() =>
        {
            foreach (var (v, x, opacity) in new[] { (view, 0d, 1d), (old, -far, 0d) })
            {
                if (v == view && _shown != _model.Board.Page.Id) continue;
                v.Transitions = [Look.Moves(450), Look.Number(Visual.OpacityProperty, 350)];
                (v.RenderTransform, v.Opacity) = (Look.Shift(x, 0), opacity);
            }
        }, DispatcherPriority.Loaded);
        DispatcherTimer.RunOnce(() => { foreach (var v in _pages.Values.Where(v => _shown is not { } id || _pages.GetValueOrDefault(id) != v)) _root.Children.Remove(v); }, TimeSpan.FromMilliseconds(470));
    }

    private List<Rect> Solid()
    {
        var rects = new List<Rect>();
        if (_shown is { } id && _pages.TryGetValue(id, out var view)) rects.AddRange(view.Frames.Select(f => f.Deflate(new Thickness(Gap(f.Width), 3))));
        if (_bar.IsVisible) rects.Add(new Rect(Canvas.GetLeft(_bar), Canvas.GetTop(_bar), _bar.Bounds.Width, _bar.Bounds.Height).Inflate(1));
        return rects;
    }

    /// <summary>窓の形を、アイコンとバーのある所だけにする。動いている間とドラッグ中は、画面全体にする。</summary>
    private void Shape()
    {
        if (_window is not { IsVisible: true }) return;
        var isWhole = _model.Dragging is not null && (_model.IsShowing || !_model.IsExplorerDrag) || _barGrab is not null || _band.IsVisible;
        var shape = isWhole ? "全体" : _shown + string.Join(";", Solid());
        if (shape == _shape) return;
        _shape = shape;
        Native.SetWindowRgn(_handle, 0, true);
        _settle.Stop();
        if (!isWhole) _settle.Start();
    }

    private void Cut()
    {
        if (_window is not { IsVisible: true }) return;
        var whole = Native.CreateRectRgn(0, 0, 0, 0);
        foreach (var r in Solid())
        {
            var one = Native.CreateRectRgn((int)(r.X * _scaling), (int)(r.Y * _scaling), (int)Math.Ceiling(r.Right * _scaling), (int)Math.Ceiling(r.Bottom * _scaling));
            Native.CombineRgn(whole, whole, one, 2);
            Native.DeleteObject(one);
        }
        Native.SetWindowRgn(_handle, whole, true); // 渡した形は、Windows が片付ける
    }

    // バー

    private void PlaceBar()
    {
        if (_window is null || _barGrab is not null) return;
        SetBar(_model.BarAt is { } p ? (p.X * _window.Width, p.Y * _window.Height) : null);
        Shape();
    }

    private void SetBar((double X, double Y)? center)
    {
        // 上や左右に置いたタスクバーも避ける
        var (left, right) = (_area.X - Side, _area.Right + Side - (_edge.IsOpen ? Edge.Width + 16 : 0));
        var height = _window!.Height;
        var at = center ?? ((left + right) / 2, height - _bottom - BarHeight / 2);
        var f = BarPlace.Frame(at.Item1, at.Item2, _bar.Bounds.Width, BarHeight, new(left, _area.Y - Top, right - left, height - _bottom + 8 - (_area.Y - Top)));
        Canvas.SetLeft(_bar, f.X);
        Canvas.SetTop(_bar, f.Y);
    }

    private void DragBar(Point from, Point p, bool ended)
    {
        _barGrab ??= (from.X - Canvas.GetLeft(_bar) - _bar.Bounds.Width / 2, from.Y - Canvas.GetTop(_bar) - BarHeight / 2);
        SetBar((p.X - _barGrab.Value.X, p.Y - _barGrab.Value.Y));
        if (ended)
        {
            _barGrab = null;
            _model.BarAt = ((Canvas.GetLeft(_bar) + _bar.Bounds.Width / 2) / _window!.Width, (Canvas.GetTop(_bar) + BarHeight / 2) / _window.Height);
        }
        Shape();
    }

    // メニュー

    private void Pop(IReadOnlyList<Native.MenuItem> items)
    {
        Focus();
        Native.Menu(_edge.IsOpen ? _edge.Handle : _focus.Handle(), items)?.Invoke();
    }

    private void ShowBarMenu() => Pop([new("最初の位置に戻す", () => { _model.BarAt = null; PlaceBar(); })]);

    private void ShowMenu(string name)
    {
        string[] names = [name, .. _selected.Where(n => n != name)];
        var entries = names.Where(_model.Entries.ContainsKey).Select(n => _model.Entries[n]).ToList();
        if (entries.Count == 0) return;
        var own = new List<Native.MenuItem>();
        if (entries.Count == 1 && !name.StartsWith("::")) own.Add(new("エクスプローラーで表示", () => DesktopFolder.Reveal(entries[0])));
        var others = _model.Board.Pages.Where(p => p != _model.Board.Page).Select(p => new Native.MenuItem(p.Name, () => _model.Move(names, p.Id))).ToList();
        if (others.Count > 0) own.Add(new("ページに移動", Children: others));
        Focus();
        if (!ShellMenu.Show(_edge.IsOpen ? _edge.Window : _focus, entries, [new(null), .. own])) Pop([new("開く", () => entries.ForEach(DesktopFolder.Open)), .. own]);
    }

    private void RightClicked(NativePoint at)
    {
        if (!_model.IsShowing) return;
        // 自分のメニューを開いたまま、別の所を右クリックした時は、先に閉じてから開き直す
        if (!_isMenuOpen) { ShowBlankMenu(at); return; }
        Native.CloseMenus(_edge.IsOpen ? _edge.Handle : _focus.Handle());
        DispatcherTimer.RunOnce(() => { if (!_isMenuOpen) ShowBlankMenu(at); }, TimeSpan.FromMilliseconds(80));
    }

    private bool _isMenuOpen;

    /// <summary>何もない所の右クリックメニュー。本物のアイコンを隠している間は、エクスプローラーの「並べ替え」が選べなくなるので、代わりに出す。
    /// 「貼り付け」「新規作成」などは、Windows から受け取ったものをそのまま並べる。</summary>
    private void ShowBlankMenu(NativePoint at)
    {
        Select([]);
        Focus();
        var spot = _root.PointToClient(new PixelPoint(at.X, at.Y)) - _area.Position;
        var cell = _model.GridFor(_model.Board.Page).At(spot.X, spot.Y);
        List<Native.MenuItem> top =
        [
            new("表示", Children: [new("大アイコン", () => Resize(96)), new("中アイコン", () => Resize(48)), new("小アイコン", () => Resize(32))]),
            new("並べ替え", Children: [new("名前", () => Arrange(SortKey.Name)), new("サイズ", () => Arrange(SortKey.Size)), new("項目の種類", () => Arrange(SortKey.Kind)), new("更新日時", () => Arrange(SortKey.Changed))]),
            new("最新の情報に更新", _model.ReloadSoon), new(null),
            new("貼り付け", () => { _model.PlaceNext(cell, renames: false); Native.TellDesktop(Paste); }, Enabled: Native.HasFilesToPaste),
            new("ショートカットの貼り付け", () => { _model.PlaceNext(cell, renames: false); ShellMenu.Do(_focus, [new(new("デスクトップ"), DesktopFolder.Mine, "", default)], "pastelink", false); }, Enabled: Native.HasFilesToPaste),
            new("元に戻す", () => Native.TellDesktop(Undo)), new("やり直し", Redo), new(null),
        ];
        void First() => _model.Go(0);
        List<Native.MenuItem> bottom =
        [
            new(null), new("ディスプレイ設定", () => DesktopFolder.Start("ms-settings:display")), new("個人用設定", () => DesktopFolder.Start("ms-settings:personalization")),
            new("エクスプローラーで開く", () => DesktopFolder.Start(DesktopFolder.Mine)),
            new("最初のページで使える項目", Children: [new("アイコンの自動整列", First), new("アイコンを等間隔に整列", First), new("デスクトップ アイコンの表示", First)]),
        ];
        _isMenuOpen = true;
        try { if (!ShellMenu.ShowFolder(_edge.IsOpen ? _edge.Window : _focus, DesktopFolder.Mine, top, bottom, verb =>
        {
            if (verb is "properties") return false;
            _model.PlaceNext(cell, renames: true);
            return NewFile.Make(verb);
        })) Pop([.. top, .. bottom.Skip(1)]); }
        finally { _isMenuOpen = false; }
    }

    /// <summary>アイコンを押したら、前のアプリから入力を外す。選んだつもりで Delete を押した時に、エクスプローラーで選んでいた別のファイルが消えるのを防ぐ。</summary>
    private void Focus()
    {
        Take();
        // 押されたアイコンの方へキーの行き先が移ることがあるので、クリックの処理が終わってからもう一度確かめる
        Dispatcher.UIThread.Post(Take, DispatcherPriority.Background);
    }

    private void Take()
    {
        var front = Native.GetForegroundWindow();
        // パネルや名前の変更を開いている間は、そのまま
        if (Native.IsMine(front) && front != _handle && front != _focus.Handle()) return;
        if (!_focus.IsVisible)
        {
            (_focus.Width, _focus.Height, _focus.Position) = (1, 1, new(-32000, -32000));
            _focus.Show();
            _focus.Position = new(-32000, -32000);
            Native.MakeQuiet(_focus, takesFocus: true);
        }
        if (front != _focus.Handle()) Native.SetForegroundWindow(_focus.Handle());
        Native.SetFocus(_focus.Handle());
        (_focus.Content as Control)?.Focus();
        Note($"入力を受け取る 前={front:x} 後={Native.GetForegroundWindow():x} 自分={_focus.Handle():x} 画面={_handle:x}");
    }

    /// <summary>確認の時だけ、動きを書き出す。</summary>
    [System.Diagnostics.Conditional("CHECK")]
    private static void Note(string text) => Console.Error.WriteLine(text);

    private void Select(IEnumerable<string> names) { _selected = [.. names]; foreach (var p in _pages.Values) p.Select(_selected); }

    // 囲んで選ぶ

    /// <summary>何もない所（＝後ろの本物のデスクトップ）で左ボタンが押された。</summary>
    private void Pressed(NativePoint from)
    {
        if (!_model.IsPaging || _model.Dragging is not null || _window is not { IsVisible: true }) return;
        if (_model.IsShowing) Band(new(from.X, from.Y)); else _ = FollowExplorer(from);
    }

    private void Band(PixelPoint from)
    {
        HashSet<string> kept = Native.IsAdding ? [.. _selected] : [];
        Select(kept);
        var start = _root.PointToClient(from);
        _bandTimer?.Stop();
        _bandTimer = new(TimeSpan.FromMilliseconds(12), DispatcherPriority.Input, (_, _) =>
        {
            Native.GetCursorPos(out var at);
            if (!Native.IsHeld || !_model.IsShowing)
            {
                _bandTimer!.Stop();
                if (_band.IsVisible) { _band.IsVisible = false; Shape(); }
                // エクスプローラーに入力が残っていると、隠れている本物のアイコンがキー操作の相手になってしまう
                if (_model.IsShowing) Focus();
                return;
            }
            var p = _root.PointToClient(new PixelPoint(at.X, at.Y));
            if (!_band.IsVisible && Point.Distance(start, p) < 5) return;
            var box = new Rect(start, p).Normalize();
            (_band.Width, _band.Height) = (box.Width, box.Height);
            Canvas.SetLeft(_band, box.X);
            Canvas.SetTop(_band, box.Y);
            if (!_band.IsVisible) { _band.IsVisible = true; Shape(); }
            var inside = _shown is { } id && _pages.TryGetValue(id, out var view) ? view.Inside(box) : [];
            var next = new HashSet<string>(kept);
            next.SymmetricExceptWith(inside);
            if (!next.SetEquals(_selected)) Select(next);
        });
        _bandTimer.Start();
    }

    /// <summary>最初のページでは、エクスプローラーのアイコンをドラッグする。その間も上の一覧を出して、ほかのページへ移せるようにする。</summary>
    private async Task FollowExplorer(NativePoint from)
    {
        await Task.Delay(50); // 押されたアイコンを、エクスプローラーが選ぶまで待つ
        var paths = await Worker.Shell.Run(RealIcons.Selected) ?? [];
        var names = _model.Entries.Values.Where(e => paths.Contains(e.Path, StringComparer.OrdinalIgnoreCase)).Select(e => e.File.Name).ToList();
        if (names.Count == 0) return;
        for (; ; await Task.Delay(15))
        {
            if (!Native.IsHeld || _model.IsShowing || !_model.IsPaging || _model.Dragging is not null) return;
            Native.GetCursorPos(out var at);
            if (Math.Abs(at.X - from.X) + Math.Abs(at.Y - from.Y) > 8) break;
        }
        _model.SetDragging(names, isExplorer: true);
        while (Native.IsHeld) await Task.Delay(30);
        await Task.Delay(300); // 落とした先の処理が終わってから片付ける
        if (_model.IsExplorerDrag) _model.SetDragging(null);
    }

    /// <summary>アイコンの左右に空けるすき間。ここから囲み始められる。</summary>
    private static double Gap(double cell) => cell * 0.105;

    /// <summary>1ページ分のアイコン。</summary>
    private sealed class PageView(Desk desk) : Canvas
    {
        private readonly Dictionary<string, IconView> _icons = [];
        public string? Under(Point p) => _icons.Where(i => new Rect(GetLeft(i.Value) + i.Value.Margin.Left, GetTop(i.Value) + 6, Math.Max(i.Value.Width, 1), Math.Max(i.Value.Height - 6, 1)).Contains(p)).Select(i => i.Key).FirstOrDefault();
        public void Aim(string? name) { foreach (var (n, icon) in _icons) icon.IsTarget = n == name; }
        public List<Rect> Frames { get; } = [];

        public void Fill(Page page, bool animated)
        {
            var model = desk._model;
            var (items, grid) = (model.Items(page), model.GridFor(page));
            var places = grid.Places(items);
            foreach (var name in _icons.Keys.Where(n => !places.ContainsKey(n)).ToList()) { Children.Remove(_icons[name]); _icons.Remove(name); }
            Frames.Clear();
            foreach (var item in items)
            {
                var f = grid.Frame(places[item.Name]);
                var r = new Rect(f.X + desk._area.X, f.Y + desk._area.Y, f.Width, f.Height);
                Frames.Add(r);
                var isNew = !_icons.TryGetValue(item.Name, out var icon);
                if (icon is null) Children.Add(_icons[item.Name] = icon = new IconView(desk, item.Name));
                icon.Transitions = animated && !isNew ? [Look.Number(LeftProperty, 350), Look.Number(TopProperty, 350)] : null;
                SetLeft(icon, r.X);
                SetTop(icon, r.Y);
                icon.Fill(model.Entries[item.Name].Label, model.Pictures.GetValueOrDefault(item.Name), r.Size, grid.Scale);
            }
        }

        public void Select(IReadOnlySet<string> names) { foreach (var (n, icon) in _icons) icon.IsSelected = names.Contains(n); }
        public IEnumerable<string> Inside(Rect box) => _icons.Where(i => new Rect(GetLeft(i.Value) + i.Value.Margin.Left, GetTop(i.Value) + 6, Math.Max(i.Value.Width, 1), Math.Max(i.Value.Height - 6, 1)).Intersects(box)).Select(i => i.Key).ToList();
    }

    private sealed class IconView : Border
    {
        private static readonly IBrush Chosen = Brush.Parse("#47FFFFFF"), Over = Brush.Parse("#24FFFFFF"), Aimed = Brush.Parse("#8C3D8BE0");
        private readonly Image _picture = new() { Stretch = Stretch.Uniform };
        // 明るい壁紙でも読めるように、少しずつずらした黒い文字を下に重ねる。ぼかしの影は、アイコンの数だけ重くなる
        private readonly TextBlock[] _labels = [Label(-1, 0.5, 0.45), Label(1, 0.5, 0.45), Label(0, 1.5, 0.5), Label(0, 1, 0.6), Label(0, 0, 1)];
        private readonly Panel _words = new();
        private bool _isSelected, _isHovered, _isTarget, _wasOnly;
        private DispatcherTimer? _renaming;
        private Point? _start;

        private static TextBlock Label(double x, double y, double opacity) => new()
        {
            Foreground = opacity == 1 ? Brushes.White : Brushes.Black, Opacity = opacity, RenderTransform = x == 0 && y == 0 ? null : new TranslateTransform(x, y),
            TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis, IsHitTestVisible = false,
        };

        public IconView(Desk desk, string name)
        {
            CornerRadius = new(6);
            _words.Children.AddRange(_labels);
            Padding = new(2, 0);
            // 名前が途中で切れている時だけ、全部を見せる。いつも出すと、隣のアイコンを押すじゃまになる
            ToolTip.SetPlacement(this, PlacementMode.Bottom);
            AddHandler(ToolTip.ToolTipOpeningEvent, (_, e) => e.Cancel = !_labels[^1].TextLayout.TextLines.Any(l => l.HasCollapsed));
            Background = Brushes.Transparent;
            Child = new StackPanel { Children = { _picture, _words } };
            PointerEntered += (_, _) => { _isHovered = true; Paint(); };
            PointerExited += (_, _) => { _isHovered = false; Paint(); };
            PointerPressed += (_, e) =>
            {
                _renaming?.Stop();
                _wasOnly = desk._selected.SetEquals([name]) && Native.IsMine(Native.GetForegroundWindow()) && !Native.IsAdding;
                desk._anchor = name;
                var isLeft = e.GetCurrentPoint(this).Properties.IsLeftButtonPressed;
                if (isLeft && Native.IsAdding) desk.Select(desk._selected.Contains(name) ? desk._selected.Where(n => n != name) : desk._selected.Append(name));
                else if (!desk._selected.Contains(name)) desk.Select([name]);
                desk.Focus();
                if (!isLeft) return;
                _start = desk._selected.Contains(name) ? e.GetPosition(this) : null;
                if (e.ClickCount != 2) return;
                _start = null;
                foreach (var n in desk._selected.ToList()) if (desk._model.Entries.TryGetValue(n, out var entry)) DesktopFolder.Open(entry);
            };
            PointerMoved += (_, e) =>
            {
                if (_start is not { } s || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed || Point.Distance(s, e.GetPosition(this)) < 5) return;
                _start = null;
                e.Pointer.Capture(null);
                Dispatcher.UIThread.Post(() => IconDrag.Run(desk._handle, desk._model, [name, .. desk._selected.Where(n => n != name)]));
            };
            PointerReleased += (_, e) =>
            {
                // まとめて選んだ中の1つを、動かさずにクリックした時は、それだけを選ぶ
                if (_start is not null && e.InitialPressMouseButton == MouseButton.Left && !Native.IsAdding)
                {
                    desk.Select([name]);
                    // 選んであるものの名前の所を、もう一度ゆっくりクリックすると、名前を変更できる
                    if (_wasOnly && e.GetPosition(_words).Y > 0)
                    {
                        _renaming = new(TimeSpan.FromMilliseconds(600), DispatcherPriority.Normal, (_, _) => { _renaming!.Stop(); if (desk._selected.SetEquals([name]) && desk._model.Dragging is null) desk.Rename(); });
                        _renaming.Start();
                    }
                }
                _start = null;
                if (e.InitialPressMouseButton == MouseButton.Right) Dispatcher.UIThread.Post(() => desk.ShowMenu(name));
            };
        }

        public bool IsSelected { set { _isSelected = value; Paint(); } }
        /// <summary>ドラッグしているものを、中に入れられる。</summary>
        public bool IsTarget { set { if (_isTarget != value) { _isTarget = value; Paint(); } } }
        private void Paint() => Background = _isTarget ? Aimed : _isSelected ? Chosen : _isHovered ? Over : Brushes.Transparent;

        public void Fill(string label, IImage? picture, Size size, double scale)
        {
            (Width, Height) = (size.Width - Gap(size.Width) * 2, size.Height - 6);
            Margin = new(Gap(size.Width), 3);
            _picture.Source = picture;
            (_picture.Width, _picture.Height, _picture.Margin) = (56 * scale, 56 * scale, new(0, 8 * scale, 0, 5 * scale));
            if (_labels[0].Text != label) { foreach (var l in _labels) l.Text = label; ToolTip.SetTip(this, label); AutomationProperties.SetName(this, label); }
            foreach (var l in _labels) l.FontSize = Math.Max(12.5 * scale, 9);
        }
    }

    /// <summary>デスクトップに置く切り替えバー。左右の矢印でページを替え、名前を押すとパネルが出る。ドラッグで好きな場所へ動かせる。</summary>
    private sealed class Bar : Border
    {
        private readonly PagerModel _model;
        private readonly Border _dot = Look.Dot();
        private readonly TextBlock _name = Look.Text(bold: true), _count = Look.Text(size: 13, color: "SecondaryBrush");
        private readonly StackPanel _dots = new() { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
        private Point? _start;
        private bool _isDragging;

        public Bar(PagerModel model, Action open, Action<Point, Point, bool> drag, Action menu)
        {
            _model = model;
            (Height, BorderThickness, Padding) = (BarHeight, new(1), new(4, 0));
            this.Set(BackgroundProperty, "PanelBrush").Set(BorderBrushProperty, "EdgeBrush").Set(CornerRadiusProperty, "BarRadius");
            _name.MaxWidth = 200;
            var middle = Look.Plain(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Children = { _dot, _name, _dots, _count } }, "パネルを開く", open);
            (middle.Padding, middle.Height) = (new(8, 0), 30);
            middle.Set(Button.CornerRadiusProperty, "BarButtonRadius");
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { Arrow(-1), middle, Arrow(1) } };
            AddHandler(PointerPressedEvent, (_, e) => { if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) _start = e.GetPosition(null); }, RoutingStrategies.Tunnel, true);
            AddHandler(PointerMovedEvent, (_, e) =>
            {
                if (_start is not { } s) return;
                var p = e.GetPosition(null);
                if (!_isDragging)
                {
                    if (Point.Distance(s, p) < 5) return;
                    _isDragging = true;
                    e.Pointer.Capture(this); // ボタンから取り上げるので、離してもページは替わらない
                }
                drag(s, p, false);
                e.Handled = true;
            }, RoutingStrategies.Tunnel, true);
            AddHandler(PointerReleasedEvent, (_, e) =>
            {
                var from = _start ?? default;
                _start = null;
                if (_isDragging) { _isDragging = false; drag(from, e.GetPosition(null), true); e.Handled = true; }
                else if (e.InitialPressMouseButton == MouseButton.Right) Dispatcher.UIThread.Post(menu);
            }, RoutingStrategies.Tunnel, true);
        }

        private Button Arrow(int step)
        {
            var b = Look.Plain(Look.Mark(step < 0 ? Look.Left : Look.Right, 2), step < 0 ? "前のページ" : "次のページ", () => _model.Step(step));
            (b.Width, b.Height) = (32, 30);
            return b.Set(Button.CornerRadiusProperty, "BarButtonRadius");
        }

        public void Refresh()
        {
            var board = _model.Board;
            _dot.Background = Look.Brush(board.Page.Color);
            _name.Text = board.Page.Name;
            _count.Text = $"{board.Current + 1}／{board.Pages.Count}";
            var count = board.Pages.Count <= 12 ? board.Pages.Count : 0;
            while (_dots.Children.Count > count) _dots.Children.RemoveAt(count);
            while (_dots.Children.Count < count) _dots.Children.Add(new Border { Height = 7, Width = 7, CornerRadius = new(3.5), Transitions = [Look.Number(WidthProperty, 300)] });
            for (var n = 0; n < count; n++)
            {
                var dot = (Border)_dots.Children[n];
                dot.Width = n == board.Current ? 18 : 7;
                if (n == board.Current) { dot.Background = Look.Brush(board.Pages[n].Color); dot.Opacity = 1; }
                else { dot.Set(BackgroundProperty, "SecondaryBrush"); dot.Opacity = 0.45; }
            }
        }
    }
}
