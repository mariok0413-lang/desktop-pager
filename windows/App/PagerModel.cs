using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Text.Json;
using Avalonia;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Threading;

namespace DesktopPager;

/// <summary>アイコンを持ったまま重ねられる場所。Drop は落とした時、Hold は重ねて待った時。</summary>
internal sealed record DropSpot(string Key, Action Drop, Action? Hold = null, bool Repeats = false);

internal sealed class PagerModel
{
    public sealed class Saved
    {
        public bool ShowsBar { get; set; } = true;
        public int IconPixels { get; set; } = IconSize.Normal;
        public double? BarX { get; set; }
        public double? BarY { get; set; }
        public bool ChecksForUpdates { get; set; } = true;
        public string Theme { get; set; } = AppTheme.System.Key();
        public DateTime? FirstUse { get; set; }
        public bool AnsweredReviewNotice { get; set; }
        public bool KeepsLog { get; set; }
    }

    public static readonly string Home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DesktopPager");
    private readonly BoardStore _store = new(Path.Combine(Home, "pages.json"));
    private readonly string _settingsFile = Path.Combine(Home, "settings.json");
    private readonly DesktopFolder _folder = new();
    private readonly Saved _saved = new();
    private readonly Dictionary<string, (DateTime, int)> _pictureDates = [];
    private readonly DispatcherTimer _soon, _hold;
    private DropSpot? _spot;
    private int _reading;
    private DateTime _waitingSince;
    /// <summary>前の分け方を読めなかった時は、上書きしない。</summary>
    private readonly bool _canSave = true;

    public event Action? Changed;
    public Board Board { get; private set; }
    public Dictionary<string, DesktopFolder.Entry> Entries { get; private set; } = [];
    public Dictionary<string, Bitmap> Pictures { get; } = [];
    public bool IsReady { get; private set; }
    public bool IsDenied { get; private set; }
    public bool SaveFailed { get; private set; }
    /// <summary>名前と色を編集中のページ。</summary>
    public Guid? Editing { get; private set; }
    /// <summary>今ドラッグしているアイコン。先頭が、つかんでいるもの。</summary>
    public IReadOnlyList<string>? Dragging { get; private set; }
    /// <summary>最初のページで、エクスプローラーがドラッグしている。</summary>
    public bool IsExplorerDrag { get; private set; }
    /// <summary>ドラッグ中のマウスが重なっている場所。</summary>
    public string? Hover => _spot?.Key;
    public (double Width, double Height) Area { get; private set; } = (1200, 700);
    public double Scaling { get; set; } = 1;

    public PagerModel()
    {
        try { Board = _store.Load(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { (Board, _canSave, SaveFailed) = (new(), false, true); }
        try { _saved = JsonSerializer.Deserialize<Saved>(File.ReadAllText(_settingsFile)) ?? _saved; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
        _soon = new(TimeSpan.FromMilliseconds(250), DispatcherPriority.Normal, (_, _) => { _soon!.Stop(); _ = Reload(); });
        _soon.Stop();
        _hold = new(TimeSpan.FromMilliseconds(650), DispatcherPriority.Normal, (_, _) => { if (_spot is not { Repeats: true }) _hold!.Stop(); _spot?.Hold?.Invoke(); });
        _hold.Stop();
    }

    /// <summary>ページ分けをしている間。</summary>
    public bool IsPaging => IsReady && !IsDenied && Board.IsOn;
    /// <summary>自前のアイコンを出している間。最初のページでは、本物のデスクトップをそのまま見せる。</summary>
    public bool IsShowing => IsPaging && Board.Current > 0;
    /// <summary>最初のページには、ほかのページに入れたものも見える。</summary>
    public int CountOf(Page page) => page == Board.Pages[0] ? Entries.Count : Items(page).Count;
    public List<Item> Items(Page page) => page.Items.Where(i => Entries.ContainsKey(i.Name)).ToList();
    public Grid GridFor(Page page) => new(Area.Width, Area.Height, Items(page).Count, IconScale);

    private (Cell Cell, bool Renames, DateTime Until)? _next;
    /// <summary>右クリックの「新規作成」で、新しいものができた。</summary>
    public event Action<DesktopFolder.Entry>? Created;
    /// <summary>右クリックの「貼り付け」や「新規作成」でできるものを、右クリックした所に置く。</summary>
    public void PlaceNext(Cell cell, bool renames) => _next = (cell, renames, DateTime.UtcNow.AddSeconds(20));

    public Task Start() => Reload();

    /// <summary>続けて変わる間は少し待ってからまとめて読む。ずっと変わり続けていても、2秒に1回は読む。</summary>
    public void ReloadSoon()
    {
        if (!_soon.IsEnabled) _waitingSince = DateTime.UtcNow;
        else if (DateTime.UtcNow - _waitingSince > TimeSpan.FromSeconds(2)) return;
        _soon.Stop();
        _soon.Start();
    }

    public async Task Reload()
    {
        var mine = ++_reading;
        List<DesktopFolder.Entry> read;
        try { read = await Worker.Files.Run(_folder.Read); }
        // 使っている途中で読めなくなった時も、分け方は消さずに待つ
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            if (mine != _reading) return;
            if (!IsDenied) ActionLog.Write("デスクトップを読めない");
            IsDenied = true;
            Changed?.Invoke();
            return;
        }
        if (mine != _reading) return;
        _folder.Watch(() => Dispatcher.UIThread.Post(ReloadSoon));
        // 急に全部なくなって見えた時は、フォルダーの置き換わりかもしれないので、前の分け方を控えておく
        if (read.All(e => e.File.Name.StartsWith("::")) && Board.Pages.Any(p => p.Items.Any(i => !i.IsSpecial))) _store.KeepCopy();
        var known = IsReady ? Entries.Keys.ToHashSet() : null;
        Entries = read.ToDictionary(e => e.File.Name);
        if (IsDenied || !IsReady) ActionLog.Write($"デスクトップを読めた {read.Count}個");
        (IsDenied, IsReady) = (false, true);
        if (!Change(b => b.Sync(read.Select(e => e.File).ToList(), new Grid(Area.Width, Area.Height).Capacity))) Changed?.Invoke();
        if (known is not null && _next is { } next)
        {
            var fresh = Items(Board.Page).Select(i => i.Name).Where(n => !known.Contains(n)).ToList();
            if (DateTime.UtcNow > next.Until) _next = null;
            else if (fresh.Count > 0)
            {
                _next = null;
                Put(fresh, next.Cell);
                if (next.Renames && fresh.Count == 1) Created?.Invoke(Entries[fresh[0]]);
            }
        }
        foreach (var name in Pictures.Keys.Where(n => !Entries.ContainsKey(n)).ToList()) Pictures.Remove(name);
        // 今見えているページから先に読む
        var open = Board.Page.Items.Select(i => i.Name).ToHashSet();
        var size = (int)Math.Ceiling(64 * Scaling * Math.Max(1, IconScale));
        // ごみ箱は、空かどうかで絵が変わるので毎回読む
        var wanted = read.Where(e => !Pictures.ContainsKey(e.File.Name) || _pictureDates.GetValueOrDefault(e.File.Name) != (e.Look, size) || e.File.Name.StartsWith("::"));
        foreach (var some in wanted.OrderByDescending(e => open.Contains(e.File.Name)).Chunk(24).ToList())
        {
            var made = await Worker.Pictures.Run(() => some.Select(e => Native.Picture(e.Path, size)).ToList());
            if (mine != _reading) return;
            foreach (var (e, picture) in some.Zip(made))
            {
                if (picture is not { } p) continue;
                var bitmap = new WriteableBitmap(new PixelSize(p.Width, p.Height), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Premul);
                using (var f = bitmap.Lock()) for (var y = 0; y < p.Height; y++) Marshal.Copy(p.Pixels, y * p.Width * 4, f.Address + y * f.RowBytes, p.Width * 4);
                Pictures[e.File.Name] = bitmap;
                _pictureDates[e.File.Name] = (e.Look, size);
            }
            Changed?.Invoke();
        }
    }

    public void SetArea(double width, double height)
    {
        if (Area == (width, height)) return;
        Area = (width, height);
        if (IsReady) ReloadSoon();
    }

    // 操作

    private bool Change(Action<Board> work)
    {
        var next = BoardStore.Copy(Board);
        work(next);
        next.Settle(count => new Grid(Area.Width, Area.Height, count, IconScale));
        var text = BoardStore.Text(next);
        if (text == BoardStore.Text(Board)) return false;
        if (next.Current != Board.Current || next.IsOn != Board.IsOn || next.Pages.Count != Board.Pages.Count) ActionLog.Write($"ページ {next.Current + 1}/{next.Pages.Count} ページ分け={next.IsOn}");
        Board = next;
        if (_canSave) try { _store.Save(text); SaveFailed = false; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { SaveFailed = true; ActionLog.Write("分け方を保存できなかった"); }
        Changed?.Invoke();
        return true;
    }

    public void Go(int index) => Change(b => { b.IsOn = true; b.Go(index); });
    public void Step(int by) => Go(Board.Current + by);
    public void SetOn(bool on) => Change(b => b.IsOn = on);
    public void AddPage() { Change(b => { b.IsOn = true; b.AddPage(); }); Edit(Board.Page.Id); }
    public void Edit(Guid? id) { Editing = id; Changed?.Invoke(); }
    public void SaveEdit(Guid id, string name, int color) { Change(b => b.Edit(id, name, color)); Edit(null); }
    public void RemovePage(Guid id) { Change(b => b.RemovePage(id)); Edit(null); }
    public void MovePage(Guid id, int place) => Change(b => b.MovePage(id, place));
    public void Move(IReadOnlyList<string> names, Guid id) => Change(b => { foreach (var n in names) b.Move(n, id); });
    public void Put(IReadOnlyList<string> names, Cell cell) { var grid = GridFor(Board.Page); Change(b => b.Put(names, cell, grid)); }

    /// <summary>Windows の「表示」で選んだ大きさに、2ページ目からのアイコンも合わせる。</summary>
    private double IconScale => IconSize.Scale(_saved.IconPixels);

    public void SetIconPixels(int pixels)
    {
        if (pixels <= 0 || pixels == _saved.IconPixels) return;
        _saved.IconPixels = pixels;
        SaveSettings();
        Changed?.Invoke();
        ReloadSoon();
    }

    /// <summary>開いているページを並べ替える。エクスプローラーと同じように、ごみ箱など、フォルダー、ファイルの順にまとめる。</summary>
    public void Arrange(SortKey key, bool backward)
    {
        static (long Size, string Kind) Info(DesktopFolder.Entry e) { try { return Directory.Exists(e.Path) ? (-1, "") : (new FileInfo(e.Path).Length, Path.GetExtension(e.Path).ToLowerInvariant()); } catch (Exception x) when (x is IOException or UnauthorizedAccessException or ArgumentException) { return (0, ""); } }
        var rows = Items(Board.Page).Select(i => (Entry: Entries[i.Name], i.Name)).Select(r => (r.Entry, r.Name, Info: Info(r.Entry), Group: r.Name.StartsWith("::") ? 0 : Directory.Exists(r.Entry.Path) ? 1 : 2)).ToList();
        Comparison<(DesktopFolder.Entry Entry, string Name, (long Size, string Kind) Info, int Group)> by = (a, b) => key switch
        {
            SortKey.Size => a.Info.Size.CompareTo(b.Info.Size),
            SortKey.Kind => string.Compare(a.Info.Kind, b.Info.Kind, StringComparison.CurrentCultureIgnoreCase),
            SortKey.Changed => a.Entry.Changed.CompareTo(b.Entry.Changed),
            _ => 0,
        };
        rows.Sort((a, b) =>
        {
            if (a.Group != b.Group) return a.Group.CompareTo(b.Group);
            var n = by(a, b);
            return n != 0 ? backward ? -n : n : Native.CompareNames(a.Entry.Label, b.Entry.Label) * (key == SortKey.Name && backward ? -1 : 1);
        });
        var grid = GridFor(Board.Page);
        Change(b => b.Arrange(rows.Select(r => r.Name).ToList(), grid));
    }

    // ドラッグ

    public void SetDragging(IReadOnlyList<string>? names, bool isExplorer = false)
    {
        if (names is null) SetSpot(null);
        (Dragging, IsExplorerDrag) = (names, isExplorer);
        Changed?.Invoke();
    }

    /// <summary>重ねた場所を替える。同じ場所に重ねたままなら、待ち時間を数え続ける。</summary>
    public void SetSpot(DropSpot? spot)
    {
        if (spot?.Key == _spot?.Key) { if (spot is not null) _spot = spot; return; }
        _hold.Stop();
        _spot = spot;
        if (spot?.Hold is not null) _hold.Start();
        Changed?.Invoke();
    }

    // バー

    public bool ShowsBar { get => _saved.ShowsBar; set { _saved.ShowsBar = value; SaveSettings(); Changed?.Invoke(); } }
    /// <summary>ドラッグで決めたバーの真ん中。画面の大きさに対する割合で覚える。決めていない間は、下の真ん中に置く。</summary>
    public (double X, double Y)? BarAt
    {
        get => _saved is { BarX: { } x, BarY: { } y } ? (x, y) : null;
        set { (_saved.BarX, _saved.BarY) = (value?.X, value?.Y); SaveSettings(); }
    }

    public Saved Settings => _saved;

    public bool KeepsLog { get => _saved.KeepsLog; set { _saved.KeepsLog = value; SaveSettings(); ActionLog.Set(value); } }

    public AppTheme Theme
    {
        get => ThemeNames.Parse(_saved.Theme);
        set { _saved.Theme = value.Key(); SaveSettings(); (Application.Current as App)?.Apply(value); Changed?.Invoke(); }
    }

    public void SaveSettings()
    {
        try { Directory.CreateDirectory(Home); File.WriteAllText(_settingsFile + ".new", JsonSerializer.Serialize(_saved)); File.Move(_settingsFile + ".new", _settingsFile, overwrite: true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// <summary>エクスプローラーの部品を使う作業は、画面を止めないように、専用のスレッドで順番に行う。
/// 1つが長く待たされても、ほかが止まらないように分ける。</summary>
internal sealed class Worker
{
    public static readonly Worker Files = new(), Pictures = new(), Shell = new();
    private readonly BlockingCollection<Action> _jobs = [];

    private Worker()
    {
        var t = new Thread(() => { foreach (var job in _jobs.GetConsumingEnumerable()) job(); }) { IsBackground = true };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
    }

    public Task<T> Run<T>(Func<T> work)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        _jobs.Add(() => { try { done.SetResult(work()); } catch (Exception e) { done.SetException(e); } });
        return done.Task;
    }
}
