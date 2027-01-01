namespace DesktopPager;

/// <summary>パネルの見た目。名前・並び・最初の値（システムに合わせる）は Mac版と同じ。</summary>
public enum AppTheme { System, Light, Dark, Contrast }

public static class ThemeNames
{
    public static readonly string[] Labels = ["システムに合わせる", "ライト", "ダーク", "ハイコントラスト"];
    private static readonly string[] Keys = ["system", "light", "dark", "contrast"];

    public static string Key(this AppTheme theme) => Keys[(int)theme];
    /// <summary>知らない名前の時は「システムに合わせる」にする。</summary>
    public static AppTheme Parse(string? key) => (AppTheme)Math.Max(0, Array.IndexOf(Keys, key));
}
