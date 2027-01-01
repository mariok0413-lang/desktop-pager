using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using Avalonia.Controls;
using Avalonia.Layout;

namespace DesktopPager;

/// <summary>アプリの中からの更新。新しい版があるかを見るだけで、押されるまで入れない（Mac版の Updater.swift と同じ）。</summary>
internal sealed class Updater(PagerModel model, Action quit)
{
    public enum Phase { Idle, Checking, Latest, Installing, Failed }

    private const string Feed = "https://api.github.com/repos/mariok0413-lang/desktop-pager/releases?per_page=100";
    private DateTime _nextCheck;

    public event Action? Changed;
    public Phase Now { get; private set; }
    public string Message { get; private set; } = "";
    public UpdateInfo? Available { get; private set; }
    /// <summary>パネルの上のお知らせ。「あとで」を押すと、次に確認する時まで隠れる。</summary>
    public bool ShowsNotice { get; private set; }
    public bool IsBusy => Now is Phase.Checking or Phase.Installing;
    public static Version Current => typeof(Updater).Assembly.GetName().Version ?? new(0, 0, 0);

    public bool Automatic
    {
        get => model.Settings.ChecksForUpdates;
        set { model.Settings.ChecksForUpdates = value; model.SaveSettings(); }
    }

    private void Set(Phase phase, string message = "") { (Now, Message) = (phase, message); Changed?.Invoke(); }
    public void Later() { ShowsNotice = false; Changed?.Invoke(); }

    /// <summary>始まった時と、1日に1回。つながらなかった時は、1時間後にもう一度見る。</summary>
    public async void CheckIfDue()
    {
        if (!Automatic || IsBusy || DateTime.UtcNow < _nextCheck) return;
        _nextCheck = DateTime.UtcNow.AddDays(1);
        await Check();
        if (Now != Phase.Failed) return;
        _nextCheck = DateTime.UtcNow.AddHours(1);
        Set(Phase.Idle); // 自動の時は、つながらないだけで騒がない
    }

    public async Task Check()
    {
        if (IsBusy) return;
        Set(Phase.Checking);
        try
        {
            using var http = Client(TimeSpan.FromSeconds(30));
            http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
            Available = UpdateList.Newest(await http.GetStringAsync(Feed), Current);
            ShowsNotice = Available is not null;
            Set(Available is null ? Phase.Latest : Phase.Idle);
        }
        catch { Set(Phase.Failed, "アップデートを確認できませんでした。あとでやり直してください"); }
    }

    public async Task Install()
    {
        if (IsBusy || Available is not { } update) return;
        Set(Phase.Installing);
        try
        {
            await Launch(update);
            quit(); // 隠していた本物のアイコンを戻してから終わる
        }
        catch { Set(Phase.Failed, "アップデートできませんでした。現在のバージョンのまま使えます"); }
    }

    /// <summary>インストーラーを落とし、SHA-256 が一致した時だけ起動する。</summary>
    private static async Task Launch(UpdateInfo update)
    {
        var folder = Path.Combine(PagerModel.Home, "update");
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, "DesktopPager-Setup.exe");
        using (var http = Client(TimeSpan.FromMinutes(5)))
        {
            await using var source = await http.GetStreamAsync(update.SetupUrl);
            await using var target = File.Create(file);
            await source.CopyToAsync(target);
        }
        // 書き込みを禁止したまま確かめて起動する。確かめた後に、別の物とすり替えられないように
        var hold = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read);
        try
        {
            if (Convert.ToHexString(await SHA256.HashDataAsync(hold)).Equals(update.Sha256, StringComparison.OrdinalIgnoreCase) is false) throw new InvalidDataException();
            using var _ = Process.Start(new ProcessStartInfo(file, "/update") { UseShellExecute = true });
        }
        catch
        {
            hold.Dispose();
            try { File.Delete(file); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            throw;
        }
        hold.Dispose();
    }

    private static HttpClient Client(TimeSpan limit)
    {
        var http = new HttpClient { Timeout = limit };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("DesktopPager");
        return http;
    }
}

/// <summary>一覧の上に出すお知らせの枠。アクセントの色を薄く敷く。</summary>
internal class Notice : Panel
{
    protected Notice(params Control[] rows)
    {
        Margin = new(10, 6);
        var back = new Border().Set(Border.BackgroundProperty, "SystemControlHighlightAccentBrush").Set(OpacityProperty, "NoticeOpacity").Set(Border.CornerRadiusProperty, "GroupRadius");
        var edge = new Border { BorderThickness = new(1) }.Set(Border.BorderBrushProperty, "NoticeEdgeBrush").Set(Border.CornerRadiusProperty, "GroupRadius");
        var stack = new StackPanel { Margin = new(10), Spacing = 8 };
        stack.Children.AddRange(rows);
        Children.AddRange([back, edge, stack]);
    }

    protected static StackPanel Buttons(params Control[] buttons)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        row.Children.AddRange(buttons);
        return row;
    }
}

/// <summary>「アップデートが入手可能」。</summary>
internal sealed class UpdateNotice : Notice
{
    public UpdateNotice(Updater updater) : this(updater, Look.Note(size: 13, color: "TextBrush"), Look.Note(size: 13, color: "WarningBrush"),
        Buttons(Look.Push("あとで", updater.Later), Look.Push("今すぐアップデート", () => _ = updater.Install(), main: true))) { }

    private UpdateNotice(Updater updater, TextBlock title, TextBlock warning, StackPanel buttons) : base(title, warning, buttons)
    {
        void Fill()
        {
            IsVisible = updater is { ShowsNotice: true, Available: not null };
            if (!IsVisible) return;
            var installs = updater.Now == Updater.Phase.Installing;
            title.Text = installs ? "アップデート中…" : $"アップデートが入手可能：{updater.Available!.Name}";
            buttons.IsVisible = !installs;
            warning.IsVisible = updater.Now == Updater.Phase.Failed;
            warning.Text = $"⚠ {updater.Message}";
        }
        updater.Changed += Fill;
        Fill();
    }
}
