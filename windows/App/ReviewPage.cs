using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Path = Avalonia.Controls.Shapes.Path;

namespace DesktopPager;

/// <summary>レビューの下書きと、使い始めて2週間後に一度だけ出す案内（Mac版の ReviewView.swift と同じ）。</summary>
internal sealed class ReviewDesk(PagerModel model)
{
    public enum Phase { Idle, Sending, Unrated, Failed, Sent, Dismissed }

    public event Action? Changed;
    public int Stars { get; private set; }
    public string Kind { get; private set; } = "";
    public string Message { get; private set; } = "";
    public Phase Now { get; private set; }
    public bool ShowsNotice { get; private set; }
    public bool IsTooLong => Review.IsTooLong(Message);

    /// <summary>起動した時と、パネルを開いた時に見る。使い始めた日は、最初に一度だけ決めて覚える。</summary>
    public void Refresh()
    {
        var saved = model.Settings;
        if (saved.FirstUse is null) { saved.FirstUse = DateTime.Today; model.SaveSettings(); }
        if (ShowsNotice || !Review.IsAvailable || saved.AnsweredReviewNotice || !Review.IsNoticeDue(saved.FirstUse.Value, DateTime.Now)) return;
        ShowsNotice = true;
        Changed?.Invoke();
    }

    public void Rate(int stars) { Stars = stars; if (Now == Phase.Unrated) Now = Phase.Idle; Changed?.Invoke(); }
    public void Choose(string kind) { Kind = Kind == kind ? "" : kind; Changed?.Invoke(); }
    public void Write(string text) { if (Message == text) return; Message = text; Changed?.Invoke(); }
    public void DismissNotice() { FinishNotice(); Set(Phase.Dismissed); }

    /// <summary>お礼や「今回限り」の文は、画面を変えるか閉じるまで出す。</summary>
    public void ClearMessage() { if (Now is not (Phase.Sending or Phase.Idle)) Set(Phase.Idle); }

    private void Set(Phase phase) { Now = phase; Changed?.Invoke(); }

    private void FinishNotice()
    {
        if (!ShowsNotice) return;
        ShowsNotice = false;
        model.Settings.AnsweredReviewNotice = true;
        model.SaveSettings();
    }

    /// <summary>送れたら true。</summary>
    public async Task<bool> Send()
    {
        if (Now == Phase.Sending || IsTooLong) return false;
        if (Stars == 0) { Set(Phase.Unrated); return false; }
        Set(Phase.Sending);
        var months = model.Settings.FirstUse is { } first ? Review.MonthsBetween(first, DateTime.Now) : 0;
        var ok = await new Review(Stars, Kind, Message, months).SendAsync();
        if (ok) { (Stars, Kind, Message) = (0, "", ""); FinishNotice(); }
        Set(ok ? Phase.Sent : Phase.Failed);
        return ok;
    }
}

/// <summary>使い始めて2週間の案内と、その答え。</summary>
internal sealed class ReviewNotice : Notice
{
    public ReviewNotice(ReviewDesk desk, Action open) : this(desk, Look.Note("インストールから半月が経過しました", 13, "TextBrush"), Look.Note(size: 13, color: "TextBrush"),
        Buttons(Look.Push("閉じる", desk.DismissNotice), Look.Push("レビュー", open, main: true))) { }

    private ReviewNotice(ReviewDesk desk, TextBlock title, TextBlock text, StackPanel buttons) : base(title, text, buttons)
    {
        title.FontWeight = FontWeight.SemiBold;
        void Fill()
        {
            title.IsVisible = buttons.IsVisible = desk.ShowsNotice;
            var message = desk.ShowsNotice ? "半月使った感想をお聞かせください。" : desk.Now switch
            {
                ReviewDesk.Phase.Sent => "ご協力ありがとうございました。レビューを送信しました。",
                ReviewDesk.Phase.Dismissed => "本案内は今回限りとなりますが、上部の「レビュー」からいつでも送信可能です。",
                _ => null,
            };
            IsVisible = message is not null;
            text.Text = message;
        }
        desk.Changed += Fill;
        Fill();
    }
}

/// <summary>パネルの中で開くレビュー。文言と並びは Mac版と同じ。</summary>
internal sealed class ReviewPage : SubpageView
{
    /// <param name="close">「戻る」を押した時</param>
    /// <param name="sent">送れた時</param>
    public ReviewPage(ReviewDesk desk, Action close, Action sent)
    {
        var stars = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        AutomationProperties.SetName(stars, "評価");
        for (var i = 1; i <= 5; i++)
        {
            var n = i;
            var mark = new Path { Data = Geometry.Parse(Look.Star), Width = 26, Height = 26, Stretch = Stretch.Uniform, StrokeThickness = 1.6, StrokeJoin = PenLineJoin.Round };
            var star = Look.Plain(mark, $"星{n}つ", () => desk.Rate(n));
            (star.Width, star.Height, star.Focusable) = (40, 38, true);
            stars.Children.Add(star);
        }
        var kinds = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        foreach (var kind in Review.Kinds)
        {
            var back = new Border().Set(Border.CornerRadiusProperty, "PillRadius");
            var edge = new Border { BorderThickness = new(1) }.Set(Border.CornerRadiusProperty, "PillRadius");
            var chip = Look.Plain(new Panel { Children = { back, edge, new Border { Padding = new(14, 5), Child = Look.Text(kind) } } }, kind, () => desk.Choose(kind));
            chip.Classes.Add("quiet");
            chip.Focusable = true;
            kinds.Children.Add(chip);
        }
        var text = new TextBox { Height = 120, AcceptsReturn = true, NewLine = "\n", TextWrapping = TextWrapping.Wrap, CornerRadius = new(8), VerticalContentAlignment = VerticalAlignment.Top, Watermark = "今後追加してほしい機能や、改善してほしい点、感想など" };
        AutomationProperties.SetName(text, "コメント（任意）");
        text.TextChanged += (_, _) => desk.Write(text.Text ?? "");
        var count = Look.Text(size: 12);
        count.HorizontalAlignment = HorizontalAlignment.Right;
        var note = Look.Note("評価とコメント、アプリの名前、OSの種類、使用期間だけが送信されます。ファイルの名前やページの名前は送信されません。個人情報は書かないでください。コメントは、紹介ページに掲載することがあります。", 13);
        var send = Look.Push("送信", async () => { if (await desk.Send()) sent(); }, main: true);
        var cancel = Look.Push("戻る", close);
        var busy = new ProgressBar { IsIndeterminate = true, MinWidth = 0, Width = 48, VerticalAlignment = VerticalAlignment.Center };
        var warning = Look.Note(size: 13, color: "WarningBrush");
        Build("レビュー", close, new StackPanel
        {
            Margin = new(20), Spacing = 22,
            Children =
            {
                Field("評価", "必須", stars), Field("コメントの種類（任意）", null, kinds), Field("コメント（任意）", null, text, count, note),
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { send, cancel, busy } }, warning,
            },
        });

        void Fill()
        {
            for (var i = 0; i < 5; i++)
            {
                var mark = (Path)((Button)stars.Children[i]).Content!;
                var on = i < desk.Stars;
                mark.Set(Shape.StrokeProperty, on ? "StarBrush" : "SecondaryBrush");
                if (on) mark.Set(Shape.FillProperty, "StarBrush"); else mark.Fill = Brushes.Transparent;
            }
            foreach (var chip in kinds.Children.Cast<Button>())
            {
                var back = (Border)((Panel)chip.Content!).Children[0];
                var on = AutomationProperties.GetName(chip) == desk.Kind;
                back.Opacity = on ? 0.28 : 1;
                back.Set(Border.BackgroundProperty, on ? "SystemControlHighlightAccentBrush" : "GroupBrush");
                ((Border)((Panel)chip.Content!).Children[1]).Set(Border.BorderBrushProperty, on ? "PickBrush" : "NoticeEdgeBrush");
            }
            if (Review.Normalize(text.Text) != Review.Normalize(desk.Message)) text.Text = desk.Message;
            count.Text = $"{Review.Normalize(desk.Message).Length}／{Review.MaxLength}文字";
            count.Set(TextBlock.ForegroundProperty, desk.IsTooLong ? "WarningBrush" : "SecondaryBrush");
            var sends = desk.Now == ReviewDesk.Phase.Sending;
            send.IsEnabled = !sends && !desk.IsTooLong;
            cancel.IsEnabled = text.IsEnabled = !sends;
            busy.IsVisible = sends;
            warning.Text = desk.IsTooLong ? $"⚠ コメントは{Review.MaxLength}文字以内で入力してください。" : desk.Now switch
            {
                ReviewDesk.Phase.Unrated => "⚠ 評価を選択してください。",
                ReviewDesk.Phase.Failed => "⚠ 送信できませんでした。あとでやり直してください",
                _ => "",
            };
            warning.IsVisible = warning.Text.Length > 0;
        }
        desk.Changed += Fill;
        Fill();
    }

    private static Control Field(string title, string? must, params Control[] content)
    {
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { Look.Text(title, bold: true) } };
        if (must is not null) head.Children.Add(Look.Text(must, 12, color: "WarningBrush"));
        var field = new StackPanel { Spacing = 8, Children = { head } };
        field.Children.AddRange(content);
        return field;
    }
}
