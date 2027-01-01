using System.Runtime.InteropServices;
using Avalonia;

namespace DesktopPager;

/// <summary>アイコンのドラッグ。エクスプローラーと同じ仕組みを使うので、ほかのアプリやフォルダーにもそのまま落とせる。</summary>
internal static class IconDrag
{
    public static void Run(nint window, PagerModel model, IReadOnlyList<string> names)
    {
        var paths = names.Where(model.Entries.ContainsKey).Select(n => model.Entries[n].Path).ToList();
        if (Native.Bind(paths, new("B8C0BD9F-ED24-455C-83E6-D5390C4FE8C4"), new("0000010E-0000-0000-C000-000000000046")) is not { } data) return;
        model.SetDragging(names);
        try { Native.SHDoDragDrop(window, data, 0, 1 | 2 | 4, out _); }
        finally { Marshal.Release(data); model.SetDragging(null); }
    }
}

/// <summary>自分のアイコンだけを受け取る窓口。ほかのアプリからのドラッグは受け取らない。</summary>
internal sealed class DropWindow : IDropTarget
{
    private static readonly IDropTargetHelper Helper = (IDropTargetHelper)Activator.CreateInstance(Type.GetTypeFromCLSID(new("4657278A-411B-11D2-839A-00C04FD918D0"))!)!;
    private const uint None = 0, Move = 2;
    private readonly nint _window;
    private readonly PagerModel _model;
    private readonly Func<PixelPoint, DropSpot?> _find;

    /// <summary>その場所にあるアイコンと、代わりに受け取るフォルダー。Windows の本物の受け口に渡す。</summary>
    public sealed record Receivers(string? Icon, string? Folder);
    private readonly Func<PixelPoint, bool, Receivers?>? _receivers;
    private readonly Action<string?>? _aim;
    private (string? Path, IDropTarget? Target) _real;
    private readonly HashSet<string> _refuses = [];
    private nint _data;
    private uint _keys;

    public DropWindow(nint window, PagerModel model, Func<PixelPoint, DropSpot?> find, Func<PixelPoint, bool, Receivers?>? receivers = null, Action<string?>? aim = null)
    {
        (_window, _model, _find, _receivers, _aim) = (window, model, find, receivers, aim);
        Native.RevokeDragDrop(window); // Avalonia が付けた受け口と入れ替える
        Native.RegisterDragDrop(window, this);
    }

    private static IDropTarget? Real(string path)
    {
        if (Native.Bind([path], new("3981E225-F559-11D3-8E3A-00C04F6837D5"), typeof(IDropTarget).GUID) is not { } p) return null;
        try { return (IDropTarget)Marshal.GetObjectForIUnknown(p); } catch (InvalidCastException) { return null; } finally { Marshal.Release(p); }
    }

    private void Leave()
    {
        _real.Target?.DragLeave();
        _real = default;
        _aim?.Invoke(null);
    }

    /// <summary>フォルダー、ごみ箱、アプリなど、中に入れられるものの上なら、そちらの返事を返す。</summary>
    private bool AskReal(uint keys, NativePoint p, ref uint effect)
    {
        var r = _receivers?.Invoke(new(p.X, p.Y), (keys & 8) != 0 && _model.Dragging is not null);
        foreach (var path in new[] { r?.Icon, r?.Folder })
        {
            if (path is null || _refuses.Contains(path)) continue;
            var answer = effect;
            if (path != _real.Path)
            {
                Leave();
                if (Real(path) is not { } target) { _refuses.Add(path); continue; }
                _real = (path, target);
                target.DragEnter(_data, keys, p, ref answer);
            }
            else _real.Target!.DragOver(keys, p, ref answer);
            if (path == r!.Icon && answer == None && r.Folder is null) break; // 受け取らないものの上では、場所の入れ替えにする
            _aim?.Invoke(path == r.Icon ? path : null);
            _model.SetSpot(null);
            effect = answer;
            return true;
        }
        if (_real.Path is not null) Leave();
        return false;
    }

    private uint Look(NativePoint p)
    {
        var spot = _model.Dragging is null ? null : _find(new(p.X, p.Y));
        _model.SetSpot(spot);
        return spot is null ? None : Move;
    }

    public int DragEnter(nint data, uint keys, NativePoint p, ref uint effect) { (_data, _keys) = (data, keys); _refuses.Clear(); if (!AskReal(keys, p, ref effect)) effect = Look(p); Helper.DragEnter(_window, data, p, effect); return 0; }
    public int DragOver(uint keys, NativePoint p, ref uint effect) { _keys = keys; if (!AskReal(keys, p, ref effect)) effect = Look(p); Helper.DragOver(p, effect); return 0; }
    public int DragLeave() { Leave(); _model.SetSpot(null); Helper.DragLeave(); return 0; }

    public int Drop(nint data, uint keys, NativePoint p, ref uint effect)
    {
        var allowed = effect;
        // 落とした時はもうボタンが離れているので、直前の押し方のまま聞く。離れたものを伝えると、右ボタンのドラッグと間違われて、確認のメニューが出る
        if (AskReal(_keys, p, ref allowed) && _real.Target is { } real)
        {
            _real = default;
            _aim?.Invoke(null);
            Helper.Drop(data, p, allowed);
            return real.Drop(data, keys, p, ref effect);
        }
        var spot = _model.Dragging is null ? null : _find(new(p.X, p.Y));
        _model.SetSpot(null);
        // エクスプローラーから来た時に「移動した」と答えると、元のファイルを片付けられてしまうので、何もしなかったと答える
        effect = spot is null || _model.IsExplorerDrag ? None : Move;
        Helper.Drop(data, p, effect);
        spot?.Drop();
        return 0;
    }
}
