namespace DesktopPager;

/// <summary>アイコンを置くマス。Windows の並びに合わせて、左上から数える。</summary>
public readonly record struct Cell(int Column, int Row);

/// <summary>デスクトップにある1つのもの。名前が変わっても同じものだと分かるように、番号も持つ。</summary>
public readonly record struct DesktopFile(string Name, ulong? Number = null);

public sealed record Item(string Name, ulong? Number = null, Cell? Cell = null)
{
    /// <summary>ごみ箱などは、表示をやめても次に出した時に同じページへ戻せるように覚えておく。</summary>
    [System.Text.Json.Serialization.JsonIgnore]
    public bool IsSpecial => Name.StartsWith("::", StringComparison.Ordinal);
}

public sealed class Page
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public int Color { get; set; }
    public List<Item> Items { get; set; } = [];
}

/// <summary>アイコンの分け方。最初のページは本物のデスクトップで、すべてのアイコンが見える。ほかのページに入れたものだけを、そのページに覚える。
/// 最初のページの Items は「どのページにも入れていないもの」。覚えておくのは「どのページに見せるか」だけで、ファイルそのものは動かさない。</summary>
public sealed class Board
{
    public const int Colors = 6, NameLimit = 20;

    public List<Page> Pages { get; set; } = [new() { Name = "デスクトップ" }];
    public int Current { get; set; }
    public bool IsOn { get; set; } = true;

    [System.Text.Json.Serialization.JsonIgnore]
    public Page Page => Pages[Current];

    /// <summary>書き換えられたり壊れたりした中身でも、動く形に直してから使う。直せない時は null。</summary>
    public static Board? Checked(Board? b)
    {
        if (b?.Pages is not { Count: > 0 } || b.Pages.Any(p => p?.Items is null || p.Name is null || p.Items.Any(i => i?.Name is null))) return null;
        b.Current = Math.Clamp(b.Current, 0, b.Pages.Count - 1);
        foreach (var p in b.Pages) p.Color = Math.Clamp(p.Color, 0, Colors - 1);
        return b;
    }

    // ページ

    /// <summary>端まで行ったら、反対側へ回る。</summary>
    public void Go(int index) => Current = (index % Pages.Count + Pages.Count) % Pages.Count;

    public Page AddPage(string name = "新しいページ")
    {
        Pages.Add(new() { Name = name, Color = Pages.Count % Colors });
        Current = Pages.Count - 1;
        return Page;
    }

    public void Edit(Guid id, string name, int color)
    {
        if (Pages.Find(p => p.Id == id) is not { } page) return;
        name = name.Trim();
        if (name.Length > 0) page.Name = Short(name);
        page.Color = Math.Clamp(color, 0, Colors - 1);
    }

    /// <summary>見た目の文字で数える。絵文字を途中で切らないため。</summary>
    private static string Short(string name)
    {
        var letters = new System.Globalization.StringInfo(name);
        return letters.LengthInTextElements > NameLimit ? letters.SubstringByTextElements(0, NameLimit) : name;
    }

    /// <summary>中身は最初のページに戻す。最初のページは消せない。</summary>
    public void RemovePage(Guid id)
    {
        var n = Pages.FindIndex(p => p.Id == id);
        if (n < 1) return;
        Page shown = Page, gone = Pages[n], neighbor = Pages[n - 1];
        Pages.RemoveAt(n);
        Pages[0].Items.AddRange(gone.Items.Select(i => i with { Cell = null }));
        Current = Pages.IndexOf(shown == gone ? neighbor : shown);
    }

    /// <summary>最初のページは、いつも一番上。</summary>
    public void MovePage(Guid id, int place)
    {
        if (Pages.Find(p => p.Id == id) is not { } page || page == Pages[0]) return;
        var shown = Page;
        Pages.Remove(page);
        Pages.Insert(Math.Clamp(place, 1, Pages.Count), page);
        Current = Pages.IndexOf(shown);
    }

    // アイコン

    /// <summary>今あるファイルに合わせる。新しいものは開いているページへ、いっぱいなら最初のページへ入れる。</summary>
    public void Sync(IReadOnlyList<DesktopFile> files, int capacity)
    {
        capacity = Math.Max(capacity, 1);
        var left = new Dictionary<string, DesktopFile>(StringComparer.OrdinalIgnoreCase);
        foreach (var f in files) left.TryAdd(f.Name, f);
        var gone = new List<(Page Page, Item Item)>();
        foreach (var page in Pages)
            for (var i = 0; i < page.Items.Count; i++)
                if (left.Remove(page.Items[i].Name, out var f)) page.Items[i] = page.Items[i] with { Name = f.Name, Number = f.Number };
                else gone.Add((page, page.Items[i]));
        // 名前だけが変わったものは、同じ場所に残す
        var byNumber = new Dictionary<ulong, string>();
        foreach (var f in left.Values) if (f.Number is { } k) byNumber.TryAdd(k, f.Name);
        foreach (var (page, item) in gone)
        {
            var i = page.Items.FindIndex(x => ReferenceEquals(x, item));
            if (item.Number is { } k && byNumber.Remove(k, out var name)) { left.Remove(name); page.Items[i] = item with { Name = name }; }
            else if (!item.IsSpecial) page.Items.RemoveAt(i);
        }
        foreach (var f in files)
            if (left.Remove(f.Name)) (Current > 0 && Page.Items.Count >= capacity ? Pages[0] : Page).Items.Add(new(f.Name, f.Number));
    }

    public void Move(string name, Guid id)
    {
        var from = Pages.Find(p => p.Items.Any(i => i.Name == name));
        var to = Pages.Find(p => p.Id == id);
        if (from is null || to is null || from == to) return;
        var item = from.Items.Find(i => i.Name == name)!;
        from.Items.Remove(item);
        to.Items.Add(item with { Cell = null });
    }

    /// <summary>開いているページのマスへ置く。先に別のものがあれば、場所を入れ替える。</summary>
    public void Put(string name, Cell cell, Grid grid)
    {
        Cell? old = grid.Places(Page.Items).TryGetValue(name, out var o) ? o : null;
        Move(name, Page.Id);
        // 今見えている並びを、そのまま覚える
        var places = grid.Places(Page.Items);
        var items = Page.Items;
        for (var i = 0; i < items.Count; i++) items[i] = items[i] with { Cell = places[items[i].Name] };
        var mine = items.FindIndex(i => i.Name == name);
        if (mine < 0) return;
        var other = items.FindIndex(i => i.Cell == cell && i.Name != name);
        if (other >= 0) items[other] = items[other] with { Cell = old ?? items[mine].Cell };
        items[mine] = items[mine] with { Cell = cell };
    }

    /// <summary>まとめて持ったものを、並びの形を保ったまま置く。先頭は、つかんでいたもの。先に別のものがある所は避けて、近くの空きに入れる。</summary>
    public void Put(IReadOnlyList<string> names, Cell cell, Grid grid)
    {
        if (names.Count == 0) return;
        var lead = names[0];
        if (names.Count == 1) { Put(lead, cell, grid); return; }
        var old = grid.Places(Page.Items);
        foreach (var name in names) Move(name, Page.Id);
        var items = Page.Items;
        for (var i = 0; i < items.Count; i++) items[i] = items[i] with { Cell = !names.Contains(items[i].Name) && old.TryGetValue(items[i].Name, out var c) ? c : null };
        var used = items.Where(i => i.Cell is not null).Select(i => i.Cell!.Value).ToHashSet();
        foreach (var name in names)
        {
            var i = items.FindIndex(x => x.Name == name);
            if (i < 0) continue;
            var want = old.TryGetValue(name, out var own) && old.TryGetValue(lead, out var origin) ? new Cell(own.Column + cell.Column - origin.Column, own.Row + cell.Row - origin.Row) : cell;
            var free = Enumerable.Range(0, grid.Capacity).Select(n => new Cell(n / grid.Rows, n % grid.Rows)).Where(c => !used.Contains(c)).ToList();
            if (free.Count == 0) break;
            var best = free.MinBy(c => (c.Column - want.Column) * (c.Column - want.Column) + (c.Row - want.Row) * (c.Row - want.Row));
            used.Add(best);
            items[i] = items[i] with { Cell = best };
        }
    }

    /// <summary>開いているページを、渡した順番に左上から並べる。</summary>
    public void Arrange(IReadOnlyList<string> names, Grid grid)
    {
        for (var i = 0; i < Page.Items.Count; i++)
        {
            var n = -1;
            for (var k = 0; k < names.Count && n < 0; k++) if (names[k] == Page.Items[i].Name) n = k;
            Page.Items[i] = Page.Items[i] with { Cell = n < 0 ? null : new Cell(n / grid.Rows, n % grid.Rows) };
        }
    }

    /// <summary>場所の決まっていないものに、空いているマスを割り当てる。</summary>
    public void Settle(Func<int, Grid> grid)
    {
        foreach (var page in Pages.Where(p => p.Items.Any(i => i.Cell is null)))
        {
            var places = grid(page.Items.Count).Places(page.Items);
            for (var i = 0; i < page.Items.Count; i++) page.Items[i] = page.Items[i] with { Cell = page.Items[i].Cell ?? places[page.Items[i].Name] };
        }
    }
}
