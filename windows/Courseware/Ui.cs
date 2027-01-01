using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Courseware.App;

/// The few building blocks every page is made from.
public static class Ui
{
    private static Style Style(string name) => (Style)Application.Current.Resources[name];
    private static Brush Brush(string name) => (Brush)Application.Current.Resources[name];
    private static Brush? Glow => Theme.Current.Glow is { } g ? new SolidColorBrush(Theme.Rgb(g)) : null;

    public static TextBlock Title(string s) { var t = new TextBlock { Text = s, Style = Style("TitleTextBlockStyle"), TextWrapping = TextWrapping.Wrap }; if (Glow is { } g) t.Foreground = g; return t; }
    public static TextBlock Heading(string s) { var t = new TextBlock { Text = s, Style = Style("SubtitleTextBlockStyle"), TextWrapping = TextWrapping.Wrap }; if (Glow is { } g) t.Foreground = g; return t; }
    public static TextBlock Body(string s) => new() { Text = s, TextWrapping = TextWrapping.Wrap };
    public static TextBlock Strong(string s) => new() { Text = s, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
    public static TextBlock Quiet(string s) => new() { Text = s, Opacity = 0.68, TextWrapping = TextWrapping.Wrap };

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
        new() { Content = new Border { Child = content, Padding = new Thickness(32, 20, 32, 32), MaxWidth = 1180 } };

    /// A page's title with its own controls at the far end of the same row.
    public static Grid Head(string title, string about, params UIElement[] controls)
    {
        var g = new Grid { ColumnSpacing = 16 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var words = new StackPanel();
        words.Children.Add(Title(title));
        if (about.Length > 0) words.Children.Add(Quiet(about));
        g.Children.Add(words);
        var row = Row(8, controls);
        row.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(row, 1);
        g.Children.Add(row);
        return g;
    }

    /// A quiet box behind grouped things.
    public static Border Panel(UIElement child, double padding = 16)
    {
        var b = new Border { Child = child, Padding = new Thickness(padding), CornerRadius = new CornerRadius(10), Background = Brush("CardBackgroundFillColorDefaultBrush") };
        if (Theme.Current.Glow is { } g) { b.BorderBrush = new SolidColorBrush(Theme.Rgb(g, 140)); b.BorderThickness = new Thickness(1); }
        return b;
    }

    /// A card that is also a button.
    public static Button Card(UIElement content, Action click, double padding = 14)
    {
        var b = new Button
        {
            Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Top, Padding = new Thickness(padding), CornerRadius = new CornerRadius(10),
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
    public static Button Icon(Symbol symbol, string tip, Action click)
    {
        var b = new Button { Content = new SymbolIcon(symbol), Padding = new Thickness(8, 6, 8, 6) };
        ToolTipService.SetToolTip(b, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tip);
        b.Click += (_, _) => click();
        return b;
    }
    public static ComboBox Pick(IEnumerable<string> items, int chosen, Action<int> changed)
    {
        var c = new ComboBox { ItemsSource = items.ToList(), SelectedIndex = chosen };
        c.SelectionChanged += (_, _) => changed(c.SelectedIndex);
        return c;
    }

    /// Tiles in as many equal columns as fit, rearranged as the window changes.
    public static Grid Tiles(IReadOnlyList<FrameworkElement> items, double narrowest = 240, double gap = 16)
    {
        var grid = new Grid { ColumnSpacing = gap, RowSpacing = gap, ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }, new RepositionThemeTransition()] };
        var now = 0;
        void Lay(double width)
        {
            var columns = Math.Max(1, (int)((width + gap) / (narrowest + gap)));
            if (columns == now) return;
            now = columns;
            grid.ColumnDefinitions.Clear();
            grid.RowDefinitions.Clear();
            for (var c = 0; c < columns; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            for (var i = 0; i < items.Count; i++)
            {
                if (i % columns == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                Grid.SetColumn(items[i], i % columns);
                Grid.SetRow(items[i], i / columns);
            }
        }
        Lay(1000);
        foreach (var i in items) grid.Children.Add(i);
        grid.SizeChanged += (_, e) => Lay(e.NewSize.Width);
        return grid;
    }

    /// A picture that fades in when it arrives, in space kept for it, so nothing jumps.
    public static Border Picture(string? source, double height)
    {
        var box = new Border { Height = height, CornerRadius = new CornerRadius(8), Background = Brush("CardBackgroundFillColorDefaultBrush") };
        if (source is null) return box;
        var uri = source.StartsWith("https://", StringComparison.Ordinal) ? new Uri(source) : File.Exists(Places.File(source)) ? new Uri(Places.File(source)) : null;
        if (uri is null) return box;
        var image = new Image { Stretch = Stretch.UniformToFill, Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(300) } };
        var bitmap = new BitmapImage { DecodePixelWidth = 640, UriSource = uri };
        image.ImageOpened += (_, _) => image.Opacity = 1;
        image.Source = bitmap;
        box.Child = image;
        return box;
    }

    public static async Task<bool> Ask(MainWindow main, string title, string message, string yes)
    {
        var d = new ContentDialog { XamlRoot = main.Root.XamlRoot, RequestedTheme = main.Root.RequestedTheme, Title = title, Content = Body(message), PrimaryButtonText = yes, CloseButtonText = "Cancel" };
        return await d.ShowAsync() == ContentDialogResult.Primary;
    }
    public static async Task<bool> Form(MainWindow main, string title, UIElement content, string yes)
    {
        var d = new ContentDialog { XamlRoot = main.Root.XamlRoot, RequestedTheme = main.Root.RequestedTheme, Title = title, Content = content, PrimaryButtonText = yes, CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        return await d.ShowAsync() == ContentDialogResult.Primary;
    }
}
