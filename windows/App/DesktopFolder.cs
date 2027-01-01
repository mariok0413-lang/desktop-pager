using System.Diagnostics;
using Microsoft.Win32;

namespace DesktopPager;

/// <summary>デスクトップにあるものの読み取り。中身は読まず、名前とアイコンだけを使う。</summary>
internal sealed class DesktopFolder
{
    public sealed record Entry(DesktopFile File, string Path, string Label, DateTime Changed)
    {
        /// <summary>見た目が変わった時刻。フォルダーに付けたアイコンは、中の desktop.ini に書かれている。</summary>
        public DateTime Look { get; init; }
    }

    /// <summary>自分のデスクトップと、全員に共通のデスクトップ。Windows は2つを重ねて表示している。</summary>
    // OneDrive などで場所が変わることがあるので、毎回調べる
    public static string Mine => Environment.GetEnvironmentVariable("DESKTOPPAGER_FOLDER") ?? Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
    private readonly string _common = Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory);
    private readonly bool _isTest = Environment.GetEnvironmentVariable("DESKTOPPAGER_FOLDER") is not null;
    private readonly List<FileSystemWatcher> _watchers = [];
    private volatile bool _isBroken;

    // ごみ箱、PC、ユーザーのフォルダー、ネットワーク、コントロール パネル。ごみ箱だけは、何も設定していなければ表示される
    private static readonly (string Id, bool Normal)[] Special =
    [
        ("{645FF040-5081-101B-9F08-00AA002F954E}", true), ("{20D04FE0-3AEA-1069-A2D8-08002B30309D}", false),
        ("{59031A47-3F72-44A7-89C5-5595FE6B30EE}", false), ("{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}", false), ("{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}", false),
    ];

    /// <summary>読めない時は例外にする（空のデスクトップと取り違えないように）。</summary>
    public List<Entry> Read()
    {
        var result = new List<Entry>();
        using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel"))
            foreach (var (id, normal) in Special)
                if (key?.GetValue(id) is int hidden ? hidden == 0 : normal)
                    if (Native.Item("::" + id) is { } item && Native.DisplayName(item) is { } label) result.Add(new(new("::" + id), "::" + id, label, default));
        result.AddRange(Files(Mine, ""));
        if (!_isTest && Directory.Exists(_common)) result.AddRange(Files(_common, "公開|")); // 同じ名前があっても区別できるように、印を付ける
        return result;
    }

    private static IEnumerable<Entry> Files(string folder, string mark) =>
        // 色やアイコンを付けたフォルダーには「システム」の印が付くことがある。エクスプローラーと同じように、それだけでは隠さない
        new DirectoryInfo(folder).EnumerateFileSystemInfos("*", new EnumerationOptions { AttributesToSkip = FileAttributes.Hidden, IgnoreInaccessible = false })
            .Select(f => new Entry(new(mark + f.Name, Native.Number(f.FullName)), f.FullName, Native.Item(f.FullName) is { } i ? Native.DisplayName(i) ?? f.Name : f.Name, f.LastWriteTimeUtc) { Look = f is DirectoryInfo ? Later(f.LastWriteTimeUtc, File.GetLastWriteTimeUtc(Path.Combine(f.FullName, "desktop.ini"))) : f.LastWriteTimeUtc })
            .OrderBy(e => e.File.Name, StringComparer.CurrentCultureIgnoreCase);

    private static DateTime Later(DateTime a, DateTime b) => a > b ? a : b;

    /// <summary>増えたり、消えたり、名前や中身が変わったりした時に知らせる。</summary>
    /// <remarks>読み取りのたびに呼ぶ。場所が変わった時や、止まってしまった時だけ作り直す。</remarks>
    public void Watch(Action changed)
    {
        var folders = (_isTest ? [Mine] : new[] { Mine, _common }).Where(Directory.Exists).ToList();
        if (!_isBroken && folders.SequenceEqual(_watchers.Select(w => w.Path))) return;
        foreach (var w in _watchers) w.Dispose();
        _watchers.Clear();
        _isBroken = false;
        foreach (var folder in folders)
        {
            var w = new FileSystemWatcher(folder) { NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite | NotifyFilters.Attributes };
            w.Created += (_, _) => changed();
            w.Deleted += (_, _) => changed();
            w.Changed += (_, _) => changed();
            w.Renamed += (_, _) => changed();
            w.Error += (_, _) => { _isBroken = true; changed(); };
            w.EnableRaisingEvents = true;
            _watchers.Add(w);
        }
    }

    public static void Open(Entry e)
    {
        try
        {
            Process.Start(e.Path.StartsWith("::") ? new ProcessStartInfo("explorer.exe", "shell:" + e.Path)
                : new ProcessStartInfo(e.Path) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(e.Path) });
        }
        // 開くのをやめた時や、開けるアプリがない時。Windows が案内を出すので、こちらでは何もしない
        catch (Exception x) when (x is System.ComponentModel.Win32Exception or FileNotFoundException) { }
    }

    public static void Start(string what)
    {
        try { Process.Start(new ProcessStartInfo(what) { UseShellExecute = true }); }
        catch (Exception x) when (x is System.ComponentModel.Win32Exception or FileNotFoundException) { }
    }

    public static void Reveal(Entry e) => Process.Start("explorer.exe", $"/select,\"{e.Path}\"");
}
