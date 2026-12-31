using System.Text.Json.Nodes;

namespace DesktopPager;

/// <summary>入手できるアップデートの情報。</summary>
public sealed class UpdateInfo
{
    public required Version Version { get; init; }
    public string Name => Version.ToString(3);
    public required string Tag { get; init; }
    public required string SetupUrl { get; init; }
    /// <summary>Setup の SHA-256（16進・小文字）。リリースの digest から取る。</summary>
    public required string Sha256 { get; init; }
}

/// <summary>GitHub のリリース一覧から、今より新しい Windows 版を選ぶ。Mac 版（mac-v）も同じ一覧に並んでいる。</summary>
public static class UpdateList
{
    public const string DownloadPrefix =
        "https://github.com/mariok0413-lang/desktop-pager/releases/download/";

    /// <summary>更新専用のファイルが先。中身はインストーラーと同じで、名前だけ分けて件数を区別する。
    /// 付いていないリリースでは、インストーラーを使う。</summary>
    private static readonly string[] Files = { "DesktopPager-Update.exe", "DesktopPager-Setup.exe" };

    public static UpdateInfo? Newest(string json, Version current)
    {
        if (JsonNode.Parse(json) is not JsonArray root) return null;
        var stableOnly = current.Major >= 1; // 1.0 以降は正式版だけ知らせる
        UpdateInfo? best = null;
        foreach (var node in root)
        {
            if (node is not JsonObject rel) continue;
            if (rel["draft"]?.GetValue<bool>() == true) continue;
            var tag = rel["tag_name"]?.GetValue<string>() ?? "";
            // Windows版は v で始まるタグだけ（mac-v は Mac版の物）
            if (!tag.StartsWith("v") || !Version.TryParse(tag[1..], out var version) || version.Build < 0) continue;
            if (version <= current || best != null && version <= best.Version) continue;
            if (stableOnly && rel["prerelease"]?.GetValue<bool>() == true) continue;
            if (rel["assets"] is not JsonArray assets) continue;
            best = Files.Select(name => Usable(assets, name, tag, version)).FirstOrDefault(found => found != null) ?? best;
        }
        return best;
    }

    private static UpdateInfo? Usable(JsonArray assets, string file, string tag, Version version)
    {
        var asset = assets.OfType<JsonObject>().FirstOrDefault(a => a["name"]?.GetValue<string>() == file);
        var url = asset?["browser_download_url"]?.GetValue<string>() ?? "";
        var digest = asset?["digest"]?.GetValue<string>() ?? "";
        // digest が無い物や、置き場所が違う物は入れ替えない（確かめようがないため）
        if (url != $"{DownloadPrefix}{tag}/{file}" || !System.Text.RegularExpressions.Regex.IsMatch(digest, @"\Asha256:[0-9a-fA-F]{64}\z")) return null;
        return new UpdateInfo { Version = version, Tag = tag, SetupUrl = url, Sha256 = digest["sha256:".Length..].ToLowerInvariant() };
    }
}
