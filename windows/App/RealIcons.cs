using System.Diagnostics;
using System.Runtime.InteropServices;

namespace DesktopPager;

/// <summary>本物のデスクトップのアイコンを隠す・戻す。ファイルにも、アイコンの並びにも触らない。</summary>
internal static class RealIcons
{
    private const uint NoIcons = 0x1000;
    private static readonly Guid TopBrowser = new("4C96BE40-915C-11CF-99D3-00AA004AE837"), ShellBrowser = new("000214E2-0000-0000-C000-000000000046"), FolderView2 = new("1AF3A467-214F-4298-908E-06B03E0B39F9");

    [ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IServices { [PreserveSig] int QueryService(in Guid service, in Guid iid, out nint result); }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetView(nint me, out nint view);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetFlags(nint me, uint mask, uint flags);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetFlags(nint me, out uint flags);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetItems(nint me, uint which, in Guid iid, out nint result);

    private static T Method<T>(nint o, int slot) => Marshal.GetDelegateForFunctionPointer<T>(Marshal.ReadIntPtr(Marshal.ReadIntPtr(o), slot * nint.Size));

    /// <summary>隠している間だけ置く目印。アプリと見張り役が両方止まっても、次に戻せるようにする。
    /// 中身が 1 なら、使う前から自分で非表示にしていた人なので、戻す時もそのままにする。</summary>
    private static readonly string Mark = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DesktopPager", "icons-hidden");

    public static bool Hide()
    {
        try
        {
            if (!File.Exists(Mark))
            {
                if (Use(null) is not { } before) return false;
                Directory.CreateDirectory(Path.GetDirectoryName(Mark)!);
                File.WriteAllText(Mark, before ? "1" : "0");
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; } // 戻せる用意ができない時は隠さない
        return Use(true) is not null;
    }

    /// <summary>使う前の状態に戻す。隠していなければ何もしない。</summary>
    public static bool Restore()
    {
        try
        {
            if (!File.Exists(Mark)) return true;
            if (File.ReadAllText(Mark) != "1" && Use(false) is null) return false;
            File.Delete(Mark);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>今と違う時だけ切り替えて、切り替える前に隠れていたかを返す。null なら調べるだけ。エクスプローラーが動いていない時は null を返す。</summary>
    private static bool? Use(bool? hide) => OnView<bool?>(folder =>
    {
        if (Method<GetFlags>(folder, 25)(folder, out var now) != 0) return null;
        var before = (now & NoIcons) != 0;
        if (hide is not { } wanted || wanted == before) return before;
        return Method<SetFlags>(folder, 24)(folder, NoIcons, wanted ? NoIcons : 0) == 0 ? before : null;
    });

    /// <summary>本物のデスクトップで選ばれているもののパス。</summary>
    public static List<string>? Selected() => OnView<List<string>>(folder =>
    {
        // IFolderView.Items(SVGIO_SELECTION)。何も選んでいなければエラーになる
        if (Method<GetItems>(folder, 8)(folder, 1, typeof(IShellItemArray).GUID, out var p) != 0 || p == 0) return [];
        try
        {
            var items = (IShellItemArray)Marshal.GetObjectForIUnknown(p);
            var paths = new List<string>();
            if (items.GetCount(out var count) != 0) return paths;
            for (uint n = 0; n < count; n++)
            {
                if (items.GetItemAt(n, out var item) != 0 || item!.GetDisplayName(0x80028000, out var text) != 0) continue;
                try { if (Marshal.PtrToStringUni(text) is { } path) paths.Add(path); } finally { Marshal.FreeCoTaskMem(text); }
            }
            return paths;
        }
        finally { Marshal.Release(p); }
    });

    // 表示と並べ替え

    private const uint AutoArrange = 1;
    [StructLayout(LayoutKind.Sequential)] private struct SortColumn { public Guid Kind; public int Number, Direction; }
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetNumber(nint me, out int value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetCount(nint me, uint which, out int value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetItem(nint me, int index, out nint pidl);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetPlace(nint me, nint pidl, out NativePoint at);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetPlaces(nint me, uint count, nint[] pidls, NativePoint[] at, uint flags);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int Columns(nint me, [In, Out] SortColumn[] columns, int count);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetMode(nint me, out int mode, out int size);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetMode(nint me, int mode, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHGetNameFromIDList(nint pidl, uint kind, out nint name);

    /// <summary>本物のデスクトップの、今の大きさと並び。</summary>
    public sealed class Layout
    {
        public int Pixels { get; init; }
        public bool IsAuto { get; init; }
        public SortKey Key { get; init; }
        public Dictionary<string, (int X, int Y)> Places { get; } = [];
        internal object? Sort { get; init; }
        /// <summary>前と比べて、並べ替えが選ばれたか。大きさや「自動整列」が変わって動いた時は、違うと答える。</summary>
        public bool WasSorted(Layout before) => Pixels == before.Pixels && IsAuto == before.IsAuto
            && (!Equals(Sort, before.Sort) || !IsAuto && Places.Any(p => before.Places.TryGetValue(p.Key, out var old) && old != p.Value));
    }

    public static Layout? Look() => OnView<Layout>(folder =>
    {
        if (Method<GetMode>(folder, 36)(folder, out _, out var pixels) != 0 || Method<GetFlags>(folder, 25)(folder, out var flags) != 0) return null;
        var column = new SortColumn[1];
        var hasColumn = Method<GetNumber>(folder, 26)(folder, out var count) == 0 && count > 0 && Method<Columns>(folder, 28)(folder, column, 1) == 0;
        var result = new Layout { Pixels = pixels, IsAuto = (flags & AutoArrange) != 0, Sort = hasColumn ? column[0] : null, Key = !hasColumn ? SortKey.Name : column[0].Number switch { 10 => SortKey.Name, 12 => SortKey.Size, 14 => SortKey.Changed, _ => SortKey.Kind } };
        Each(folder, (pidl, name) => { if (Method<GetPlace>(folder, 11)(folder, pidl, out var at) == 0) result.Places[name] = (at.X, at.Y); });
        return result;
    });

    /// <summary>ほかのページで選んだ並べ替えが、本物のデスクトップの並びを変えたままにしないように戻す。</summary>
    public static bool PutBack(Layout old) => OnView<object>(folder =>
    {
        // 自動で整列している人は、並べ替えの決まりを戻せば、並びも戻る
        if (old.IsAuto) return old.Sort is SortColumn c ? Method<Columns>(folder, 27)(folder, [c], 1) : 0;
        List<nint> items = [];
        List<NativePoint> places = [];
        Each(folder, (pidl, name) => { if (old.Places.TryGetValue(name, out var p)) { items.Add(pidl); places.Add(new() { X = p.X, Y = p.Y }); } },
            () => { if (items.Count > 0) Method<SetPlaces>(folder, 16)(folder, (uint)items.Count, [.. items], [.. places], 0x80); });
        return 0;
    }) is not null;

    /// <summary>アイコンの上で Ctrl を押しながらホイールを回した時。</summary>
    public static bool Zoom(bool larger) => OnView<object>(folder =>
    {
        if (Method<GetMode>(folder, 36)(folder, out var mode, out var size) != 0) return null;
        return Method<SetMode>(folder, 35)(folder, mode, Math.Clamp((int)(size * (larger ? 1.15 : 1 / 1.15)), 32, 256));
    }) is not null;

    private static void Each(nint folder, Action<nint, string> work, Action? done = null)
    {
        List<nint> held = [];
        try
        {
            if (Method<GetCount>(folder, 7)(folder, 2, out var count) != 0) return; // SVGIO_ALLVIEW
            for (var n = 0; n < count; n++)
            {
                if (Method<GetItem>(folder, 6)(folder, n, out var pidl) != 0) continue;
                held.Add(pidl);
                if (SHGetNameFromIDList(pidl, 0x80028000, out var text) != 0) continue;
                try { if (Marshal.PtrToStringUni(text) is { } name) work(pidl, name); } finally { Marshal.FreeCoTaskMem(text); }
            }
            done?.Invoke();
        }
        finally { foreach (var p in held) Marshal.FreeCoTaskMem(p); }
    }

    private static T? OnView<T>(Func<nint, T?> work)
    {
        nint browser = 0, view = 0, folder = 0;
        object? windows = null, desktop = null;
        try
        {
            windows = Activator.CreateInstance(Type.GetTypeFromCLSID(new("9BA05972-F6A8-11CF-A442-00A0C90A8F39"))!)!;
            object place = 0, root = null!;
            desktop = ((dynamic)windows).FindWindowSW(ref place, ref root, 8, out int _, 1);
            if (desktop is not IServices services) return default;
            if (services.QueryService(TopBrowser, ShellBrowser, out browser) != 0) return default;
            if (Method<GetView>(browser, 15)(browser, out view) != 0) return default; // IShellBrowser.QueryActiveShellView
            if (Marshal.QueryInterface(view, in FolderView2, out folder) != 0) return default; // IFolderView2
            return work(folder);
        }
        catch (Exception e) when (e is COMException or InvalidCastException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { return default; }
        finally
        {
            foreach (var p in new[] { folder, view, browser }) if (p != 0) Marshal.Release(p);
            foreach (var o in new[] { desktop, windows }) if (o is not null && Marshal.IsComObject(o)) Marshal.ReleaseComObject(o);
        }
    }

    /// <summary>このアプリが急に落ちても本物のアイコンが戻るように、見張り役を1つ動かしておく。</summary>
    public static void StartGuard()
    {
        try { Process.Start(new ProcessStartInfo(Environment.ProcessPath!) { ArgumentList = { "--guard", Environment.ProcessId.ToString() }, UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception) { }
    }

    /// <summary>見張り役の中身。アプリが終わるのを待って、本物のアイコンを戻す。</summary>
    public static void Guard(int pid)
    {
        try { using var app = Process.GetProcessById(pid); app.WaitForExit(); } catch (ArgumentException) { }
        for (var n = 0; n < 10 && !Restore(); n++) Thread.Sleep(1000);
    }
}
