using DesktopPager;
using Xunit;

public class ThemeTests
{
    /// <summary>保存する名前を変えると、選んだテーマが最初に戻ってしまう。表示名と並びは Mac版と同じ。</summary>
    [Fact] public void Names()
    {
        Assert.Equal(["system", "light", "dark", "contrast"], Enum.GetValues<AppTheme>().Select(t => t.Key()));
        Assert.Equal(["システムに合わせる", "ライト", "ダーク", "ハイコントラスト"], ThemeNames.Labels);
        foreach (var t in Enum.GetValues<AppTheme>()) Assert.Equal(t, ThemeNames.Parse(t.Key()));
        Assert.Equal(AppTheme.System, ThemeNames.Parse(null));
        Assert.Equal(AppTheme.System, ThemeNames.Parse("unknown"));
    }
}
