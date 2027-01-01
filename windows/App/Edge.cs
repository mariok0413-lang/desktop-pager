using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Threading;

namespace DesktopPager;

/// <summary>右端から出るパネルと、画面の両端の矢印、ドラッグ中だけ上に出すページの一覧。</summary>
internal sealed class Edge
{
    public const double Width = 300;
    private const double Room = 16, ArrowWidth = 62, StripHeight = 50;
    private readonly PagerModel _model;
    private readonly PagesPanel _view;
    private readonly Updater _updater;
    private readonly ReviewDesk _reviews;
    private readonly Window _panel, _strip;
    private readonly Border _stripBack = new() { BorderThickness = new(0, 0, 0, 1) };
    private readonly StackPanel _chips = new() { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly (int Step, Window Window, Border Face)[] _arrows;
    private readonly List<object> _keep = []; // ドロップの受け口は、使っている間ずっと持っておく
    private DateTime _closedAt;
    private (nint Hook, Native.HookProc Proc)? _clicks; // 使っている間は片付けられないように、関数も持っておく
    private bool _showsArrows, _showsStrip;

    public bool IsOpen { get; private set; }
    public nint Handle => _panel.Handle();
    public Window Window => _panel;
    public event Action? Changed;

    public Edge(PagerModel model, Updater updater, ReviewDesk reviews)
    {
        (_model, _updater, _reviews) = (model, updater, reviews);
        _view = new(model, updater, reviews, Close) { RenderTransform = Look.Shift(Width + 60, 0), Transitions = [Look.Moves(400)] };
        _panel = Look.Glass(_view, true);
        _panel.ShowActivated = true;
        _panel.Once(() => { Native.MakeQuiet(_panel, takesFocus: true); Watch(_panel, _view.Find); });
        _panel.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { if (model.Editing is null) Close(); else model.Edit(null); }
            else if (_view.Side is null && e.Source is not TextBox && e.Key is Key.Left or Key.Right && model.Editing is null) model.Step(e.Key == Key.Left ? -1 : 1);
            else return;
            e.Handled = true;
        };

        _stripBack.Child = _chips;
        (_stripBack.CornerRadius, _stripBack.BorderThickness) = (new(0, 0, 12, 12), new(1, 0, 1, 1));
        _stripBack.Set(Border.BackgroundProperty, "PanelBrush").Set(Border.BorderBrushProperty, "BandBrush");
        _stripBack.RenderTransform = Look.Shift(0, -StripHeight - 6);
        _stripBack.Transitions = [Look.Moves(300)];
        _strip = Look.Glass(_stripBack, true);
        _strip.Once(() => { Native.MakeQuiet(_strip); Watch(_strip, FindChip); });

        _arrows = new[] { -1, 1 }.Select(step =>
        {
            var mark = Look.Mark(step < 0 ? Look.Left : Look.Right, 1.9, "ArrowMarkBrush");
            mark.RenderTransform = new ScaleTransform(1.35, 1.35);
            var face = new Border
            {
                Width = 34, Height = 96, BorderThickness = new(1),
                Child = mark, HorizontalAlignment = step < 0 ? HorizontalAlignment.Left : HorizontalAlignment.Right, Margin = new(6, 0), Opacity = 0, Cursor = new(StandardCursorType.Hand),
                Transitions = [Look.Number(Visual.OpacityProperty, 200), Look.Number(Layoutable.WidthProperty, 250)],
            };
            face.Set(Border.BackgroundProperty, "ArrowBrush").Set(Border.BorderBrushProperty, "ArrowEdgeBrush").Set(Border.CornerRadiusProperty, "ArrowRadius");
            face.SetValue(Avalonia.Automation.AutomationProperties.NameProperty, step < 0 ? "前のページ" : "次のページ");
            var window = Look.Glass(face, true);
            window.Once(() =>
            {
                Native.MakeQuiet(window);
                Watch(window, _ => new($"矢印{step}", () => model.Move(model.Dragging!, model.Board.Page.Id), () => model.Step(step), Repeats: true));
            });
            face.PointerEntered += (_, _) => face.Width = 48;
            face.PointerExited += (_, _) => face.Width = 34;
            face.PointerPressed += (_, e) => { if (e.GetCurrentPoint(face).Properties.IsLeftButtonPressed) model.Step(step); };
            return (step, window, face);
        }).ToArray();
        model.Changed += Refresh;
    }

    private void Watch(Window w, Func<PixelPoint, DropSpot?> find) => _keep.Add(new DropWindow(w.Handle(), _model, find));

    private DropSpot? FindChip(PixelPoint p)
    {
        for (var n = 0; n < _chips.Children.Count && n < _model.Board.Pages.Count; n++)
        {
            var at = _chips.Children[n].PointToClient(p);
            if (at.X < -4 || at.X > _chips.Children[n].Bounds.Width + 4) continue;
            var (index, id) = (n, _model.Board.Pages[n].Id);
            // 画面の一番上まで受け取る
            return new($"一覧{id}", () => _model.Move(_model.Dragging!, id), () => _model.Go(index));
        }
        return null;
    }

    private Screen? Main => _panel.Screens.Primary ?? _panel.Screens.All.FirstOrDefault();

    /// <summary>ほかのアプリやデスクトップが前に出たら（＝外をクリックしたら）閉じる。自分のアイコンや矢印を触っている間は、開いたままにする。</summary>
    public void Outside(nint front)
    {
        if (!IsOpen || front == 0 || Native.IsMine(front)) return;
        _closedAt = DateTime.UtcNow;
        Close();
    }

    /// <summary>もともと前にあった窓を押した時は「前に出た」の知らせが来ないので、クリックそのものも見る。</summary>
    private void ClickedOutside() => Dispatcher.UIThread.Post(() =>
    {
        if (!IsOpen) return;
        _closedAt = DateTime.UtcNow;
        Close();
    });

    public void ClickedIcon()
    {
        // アイコンを押した時には、もう「外をクリック」で閉じている。続けて開き直さない
        if (DateTime.UtcNow - _closedAt < TimeSpan.FromMilliseconds(400)) return;
        Toggle();
    }

    public void Toggle() { if (IsOpen) Close(); else Open(); }

    public void Open()
    {
        _updater.CheckIfDue();
        _reviews.Refresh();
        if (Main is not { } screen) return;
        if (!IsOpen) _view.Show(null, animated: false); // 前に開いていた設定などは残さない
        var (area, s) = (screen.WorkingArea, screen.Scaling);
        _panel.Width = Width + 8 + Room;
        _panel.Height = area.Height / s;
        _panel.Position = new((int)(area.Right - _panel.Width * s), area.Y);
        if (!IsOpen) ActionLog.Write("パネルを開いた");
        IsOpen = true;
        _clicks ??= Native.WatchClicks(ClickedOutside);
        _panel.Show();
        _panel.Position = new((int)(area.Right - _panel.Width * s), area.Y);
        _panel.Activate();
        Dispatcher.UIThread.Post(() => { if (IsOpen) _view.RenderTransform = Look.Shift(0, 0); }, DispatcherPriority.Loaded);
        Refresh();
        Changed?.Invoke();
    }

    public void Close()
    {
        if (!IsOpen) return;
        IsOpen = false;
        ActionLog.Write("パネルを閉じた");
        if (_clicks is { } clicks) Native.UnhookWindowsHookEx(clicks.Hook);
        _clicks = null;
        _model.Edit(null);
        _view.RenderTransform = Look.Shift(Width + 60, 0);
        DispatcherTimer.RunOnce(() => { if (!IsOpen) { _panel.Hide(); _view.Show(null, animated: false); } }, TimeSpan.FromMilliseconds(420));
        Refresh();
        Changed?.Invoke();
    }

    private void Refresh()
    {
        _view.Refresh();
        var drags = _model.Dragging is not null;
        // 最初のページでは、左右の端に本物のアイコンが並んでいる。矢印を重ねると、そこへ落とせなくなる
        ShowArrows((IsOpen || drags && !(_model.IsExplorerDrag && !_model.IsShowing)) && _model.IsPaging);
        ShowStrip(drags);
        foreach (var (step, _, face) in _arrows)
        {
            var over = _model.Hover == $"矢印{step}";
            face.Set(Border.BackgroundProperty, over ? "ArrowOverBrush" : "ArrowBrush").Set(Border.BorderBrushProperty, over && Look.IsContrast ? "DropBrush" : "ArrowEdgeBrush");
            if (drags) face.Width = over ? 48 : 34;
        }
        if (!drags) return;
        var pages = _model.Board.Pages;
        while (_chips.Children.Count > pages.Count) _chips.Children.RemoveAt(pages.Count);
        while (_chips.Children.Count < pages.Count) _chips.Children.Add(Chip());
        var width = ChipWidth;
        for (var n = 0; n < pages.Count; n++)
        {
            var chip = (Border)_chips.Children[n];
            var row = (StackPanel)chip.Child!;
            var over = _model.Hover == $"一覧{pages[n].Id}";
            chip.Width = width;
            ((Border)row.Children[0]).Background = Look.Brush(pages[n].Color);
            var text = (TextBlock)row.Children[1];
            (text.Text, text.MaxWidth) = (pages[n].Name, Math.Max(width - 40, 10));
            chip.RenderTransform = Look.Zoom(over ? 1.05 : 1);
            chip.BorderThickness = new(over ? 2 : 1);
            chip.Set(Border.BackgroundProperty, n == _model.Board.Current ? "ChosenBrush" : "HoverBrush");
            if (over && !Look.IsContrast) chip.BorderBrush = Look.Brush(pages[n].Color);
            else chip.Set(Border.BorderBrushProperty, over ? "DropBrush" : !Look.IsContrast ? "EdgeBrush" : n == _model.Board.Current ? "PickBrush" : "ThinBrush");
        }
    }

    private double Whole => (Main?.Bounds.Width ?? 1024) / (Main?.Scaling ?? 1);
    private double ChipWidth => Math.Min(180, (Whole - 24) / _model.Board.Pages.Count - 8);

    private static Border Chip() => new Border
    {
        Height = 38, Transitions = [Look.Moves(250)],
        Child = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 9, HorizontalAlignment = HorizontalAlignment.Center, Children = { Look.Dot(), Look.Text(bold: true) } },
    }.Set(Border.CornerRadiusProperty, "ChipRadius");

    private void ShowArrows(bool show)
    {
        if (show && Main is { } screen)
        {
            var (area, s) = (screen.WorkingArea, screen.Scaling);
            foreach (var (step, window, _) in _arrows)
            {
                (window.Width, window.Height) = (ArrowWidth, 120);
                var at = new PixelPoint(step < 0 ? area.X : (int)(area.Right - (ArrowWidth + (IsOpen ? Width + Room : 0)) * s), (int)(area.Y + (area.Height - 120 * s) / 2));
                if (window.Position != at) window.Position = at;
                if (!_showsArrows) { window.Show(); window.Position = at; }
            }
        }
        if (show == _showsArrows) return;
        _showsArrows = show;
        Dispatcher.UIThread.Post(() => { foreach (var (_, _, face) in _arrows) face.Opacity = _showsArrows ? 1 : 0; }, DispatcherPriority.Loaded);
        // 消える動きが終わってから、土台も片付ける。残すと、透明でもクリックの邪魔になる
        if (!show) DispatcherTimer.RunOnce(() => { if (!_showsArrows) foreach (var (_, window, _) in _arrows) window.Hide(); }, TimeSpan.FromMilliseconds(260));
    }

    private void ShowStrip(bool show)
    {
        if (show == _showsStrip || Main is not { } screen) return;
        _showsStrip = show;
        if (show)
        {
            // ページ名のある所だけを覆う。画面の幅いっぱいに出すと、一番上の段のフォルダーやごみ箱に落とせなくなる
            (_strip.Width, _strip.Height) = (Math.Min(Whole, (ChipWidth + 8) * _model.Board.Pages.Count + 16), StripHeight);
            var at = new PixelPoint(screen.Bounds.X + (int)((Whole - _strip.Width) / 2 * screen.Scaling), screen.Bounds.Y);
            _strip.Position = at;
            _strip.Show();
            _strip.Position = at;
        }
        else DispatcherTimer.RunOnce(() => { if (!_showsStrip) _strip.Hide(); }, TimeSpan.FromMilliseconds(320));
        Dispatcher.UIThread.Post(() => _stripBack.RenderTransform = Look.Shift(0, _showsStrip ? 0 : -StripHeight - 6), DispatcherPriority.Loaded);
    }
}
