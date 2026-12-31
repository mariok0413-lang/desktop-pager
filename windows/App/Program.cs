using Avalonia;
using Avalonia.Media;

namespace DesktopPager;

internal static class Program
{
    /// <summary>2つ目の起動があった時に、動いている方へ「パネルを開く」を伝える合図。</summary>
    public static readonly EventWaitHandle ShowPanel = new(false, EventResetMode.AutoReset, "DesktopPager.ShowPanel");
    public static bool Quiet { get; private set; }
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(int pid);

    [STAThread]
    public static void Main(string[] args)
    {
        if (args is ["--guard", var pid]) { RealIcons.Guard(int.Parse(pid)); return; }
        Quiet = args.Contains("/autostart");
        using var single = new Mutex(true, "DesktopPager.SingleInstance", out var isFirst);
        if (!isFirst)
        {
            AllowSetForegroundWindow(-1); // 動いている方が、パネルを前に出せるようにする
            ShowPanel.Set();
            return;
        }
        try { BuildAvaloniaApp().StartWithClassicDesktopLifetime(args); }
        finally { RealIcons.Hide(false); }
    }

    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect()
        .With(new FontManagerOptions { DefaultFamilyName = "Segoe UI", FontFallbacks = [new() { FontFamily = "Yu Gothic UI" }, new() { FontFamily = "Meiryo UI" }] })
        .LogToTrace();
}
