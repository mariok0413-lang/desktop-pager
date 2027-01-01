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
    /// <summary>ハイコントラストでは、同じ系統のまま明るくする。</summary>
    private static readonly Color[] Bright = new uint[] { 0xFF86B4E0, 0xFFABA8DD, 0xFF79C4BA, 0xFFDCAB76, 0xFFDE93A3, 0xFFA3A9B0 }.Select(Color.FromUInt32).ToArray();
    public static bool IsContrast { get; set; }
    public static Color Tone(int n) => (IsContrast ? Bright : Colors)[n];
    public static IBrush Brush(int n) => new SolidColorBrush(Tone(n));
    public static readonly Easing Glide = new SplineEasing(0.22, 0.9, 0.25, 1);

    public const string Left = "M10,3.5 L5.5,8 L10,12.5", Right = "M6,3.5 L10.5,8 L6,12.5", Plus = "M8,3 V13 M3,8 H13", Close = "M4,4 L12,12 M12,4 L4,12",
        Star = "M8.00,2.10 L9.70,6.15 L14.09,6.52 L10.76,9.40 L11.76,13.68 L8.00,11.40 L4.24,13.68 L5.24,9.40 L1.91,6.52 L6.30,6.15 Z",
        Gear = "M6.91,3.53 L6.98,1.68 L9.02,1.68 L9.09,3.53 L10.39,4.07 L11.75,2.81 L13.19,4.25 L11.93,5.61 L12.47,6.91 L14.32,6.98 L14.32,9.02 L12.47,9.09 L11.93,10.39 L13.19,11.75 L11.75,13.19 L10.39,11.93 L9.09,12.47 L9.02,14.32 L6.98,14.32 L6.91,12.47 L5.61,11.93 L4.25,13.19 L2.81,11.75 L4.07,10.39 L3.53,9.09 L1.68,9.02 L1.68,6.98 L3.53,6.91 L4.07,5.61 L2.81,4.25 L4.25,2.81 L5.61,4.07 Z M10.1,8 A2.1,2.1 0 1 1 5.9,8 A2.1,2.1 0 1 1 10.1,8 Z",
        Pencil = "M3,13 L3.6,10.4 L10.8,3.2 A1,1 0 0 1 12.2,3.2 L12.8,3.8 A1,1 0 0 1 12.8,5.2 L5.6,12.4 Z", Grip = "M3,5 H13 M3,8 H13 M3,11 H13",
        House = "M2.5,7.5 L8,3 L13.5,7.5 M4,6.6 V13 H12 V6.6 M6.8,13 V9.5 H9.2 V13";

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

    public static Button Small(string mark, string title, Action run, string color = "TextBrush")
    {
        var b = Plain(Mark(mark, color: color), title, run);
        (b.Width, b.Height) = (30, 30);
        ToolTip.SetTip(b, title);
        return b;
    }

    public static TextBlock Text(string text = "", double size = 14, bool bold = false, string color = "TextBrush") =>
        new TextBlock { Text = text, FontSize = size, FontWeight = bold ? FontWeight.SemiBold : FontWeight.Normal, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center }
            .Set(TextBlock.ForegroundProperty, color);

    /// <summary>折り返して全部見せる文。</summary>
    public static TextBlock Note(string text = "", double size = 12, string color = "SecondaryBrush")
    {
        var t = Text(text, size, color: color);
        (t.TextWrapping, t.TextTrimming) = (TextWrapping.Wrap, TextTrimming.None);
        return t;
    }

    public static Button Push(string title, Action run, bool main = false)
    {
        var b = new Button { Content = title, Padding = new(11, 5) };
        if (main) b.Classes.Add("accent");
        b.Click += (_, _) => run();
        return b;
    }

    /// <summary>右にスイッチのある行。文を押しても切り替わる。</summary>
    public static (ToggleSwitch, Control) Switch(string title, Action<bool> set)
    {
        var s = new ToggleSwitch { Focusable = false };
        AutomationProperties.SetName(s, title);
        s.IsCheckedChanged += (_, _) => set(s.IsChecked == true);
        var row = new DockPanel { LastChildFill = true };
        DockPanel.SetDock(s, Dock.Right);
        var text = Text(title);
        text.Background = Brushes.Transparent;
        text.PointerPressed += (_, _) => { if (s.IsEnabled) s.IsChecked = s.IsChecked != true; };
        row.Children.AddRange([s, text]);
        return (s, row);
    }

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

    /// <summary>Windows の「アニメーション効果」がオフなら、動きを付けずにすぐ切り替える。</summary>
    private static TimeSpan Time(int ms) => TimeSpan.FromMilliseconds(Native.Animates ? ms : 1);
    public static ITransition Moves(int ms, Easing? ease = null) => new TransformOperationsTransition { Property = Visual.RenderTransformProperty, Duration = Time(ms), Easing = ease ?? Glide };
    public static ITransition Number(AvaloniaProperty<double> p, int ms) => new DoubleTransition { Property = p, Duration = Time(ms), Easing = Glide };

    /// <summary>枠もタスクバーのボタンもない、透明の窓。</summary>
    public static Window Glass(Control content, bool topmost) => new()
    {
        SystemDecorations = SystemDecorations.None, TransparencyLevelHint = [WindowTransparencyLevel.Transparent], Background = Brushes.Transparent,
        ShowInTaskbar = false, CanResize = false, Topmost = topmost, ShowActivated = false, WindowStartupLocation = WindowStartupLocation.Manual, Content = content, Title = "DesktopPager",
    };

    /// <summary>Opened は表示するたびに来るので、最初の1回だけ行う。</summary>
    public static void Once(this Window w, Action run)
    {
        void First(object? s, EventArgs e) { w.Opened -= First; run(); }
        w.Opened += First;
    }

    public static nint Handle(this Window w) => w.TryGetPlatformHandle()?.Handle ?? 0;
}
