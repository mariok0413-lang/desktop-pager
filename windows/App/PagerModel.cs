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
    private sealed class Saved { public bool ShowsBar { get; set; } = true; public double? BarX { get; set; } public double? BarY { get; set; } }

    private static readonly string Home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DesktopPager");
    private readonly BoardStore _store = new(Path.Combine(Home, "pages.json"));
    private readonly string _settingsFile = Path.Combine(Home, "settings.json");
    private readonly DesktopFolder _folder = new();
    private readonly Saved _saved = new();
    private readonly Dictionary<string, DateTime> _pictureDates = [];
    private readonly DispatcherTimer _soon, _hold;
    private DropSpot? _spot;
    private int _reading;

    public event Action? Changed;
    public Board Board { get; private set; }
    public Dictionary<string, DesktopFolder.Entry> Entries { get; private set; } = [];
    public Dictionary<string, Bitmap> Pictures { get; } = [];
    public bool IsReady { get; private set; }
    public bool IsDenied { get; private set; }
    public bool SaveFailed { get; private set; }
    /// <summary>名前と色を編集中のページ。</summary>
    public Guid? Editing { get; private set; }
    /// <summary>今ドラッグしているアイコン。</summary>
    public string? Dragging { get; private set; }
    /// <summary>ドラッグ中のマウスが重なっている場所。</summary>
    public string? Hover => _spot?.Key;
    public (double Width, double Height) Area { get; private set; } = (1200, 700);
    public double Scaling { get; set; } = 1;

    public PagerModel()
    {
        Board = _store.Load();
        try { _saved = JsonSerializer.Deserialize<Saved>(File.ReadAllText(_settingsFile)) ?? _saved; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
        _soon = new(TimeSpan.FromMilliseconds(250), DispatcherPriority.Normal, (_, _) => { _soon!.Stop(); _ = Reload(); });
        _soon.Stop();
        _hold = new(TimeSpan.FromMilliseconds(650), DispatcherPriority.Normal, (_, _) => { if (_spot is not { Repeats: true }) _hold!.Stop(); _spot?.Hold?.Invoke(); });
        _hold.Stop();
    }

    /// <summary>ページ分けをして、デスクトップに自前のアイコンを出している間。</summary>
    public bool IsShowing => IsReady && !IsDenied && Board.IsOn;
    public List<Item> Items(Page page) => page.Items.Where(i => Entries.ContainsKey(i.Name)).ToList();
    public Grid GridFor(Page page) => new(Area.Width, Area.Height, Items(page).Count);

    public async Task Start()
    {
        await Reload();
        _folder.Watch(() => Dispatcher.UIThread.Post(ReloadSoon));
    }

    public void ReloadSoon() { _soon.Stop(); _soon.Start(); }

    public async Task Reload()
    {
        var mine = ++_reading;
        List<DesktopFolder.Entry> read;
        try { read = await Worker.Run(_folder.Read); }
        // 使っている途中で読めなくなった時も、分け方は消さずに待つ
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { IsDenied = true; Changed?.Invoke(); return; }
        if (mine != _reading) return;
        Entries = read.ToDictionary(e => e.File.Name);
        (IsDenied, IsReady) = (false, true);
        if (!Change(b => b.Sync(read.Select(e => e.File).ToList(), new Grid(Area.Width, Area.Height).Capacity))) Changed?.Invoke();
        foreach (var name in Pictures.Keys.Where(n => !Entries.ContainsKey(n)).ToList()) Pictures.Remove(name);
        // 今見えているページから先に読む
        var open = Board.Page.Items.Select(i => i.Name).ToHashSet();
        var size = (int)Math.Ceiling(64 * Scaling);
        // ごみ箱は、空かどうかで絵が変わるので毎回読む
        var wanted = read.Where(e => !Pictures.ContainsKey(e.File.Name) || _pictureDates.GetValueOrDefault(e.File.Name) != e.Changed || e.File.Name.StartsWith("::"));
        foreach (var some in wanted.OrderByDescending(e => open.Contains(e.File.Name)).Chunk(24).ToList())
        {
            var made = await Worker.Run(() => some.Select(e => Native.Picture(e.Path, size)).ToList());
            if (mine != _reading) return;
            foreach (var (e, picture) in some.Zip(made))
            {
                if (picture is not { } p) continue;
                var bitmap = new WriteableBitmap(new PixelSize(p.Width, p.Height), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Premul);
                using (var f = bitmap.Lock()) for (var y = 0; y < p.Height; y++) Marshal.Copy(p.Pixels, y * p.Width * 4, f.Address + y * f.RowBytes, p.Width * 4);
                Pictures[e.File.Name] = bitmap;
                _pictureDates[e.File.Name] = e.Changed;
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
        next.Settle(count => new Grid(Area.Width, Area.Height, count));
        var text = BoardStore.Text(next);
        if (text == BoardStore.Text(Board)) return false;
        Board = next;
        try { _store.Save(text); SaveFailed = false; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { SaveFailed = true; }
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
    public void Move(string name, Guid id) => Change(b => b.Move(name, id));
    public void Put(string name, Cell cell) { var grid = GridFor(Board.Page); Change(b => b.Put(name, cell, grid)); }

    // ドラッグ

    public void SetDragging(string? name)
    {
        if (name is null) SetSpot(null);
        Dragging = name;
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

    private void SaveSettings()
    {
        try { Directory.CreateDirectory(Home); File.WriteAllText(_settingsFile, JsonSerializer.Serialize(_saved)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// <summary>エクスプローラーの部品を使う読み取りは、画面を止めないように、専用の1本で順番に行う。</summary>
internal static class Worker
{
    private static readonly BlockingCollection<Action> Jobs = [];

    static Worker()
    {
        var t = new Thread(() => { foreach (var job in Jobs.GetConsumingEnumerable()) job(); }) { IsBackground = true };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
    }

    public static Task<T> Run<T>(Func<T> work)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        Jobs.Add(() => { try { done.SetResult(work()); } catch (Exception e) { done.SetException(e); } });
        return done.Task;
    }
}
