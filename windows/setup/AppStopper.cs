using System.Diagnostics;
using DesktopPager;

namespace DesktopPagerSetup;

/// <summary>動いているアプリを終わらせて、隠していた本物のデスクトップのアイコンを戻す。</summary>
internal static class AppStopper
{
    private const string AppName = "DesktopPager";

    /// <summary>アプリが動いていたら true。動いていなくても、restore が true なら本物のアイコンを戻す
    /// （前に急に落ちて、隠れたまま残っていることがあるため）。</summary>
    public static bool Stop(bool restore)
    {
        // 同じ名前で、本体と見張り役の2つが動いている。先に始まった方が本体。
        // 見張り役は、本体が終わると本物のアイコンを戻してから自分で終わるので、それを待つ
        var running = Process.GetProcessesByName(AppName).OrderBy(Started).ToList();
        if (running.Count > 0)
        {
            Kill(running[0]);
            var clock = Stopwatch.StartNew();
            foreach (var p in running.Skip(1))
            {
                try { p.WaitForExit(Math.Max(0, 6000 - (int)clock.ElapsedMilliseconds)); } catch { /* もう終わっている */ }
            }
        }
        // 待っても残っている物や、待つ間に始まった物。見張り役も含めて、入れ替えの前に全部終わらせる
        foreach (var p in Process.GetProcessesByName(AppName)) { Kill(p); p.Dispose(); }
        foreach (var p in running) p.Dispose();
        if (restore || running.Count > 0) RestoreIcons();
        return running.Count > 0;
    }

    private static DateTime Started(Process p) { try { return p.StartTime; } catch { return DateTime.MaxValue; } }
    private static void Kill(Process p) { try { p.Kill(); p.WaitForExit(3000); } catch { /* もう終わっている */ } }

    /// <summary>見張り役が戻せなかった時のために、ここでも戻す。もう戻っていれば何も変わらない。</summary>
    private static void RestoreIcons()
    {
        // エクスプローラーとのやり取りは、画面用の種類（STA）のスレッドで行う
        var thread = new Thread(() => { for (var n = 0; n < 6 && !RealIcons.Restore(); n++) Thread.Sleep(500); }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join(10000);
    }
}
