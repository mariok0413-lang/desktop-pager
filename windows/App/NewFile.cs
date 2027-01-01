using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace DesktopPager;

/// <summary>余白の右クリックの「新規作成」。</summary>
internal static class NewFile
{
    /// <summary>「新規作成」の中で、エクスプローラーの画面がないと動かないものを、代わりに行う。</summary>
    public static bool Make(string verb)
    {
        try
        {
            if (verb == "newfolder") { Directory.CreateDirectory(Free("新しいフォルダー", "")); return true; }
            if (verb == "newlink")
            {
                // ショートカットは、作る場所を聞く Windows の画面に任せる
                var link = Free("新しいショートカット", ".lnk");
                File.WriteAllBytes(link, []);
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("rundll32.exe", $"appwiz.cpl,NewLinkHere {link}"))?.Dispose();
                return true;
            }
            if (!verb.StartsWith('.') || ShellNew(verb) is not { } from) return false;
            var path = Free("新しい " + TypeName(verb), verb);
            if (from.File is { } template) File.Copy(template, path); else File.WriteAllBytes(path, from.Data ?? []);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or System.Security.SecurityException) { return true; }
    }

    public static string Free(string name, string extension)
    {
        var path = Path.Combine(DesktopFolder.Mine, name + extension);
        for (var n = 2; Path.Exists(path); n++) path = Path.Combine(DesktopFolder.Mine, $"{name} ({n}){extension}");
        return path;
    }

    /// <summary>その種類の、空のファイルの作り方。Windows に登録されているものを使う。</summary>
    private static (byte[]? Data, string? File)? ShellNew(string extension)
    {
        using var root = Registry.ClassesRoot.OpenSubKey(extension);
        if (root is null) return null;
        foreach (var at in new[] { "ShellNew", (root.GetValue(null) as string) + @"\ShellNew" })
        {
            using var key = root.OpenSubKey(at);
            if (key is null) continue;
            if (key.GetValue("Data") is byte[] data) return (data, null);
            if (key.GetValue("FileName") is string name)
                foreach (var folder in new[] { "", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "ShellNew"), Environment.GetFolderPath(Environment.SpecialFolder.Templates) })
                    if (File.Exists(Path.Combine(folder, name))) return (null, Path.Combine(folder, name));
            if (key.GetValue("NullFile") is not null) return ([], null);
        }
        return null;
    }

    /// <summary>「テキスト ドキュメント」のような種類の名前から、拡張子を探す。なければ空。</summary>
    public static string Extension(string label)
    {
        label = label.Replace("&", "").Trim();
        if (label.Length == 0) return "";
        try
        {
            return Registry.ClassesRoot.GetSubKeyNames().FirstOrDefault(n => n.StartsWith('.') && ShellNew(n) is not null && TypeName(n).Equals(label, StringComparison.CurrentCultureIgnoreCase)) ?? "";
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { return ""; }
    }

    /// <summary>エクスプローラーの「種類」に出る名前。</summary>
    private static string TypeName(string extension)
    {
        var info = new FileInfoW();
        return SHGetFileInfo("x" + extension, 0x80, ref info, (uint)Marshal.SizeOf<FileInfoW>(), 0x410) != 0 && info.Type.Length > 0 ? info.Type : extension[1..];
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct FileInfoW
    {
        public nint Icon; public int Index; public uint Attributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string Type;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern nint SHGetFileInfo(string path, uint attributes, ref FileInfoW info, uint size, uint flags);
}
