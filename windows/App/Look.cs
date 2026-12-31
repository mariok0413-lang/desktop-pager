using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Markup.Xaml.MarkupExtensions;
using Avalonia.Media;
using Avalonia.Media.Transformation;
using Path = Avalonia.Controls.Shapes.Path;

namespace DesktopPager;

/// <summary>見た目の部品。色と動きは Mac版と同じ。</summary>
internal static class Look
{
    public static readonly Color[] Colors = new uint[] { 0xFF5B8FD6, 0xFF8A78C9, 0xFF4F9D86, 0xFFD08A45, 0xFFC76A84, 0xFF7B8794 }.Select(Color.FromUInt32).ToArray();
    public static readonly string[] ColorNames = ["青", "紫", "緑", "オレンジ", "ピンク", "グレー"];
    public static IBrush Brush(int n) => new SolidColorBrush(Colors[n]);
    public static readonly Easing Glide = new SplineEasing(0.22, 0.9, 0.25, 1);

    public const string Left = "M10,3.5 L5.5,8 L10,12.5", Right = "M6,3.5 L10.5,8 L6,12.5", Plus = "M8,3 V13 M3,8 H13", Close = "M4,4 L12,12 M12,4 L4,12",
        Pencil = "M3,13 L3.6,10.4 L10.8,3.2 A1,1 0 0 1 12.2,3.2 L12.8,3.8 A1,1 0 0 1 12.8,5.2 L5.6,12.4 Z", Grip = "M3,5 H13 M3,8 H13 M3,11 H13";

    public static T Set<T>(this T c, AvaloniaProperty p, string resource) where T : Control { c[!p] = new DynamicResourceExtension(resource); return c; }

    public static Path Mark(string data, double width = 1.6, string? color = "TextBrush")
    {
        var p = new Path { Data = Geometry.Parse(data), Width = 16, Height = 16, Stretch = Stretch.None, StrokeThickness = width, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round };
        return color is null ? p : p.Set(Shape.StrokeProperty, color);
    }

    public static Button Plain(object content, string? title, Action run)
    {
        var b = new Button
        {
            Content = content, Classes = { "plain" }, Focusable = false,
            HorizontalContentAlignment = Avalonia.Layout.HorizontalAlignment.Center, VerticalContentAlignment = Avalonia.Layout.VerticalAlignment.Center,
        };
        if (title is not null) AutomationProperties.SetName(b, title);
        b.Click += (_, _) => run();
        return b;
    }

    public static Button Small(string mark, string title, Action run)
    {
        var b = Plain(Mark(mark), title, run);
        (b.Width, b.Height) = (30, 30);
        ToolTip.SetTip(b, title);
        return b;
    }

    public static TextBlock Text(string text = "", double size = 14, bool bold = false, string color = "TextBrush") =>
        new TextBlock { Text = text, FontSize = size, FontWeight = bold ? FontWeight.SemiBold : FontWeight.Normal, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center }
            .Set(TextBlock.ForegroundProperty, color);

    public static Border Dot(double size = 10) => new() { Width = size, Height = size, CornerRadius = new(3), VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center };

    public static ITransform Shift(double x, double y)
    {
        var b = TransformOperations.CreateBuilder(1);
        b.AppendTranslate(x, y);
        return b.Build();
    }

    public static ITransform Zoom(double by)
    {
        var b = TransformOperations.CreateBuilder(1);
        b.AppendScale(by, by);
        return b.Build();
    }

    public static ITransition Moves(int ms, Easing? ease = null) => new TransformOperationsTransition { Property = Visual.RenderTransformProperty, Duration = TimeSpan.FromMilliseconds(ms), Easing = ease ?? Glide };
    public static ITransition Number(AvaloniaProperty<double> p, int ms) => new DoubleTransition { Property = p, Duration = TimeSpan.FromMilliseconds(ms), Easing = Glide };

    /// <summary>枠もタスクバーのボタンもない、透明の窓。</summary>
    public static Window Glass(Control content, bool topmost) => new()
    {
        SystemDecorations = SystemDecorations.None, TransparencyLevelHint = [WindowTransparencyLevel.Transparent], Background = Brushes.Transparent,
        ShowInTaskbar = false, CanResize = false, Topmost = topmost, ShowActivated = false, WindowStartupLocation = WindowStartupLocation.Manual, Content = content, Title = "DesktopPager",
    };

    public static nint Handle(this Window w) => w.TryGetPlatformHandle()?.Handle ?? 0;
}
