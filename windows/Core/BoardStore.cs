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

    /// <summary>読めない時は、壊れたファイルを消さずに横へ残し、最初の形で始める。</summary>
    public Board Load()
    {
        if (!System.IO.File.Exists(file)) return new();
        try { if (Board.Checked(JsonSerializer.Deserialize<Board>(System.IO.File.ReadAllText(file), Options)) is { } b) return b; }
        catch (JsonException) { }
        var kept = Path.Combine(Path.GetDirectoryName(file)!, $"pages-damaged-{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}.json");
        try { System.IO.File.Move(file, kept); } catch (IOException) { }
        return new();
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
