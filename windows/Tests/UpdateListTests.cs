using System.Text.Json;
using DesktopPager;
using Xunit;

/// <summary>作り物のリリース一覧で、入れる物を正しく選ぶか。</summary>
public class UpdateListTests
{
    private const string Setup = "DesktopPager-Setup.exe", Update = "DesktopPager-Update.exe";
    private static readonly string Digest = "sha256:" + new string('A', 64);

    private static object Release(string tag, string[] files, bool draft = false, bool beta = false, string? digest = "ok", string? prefix = null) => new
    {
        tag_name = tag, draft, prerelease = beta,
        assets = files.Select(name => new { name, digest = digest == "ok" ? Digest : digest, browser_download_url = $"{prefix ?? UpdateList.DownloadPrefix}{tag}/{name}" }),
    };

    private static string? Pick(string current, params object[] releases) =>
        UpdateList.Newest(JsonSerializer.Serialize(releases), Version.Parse(current))?.SetupUrl[UpdateList.DownloadPrefix.Length..];

    [Fact] public void PrefersTheUpdateFile()
    {
        Assert.Equal($"v0.2.0/{Update}", Pick("0.1.0.0", Release("v0.2.0", [Setup, Update])));
        Assert.Equal($"v0.2.0/{Setup}", Pick("0.1.0.0", Release("v0.2.0", [Setup])));
    }

    [Fact] public void PicksTheNewest()
    {
        Assert.Equal($"v0.10.0/{Update}", Pick("0.1.0.0", Release("v0.9.0", [Update]), Release("v0.10.0", [Update]), Release("v0.3.0", [Update])));
        Assert.Null(Pick("0.2.0.0", Release("v0.2.0", [Update]), Release("v0.1.0", [Update])));
        Assert.Null(Pick("0.1.0.0"));
    }

    [Fact] public void IgnoresMacAndDrafts() =>
        Assert.Null(Pick("0.1.0.0", Release("mac-v2.0.0", [Update]), Release("v2.0.0", [Update], draft: true), Release("v2.0", [Update]), Release("v2.0.0", ["Other.exe"])));

    [Fact] public void OffersBetaOnlyBeforeOne()
    {
        Assert.Equal($"v0.2.0/{Update}", Pick("0.1.0.0", Release("v0.2.0", [Update], beta: true)));
        Assert.Null(Pick("1.0.0.0", Release("v1.2.0", [Update], beta: true)));
    }

    [Theory, InlineData(null), InlineData(""), InlineData("sha256:abc"), InlineData("md5:abc")]
    public void NeedsDigest(string? digest) => Assert.Null(Pick("0.1.0.0", Release("v0.2.0", [Setup, Update], digest: digest)));

    [Theory, InlineData("https://example.com/"), InlineData(UpdateList.DownloadPrefix + "../../../../other/repo/releases/download/")]
    public void NeedsOurAddress(string prefix) => Assert.Null(Pick("0.1.0.0", Release("v0.2.0", [Setup, Update], prefix: prefix)));
}
