using System.Text.Encodings.Web;
using System.Text.Json;

namespace DesktopPager;

/// <summary>分け方を1つのファイルに保存する。</summary>
public sealed class BoardStore(string file)
{
    private static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase, WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    public string File => file;

    /// <summary>壊れている時は、ファイルを消さずに横へ残し、最初の形で始める。
    /// 使用中などで読めない時や、横へ残せない時は、上書きで消さないように例外にする。</summary>
    public Board Load()
    {
        if (!System.IO.File.Exists(file)) return new();
        try { if (Board.Checked(JsonSerializer.Deserialize<Board>(Read(), Options)) is { } b) return b; }
        catch (JsonException) { }
        var kept = Path.Combine(Path.GetDirectoryName(file)!, $"pages-damaged-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}-{Guid.NewGuid().ToString("N")[..8]}.json");
        System.IO.File.Move(file, kept);
        return new();
    }

    /// <summary>ウイルス対策ソフトなどが少しの間つかんでいることがあるので、何度か試す。</summary>
    private string Read()
    {
        for (var n = 0; ; n++)
            try { return System.IO.File.ReadAllText(file); }
            catch (IOException) when (n < 4) { Thread.Sleep(150); }
    }

    /// <summary>今の保存を、1つ前のものとして残す。</summary>
    public void KeepCopy()
    {
        try { System.IO.File.Copy(file, Path.Combine(Path.GetDirectoryName(file)!, "pages-previous.json"), overwrite: true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public static string Text(Board board) => JsonSerializer.Serialize(board, Options);
    public static Board Copy(Board board) => JsonSerializer.Deserialize<Board>(Text(board), Options)!;

    /// <summary>書いている途中で止まっても、前の内容が残るようにする。</summary>
    public void Save(string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        System.IO.File.WriteAllText(file + ".new", text);
        System.IO.File.Move(file + ".new", file, overwrite: true);
    }
}
