using DesktopPager;
using Xunit;

public class BoardTests
{
    private static readonly Grid G = new(1040, 560); // 10列5段
    private static string[][] Names(Board b) => b.Pages.Select(p => p.Items.Select(i => i.Name).ToArray()).ToArray();
    private static DesktopFile[] Files(params string[] names) => names.Select(n => new DesktopFile(n)).ToArray();

    private static Board Make(params string[][] pages)
    {
        var b = new Board();
        for (var n = 0; n < pages.Length; n++)
        {
            if (n > 0) b.AddPage($"P{n}");
            b.Sync(Files([.. Names(b).SelectMany(x => x), .. pages[n]]), 100);
        }
        return b;
    }

    [Fact] public void NewFilesGoToTheOpenPage()
    {
        var b = Make(["a"], ["b"]);
        b.Go(0);
        b.Sync(Files("a", "b", "c"), 100);
        Assert.Equal([["a", "c"], ["b"]], Names(b));
    }

    /// <summary>最初のページは本物のデスクトップなので、いくつでも入る。</summary>
    [Fact] public void OverflowGoesBackToTheFirstPage()
    {
        var b = new Board();
        b.Sync(Files(Enumerable.Range(0, 25).Select(n => $"f{n}").ToArray()), 10);
        Assert.Equal([25], b.Pages.Select(p => p.Items.Count));
        b.AddPage();
        b.Sync(Files(Enumerable.Range(0, 40).Select(n => $"f{n}").ToArray()), 10);
        Assert.Equal([30, 10], b.Pages.Select(p => p.Items.Count));
    }

    [Fact] public void PuttingSeveralKeepsTheirShape()
    {
        var b = Make(["a", "b", "c", "d"]);
        b.Settle(_ => G);
        b.Put(["b", "c"], new(3, 2), G);
        var p = G.Places(b.Page.Items);
        Assert.Equal((new Cell(0, 0), new Cell(3, 2), new Cell(3, 3), new Cell(0, 3)), (p["a"], p["b"], p["c"], p["d"]));
        // 先に別のものがある所や、画面の外になる所は、近くの空きへ
        b.Put(["b", "c"], new(0, 4), G);
        p = G.Places(b.Page.Items);
        Assert.Equal((new Cell(0, 0), new Cell(0, 4), new Cell(0, 3)), (p["a"], p["b"], p["d"]));
        Assert.Equal(4, p.Values.Distinct().Count());
        Assert.All(p.Values, c => Assert.True(c.Row < 5 && c.Column < 10));
    }

    [Fact] public void RemovedFilesDisappearAndRenamedOnesStay()
    {
        var b = new Board();
        b.Sync([new("a", 1), new("b", 2), new("c", 3)], 100);
        b.Settle(_ => G);
        var place = b.Page.Items[1].Cell;
        b.AddPage();
        b.Sync([new("a", 1), new("新しい名前", 2)], 100);
        Assert.Equal([["a", "新しい名前"], []], Names(b));
        Assert.Equal(place, b.Pages[0].Items[1].Cell);
    }

    [Fact] public void SpecialIconsComeBackToTheirPage()
    {
        var b = Make(["a"], ["::{bin}"]);
        b.Go(0);
        b.Sync(Files("a"), 100);
        b.Sync(Files("a", "::{bin}"), 100);
        Assert.Equal([["a"], ["::{bin}"]], Names(b));
    }

    [Fact] public void PagesWrapAround()
    {
        var b = Make(["a"], ["b"], ["c"]);
        b.Go(3); Assert.Equal(0, b.Current);
        b.Go(-1); Assert.Equal(2, b.Current);
    }

    [Fact] public void RemovingAPageKeepsItsIcons()
    {
        var b = Make(["a"], ["b"], ["c"]);
        b.Go(1);
        b.RemovePage(b.Page.Id);
        Assert.Equal([["a", "b"], ["c"]], Names(b));
        Assert.Equal(0, b.Current);
        b.RemovePage(b.Pages[0].Id); // 最初のページは消えない
        Assert.Equal([["a", "b"], ["c"]], Names(b));
        b.RemovePage(b.Pages[1].Id);
        Assert.Equal([["a", "b", "c"]], Names(b));
    }

    [Fact] public void ReorderingKeepsTheOpenPage()
    {
        var b = Make(["a"], ["b"], ["c"]);
        b.Go(1);
        b.MovePage(b.Pages[2].Id, 0);
        Assert.Equal([["a"], ["c"], ["b"]], Names(b));
        Assert.Equal(2, b.Current);
        b.MovePage(b.Pages[0].Id, 2);
        Assert.Equal([["a"], ["c"], ["b"]], Names(b));
    }

    [Fact] public void Editing()
    {
        var b = new Board();
        b.Edit(b.Page.Id, "  仕事 ", 99);
        Assert.Equal(("仕事", Board.Colors - 1), (b.Page.Name, b.Page.Color));
        b.Edit(b.Page.Id, " ", 1);
        Assert.Equal(("仕事", 1), (b.Page.Name, b.Page.Color));
    }

    [Fact] public void PuttingOnAnotherIconSwapsThem()
    {
        var b = Make(["a", "b", "c"]);
        b.Settle(_ => G);
        b.Put("a", new(0, 2), G);
        var p = G.Places(b.Page.Items);
        Assert.Equal((new Cell(0, 2), new Cell(0, 1), new Cell(0, 0)), (p["a"], p["b"], p["c"]));
    }

    [Fact] public void PuttingFromAnotherPageKeepsEveryPlaceUnique()
    {
        var b = Make(["a", "b"], ["c"]);
        b.Go(0);
        b.Put("c", new(0, 0), G);
        Assert.Equal([["a", "b", "c"], []], Names(b));
        Assert.Equal(3, b.Page.Items.Select(i => i.Cell).Distinct().Count());
        Assert.Equal(new Cell(0, 0), b.Page.Items[2].Cell);
    }

    [Fact] public void SavingAndDamagedFiles()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        var store = new BoardStore(Path.Combine(dir, "x", "pages.json"));
        Assert.Single(store.Load().Pages);
        var b = Make(["a"], ["b"]);
        b.IsOn = false;
        b.Settle(_ => G);
        store.Save(BoardStore.Text(b));
        Assert.Equal(BoardStore.Text(b), BoardStore.Text(store.Load()));
        foreach (var bad in new[] { "{", """{"pages":[],"current":4,"isOn":true}""", """{"pages":[null]}""", "null" })
        {
            File.WriteAllText(store.File, bad);
            Assert.Single(store.Load().Pages);
            Assert.False(File.Exists(store.File));
        }
        Assert.NotEmpty(Directory.GetFiles(Path.GetDirectoryName(store.File)!, "pages-damaged-*"));
        Directory.Delete(dir, true);
    }

    [Fact] public void GridStartsAtTheTopLeftAndGoesDown()
    {
        Assert.Equal((10, 5), (G.Columns, G.Rows));
        Assert.Equal(new Box(0, 112, 104, 112), G.Frame(new(0, 1)));
        foreach (var c in new Cell[] { new(0, 0), new(9, 4), new(3, 2) })
            Assert.Equal(c, G.At(G.Frame(c).X + 50, G.Frame(c).Y + 50));
        Assert.Equal(new Cell(9, 4), G.At(9999, 9999));
        Assert.Equal(new Cell(0, 0), G.At(-5, -5));
        var small = new Grid(1040, 560, 80);
        Assert.True(small.Scale < 1 && small.Capacity >= 80);
    }

    [Fact] public void PlacesOutsideTheScreenComeBack()
    {
        var p = new Grid(208, 224).Places([new("a", null, new(8, 0)), new("b", null, new(0, 0)), new("c", null, new(0, 0))]);
        Assert.Equal(3, p.Values.Distinct().Count());
        Assert.Equal(new Cell(0, 0), p["b"]);
        Assert.All(p.Values, c => Assert.True(c.Column < 2 && c.Row < 2));
    }

    [Fact] public void TheBarStaysInsideAndAboveAHiddenTaskbar()
    {
        var area = new Box(0, 0, 1000, 700);
        Assert.Equal(new Box(400, 281, 200, 38), BarPlace.Frame(500, 300, 200, 38, area));
        Assert.Equal(new Box(794, 662, 200, 38), BarPlace.Frame(9999, 9999, 200, 38, area));
        Assert.Equal(48, BarPlace.Bottom(2, true, true, 48));
        Assert.Equal(48, BarPlace.Bottom(48, true, false, 48));
        Assert.Equal(0, BarPlace.Bottom(0, false, true, 48));
    }

    [Fact]
    public void ArrangesOpenPageInGivenOrder()
    {
        var b = new Board { Pages = [new(), new() { Items = [new("b", null, new(3, 3)), new("a", null, new(0, 0)), new("c", null, new(1, 0))] }], Current = 1 };
        b.Arrange(["c", "a", "b"], new Grid(208, 224));
        Assert.Equal([new Cell(1, 0), new Cell(0, 1), new Cell(0, 0)], b.Page.Items.Select(i => i.Cell!.Value));
    }

    [Fact]
    public void IconSizeFollowsWindows()
    {
        Assert.Equal(1, IconSize.Scale(48));
        Assert.Equal(1.6, IconSize.Scale(96), 3);
        Assert.Equal(1.6, new Grid(1000, 1000, 1, 1.6).Scale);
    }
}
