using System.Runtime.InteropServices;

namespace DesktopPager;

/// <summary>本物のデスクトップの、アイコンの大きさ。インストーラーでは使わないので、別のファイルにしている。</summary>
internal static partial class RealIcons
{
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int GetMode(nint me, out int mode, out int size);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int SetMode(nint me, int mode, int size);

    /// <summary>「表示」で選んだ大きさ。分からない時は 0。</summary>
    public static int Pixels() => OnView<object>(folder => Method<GetMode>(folder, 36)(folder, out _, out var size) == 0 ? size : null) as int? ?? 0;

    public static bool Resize(int pixels) => OnView<object>(folder => Method<GetMode>(folder, 36)(folder, out var mode, out _) == 0 && Method<SetMode>(folder, 35)(folder, mode, Math.Clamp(pixels, 32, 256)) == 0 ? "" : null) is not null;
}
