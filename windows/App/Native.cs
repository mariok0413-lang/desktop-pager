using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace DesktopPager;

[StructLayout(LayoutKind.Sequential)] public struct NativePoint { public int X, Y; }
[StructLayout(LayoutKind.Sequential)] public struct NativeRect { public int Left, Top, Right, Bottom; }

internal static class Native
{
    [DllImport("user32.dll")] public static extern bool SetWindowPos(nint h, nint after, int x, int y, int w, int c, uint flags);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern nint SetWindowLongPtr(nint h, int index, nint value);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern nint GetWindowLongPtr(nint h, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern nint FindWindow(string cls, string? name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(nint h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(nint h);
    [DllImport("user32.dll")] public static extern nint SetFocus(nint h);
    /// <summary>エクスプローラーと同じ、数字の大きさも見る名前の比べ方。</summary>
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, EntryPoint = "StrCmpLogicalW")] public static extern int CompareNames(string a, string b);
    [DllImport("user32.dll")] public static extern bool IsWindow(nint h);
    [DllImport("user32.dll")] private static extern bool SystemParametersInfo(uint action, uint param, out int value, uint flags);
    /// <summary>「アニメーション効果」の設定。</summary>
    public static bool Animates => !SystemParametersInfo(0x1042, 0, out var on, 0) || on != 0;

    public delegate nint HookProc(int code, nint message, nint data);
    [DllImport("user32.dll")] private static extern nint SetWindowsHookEx(int kind, HookProc proc, nint module, uint thread);
    [DllImport("user32.dll")] public static extern bool UnhookWindowsHookEx(nint hook);
    [DllImport("user32.dll")] private static extern nint CallNextHookEx(nint hook, int code, nint message, nint data);
    [DllImport("user32.dll")] private static extern nint WindowFromPoint(NativePoint p);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandle(string? name);

    /// <summary>ほかのアプリやデスクトップでマウスのボタンが押された時に知らせる。クリックはそのまま相手へ届く。</summary>
    public static (nint Hook, HookProc Proc) WatchClicks(Action outside)
    {
        nint Proc(int code, nint message, nint data)
        {
            if (code >= 0 && message is 0x201 or 0x204 or 0x207 && !IsMine(WindowFromPoint(Marshal.PtrToStructure<NativePoint>(data)))) outside();
            return CallNextHookEx(0, code, message, data);
        }
        HookProc proc = Proc;
        return (SetWindowsHookEx(14, proc, GetModuleHandle(null), 0), proc);
    }

    [DllImport("user32.dll")] public static extern bool GetCursorPos(out NativePoint p);
    [DllImport("user32.dll")] public static extern int SetWindowRgn(nint h, nint region, bool redraw);
    [DllImport("gdi32.dll")] public static extern nint CreateRectRgn(int l, int t, int r, int b);
    [DllImport("gdi32.dll")] public static extern int CombineRgn(nint to, nint a, nint b, int mode);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(nint o);

    public delegate void WinEvent(nint hook, uint ev, nint hwnd, int obj, int child, uint thread, uint time);
    [DllImport("user32.dll")] public static extern nint SetWinEventHook(uint min, uint max, nint mod, WinEvent proc, uint pid, uint tid, uint flags);

    [DllImport("user32.dll")] private static extern nint CreatePopupMenu();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool AppendMenu(nint m, uint flags, nint id, string? text);
    [DllImport("user32.dll")] private static extern bool DestroyMenu(nint m);
    [DllImport("user32.dll")] private static extern int TrackPopupMenuEx(nint m, uint flags, int x, int y, nint h, nint p);
    [DllImport("user32.dll")] private static extern bool PostMessage(nint h, uint msg, nint w, nint l);

    public static nint EmptyMenu() => CreatePopupMenu();
    public static void CloseMenu(nint menu) => DestroyMenu(menu);

    [StructLayout(LayoutKind.Sequential)] private struct AppBar { public int Size; public nint Hwnd; public uint Message, Edge; public NativeRect Rect; public nint Param; }
    [DllImport("shell32.dll")] private static extern nint SHAppBarMessage(uint msg, ref AppBar data);

    public const int ExStyle = -20, Owner = -8;
    public static readonly nint Bottom = 1;
    /// <summary>大きさも場所も変えず、前にも出さない。</summary>
    public const uint Stay = 0x13;

    public static string ClassOf(nint h) { var s = new StringBuilder(64); GetClassName(h, s, 64); return s.ToString(); }
    /// <summary>「デスクトップの表示」の間は、このどちらかが一番前になる。</summary>
    public static bool IsDesktop(nint h) => ClassOf(h) is "Progman" or "WorkerW";

    /// <summary>自動で隠すタスクバーか、下にあるか、その高さ（画面の点）。</summary>
    public static (bool Hides, bool AtBottom, int Height) Taskbar()
    {
        var d = new AppBar { Size = Marshal.SizeOf<AppBar>() };
        var hides = ((int)SHAppBarMessage(4, ref d) & 1) != 0;
        SHAppBarMessage(5, ref d);
        return (hides, d.Edge == 3, d.Rect.Bottom - d.Rect.Top);
    }

    /// <summary>クリックで動くが、入力の相手（一番前の窓）は変えず、タスクバーや Alt+Tab にも出さない。</summary>
    public static void MakeQuiet(Avalonia.Controls.Window w, bool takesFocus = false)
    {
        var h = w.Handle();
        SetWindowLongPtr(h, ExStyle, GetWindowLongPtr(h, ExStyle) & ~0x40000 | 0x80 | (takesFocus ? 0 : 0x08000000));
        if (!takesFocus) Avalonia.Controls.Win32Properties.AddWndProcHookCallback(w, NoActivate);
    }

    /// <summary>自分の窓を触っている間に、Windows がこの窓をほかのアプリの上へ出すのを断る。「デスクトップの表示」の時は断らない。</summary>
    public static void StayBehind(Avalonia.Controls.Window w) => Avalonia.Controls.Win32Properties.AddWndProcHookCallback(w, KeepOrder);

    private static nint KeepOrder(nint h, uint message, nint w, nint l, ref bool handled)
    {
        // WM_WINDOWPOSCHANGING。渡される表（WINDOWPOS）の8バイト目が重なりの順、32バイト目が「何を変えるか」
        if (message == 0x46 && Marshal.ReadIntPtr(l, 8) != Bottom && IsMine(GetForegroundWindow())) Marshal.WriteInt32(l, 32, Marshal.ReadInt32(l, 32) | 4);
        return 0;
    }

    /// <summary>クリックされても、入力の相手を今の窓のままにする（WM_MOUSEACTIVATE に「切り替えない」と答える）。</summary>
    private static nint NoActivate(nint h, uint message, nint w, nint l, ref bool handled)
    {
        if (message != 0x21) return 0;
        handled = true;
        return 3;
    }

    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint h, out uint pid);
    public static bool IsMine(nint h) { GetWindowThreadProcessId(h, out var pid); return pid == Environment.ProcessId; }

    public sealed record MenuItem(string? Text, Action? Run = null, IReadOnlyList<MenuItem>? Children = null, bool Enabled = true);

    private const int Own = 0x7000;

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetMenuString(nint menu, uint id, [Out] char[] text, int size, uint flags);
    public static string MenuText(nint menu, int id) { var text = new char[260]; return new(text, 0, Math.Max(0, GetMenuString(menu, (uint)id, text, text.Length, 0))); }

    /// <summary>右クリックのメニュー。選ばれたものを返す。fill で Windows の項目を上に足した時、それが選ばれたら番号を chosen に渡す。</summary>
    public static Action? Menu(nint owner, IReadOnlyList<MenuItem> items, Func<nint, bool>? fill = null, Action<int>? chosen = null)
    {
        var runs = new List<Action?>();
        var made = new List<nint>();
        nint Build(IReadOnlyList<MenuItem> list)
        {
            var m = CreatePopupMenu();
            foreach (var i in list)
            {
                if (i.Text is null) { AppendMenu(m, 0x800, 0, null); continue; }
                // & はメニューでは下線の印になるので、2つ重ねる
                var text = i.Text.Replace("&", "&&");
                if (i.Children is { } sub) { AppendMenu(m, 0x10, Build(sub), text); continue; }
                runs.Add(i.Run);
                AppendMenu(m, i.Enabled ? 0u : 1u, Own + runs.Count, text);
            }
            made.Add(m);
            return m;
        }
        var menu = Build(items);
        fill?.Invoke(menu);
        GetCursorPos(out var p);
        // 先に前へ出しておかないと、外をクリックしてもメニューが閉じない
        SetForegroundWindow(owner);
        var id = TrackPopupMenuEx(menu, 0x102, p.X, p.Y, owner, 0);
        PostMessage(owner, 0, 0, 0);
        DestroyMenu(menu);
        if (id is > 0 and < Own) chosen?.Invoke(id);
        return id > Own ? runs[id - Own - 1] : null;
    }

    // シェル（エクスプローラー）の部品

    [DllImport("ole32.dll")] public static extern int RegisterDragDrop(nint h, IDropTarget target);
    [DllImport("ole32.dll")] public static extern int RevokeDragDrop(nint h);
    [DllImport("shell32.dll")] public static extern int SHDoDragDrop(nint h, nint data, nint source, uint allowed, out uint effect);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHCreateItemFromParsingName(string path, nint bind, in Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItem? item);

    public static IShellItem? Item(string path) =>
        SHCreateItemFromParsingName(path, 0, typeof(IShellItem).GUID, out var item) == 0 ? item : null;

    /// <summary>エクスプローラーの設定（拡張子を出すかどうか）に合わせた名前。</summary>
    public static string? DisplayName(IShellItem item)
    {
        if (item.GetDisplayName(0, out var p) != 0) return null;
        try { return Marshal.PtrToStringUni(p); } finally { Marshal.FreeCoTaskMem(p); }
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHParseDisplayName(string path, nint bind, out nint id, uint ask, out uint got);
    [DllImport("shell32.dll")] private static extern int SHCreateShellItemArrayFromIDLists(uint count, nint[] ids, [MarshalAs(UnmanagedType.Interface)] out IShellItemArray? items);

    /// <summary>1つ、またはまとめて選んだものから、ドラッグの中身や右クリックメニューを受け取る。</summary>
    public static nint? Bind(IReadOnlyList<string> paths, Guid handler, Guid iid)
    {
        nint result;
        if (paths.Count == 1) return Item(paths[0]) is { } item && item.BindToHandler(0, handler, iid, out result) == 0 ? result : null;
        var ids = new List<nint>();
        try
        {
            // 自分のデスクトップと共通のデスクトップのものが混ざると、置き場所が違って一緒に扱えない。
            // 2つを重ねたデスクトップの中の番号を使うと、エクスプローラーと同じように扱える
            if (paths.Select(Path.GetDirectoryName).Distinct().Count() > 1) ids.AddRange(OnDesktop(paths));
            if (ids.Count != paths.Count) foreach (var id in ids) Marshal.FreeCoTaskMem(id);
            if (ids.Count != paths.Count) ids.Clear();
            if (ids.Count == 0) foreach (var p in paths) if (SHParseDisplayName(p, 0, out var id, 0, out _) == 0) ids.Add(id);
            return ids.Count > 0 && SHCreateShellItemArrayFromIDLists((uint)ids.Count, ids.ToArray(), out var items) == 0 && items!.BindToHandler(0, handler, iid, out result) == 0 ? result : null;
        }
        finally { foreach (var id in ids) Marshal.FreeCoTaskMem(id); }
    }

    [ComImport, Guid("70629033-E363-4A28-A567-0DB78006E6D7"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IEnumItems { [PreserveSig] int Next(uint count, [MarshalAs(UnmanagedType.Interface)] out IShellItem? item, out uint got); }
    [DllImport("shell32.dll")] private static extern int SHGetSpecialFolderLocation(nint h, int kind, out nint id);
    [DllImport("shell32.dll")] private static extern int SHCreateItemFromIDList(nint id, in Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItem? item);
    [DllImport("shell32.dll")] private static extern int SHGetIDListFromObject([MarshalAs(UnmanagedType.IUnknown)] object item, out nint id);

    private static IEnumerable<nint> OnDesktop(IReadOnlyList<string> paths)
    {
        if (SHGetSpecialFolderLocation(0, 0, out var root) != 0) return [];
        IShellItem? desktop;
        try { if (SHCreateItemFromIDList(root, typeof(IShellItem).GUID, out desktop) != 0) return []; } finally { Marshal.FreeCoTaskMem(root); }
        if (desktop!.BindToHandler(0, new("94F60519-2850-4924-AA5A-D15E84868039"), typeof(IEnumItems).GUID, out var p) != 0) return [];
        IEnumItems all;
        try { all = (IEnumItems)Marshal.GetObjectForIUnknown(p); } finally { Marshal.Release(p); }
        var found = new Dictionary<string, nint>(StringComparer.OrdinalIgnoreCase);
        while (all.Next(1, out var item, out var got) == 0 && got == 1 && item is not null)
        {
            if (item.GetDisplayName(0x80028000, out var text) != 0) continue;
            string? path;
            try { path = Marshal.PtrToStringUni(text); } finally { Marshal.FreeCoTaskMem(text); }
            if (path is not null && paths.Contains(path, StringComparer.OrdinalIgnoreCase) && !found.ContainsKey(path) && SHGetIDListFromObject(item, out var id) == 0) found[path] = id;
        }
        return paths.Where(found.ContainsKey).Select(n => found[n]).ToList();
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint FindWindowEx(nint parent, nint after, string cls, string? name);

    /// <summary>本物のデスクトップに「貼り付け」「元に戻す」を頼む。選んだ項目は渡さないので、隠れているアイコンには影響しない。</summary>
    public static void TellDesktop(uint command)
    {
        var view = FindWindowEx(FindWindow("Progman", null), 0, "SHELLDLL_DefView", null);
        for (nint w = 0; view == 0 && (w = FindWindowEx(0, w, "WorkerW", null)) != 0;) view = FindWindowEx(w, 0, "SHELLDLL_DefView", null);
        if (view != 0) PostMessage(view, 0x111, (nint)command, 0);
    }

    [DllImport("user32.dll", EntryPoint = "keybd_event")] private static extern void KeyEvent(byte key, byte scan, uint flags, nuint extra);

    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint mine, uint other, bool on);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();

    /// <summary>本物のデスクトップに、キーの入力先を渡す。窓を前に出すだけでは、アイコンの一覧までは届かない。</summary>
    public static bool FocusDesktop()
    {
        nint top = FindWindow("Progman", null), view = FindWindowEx(top, 0, "SHELLDLL_DefView", null);
        for (nint w = 0; view == 0 && (w = FindWindowEx(0, w, "WorkerW", null)) != 0;) if ((view = FindWindowEx(w, 0, "SHELLDLL_DefView", null)) != 0) top = w;
        var list = FindWindowEx(view, 0, "SysListView32", null);
        if (list == 0 || !SetForegroundWindow(top)) return false;
        uint mine = GetCurrentThreadId(), other = GetWindowThreadProcessId(list, out _);
        if (!AttachThreadInput(mine, other, true)) return false;
        SetFocus(list);
        AttachThreadInput(mine, other, false);
        return true;
    }

    /// <summary>Ctrl+Y。Ctrl がもう離されていることもあるので、両方押す。</summary>
    public static void PressY()
    {
        KeyEvent(0x11, 0, 0, 0); KeyEvent(0x59, 0, 0, 0); KeyEvent(0x59, 0, 2, 0); KeyEvent(0x11, 0, 2, 0);
    }

    [DllImport("user32.dll")] private static extern nint GetAncestor(nint h, uint kind);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern int GetMessage(out Message m, nint h, uint min, uint max);
    [StructLayout(LayoutKind.Sequential)] private struct Message { public nint Window; public uint Kind; public nint W, L; public uint Time; public NativePoint Point; public uint More; }
    private static HookProc? _deskProc;

    /// <summary>左ボタンが押されたままか。左右を入れ替える設定にも合わせる。</summary>
    public static bool IsHeld => GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 2 : 1) < 0;
    /// <summary>Ctrl か Shift を押しているか。</summary>
    public static bool IsAdding => GetAsyncKeyState(0x11) < 0 || GetAsyncKeyState(0x10) < 0;

    /// <summary>デスクトップの右クリックを、自分で受け取るか。</summary>
    public static volatile bool TakesRight;
    private static bool _tookRight;
    [StructLayout(LayoutKind.Sequential)] private struct ThreadLook { public int Size, Flags; public nint Active, Focus, Capture, Menu, Moving, Caret; public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref ThreadLook look);

    /// <summary>ほかのアプリのメニューが開いているか。その時の右クリックは、メニューを閉じるために相手へ届ける。</summary>
    private static bool IsOthersMenu
    {
        get
        {
            var front = GetForegroundWindow();
            var look = new ThreadLook { Size = Marshal.SizeOf<ThreadLook>() };
            return !IsMine(front) && GetGUIThreadInfo(GetWindowThreadProcessId(front, out _), ref look) && (look.Flags & 0x14) != 0;
        }
    }

    [DllImport("user32.dll")] private static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterClipboardFormat(string name);
    public static bool HasFilesToPaste => IsClipboardFormatAvailable(15) || IsClipboardFormatAvailable(RegisterClipboardFormat("Shell IDList Array"));

    public static void CloseMenus(nint owner) => PostMessage(owner, 0x1F, 0, 0);

    /// <summary>本物のデスクトップの上で左ボタンが押された時に知らせる。クリックはそのままエクスプローラーへ届く。
    /// 画面の仕事が混んでいてもマウスが重くならないように、専用のスレッドで受け取る。</summary>
    public static void WatchDesktop(Action<NativePoint> pressed, Action changing, Action<NativePoint> right)
    {
        nint Proc(int code, nint message, nint data)
        {
            // Ctrl を押しながらのホイールは、アイコンの大きさを変える
            if (code >= 0 && message == 0x20A && GetAsyncKeyState(0x11) < 0 && IsDesktop(GetAncestor(WindowFromPoint(Marshal.PtrToStructure<NativePoint>(data)), 2))) changing();
            // 2ページ目からは、自前のメニューを出すので、エクスプローラーには届けない
            if (code >= 0 && message == 0x204)
            {
                _tookRight = TakesRight && IsDesktop(GetAncestor(WindowFromPoint(Marshal.PtrToStructure<NativePoint>(data)), 2)) && !IsOthersMenu;
                if (_tookRight) return 1;
            }
            if (code >= 0 && message == 0x205 && _tookRight) { _tookRight = false; right(Marshal.PtrToStructure<NativePoint>(data)); return 1; }
            if (code >= 0 && message == 0x201)
            {
                var p = Marshal.PtrToStructure<NativePoint>(data);
                if (IsDesktop(GetAncestor(WindowFromPoint(p), 2))) pressed(p);
            }
            return CallNextHookEx(0, code, message, data);
        }
        _deskProc = Proc; // 使っている間は片付けられないように持っておく
        new Thread(() =>
        {
            if (SetWindowsHookEx(14, _deskProc, GetModuleHandle(null), 0) == 0) return;
            while (GetMessage(out _, 0, 0, 0) > 0) { }
        }) { IsBackground = true }.Start();
    }

    [StructLayout(LayoutKind.Sequential)] private struct Info { public uint Attributes; public FILETIME Created, Read, Written; public uint Volume, SizeHigh, SizeLow, Links, High, Low; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateFile(string name, uint access, uint share, nint sec, uint mode, uint flags, nint template);
    [DllImport("kernel32.dll")] private static extern bool GetFileInformationByHandle(nint h, out Info info);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(nint h);

    /// <summary>名前が変わっても同じままの番号。中身は開かず、番号だけを見る。</summary>
    public static ulong? Number(string path)
    {
        var h = CreateFile(path, 0, 7, 0, 3, 0x02200000, 0);
        if (h == -1) return null;
        try { return GetFileInformationByHandle(h, out var i) ? ((ulong)i.High << 32 | i.Low) ^ ((ulong)i.Volume << 24) : null; }
        finally { CloseHandle(h); }
    }

    [StructLayout(LayoutKind.Sequential)] private struct BitmapHeader { public int Size, Width, Height; public short Planes, Bits; public int Compression, Image, X, Y, Used, Important; }
    [StructLayout(LayoutKind.Sequential)] private struct Bitmap { public int Type, Width, Height, Stride; public short Planes, Bits; public nint Data; }
    [DllImport("gdi32.dll", EntryPoint = "GetObjectW")] private static extern int GetObject(nint o, int size, out Bitmap b);
    [DllImport("gdi32.dll")] private static extern int GetDIBits(nint dc, nint bitmap, uint start, uint lines, byte[] bits, ref BitmapHeader info, uint usage);
    [DllImport("user32.dll")] private static extern nint GetDC(nint h);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint h, nint dc);

    /// <summary>写真などは中身の縮小、ほかはいつものアイコン。</summary>
    public static (int Width, int Height, byte[] Pixels)? Picture(string path, int size)
    {
        if (Item(path) is not IShellItemImageFactory factory) return null;
        // 大きさが足りないアイコンも、引き伸ばさず中央に置かれないよう、ぴったりの大きさで受け取る
        if (factory.GetImage(new NativePoint { X = size, Y = size }, 0, out var bitmap) != 0) return null;
        try
        {
            GetObject(bitmap, Marshal.SizeOf<Bitmap>(), out var b);
            var info = new BitmapHeader { Size = 40, Width = b.Width, Height = -b.Height, Planes = 1, Bits = 32 };
            var pixels = new byte[b.Width * b.Height * 4];
            var dc = GetDC(0);
            try { if (GetDIBits(dc, bitmap, 0, (uint)b.Height, pixels, ref info, 0) == 0) return null; } finally { ReleaseDC(0, dc); }
            // 透明の情報を持たない画像は、全部不透明として扱う
            var plain = true;
            for (var i = 3; i < pixels.Length && plain; i += 4) plain = pixels[i] == 0;
            if (plain) for (var i = 3; i < pixels.Length; i += 4) pixels[i] = 255;
            return (b.Width, b.Height, pixels);
        }
        finally { DeleteObject(bitmap); }
    }
}

[ComImport, Guid("BCC18B79-BA16-442F-80C4-8A59C30C463B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IShellItemImageFactory
{
    [PreserveSig] int GetImage(NativePoint size, uint flags, out nint bitmap);
}

[ComImport, Guid("00000122-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IDropTarget
{
    [PreserveSig] int DragEnter(nint data, uint keys, NativePoint p, ref uint effect);
    [PreserveSig] int DragOver(uint keys, NativePoint p, ref uint effect);
    [PreserveSig] int DragLeave();
    [PreserveSig] int Drop(nint data, uint keys, NativePoint p, ref uint effect);
}

[ComImport, Guid("4657278B-411B-11D2-839A-00C04FD918D0"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IDropTargetHelper
{
    [PreserveSig] int DragEnter(nint h, nint data, in NativePoint p, uint effect);
    [PreserveSig] int DragLeave();
    [PreserveSig] int DragOver(in NativePoint p, uint effect);
    [PreserveSig] int Drop(nint data, in NativePoint p, uint effect);
}
