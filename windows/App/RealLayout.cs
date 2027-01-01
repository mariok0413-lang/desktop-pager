using System.Runtime.InteropServices;

namespace DesktopPager;

/// <summary>本物のデスクトップの、アイコンの大きさと並び。インストーラーでは使わないので、別のファイルにしている。</summary>
internal static partial class RealIcons
{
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
}
