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
internal sealed class Desk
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
    private string? _selected;

    public Desk(PagerModel model, Edge edge)
    {
        (_model, _edge) = (model, edge);
        _bar = new(model, edge.Toggle, DragBar, ShowBarMenu);
        _barLayer.Children.Add(_bar);
        _root.Children.Add(_barLayer);
        _bar.SizeChanged += (_, _) => PlaceBar();
        _settle = new(TimeSpan.FromMilliseconds(480), DispatcherPriority.Normal, (_, _) => { _settle!.Stop(); Cut(); });
        _settle.Stop();
        Build();
        model.Changed += Refresh;
        edge.Changed += PlaceBar;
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
            var at = _root.PointToClient(p) - _area.Position;
            return new("デスクトップ", () => _model.Put(_model.Dragging!, _model.GridFor(_model.Board.Page).At(at.X, at.Y)));
        });
        _shape = "";
    }

    public void Hide() { if (!_isClosed) _window?.Hide(); }

    /// <summary>ほかのアプリが前に出た時に、いちばん後ろへ戻す。</summary>
    public void Lower(nint front)
    {
        if (_window is not { IsVisible: true } || front == 0 || front == _handle || front == _focus.Handle() || Native.IsDesktop(front)) return;
        Native.SetWindowPos(_handle, Native.Bottom, 0, 0, 0, 0, Native.Stay);
    }

    /// <summary>エクスプローラーが動き直して、持ち主と一緒に窓が消えた時に作り直す。</summary>
    public void Keep()
    {
        var progman = Native.FindWindow("Progman", null);
        if (!_model.IsShowing || _window is not { } old || progman == 0) return;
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
        if (!_model.IsShowing) { Hide(); return; }
        Show();
        var (board, page) = (_model.Board, _model.Board.Page);
        foreach (var id in _pages.Keys.Where(k => board.Pages.All(p => p.Id != k)).ToList()) { _root.Children.Remove(_pages[id]); _pages.Remove(id); }
        if (!_pages.TryGetValue(page.Id, out var view)) _pages[page.Id] = view = new PageView(this);
        view.Fill(page, _shown == page.Id);
        view.Select(_selected);
        _bar.Refresh();
        _bar.IsVisible = _model.ShowsBar;
        if (_shown != page.Id) Turn(view);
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
        if (_shown is { } id && _pages.TryGetValue(id, out var view)) rects.AddRange(view.Frames.Select(f => f.Deflate(3)));
        if (_bar.IsVisible) rects.Add(new Rect(Canvas.GetLeft(_bar), Canvas.GetTop(_bar), _bar.Bounds.Width, _bar.Bounds.Height).Inflate(1));
        return rects;
    }

    /// <summary>窓の形を、アイコンとバーのある所だけにする。動いている間とドラッグ中は、画面全体にする。</summary>
    private void Shape()
    {
        if (_window is not { IsVisible: true }) return;
        var isWhole = _model.Dragging is not null || _barGrab is not null;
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
        if (!_model.Entries.TryGetValue(name, out var entry)) return;
        var own = new List<Native.MenuItem>();
        if (!name.StartsWith("::")) own.Add(new("エクスプローラーで表示", () => DesktopFolder.Reveal(entry)));
        var others = _model.Board.Pages.Where(p => p != _model.Board.Page).Select(p => new Native.MenuItem(p.Name, () => _model.Move(name, p.Id))).ToList();
        if (others.Count > 0) own.Add(new("ページに移動", Children: others));
        Focus();
        if (!ShellMenu.Show(_edge.IsOpen ? _edge.Window : _focus, entry, [new(null), .. own])) Pop([new("開く", () => DesktopFolder.Open(entry)), .. own]);
    }

    /// <summary>アイコンを押したら、前のアプリから入力を外す。選んだつもりで Delete を押した時に、エクスプローラーで選んでいた別のファイルが消えるのを防ぐ。</summary>
    private void Focus()
    {
        if (Native.IsMine(Native.GetForegroundWindow())) return; // パネルを開いている間は、そのまま
        if (!_focus.IsVisible)
        {
            (_focus.Width, _focus.Height, _focus.Position) = (1, 1, new(-32000, -32000));
            _focus.Show();
            _focus.Position = new(-32000, -32000);
            Native.MakeQuiet(_focus, takesFocus: true);
        }
        Native.SetForegroundWindow(_focus.Handle());
    }

    private void Select(string? name) { _selected = name; foreach (var p in _pages.Values) p.Select(name); }

    /// <summary>1ページ分のアイコン。</summary>
    private sealed class PageView(Desk desk) : Canvas
    {
        private readonly Dictionary<string, IconView> _icons = [];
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

        public void Select(string? name) { foreach (var (n, icon) in _icons) icon.IsSelected = n == name; }
    }

    private sealed class IconView : Border
    {
        private static readonly IBrush Chosen = Brush.Parse("#47FFFFFF"), Over = Brush.Parse("#24FFFFFF");
        private readonly Image _picture = new() { Stretch = Stretch.Uniform };
        // 明るい壁紙でも読めるように、少しずつずらした黒い文字を下に重ねる。ぼかしの影は、アイコンの数だけ重くなる
        private readonly TextBlock[] _labels = [Label(-1, 0.5, 0.45), Label(1, 0.5, 0.45), Label(0, 1.5, 0.5), Label(0, 1, 0.6), Label(0, 0, 1)];
        private readonly Panel _words = new();
        private bool _isSelected, _isHovered;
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
            Background = Brushes.Transparent;
            Child = new StackPanel { Children = { _picture, _words } };
            PointerEntered += (_, _) => { _isHovered = true; Paint(); };
            PointerExited += (_, _) => { _isHovered = false; Paint(); };
            PointerPressed += (_, e) =>
            {
                desk.Select(name);
                desk.Focus();
                if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
                _start = e.GetPosition(this);
                if (e.ClickCount == 2 && desk._model.Entries.TryGetValue(name, out var entry)) { _start = null; DesktopFolder.Open(entry); }
            };
            PointerMoved += (_, e) =>
            {
                if (_start is not { } s || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed || Point.Distance(s, e.GetPosition(this)) < 5) return;
                _start = null;
                e.Pointer.Capture(null);
                Dispatcher.UIThread.Post(() => IconDrag.Run(desk._handle, desk._model, name));
            };
            PointerReleased += (_, e) => { _start = null; if (e.InitialPressMouseButton == MouseButton.Right) Dispatcher.UIThread.Post(() => desk.ShowMenu(name)); };
        }

        public bool IsSelected { set { _isSelected = value; Paint(); } }
        private void Paint() => Background = _isSelected ? Chosen : _isHovered ? Over : Brushes.Transparent;

        public void Fill(string label, IImage? picture, Size size, double scale)
        {
            (Width, Height) = (size.Width - 6, size.Height - 6);
            Margin = new(3);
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
