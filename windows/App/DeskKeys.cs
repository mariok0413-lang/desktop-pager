using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Threading;

namespace DesktopPager;

/// <summary>デスクトップでのキー操作。エクスプローラーと同じ組み合わせにする。</summary>
internal sealed partial class Desk
{
    private const uint Paste = 0x701A, Undo = 0x701B;
    private string? _anchor;
    private (string Text, DateTime Time) _typed = ("", default);

    private void WatchKeys()
    {
        var catcher = new Panel { Focusable = true };
        InputMethod.SetIsInputMethodEnabled(catcher, false);
        _focus.Content = catcher;
        _focus.Activated += (_, _) => catcher.Focus();
        _focus.KeyDown += (_, e) => { e.Handled = Press(e.Key, e.KeyModifiers); Note($"キー {e.KeyModifiers} {e.Key} {e.Handled} 選択={_selected.Count}"); };
        _focus.TextInput += (_, e) => { if (e.Text is { Length: > 0 } t && t[0] > ' ') Seek(t); };
        // デスクトップで Alt+F4 を押した時は、Windows の「シャットダウン」の画面を出す
        _focus.Closing += (_, e) =>
        {
            if (e.CloseReason != WindowCloseReason.WindowClosing) return;
            e.Cancel = true;
            Worker.Shell.Run(() => { ((dynamic)Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!).ShutdownWindows(); return true; });
        };
    }

    private List<DesktopFolder.Entry> Chosen => _selected.Where(_model.Entries.ContainsKey).Select(n => _model.Entries[n]).OrderBy(e => e.Label, StringComparer.CurrentCultureIgnoreCase).ToList();
    private List<string> ByName => _model.Items(_model.Board.Page).Select(i => i.Name).OrderBy(n => _model.Entries[n].Label, StringComparer.CurrentCultureIgnoreCase).ToList();

    private void Do(string verb, bool shift = false) { if (Chosen is { Count: > 0 } all) ShellMenu.Do(_focus, all, verb, shift); }

    private bool Press(Key key, KeyModifiers keys)
    {
        if (!_model.IsShowing) return false;
        switch (key, keys)
        {
            case (Key.A, KeyModifiers.Control): Select(ByName); break;
            case (Key.C or Key.Insert, KeyModifiers.Control): Do("copy"); break;
            case (Key.X, KeyModifiers.Control): Do("cut"); break;
            case (Key.V, KeyModifiers.Control) or (Key.Insert, KeyModifiers.Shift): Native.TellDesktop(Paste); break;
            case (Key.Z, KeyModifiers.Control): Native.TellDesktop(Undo); break;
            case (Key.Y, KeyModifiers.Control): Redo(); break;
            case (Key.D, KeyModifiers.Control) or (Key.Delete, KeyModifiers.None): Do("delete"); break;
            case (Key.Delete, KeyModifiers.Shift): Do("delete", shift: true); break;
            case (Key.Enter, KeyModifiers.Alt): Do("properties"); break;
            case (Key.Enter, KeyModifiers.None): Chosen.ForEach(DesktopFolder.Open); break;
            case (Key.F2, KeyModifiers.None): Rename(); break;
            case (Key.F5, _): _model.ReloadSoon(); break;
            case (Key.N, KeyModifiers.Control | KeyModifiers.Shift): NewFolder(); break;
            case (Key.Apps, _) or (Key.F10, KeyModifiers.Shift): if (_selected.Count > 0) ShowMenu(_anchor is { } a && _selected.Contains(a) ? a : _selected.First()); else if (Native.GetCursorPos(out var at)) ShowBlankMenu(at); break;
            case (Key.Escape, _): Select([]); break;
            case (Key.Left or Key.Right or Key.Up or Key.Down, KeyModifiers.None or KeyModifiers.Shift): Step(key, keys == KeyModifiers.Shift); break;
            case (Key.Home, _): Pick(ByPlace().FirstOrDefault()); break;
            case (Key.End, _): Pick(ByPlace().LastOrDefault()); break;
            default: return false;
        }
        return true;
    }

    /// <summary>「やり直し」は外から頼めないので、少しの間だけ本物のデスクトップに入力を渡して、同じキーを押す。本物の方では何も選ばれていないので、ほかの動きはしない。</summary>
    private async void Redo()
    {
        if (!Native.FocusDesktop()) return;
        await Task.Delay(80);
        Native.PressY();
        await Task.Delay(250);
        Focus();
    }

    private void Rename()
    {
        var all = Chosen;
        if (all.Count > 0 && !all[0].Path.StartsWith("::")) RenameWindow.Open(all[0]);
    }

    private void NewFolder()
    {
        var path = Free("新しいフォルダー", "");
        try { Directory.CreateDirectory(path); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return; }
        RenameWindow.Open(new(new(Path.GetFileName(path)), path, Path.GetFileName(path), default));
    }

    /// <summary>「新規作成」の中で、エクスプローラーの画面がないと動かないものを、代わりに行う。</summary>
    private static bool Make(string verb)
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
            using var key = Microsoft.Win32.Registry.ClassesRoot.OpenSubKey(Microsoft.Win32.Registry.ClassesRoot.OpenSubKey(verb)?.GetValue(null) as string ?? verb);
            var path = Free("新規 " + (key?.GetValue(null) as string ?? verb[1..]), verb);
            if (from.File is { } template) File.Copy(template, path); else File.WriteAllBytes(path, from.Data ?? []);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or System.Security.SecurityException) { return true; }
    }

    private static string Free(string name, string extension)
    {
        var path = Path.Combine(DesktopFolder.Mine, name + extension);
        for (var n = 2; Path.Exists(path); n++) path = Path.Combine(DesktopFolder.Mine, $"{name} ({n}){extension}");
        return path;
    }

    /// <summary>その種類の、空のファイルの作り方。Windows に登録されているものを使う。</summary>
    private static (byte[]? Data, string? File)? ShellNew(string extension)
    {
        using var root = Microsoft.Win32.Registry.ClassesRoot.OpenSubKey(extension);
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

    private void Pick(string? name) { if (name is null) return; Select([name]); _anchor = name; }

    private List<string> ByPlace() => _model.GridFor(_model.Board.Page).Places(_model.Items(_model.Board.Page)).OrderBy(p => p.Value.Column).ThenBy(p => p.Value.Row).Select(p => p.Key).ToList();

    private void Step(Key key, bool extends)
    {
        var places = _model.GridFor(_model.Board.Page).Places(_model.Items(_model.Board.Page));
        if (_anchor is null || !_selected.Contains(_anchor) || !places.TryGetValue(_anchor, out var from)) { Pick(ByPlace().FirstOrDefault()); return; }
        string? best = null;
        var least = int.MaxValue;
        foreach (var (name, c) in places)
        {
            var (x, y) = (c.Column - from.Column, c.Row - from.Row);
            var (along, aside) = key switch { Key.Left => (-x, y), Key.Right => (x, y), Key.Up => (-y, x), _ => (y, x) };
            if (along <= 0 || Math.Abs(aside) > along) continue;
            var far = along * 10 + Math.Abs(aside) * 25;
            if (far < least) (best, least) = (name, far);
        }
        if (best is null) return;
        Select(extends ? _selected.Append(best) : [best]);
        _anchor = best;
    }

    /// <summary>名前の先頭の文字を打って選ぶ。</summary>
    private void Seek(string text)
    {
        if (!_model.IsShowing) return;
        var now = DateTime.UtcNow;
        _typed = (now - _typed.Time < TimeSpan.FromSeconds(1) ? _typed.Text + text : text, now);
        Pick(ByName.Find(n => _model.Entries[n].Label.StartsWith(_typed.Text, StringComparison.CurrentCultureIgnoreCase)));
    }
}
