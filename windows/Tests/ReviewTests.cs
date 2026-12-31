using System.Globalization;
using System.Text.Json;
using DesktopPager;
using Xunit;

/// <summary>Mac版の ReviewTests.swift と同じ組み合わせ。</summary>
public class ReviewTests
{
    private static DateTime Day(string text) => DateTime.Parse(text, CultureInfo.InvariantCulture);

    /// <summary>送る項目を増やしたら、画面の説明と受け取る側も直す。</summary>
    [Fact] public void Payload()
    {
        using var sent = JsonDocument.Parse(new Review(4, "不具合", "  = 遅い 😀\r\n2行目\n", 1).ToJson());
        var root = sent.RootElement;
        Assert.Equal("app,stars,kind,message,months,os", string.Join(",", root.EnumerateObject().Select(p => p.Name)));
        Assert.Equal("DesktopPager", root.GetProperty("app").GetString());
        Assert.Equal(4, root.GetProperty("stars").GetInt32());
        Assert.Equal("不具合", root.GetProperty("kind").GetString());
        Assert.Equal("= 遅い 😀\n2行目", root.GetProperty("message").GetString());
        Assert.Equal(1, root.GetProperty("months").GetInt32());
        Assert.Equal("Windows", root.GetProperty("os").GetString());
    }

    [Fact] public void Limits()
    {
        var hundred = string.Concat(Enumerable.Repeat("😀", 100));
        Assert.False(Review.IsTooLong(hundred));
        Assert.True(Review.IsTooLong(hundred + "あ"));
        Assert.False(Review.IsTooLong(null));
        Assert.True(Review.Accepted("{\"ok\":true}"));
        foreach (var reply in new[] { "{\"ok\":false}", "<html>", "[]" }) Assert.False(Review.Accepted(reply));
    }

    [Theory]
    [InlineData("2026-12-31", "2027-01-30", 0), InlineData("2026-12-31", "2027-01-31", 1), InlineData("2027-01-31", "2027-02-27", 0)]
    [InlineData("2025-12-31", "2026-12-31", 12), InlineData("2027-01-31", "2026-12-31", 0)]
    public void Months(string from, string to, int months) => Assert.Equal(months, Review.MonthsBetween(Day(from), Day(to)));

    [Theory, InlineData("2027-01-13", false), InlineData("2027-01-14", true), InlineData("2026-12-01", false)]
    public void NoticeAfterTwoWeeks(string today, bool due) => Assert.Equal(due, Review.IsNoticeDue(Day("2026-12-31"), Day(today)));
}
