namespace DesktopPager;

public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
}

/// <summary>アイコンの並べ方。左上から下へ並べる。</summary>
public sealed class Grid
{
    public const double CellWidth = 104, CellHeight = 112;
    public double Width { get; }
    public double Height { get; }
    /// <summary>並べきれない時は、入るまで小さくする。</summary>
    public double Scale { get; } = 1;

    public Grid(double width, double height, int count = 0, double scale = 1)
    {
        (Width, Height, Scale) = (width, height, scale);
        while (Capacity < count && Scale > 0.4) Scale -= 0.05;
    }

    public double StepX => CellWidth * Scale;
    public double StepY => CellHeight * Scale;
    public int Columns => Math.Max(1, (int)(Width / StepX));
    public int Rows => Math.Max(1, (int)(Height / StepY));
    public int Capacity => Columns * Rows;

    public Box Frame(Cell c) => new(c.Column * StepX, c.Row * StepY, StepX, StepY);

    /// <summary>その点にいちばん近いマス。</summary>
    public Cell At(double x, double y) =>
        new((int)Math.Clamp(Math.Floor(x / StepX), 0, Columns - 1), (int)Math.Clamp(Math.Floor(y / StepY), 0, Rows - 1));

    /// <summary>覚えている場所を守り、重なったもの・はみ出したもの・まだ決まっていないものを空きへ入れる。</summary>
    public Dictionary<string, Cell> Places(IReadOnlyList<Item> items)
    {
        var used = new HashSet<Cell>();
        var result = new Dictionary<string, Cell>();
        foreach (var i in items)
            if (i.Cell is { Column: >= 0, Row: >= 0 } c && c.Column < Columns && c.Row < Rows && used.Add(c)) result[i.Name] = c;
        var next = 0;
        foreach (var i in items)
        {
            if (result.ContainsKey(i.Name)) continue;
            Cell c;
            do { c = new(next / Rows, next % Rows); next++; } while (!used.Add(c));
            result[i.Name] = c;
        }
        return result;
    }
}

/// <summary>「並べ替え」で選べるもの。</summary>
public enum SortKey { Name, Size, Kind, Changed }

/// <summary>「表示」で選んだアイコンの大きさ。</summary>
public static class IconSize
{
    public const int Normal = 48;
    /// <summary>大きいアイコンでも、下の名前までマスに収まる割合にする。</summary>
    public static double Scale(int pixels) => Math.Clamp(1 + (pixels / (double)Normal - 1) * 0.6, 0.7, 2.5);
}

/// <summary>デスクトップに置くバーの場所。</summary>
public static class BarPlace
{
    /// <summary>画面の下の縁から空けておく高さ。自動で隠している時も、出てきた時の大きさの分を空ける。</summary>
    public static double Bottom(double shown, bool isAtBottom, bool hides, double taskbar) =>
        isAtBottom && hides ? Math.Max(shown, taskbar) : Math.Max(shown, 0);

    /// <summary>使える範囲からはみ出さない所に収める。</summary>
    public static Box Frame(double centerX, double centerY, double width, double height, Box area) =>
        new(Math.Round(Math.Max(area.X + 6, Math.Min(centerX - width / 2, area.Right - 6 - width))),
            Math.Round(Math.Max(area.Y, Math.Min(centerY - height / 2, area.Bottom - height))), width, height);
}
