using System.Runtime.InteropServices;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;

namespace DesktopPager;

/// <summary>アイコンの右クリックメニュー。エクスプローラーと同じメニューを Windows から受け取り、下に自分の項目を足す。</summary>
internal static class ShellMenu
{
    private const int First = 1, Last = 0x6FFF;

    /// <summary>Windows のメニューを出せなかった時は false。</summary>
    public static bool Show(Window owner, IReadOnlyList<DesktopFolder.Entry> entries, IReadOnlyList<Native.MenuItem> extra)
    {
        var entry = entries[0];
        if (Native.Bind(entries.Select(e => e.Path).ToList(), new("3981E225-F559-11D3-8E3A-00C04F6837D5"), typeof(IContextMenu).GUID) is not { } p) return false;
        // 「名前の変更」は、エクスプローラーの画面がないと動かないので、自分の窓で行う
        return Show(owner, p, [], extra, entries.Count == 1 ? 0x10u : 0, entry.Path.StartsWith("::") ? null : Path.GetDirectoryName(entry.Path), verb => { if (verb == "rename") RenameWindow.Open(entry); return verb == "rename"; });
    }

    /// <summary>フォルダーの何もない所のメニュー（「貼り付け」「新規作成」など）。top と bottom の間に並べる。</summary>
    public static bool ShowFolder(Window owner, string folder, IReadOnlyList<Native.MenuItem> top, IReadOnlyList<Native.MenuItem> bottom, Func<string, bool> chosen) =>
        Native.Item(folder) is { } item && item.BindToHandler(0, new("3981E226-F559-11D3-8E3A-00C04F6837D5"), typeof(IContextMenu).GUID, out var p) == 0
        && Show(owner, p, top, bottom, 0, folder, chosen);

    private static bool Show(Window owner, nint p, IReadOnlyList<Native.MenuItem> top, IReadOnlyList<Native.MenuItem> extra, uint flags, string? folder, Func<string, bool> handles)
    {
        IContextMenu shell;
        try { shell = (IContextMenu)Marshal.GetObjectForIUnknown(p); } finally { Marshal.Release(p); }
        var full = shell as IContextMenu3;
        var label = "";

        // 「プログラムから開く」などは、開いた時に中身を作るので、窓に届いた知らせをメニューへ渡す
        nint Pass(nint h, uint message, nint w, nint l, ref bool handled)
        {
            // 選んでいる項目の名前を覚えておく。「新規作成」の中のファイルの種類は、名前でしか見分けられない
            if (message == 0x11F && l != 0 && ((int)(w >> 16) & 0x10) == 0) label = Native.MenuText(l, (int)(w & 0xFFFF));
            if (full is null || message is not (0x117 or 0x2B or 0x2C or 0x120)) return 0;
            handled = full.HandleMenuMsg2(message, w, l, out var result) == 0;
            return handled ? result : 0;
        }
        var more = IsShift ? 0x100u : 0u; // Shift を押しながらの時は、隠れている項目も出す
        var command = 0;
        Win32Properties.CustomWndProcHookCallback pass = Pass;
        Win32Properties.AddWndProcHookCallback(owner, pass);
        try
        {
            var run = Native.Menu(owner.Handle(), [.. top, .. extra], menu => shell.QueryContextMenu(menu, (uint)top.Count, First, Last, flags | more) >= 0, id => command = id);
            if (run is not null) { run(); return true; }
            if (command == 0) return true;
            var verb = Verb(shell, command - First) is { Length: > 0 } known ? known : NewFile.Extension(label);
            var handled = handles(verb);
            Note($"メニュー 番号={command - First} 動詞={verb} 名前={label} 自分で行う={handled}");
            if (handled) return true;
            Native.GetCursorPos(out var at);
            var info = new CommandInfo
            {
                Size = Marshal.SizeOf<CommandInfo>(), Mask = 0x4000 | 0x20000000, Owner = owner.Handle(), Verb = command - First, VerbW = command - First, Show = 1, Point = at,
                DirectoryW = folder,
            };
            var result = shell.InvokeCommand(ref info);
            Note($"メニューの結果 {result:x}");
            return true;
        }
        finally { Win32Properties.RemoveWndProcHookCallback(owner, pass); }
    }

    /// <summary>メニューを出さずに、「copy」「delete」などを行う。</summary>
    public static void Do(Window owner, IReadOnlyList<DesktopFolder.Entry> entries, string verb, bool shift)
    {
        // すべて選んだ時など、ごみ箱が一緒に入っていると、コピーも削除もできなくなるので外す
        if (verb != "properties" && entries.Any(e => !e.Path.StartsWith("::"))) entries = entries.Where(e => !e.Path.StartsWith("::")).ToList();
        if (Native.Bind(entries.Select(e => e.Path).ToList(), new("3981E225-F559-11D3-8E3A-00C04F6837D5"), typeof(IContextMenu).GUID) is not { } p) return;
        nint menu = Native.EmptyMenu(), plain = Marshal.StringToCoTaskMemAnsi(verb), wide = Marshal.StringToCoTaskMemUni(verb);
        try
        {
            var shell = (IContextMenu)Marshal.GetObjectForIUnknown(p);
            if (shell.QueryContextMenu(menu, 0, First, Last, shift ? 0x100u : 0u) < 0) return;
            var info = new CommandInfo
            {
                Size = Marshal.SizeOf<CommandInfo>(), Mask = 0x4000 | (shift ? 0x10000000u : 0u), Owner = owner.Handle(), Verb = plain, VerbW = wide, Show = 1,
                DirectoryW = entries[0].Path.StartsWith("::") ? null : Path.GetDirectoryName(entries[0].Path),
            };
            shell.InvokeCommand(ref info);
        }
        finally { Marshal.Release(p); Native.CloseMenu(menu); Marshal.FreeCoTaskMem(plain); Marshal.FreeCoTaskMem(wide); }
    }

    [System.Diagnostics.Conditional("CHECK")]
    private static void Note(string text) => Console.Error.WriteLine(text);

    private static string Verb(IContextMenu shell, int id)
    {
        var text = Marshal.AllocCoTaskMem(520);
        try
        {
            Marshal.WriteInt16(text, 0);
            return shell.GetCommandString(id, 4, 0, text, 260) == 0 ? (Marshal.PtrToStringUni(text) ?? "").ToLowerInvariant() : "";
        }
        catch (Exception x) when (x is COMException or NotImplementedException) { return ""; }
        finally { Marshal.FreeCoTaskMem(text); }
    }

    [DllImport("user32.dll")] private static extern short GetKeyState(int key);
    private static bool IsShift => GetKeyState(0x10) < 0;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct FileOperation { public nint Owner; public uint Work; public string From, To; public ushort Flags; public int Aborted; public nint Names; public string? Title; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHFileOperation(ref FileOperation op);

    /// <summary>同じ名前がある時の確認や、管理者の許可は Windows が出す。</summary>
    public static void Rename(nint owner, string from, string to)
    {
        var op = new FileOperation { Owner = owner, Work = 4, From = from + "\0", To = to + "\0", Flags = 0x40 };
        SHFileOperation(ref op);
    }
}

/// <summary>名前を変更する小さな窓。</summary>
internal sealed class RenameWindow : Window
{
    public static void Open(DesktopFolder.Entry entry)
    {
        var w = new RenameWindow(entry);
        w.Show();
        w.Activate();
        Native.SetForegroundWindow(w.Handle());
    }

    private RenameWindow(DesktopFolder.Entry entry)
    {
        var file = Path.GetFileName(entry.Path);
        // エクスプローラーで拡張子を隠している時は、ここでも見せず、変えた後に付け直す
        var hidden = entry.Label != file && file.StartsWith(entry.Label, StringComparison.Ordinal) ? file[entry.Label.Length..] : "";
        var old = hidden.Length > 0 ? entry.Label : file;
        (Title, Width, SizeToContent, CanResize, Topmost, ShowInTaskbar, WindowStartupLocation) = ("名前の変更", 360, SizeToContent.Height, false, true, false, WindowStartupLocation.CenterScreen);
        this.Set(BackgroundProperty, "SheetBrush");
        var box = new TextBox { Text = old, Watermark = "名前" };
        AutomationProperties.SetName(box, "名前");
        var note = Look.Note("", color: "WarningBrush");
        note.IsVisible = false;
        void Done()
        {
            var name = (box.Text ?? "").Trim().TrimEnd('.');
            if (name.Length == 0 || name == old) { Close(); return; }
            if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) { (note.Text, note.IsVisible) = ("次の文字は使用できません： \\ / : * ? \" < > |", true); return; }
            ShellMenu.Rename(this.Handle(), entry.Path, Path.Combine(Path.GetDirectoryName(entry.Path)!, name + hidden));
            Close();
        }
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); else if (e.Key == Key.Enter) Done(); };
        Content = new StackPanel
        {
            Margin = new(16), Spacing = 12,
            Children = { box, note, new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, Children = { Look.Push("変更", Done, true), Look.Push("キャンセル", Close) } } },
        };
        Opened += (_, _) =>
        {
            box.Focus();
            var dot = hidden.Length > 0 || Directory.Exists(entry.Path) ? -1 : old.LastIndexOf('.');
            (box.SelectionStart, box.SelectionEnd) = (0, dot > 0 ? dot : old.Length); // エクスプローラーと同じように、拡張子を除いて選んでおく
        };
    }
}

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
internal struct CommandInfo
{
    public int Size; public uint Mask; public nint Owner, Verb, Parameters, Directory; public int Show; public uint HotKey; public nint Icon, Title, VerbW, ParametersW;
    [MarshalAs(UnmanagedType.LPWStr)] public string? DirectoryW;
    public nint TitleW; public NativePoint Point;
}

[ComImport, Guid("000214E4-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IContextMenu
{
    [PreserveSig] int QueryContextMenu(nint menu, uint index, int first, int last, uint flags);
    [PreserveSig] int InvokeCommand(ref CommandInfo info);
    [PreserveSig] int GetCommandString(nint id, uint kind, nint reserved, nint text, uint length);
}

[ComImport, Guid("BCFCE0A0-EC17-11D0-8D10-00A0C90F2719"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IContextMenu3
{
    [PreserveSig] int QueryContextMenu(nint menu, uint index, int first, int last, uint flags);
    [PreserveSig] int InvokeCommand(ref CommandInfo info);
    [PreserveSig] int GetCommandString(nint id, uint kind, nint reserved, nint text, uint length);
    [PreserveSig] int HandleMenuMsg(uint message, nint w, nint l);
    [PreserveSig] int HandleMenuMsg2(uint message, nint w, nint l, out nint result);
}
