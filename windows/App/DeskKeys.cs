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
        var folder = DesktopFolder.Mine;
        var path = Path.Combine(folder, "新しいフォルダー");
        for (var n = 2; Path.Exists(path); n++) path = Path.Combine(folder, $"新しいフォルダー ({n})");
        try { Directory.CreateDirectory(path); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return; }
        RenameWindow.Open(new(new(Path.GetFileName(path)), path, Path.GetFileName(path), default));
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
