using System.Runtime.InteropServices;
using Avalonia;

namespace DesktopPager;

/// <summary>アイコンのドラッグ。エクスプローラーと同じ仕組みを使うので、ほかのアプリやフォルダーにもそのまま落とせる。</summary>
internal static class IconDrag
{
    public static void Run(nint window, PagerModel model, string name)
    {
        if (!model.Entries.TryGetValue(name, out var entry) || Native.Item(entry.Path) is not { } item) return;
        if (item.BindToHandler(0, new("B8C0BD9F-ED24-455C-83E6-D5390C4FE8C4"), new("0000010E-0000-0000-C000-000000000046"), out var data) != 0) return;
        model.SetDragging(name);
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

    public DropWindow(nint window, PagerModel model, Func<PixelPoint, DropSpot?> find)
    {
        (_window, _model, _find) = (window, model, find);
        Native.RevokeDragDrop(window); // Avalonia が付けた受け口と入れ替える
        Native.RegisterDragDrop(window, this);
    }

    private uint Look(NativePoint p)
    {
        var spot = _model.Dragging is null ? null : _find(new(p.X, p.Y));
        _model.SetSpot(spot);
        return spot is null ? None : Move;
    }

    public int DragEnter(nint data, uint keys, NativePoint p, ref uint effect) { effect = Look(p); Helper.DragEnter(_window, data, p, effect); return 0; }
    public int DragOver(uint keys, NativePoint p, ref uint effect) { effect = Look(p); Helper.DragOver(p, effect); return 0; }
    public int DragLeave() { _model.SetSpot(null); Helper.DragLeave(); return 0; }

    public int Drop(nint data, uint keys, NativePoint p, ref uint effect)
    {
        var spot = _model.Dragging is null ? null : _find(new(p.X, p.Y));
        _model.SetSpot(null);
        effect = spot is null ? None : Move;
        Helper.Drop(data, p, effect);
        spot?.Drop();
        return 0;
    }
}
