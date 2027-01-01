using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Courseware.App;

// Panes you can resize. The divider has a strip of its own between the panes, and a handle that shows itself when you come near.

/// Moves a number smoothly from one value to another, unless Windows has animations switched off.
internal static class PaneMotion
{
    public static DispatcherTimer? Tween(double from, double to, Action<double> set, int milliseconds = 200)
    {
        if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled || Math.Abs(to - from) < 1) { set(to); return null; }
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(15) };
        timer.Tick += (_, _) =>
        {
            var k = Math.Min(1, clock.Elapsed.TotalMilliseconds / milliseconds);
            set(from + (to - from) * (1 - Math.Pow(1 - k, 3)));
            if (k >= 1) timer.Stop();
        };
        timer.Start();
        return timer;
    }
}

/// The part of a divider you hold. `tall` is a line from top to bottom, dragged left and right.
public sealed class Grip : UserControl
{
    public const double Wide = 11;
    private readonly bool tall;
    private readonly Border handle;
    private Windows.Foundation.Point from;
    private bool held, over;

    public event Action? Began;
    public event Action<double>? Moved;
    public event Action? Done;
    public event Action? Reset;

    public Grip(bool tall)
    {
        this.tall = tall;
        var root = new Grid { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        var line = new Border { Background = (Brush)Application.Current.Resources["DividerStrokeColorDefaultBrush"] };
        handle = new Border { CornerRadius = new CornerRadius(2), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        if (tall) { Width = Wide; line.Width = 1; line.HorizontalAlignment = HorizontalAlignment.Center; }
        else { Height = Wide; line.Height = 1; line.VerticalAlignment = VerticalAlignment.Center; }
        root.Children.Add(line);
        root.Children.Add(handle);
        Content = root;
        ProtectedCursor = InputSystemCursor.Create(tall ? InputSystemCursorShape.SizeWestEast : InputSystemCursorShape.SizeNorthSouth);
        Paint();

        PointerEntered += (_, _) => { over = true; Paint(); };
        PointerExited += (_, _) => { over = false; Paint(); };
        PointerPressed += (_, e) =>
        {
            var p = e.GetCurrentPoint(null);
            if (!p.Properties.IsLeftButtonPressed || !CapturePointer(e.Pointer)) return;
            held = true;
            from = p.Position;
            Began?.Invoke();
            Paint();
            e.Handled = true;
        };
        PointerMoved += (_, e) =>
        {
            if (!held) return;
            var p = e.GetCurrentPoint(null).Position;
            Moved?.Invoke(tall ? p.X - from.X : p.Y - from.Y);
        };
        PointerReleased += (_, e) => { ReleasePointerCapture(e.Pointer); End(); };
        PointerCaptureLost += (_, _) => End();
        DoubleTapped += (_, _) => Reset?.Invoke();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, "Resize");
        ToolTipService.SetToolTip(this, "Drag to resize. Double-click to put it back");
    }

    private void End()
    {
        if (!held) return;
        held = false;
        Done?.Invoke();
        Paint();
    }

    private void Paint()
    {
        var near = over || held;
        double thick = near ? 5 : 4, along = near ? 54 : 36;
        handle.Width = tall ? thick : along;
        handle.Height = tall ? along : thick;
        handle.Background = near
            ? (Theme.Current.Glow is { } g ? new SolidColorBrush(Theme.Rgb(g)) : (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"])
            : (Brush)Application.Current.Resources["ControlStrongFillColorDefaultBrush"];
    }
}

/// Two panes side by side with a divider between them. Where you leave it is remembered.
public sealed class Split : UserControl
{
    private readonly Settings settings;
    private readonly string key;
    private readonly double first, leastLeft, leastRight;
    private readonly Grid grid = new();
    private readonly ColumnDefinition one = new(), middle = new() { Width = GridLength.Auto }, two = new();
    private readonly FrameworkElement right;
    private readonly Grip grip = new(true);
    private double share, at, start;
    private bool second = true, dragged;
    private DispatcherTimer? moving;

    public Split(Settings settings, string name, double fraction, double leastLeft, double leastRight, FrameworkElement left, FrameworkElement right)
    {
        this.settings = settings;
        this.right = right;
        key = "split-" + name;
        first = fraction;
        this.leastLeft = leastLeft;
        this.leastRight = leastRight;
        share = Math.Clamp(settings.Number(key, fraction), 0.05, 0.95);
        one.Width = new GridLength(share, GridUnitType.Star);
        two.Width = new GridLength(1 - share, GridUnitType.Star);
        grid.ColumnDefinitions.Add(one);
        grid.ColumnDefinitions.Add(middle);
        grid.ColumnDefinitions.Add(two);
        Grid.SetColumn(grip, 1);
        Grid.SetColumn(right, 2);
        grid.Children.Add(left);
        grid.Children.Add(grip);
        grid.Children.Add(right);
        Content = grid;

        grid.SizeChanged += (_, _) => Lay();
        grip.Began += () => { moving?.Stop(); start = at; dragged = false; };
        grip.Moved += d => { dragged = true; Put(Held(start + d)); };
        grip.Done += () =>
        {
            if (!dragged || Room <= 0) return;
            share = Math.Clamp(at / Room, 0.05, 0.95);
            settings.Set(key, share);
        };
        grip.Reset += () =>
        {
            share = first;
            settings.Set(key, share);
            moving?.Stop();
            moving = PaneMotion.Tween(at, Held(first * Room), Put);
        };
    }

    private double Room => grid.ActualWidth - Grip.Wide;
    private double Held(double x) => Math.Max(0, Math.Min(Math.Max(x, leastLeft), Math.Max(Math.Min(Room - leastRight, Room), Math.Min(leastLeft, Room))));
    private void Put(double x)
    {
        if (!second) return;
        at = Math.Max(0, Math.Min(Math.Round(x), Room));
        // shares rather than fixed widths, so that a pane can never push the window's edge
        one.Width = new GridLength(at, GridUnitType.Star);
        two.Width = new GridLength(Math.Max(0, Room - at), GridUnitType.Star);
    }
    private void Lay() { if (Room > 0) Put(Held(share * Room)); }

    /// Hides the right pane, for full screen, and brings it back.
    public void ShowSecond(bool on)
    {
        second = on;
        right.Visibility = grip.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (on) Lay();
        else
        {
            one.Width = new GridLength(1, GridUnitType.Star);
            two.Width = new GridLength(0);
        }
    }
}
