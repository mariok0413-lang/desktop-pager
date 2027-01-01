using System.Diagnostics;
using System.Globalization;
using System.Text;

namespace DesktopPager;

/// <summary>動作ログ。うまく動かなかった時に、何がどの順に起きたかを後から確かめるための記録。
/// 普段は何も書かない。設定でオンにした間だけ書く。
/// このコンピューターの中だけに残し、どこにも送らない。ファイル・ページ・アプリの名前や、打った文字は書かない。</summary>
internal static class ActionLog
{
    public static readonly string FilePath = Path.Combine(PagerModel.Home, "log.txt");
    private const int Limit = 200_000;
    private static readonly object Gate = new();
    public static bool IsOn { get; private set; }

    /// <summary>オンにした時は、何の版で、どの Windows で書き始めたかも残す。</summary>
    public static void Set(bool on)
    {
        IsOn = on;
        if (on) Write($"記録を開始 {Updater.Current.ToString(3)} {Environment.OSVersion.VersionString}");
    }

    public static void Write(string text)
    {
        if (!IsOn) return;
        var line = $"{DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture)} {text}\n";
        // 書けなくても、アプリの動きは止めない
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(PagerModel.Home);
                File.AppendAllText(FilePath, line);
                if (new FileInfo(FilePath).Length <= Limit) return;
                // 大きくなったら、古い方の半分を消す
                var all = File.ReadAllBytes(FilePath);
                var start = Array.IndexOf(all, (byte)'\n', all.Length - Limit / 2) + 1;
                File.WriteAllText(FilePath, Encoding.UTF8.GetString(all, start, all.Length - start));
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>エクスプローラーで見せる。</summary>
    public static void Reveal()
    {
        try { Process.Start("explorer.exe", $"/select,\"{FilePath}\"")?.Dispose(); } catch (System.ComponentModel.Win32Exception) { }
    }
}
