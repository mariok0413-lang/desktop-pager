using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Path = Avalonia.Controls.Shapes.Path;

namespace DesktopPager;

internal enum Subpage { Settings, Review }

/// <summary>ページの一覧と、下のスイッチ。設定とレビューも、この中で横に切り替える。</summary>
internal sealed class PagesPanel : Border
{
    private const double RowHeight = 58, EditorHeight = 142, Gap = 2;
    private readonly PagerModel _model;
    private readonly Canvas _list = new() { Margin = new(8), VerticalAlignment = VerticalAlignment.Top };
    private readonly Dictionary<Guid, Row> _rows = [];
    private readonly ScrollViewer _scroll;
    private readonly ToggleSwitch _power, _bar;
    private readonly TextBlock _failed = Look.Text("ページの分け方を保存できませんでした", 12, color: "WarningBrush");
    private readonly StackPanel _denied;
    private readonly Button _add;
    private readonly Control _pages;
    private readonly SettingsPage _settings;
    private readonly ReviewPage _review;
    private readonly ReviewDesk _reviews;
    private bool _isFilling;

    public Subpage? Side { get; private set; }

    public PagesPanel(PagerModel model, Updater updater, ReviewDesk reviews, Action close)
    {
        (_model, _reviews) = (model, reviews);
        Width = Edge.Width;
        HorizontalAlignment = HorizontalAlignment.Right;
        (Margin, BorderThickness) = (new(0, 8, 8, 8), new(1));
        BoxShadow = BoxShadows.Parse("0 3 12 0 #40000000");
        this.Set(BackgroundProperty, "PanelBrush").Set(BorderBrushProperty, "EdgeBrush").Set(CornerRadiusProperty, "PanelRadius");

        _add = Look.Small(Look.Plus, "ページを追加", model.AddPage, "TitleBrush");
        var shut = Look.Small(Look.Close, "閉じる", close, "TitleBrush");
        var settings = Look.Small(Look.Gear, "設定", () => Show(Subpage.Settings), "TitleBrush");
        var review = Look.Small(Look.Star, "レビュー", () => Show(Subpage.Review), "TitleBrush");
        review.IsVisible = Review.IsAvailable;
        var head = new DockPanel { Height = 50, Margin = new(16, 0, 8, 0), LastChildFill = true };
        DockPanel.SetDock(shut, Dock.Right);
        DockPanel.SetDock(settings, Dock.Right);
        DockPanel.SetDock(review, Dock.Right);
        DockPanel.SetDock(_add, Dock.Right);
        head.Children.AddRange([shut, settings, review, _add, Look.Text("ページ", 15, true, "TitleBrush")]);

        (_power, var power) = Look.Switch("ページ分けを使用", on => { if (!_isFilling) model.SetOn(on); });
        (_bar, var bar) = Look.Switch("デスクトップに切り替えバーを表示", on => { if (!_isFilling) model.ShowsBar = on; });
        var note = Look.Text("オフにすると、すべてのアイコンを元のデスクトップの状態で表示します", 12, color: "SecondaryBrush");
        note.TextWrapping = TextWrapping.Wrap;
        note.Margin = new(0, 0, 0, 6);
        var foot = new Border { BorderThickness = new(0, 1, 0, 0), Padding = new(16, 8), Child = new StackPanel { Children = { power, note, bar, _failed } } }.Set(BorderBrushProperty, "BandBrush");

        var why = Look.Text("デスクトップのフォルダーを開けませんでした。フォルダーの場所や、アクセス許可を確認してください。");
        why.TextWrapping = TextWrapping.Wrap;
        var again = new Button { Content = "再確認" };
        again.Click += async (_, _) => await model.Reload();
        _denied = new() { Margin = new(16), Spacing = 12, Children = { Look.Text("デスクトップを読み込めません", bold: true), why, again } };
        _scroll = new() { Content = _list, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };

        var grid = new Avalonia.Controls.Grid { RowDefinitions = new("Auto,Auto,*,Auto") };
        var notices = new StackPanel { Children = { new UpdateNotice(updater), new ReviewNotice(reviews, () => Show(Subpage.Review)) } };
        Avalonia.Controls.Grid.SetRow(notices, 1);
        var top = new Border { BorderThickness = new(0, 0, 0, 1), Child = head }.Set(BorderBrushProperty, "BandBrush");
        Avalonia.Controls.Grid.SetRow(_scroll, 2);
        Avalonia.Controls.Grid.SetRow(_denied, 2);
        Avalonia.Controls.Grid.SetRow(foot, 3);
        grid.Children.AddRange([top, notices, _scroll, _denied, foot]);
        _pages = grid;
        _settings = new(model, updater, () => Show(null));
        _review = new(reviews, () => { if (Side == Subpage.Review) Show(null); }, () => { if (Side == Subpage.Review) ShowPages(); });
        // 影は外側の枠に付けたまま、横に動く中身だけを角丸で切り取る
        Child = new Border { ClipToBounds = true, Child = new Panel { Children = { _pages, _settings, _review } } }.Set(CornerRadiusProperty, "InnerRadius");
        Show(null, animated: false);
    }

    /// <summary>設定やレビューを横から出す。null で一覧に戻る。</summary>
    public void Show(Subpage? page, bool animated = true)
    {
        _reviews.ClearMessage();
        Turn(page, animated);
    }

    /// <summary>送った後のお礼を残したまま、一覧へ戻る。</summary>
    private void ShowPages() => Turn(null, true);

    private void Turn(Subpage? page, bool animated)
    {
        if (_model.Editing is not null) _model.Edit(null);
        if (page == Subpage.Settings) _settings.Opened();
        Side = page;
        Slide(_pages, page is null, -40, animated);
        Slide(_settings, page == Subpage.Settings, 60, animated);
        Slide(_review, page == Subpage.Review, 60, animated);
    }

    private void Slide(Control c, bool show, double from, bool animated)
    {
        c.Transitions = animated ? [Look.Moves(400), Look.Number(OpacityProperty, 300)] : null;
        c.IsHitTestVisible = show;
        if (show) c.IsVisible = true;
        c.RenderTransform = Look.Shift(show ? 0 : from, 0);
        c.Opacity = show ? 1 : 0;
        // 引っ込む動きが終わってから隠す。その間に開き直していたら、そのまま残す
        if (!show && animated) DispatcherTimer.RunOnce(() => { if (!c.IsHitTestVisible) c.IsVisible = false; }, TimeSpan.FromMilliseconds(420));
        else if (!show) c.IsVisible = false;
    }

    public DropSpot? Find(PixelPoint p)
    {
        if (Side is not null) return null;
        foreach (var (id, row) in _rows)
        {
            var at = row.PointToClient(p);
            if (new Rect(row.Bounds.Size).Contains(at)) return new($"行{id}", () => _model.Move(_model.Dragging!, id));
        }
        return null;
    }

    public void Refresh()
    {
        _isFilling = true;
        _power.IsChecked = _model.Board.IsOn;
        _bar.IsChecked = _model.ShowsBar;
        _isFilling = false;
        _bar.IsEnabled = _model.Board.IsOn;
        _failed.IsVisible = _model.SaveFailed;
        _denied.IsVisible = _model.IsDenied;
        _scroll.IsVisible = !_model.IsDenied;
        _add.IsEnabled = _model.IsReady && !_model.IsDenied;

        var pages = _model.Board.Pages;
        foreach (var id in _rows.Keys.Where(k => pages.All(p => p.Id != k)).ToList()) { _list.Children.Remove(_rows[id]); _rows.Remove(id); }
        double y = 0;
        for (var n = 0; n < pages.Count; n++)
        {
            var edits = _model.Editing == pages[n].Id;
            var isNew = !_rows.TryGetValue(pages[n].Id, out var row);
            if (row is null) _list.Children.Add(_rows[pages[n].Id] = row = new Row(this, pages[n].Id) { Width = Edge.Width - 18 });
            row.Fill(pages[n], n, edits);
            Canvas.SetTop(row, y);
            if (isNew) row.Transitions = [Look.Number(Canvas.TopProperty, 350)];
            y += (edits ? EditorHeight : RowHeight) + Gap;
            if (edits && isNew) Dispatcher.UIThread.Post(row.BringIntoView, DispatcherPriority.Loaded);
        }
        _list.Height = y;
    }

    /// <summary>1ページ分の行。編集中は、名前と色の入力に変わる。</summary>
    private sealed class Row : Border
    {
        private readonly PagesPanel _owner;
        private readonly PagerModel _model;
        private readonly Guid _id;
        private readonly Path _back = new() { Data = Geometry.Parse("M2,6 A3,3 0 0 1 5,3 H14 L18,7 H33 A3,3 0 0 1 36,10 V27 A3,3 0 0 1 33,30 H5 A3,3 0 0 1 2,27 Z") };
        private readonly Path _front = new() { Data = Geometry.Parse("M2,12 H36 V27 A3,3 0 0 1 33,30 H5 A3,3 0 0 1 2,27 Z") };
        private readonly TextBlock _name = Look.Text(bold: true), _count = Look.Text(size: 13, color: "SecondaryBrush");
        private readonly Control _plain;
        private readonly Button _open;
        private int _index;
        private bool _isHovered;
        private (double Y, int Index)? _grab;

        public Row(PagesPanel owner, Guid id)
        {
            (_owner, _model, _id) = (owner, owner._model, id);
            this.Set(CornerRadiusProperty, "GroupRadius");
            var texts = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center, Margin = new(12, 0, 0, 0), Children = { _name, _count } };
            var face = new DockPanel { Margin = new(8, 0, 0, 0), LastChildFill = true, Background = Brushes.Transparent };
            face.Children.AddRange([new Canvas { Width = 38, Height = 33, Children = { _back, _front } }, texts]);
            _open = Look.Plain(face, null, () => _model.Go(_index));
            _open.Classes.Add("quiet");
            _open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            _open.VerticalContentAlignment = VerticalAlignment.Stretch;
            _open.HorizontalAlignment = HorizontalAlignment.Stretch;
            _open.VerticalAlignment = VerticalAlignment.Stretch;
            var edit = Look.Small(Look.Pencil, "編集", () => _model.Edit(_id));
            var grip = new Border { Width = 30, Height = 30, Background = Brushes.Transparent, Cursor = new(StandardCursorType.SizeNorthSouth), Child = Look.Mark(Look.Grip, 1.5, "SecondaryBrush") };
            ToolTip.SetTip(grip, "ドラッグで並べ替え");
            grip.PointerPressed += (_, e) => { _grab = (e.GetPosition(_owner).Y, _index); e.Pointer.Capture(grip); Opacity = 0.6; };
            grip.PointerMoved += (_, e) =>
            {
                if (_grab is not { } g) return;
                var place = Math.Clamp(g.Index + (int)Math.Round((e.GetPosition(_owner).Y - g.Y) / (RowHeight + Gap)), 0, _model.Board.Pages.Count - 1);
                if (place != _index) _model.MovePage(_id, place);
            };
            grip.PointerCaptureLost += (_, _) => { _grab = null; Opacity = 1; };
            // 最初のページは本物のデスクトップなので、いつも一番上
            if (_model.Board.Pages[0].Id == id)
            {
                grip = new Border { Width = 30, Height = 30, Background = Brushes.Transparent, Child = Look.Mark(Look.House, 1.5, "SecondaryBrush") };
                ToolTip.SetTip(grip, "元のデスクトップ。すべてのアイコンを表示します");
                AutomationProperties.SetName(grip, "元のデスクトップ");
            }
            var row = new DockPanel { LastChildFill = true, Margin = new(0, 0, 4, 0) };
            DockPanel.SetDock(grip, Dock.Right);
            DockPanel.SetDock(edit, Dock.Right);
            row.Children.AddRange([grip, edit, _open]);
            Child = _plain = row;
            PointerEntered += (_, _) => { _isHovered = true; Paint(); };
            PointerExited += (_, _) => { _isHovered = false; Paint(); };
        }

        public void Fill(Page page, int index, bool edits)
        {
            _index = index;
            Height = edits ? EditorHeight : RowHeight;
            if (_name.Text != page.Name) { _name.Text = page.Name; AutomationProperties.SetName(_open, page.Name); }
            _count.Text = $"{_model.CountOf(page)}個";
            var c = Look.Tone(page.Color);
            _back.Fill = new SolidColorBrush(Color.FromRgb((byte)(c.R * 0.8), (byte)(c.G * 0.8), (byte)(c.B * 0.8)));
            _front.Fill = new SolidColorBrush(c);
            if (edits && Child == _plain) Child = Editor(page); else if (!edits && Child != _plain) Child = _plain;
            Paint();
        }

        private void Paint()
        {
            var isCurrent = _model.Board.IsOn && _model.Board.Current == _index;
            if (Child == _plain && !isCurrent && !_isHovered) Background = Brushes.Transparent;
            else this.Set(BackgroundProperty, isCurrent && Child == _plain ? "ChosenBrush" : "HoverBrush");
            var over = _model.Hover == $"行{_id}";
            BorderThickness = new(2);
            if (over) this.Set(BorderBrushProperty, Look.IsContrast ? "DropBrush" : "SystemControlHighlightAccentBrush");
            else if (isCurrent && Child == _plain) this.Set(BorderBrushProperty, "PickBrush");
            else if (Look.IsContrast && Child != _plain) this.Set(BorderBrushProperty, "ThinBrush");
            else BorderBrush = Brushes.Transparent;
        }

        private Control Editor(Page page)
        {
            var color = page.Color;
            var name = new TextBox { Text = page.Name, Watermark = "ページの名前" };
            AutomationProperties.SetName(name, "ページの名前");
            void Save() => _model.SaveEdit(_id, name.Text ?? "", color);
            name.KeyDown += (_, e) => { if (e.Key == Key.Enter) { Save(); e.Handled = true; } };
            var dots = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
            void Choose(int n)
            {
                color = n;
                for (var i = 0; i < dots.Children.Count; i++) ((Border)((Button)dots.Children[i]).Content!).BorderBrush = i == n ? Look.Brush(i) : Brushes.Transparent;
            }
            for (var n = 0; n < Board.Colors; n++)
            {
                var i = n;
                var dot = Look.Plain(new Border { CornerRadius = new(15), BorderThickness = new(2), Padding = new(2), Child = new Ellipse { Width = 20, Height = 20, Fill = Look.Brush(n) } }, Look.ColorNames[n], () => Choose(i));
                dot.Classes.Add("quiet");
                dots.Children.Add(dot);
            }
            Choose(color);
            Button Make(string title, Action run, params string[] classes)
            {
                var b = new Button { Content = title, Padding = new(11, 5) };
                b.Classes.AddRange(classes);
                b.Click += (_, _) => run();
                return b;
            }
            var buttons = new DockPanel { LastChildFill = false };
            var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { Make("保存", Save, "accent"), Make("キャンセル", () => _model.Edit(null)) } };
            buttons.Children.Add(left);
            if (_model.Board.Pages[0].Id != _id)
            {
                var remove = Make("削除", () => _model.RemovePage(_id));
                ToolTip.SetTip(remove, "中のアイコンは、最初のページに戻ります");
                DockPanel.SetDock(remove, Dock.Right);
                buttons.Children.Add(remove);
            }
            Dispatcher.UIThread.Post(() => { name.Focus(); name.SelectAll(); }, DispatcherPriority.Loaded);
            return new StackPanel { Margin = new(10), Spacing = 10, Children = { name, dots, buttons } };
        }
    }
}
