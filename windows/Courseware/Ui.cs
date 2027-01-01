using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Text;

namespace Courseware.App;

/// The few building blocks every page is made from.
public static class Ui
{
    private static Style Style(string name) => (Style)Application.Current.Resources[name];
    private static Brush Brush(string name) => (Brush)Application.Current.Resources[name];

    public static TextBlock Title(string s) => new() { Text = s, Style = Style("TitleTextBlockStyle"), TextWrapping = TextWrapping.Wrap };
    public static TextBlock Heading(string s) => new() { Text = s, Style = Style("SubtitleTextBlockStyle"), TextWrapping = TextWrapping.Wrap };
    public static TextBlock Body(string s) => new() { Text = s, TextWrapping = TextWrapping.Wrap };
    public static TextBlock Strong(string s) => new() { Text = s, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
    public static TextBlock Quiet(string s) => new() { Text = s, Foreground = Brush("TextFillColorSecondaryBrush"), TextWrapping = TextWrapping.Wrap };

    /// A column whose children ease in, one after another.
    public static StackPanel Column(double gap = 8, params UIElement[] items)
    {
        var p = new StackPanel { Spacing = gap, ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }] };
        foreach (var i in items) p.Children.Add(i);
        return p;
    }
    public static StackPanel Row(double gap = 8, params UIElement[] items)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal, Spacing = gap };
        foreach (var i in items) p.Children.Add(i);
        return p;
    }
    public static ScrollViewer Page(UIElement content) =>
        new() { Content = new Border { Child = content, Padding = new Thickness(32, 20, 32, 32), MaxWidth = 1100 } };

    /// A card that is also a button.
    public static Button Card(UIElement content, Action click)
    {
        var b = new Button
        {
            Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(16, 12, 16, 12),
        };
        b.Click += (_, _) => click();
        return b;
    }
    public static Button Button(string label, Action click, bool main = false)
    {
        var b = new Button { Content = label };
        if (main) b.Style = Style("AccentButtonStyle");
        b.Click += (_, _) => click();
        return b;
    }
}
