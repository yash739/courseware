using System.Diagnostics;
using System.Globalization;
using System.Text;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Storage;
using Windows.System;
using Ellipse = Microsoft.UI.Xaml.Shapes.Ellipse;
using XPath = Microsoft.UI.Xaml.Shapes.Path;

namespace Courseware.App;

// Writing with a pen or the mouse, on the pad and on PDFs: the Mac app's Notes/PadView.swift and Markup.swift.
// Touch scrolls and zooms; the pen and the mouse write.

internal enum PenTool { Pen, Marker, Eraser }

/// What's in your hand. Shared by every pad, and remembered.
internal static class PenState
{
    private static Settings? kept;
    private static Settings Saved => kept ??= new Settings(System.IO.Path.Combine(Places.Data, "pen.json"));
    private static PenTool tool = PenTool.Pen;

    public static event Action? Changed;
    public static bool Seen { get; set; }   // a pen that reports its pressure
    public static PenTool Tool { get => tool; set { tool = value; Changed?.Invoke(); } }
    public static int Color { get => Math.Clamp((int)Saved.Number("color", 0), 0, 3); set => Keep("color", value); }
    public static int Size { get => Math.Clamp((int)Saved.Number("size", 1), 0, 2); set => Keep("size", value); }
    public static string Paper
    {
        get => Saved.Text("paper", "Ruled");
        set { try { Saved.Set("paper", value); } catch (IOException e) { Places.Log(e.Message); } }
    }
    private static void Keep(string key, int value)
    {
        try { Saved.Set(key, value); }
        catch (IOException e) { Places.Log(e.Message); }
        Changed?.Invoke();
    }

    private static bool Held(VirtualKey k) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);

    /// P, H, E, [ and ], and undo and redo.
    public static void Key(KeyRoutedEventArgs e, InkDoc doc)
    {
        var control = Held(VirtualKey.Control);
        if (control && e.Key == VirtualKey.Z && !Held(VirtualKey.Shift)) doc.Undo();
        else if (control && (e.Key == VirtualKey.Y || e.Key == VirtualKey.Z)) doc.Redo();
        else if (control || Held(VirtualKey.Menu)) return;
        else if (e.Key is VirtualKey.P or VirtualKey.B) Tool = PenTool.Pen;
        else if (e.Key == VirtualKey.H) Tool = PenTool.Marker;
        else if (e.Key == VirtualKey.E) Tool = PenTool.Eraser;
        else if ((int)e.Key == 219) Size = Math.Max(0, Size - 1);
        else if ((int)e.Key == 221) Size = Math.Min(2, Size + 1);
        else return;
        e.Handled = true;
    }
}

/// One page you can write on, in page points.
internal sealed class InkPage : UserControl
{
    private readonly InkDoc doc;
    private readonly bool pad;
    private readonly Canvas surface = new(), lines = new(), markers = new(), pens = new(), wet = new();
    private readonly Ellipse hover = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    private readonly Dictionary<InkStroke, XPath> shapes = [];
    private readonly List<InkPoint> live = [];
    private XPath? chunk;
    private int chunkFrom, color;
    private bool drawing, erasing, marker;
    private uint pointer;
    private List<InkStroke> before = [];
    private List<InkStroke>? rubbed;
    private Point last;

    public int Index { get; }

    public InkPage(InkDoc doc, int index, double width, double height, bool pad)
    {
        this.doc = doc;
        this.pad = pad;
        Index = index;
        Width = surface.Width = width;
        Height = surface.Height = height;
        HorizontalAlignment = HorizontalAlignment.Left;
        VerticalAlignment = VerticalAlignment.Top;
        IsTabStop = true;
        UseSystemFocusVisuals = false;
        surface.Background = new SolidColorBrush(pad ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Transparent);
        surface.Clip = new RectangleGeometry { Rect = new Rect(0, 0, width, height) };
        foreach (var layer in new UIElement[] { lines, markers, pens, wet, hover }) surface.Children.Add(layer);
        Content = surface;
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Cross);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, $"Handwriting, page {index + 1}");

        surface.PointerPressed += Press;
        surface.PointerMoved += Move;
        surface.PointerReleased += (_, e) => { if (e.Pointer.PointerId == pointer) { End(); surface.ReleasePointerCapture(e.Pointer); } };
        surface.PointerCaptureLost += (_, e) => { if (e.Pointer.PointerId == pointer) End(); };
        surface.PointerCanceled += (_, e) => { if (e.Pointer.PointerId == pointer) End(); };
        surface.PointerExited += (_, _) => hover.Visibility = Visibility.Collapsed;
        KeyDown += (_, e) => PenState.Key(e, doc);
    }

    private static SolidColorBrush Tint(uint rgb, double alpha = 1) => new(Theme.Rgb(rgb, (byte)Math.Round(alpha * 255)));
    private static Geometry Shape(string data) => (Geometry)XamlBindingHelper.ConvertValue(typeof(Geometry), data);

    private XPath Drawn(InkStroke s)
    {
        var path = new XPath { Data = Shape(s.PathData()), IsHitTestVisible = false };
        if (s.Marker)
        {
            path.Stroke = Tint(InkStroke.Markers[s.Color], pad ? 0.55 : 0.42);
            path.StrokeThickness = s.Points[0].W;
            path.StrokeStartLineCap = path.StrokeEndLineCap = PenLineCap.Round;
            path.StrokeLineJoin = PenLineJoin.Round;
        }
        else path.Fill = Tint(InkStroke.Inks[s.Color]);
        return path;
    }

    /// The lines of the pad's paper.
    public void Paper(string paper)
    {
        lines.Children.Clear();
        if (!pad || paper == "Blank") return;
        static string N(double d) => d.ToString("0.##", CultureInfo.InvariantCulture);
        var o = new StringBuilder("F1 ");
        var dots = paper == "Dots";
        double gap = paper == "Ruled" ? 26 : 17, top = paper == "Ruled" ? 64 : gap, w = InkDoc.Width, h = InkDoc.Height;
        for (var y = top; y < h - 8; y += gap)
        {
            if (dots)
                for (var x = gap; x < w - 4; x += gap)
                    o.Append($"M {N(x + 0.7)},{N(y)} A 0.7,0.7 0 0 1 {N(x - 0.7)},{N(y)} A 0.7,0.7 0 0 1 {N(x + 0.7)},{N(y)} Z ");
            else o.Append($"M 0,{N(y)} L {N(w)},{N(y)} {N(w)},{N(y + 0.6)} 0,{N(y + 0.6)} Z ");
        }
        if (paper == "Grid")
            for (var x = gap; x < w - 4; x += gap) o.Append($"M {N(x)},0 L {N(x + 0.6)},0 {N(x + 0.6)},{N(h)} {N(x)},{N(h)} Z ");
        lines.Children.Add(new XPath
        {
            Data = Shape(o.ToString()), IsHitTestVisible = false,
            Fill = new SolidColorBrush(Windows.UI.Color.FromArgb((byte)(dots ? 140 : 77), 115, 148, 204)),
        });
    }

    public void Render()
    {
        markers.Children.Clear();
        pens.Children.Clear();
        if (Index >= doc.Pages.Count) return;
        foreach (var s in doc.Pages[Index])
        {
            if (s.Empty) continue;
            if (!shapes.TryGetValue(s, out var path)) shapes[s] = path = Drawn(s);
            (s.Marker ? markers : pens).Children.Add(path);
        }
    }

    private void Ring(PointerPoint p, bool eraser)
    {
        var tool = eraser ? PenTool.Eraser : PenState.Tool;
        var d = tool == PenTool.Eraser ? 14 : Math.Max(4, tool == PenTool.Marker ? InkStroke.MarkerWidth : InkStroke.Sizes[PenState.Size]);
        hover.Width = hover.Height = d;
        hover.StrokeThickness = 0.8;
        hover.Fill = tool == PenTool.Eraser ? Tint(0xFFFFFF, 0.6) : Tint((tool == PenTool.Marker ? InkStroke.Markers : InkStroke.Inks)[PenState.Color], 0.7);
        hover.Stroke = tool == PenTool.Eraser ? Tint(0x555555) : Tint(0xFFFFFF, 0.8);
        Canvas.SetLeft(hover, p.Position.X - d / 2);
        Canvas.SetTop(hover, p.Position.Y - d / 2);
        hover.Visibility = Visibility.Visible;
    }

    private void Press(object sender, PointerRoutedEventArgs e)
    {
        var device = e.Pointer.PointerDeviceType;
        if (device == PointerDeviceType.Touch || drawing || doc.Problem is not null || Index >= doc.Pages.Count) return;
        var p = e.GetCurrentPoint(surface);
        var props = p.Properties;
        if (device == PointerDeviceType.Mouse && !props.IsLeftButtonPressed && !props.IsRightButtonPressed) return;
        if (device == PointerDeviceType.Pen) CancelDirectManipulations();   // the pen writes; it doesn't drag the page
        if (!surface.CapturePointer(e.Pointer)) return;
        e.Handled = true;
        Focus(FocusState.Pointer);
        pointer = e.Pointer.PointerId;
        drawing = true;
        // the pen's eraser end, its side button, or the right mouse button rubs out
        erasing = PenState.Tool == PenTool.Eraser || props.IsEraser || props.IsInverted || props.IsRightButtonPressed || props.IsBarrelButtonPressed;
        marker = PenState.Tool == PenTool.Marker;
        color = PenState.Color;
        before = doc.Pages[Index];
        rubbed = null;
        last = p.Position;
        live.Clear();
        wet.Children.Clear();
        chunk = null;
        chunkFrom = 0;
        if (erasing) Rub(p.Position);
        else
        {
            Add(p, device);
            Wet();
        }
    }

    private void Move(object sender, PointerRoutedEventArgs e)
    {
        var here = e.GetCurrentPoint(surface);
        if (e.Pointer.PointerDeviceType != PointerDeviceType.Touch)
            Ring(here, drawing ? erasing : here.Properties.IsEraser || here.Properties.IsInverted);
        if (!drawing || e.Pointer.PointerId != pointer) return;
        e.Handled = true;
        if (erasing) { Rub(here.Position); return; }
        foreach (var p in e.GetIntermediatePoints(surface).OrderBy(q => q.Timestamp)) Add(p, e.Pointer.PointerDeviceType);
        Wet();
    }

    private void Add(PointerPoint p, PointerDeviceType device)
    {
        double? pressure = null;
        if (device == PointerDeviceType.Pen)
        {
            pressure = p.Properties.Pressure;
            if (pressure <= 0.002 && live.Count > 0) return;   // the pen is lifting off
            PenState.Seen = true;
        }
        var x = (float)Math.Clamp(p.Position.X, 1, Math.Max(1, Width - 1));
        var y = (float)Math.Clamp(p.Position.Y, 1, Math.Max(1, Height - 1));
        var w = (float)(marker ? InkStroke.MarkerWidth : InkStroke.Sizes[PenState.Size] * (pressure is { } q ? 0.4 + 1.15 * Math.Pow(q, 0.8) : 1));
        var n = new InkPoint(x, y, w);
        if (live.Count > 0)
        {
            var l = live[^1];
            var k = pressure is null ? 0.55f : 0.72f;
            n = new InkPoint(l.X + (x - l.X) * k, l.Y + (y - l.Y) * k, l.W + (w - l.W) * 0.35f);
            float dx = n.X - l.X, dy = n.Y - l.Y;
            if (dx * dx + dy * dy < 0.09f) return;   // takes out the shake
        }
        live.Add(n);
    }

    /// Draws the line being written, in pieces, so that a long one costs no more than a short one.
    private void Wet()
    {
        if (live.Count == 0) return;
        if (chunk is not null) wet.Children.Remove(chunk);
        chunk = Drawn(new InkStroke(marker, color, live.GetRange(chunkFrom, live.Count - chunkFrom)));
        wet.Children.Add(chunk);
        if (!marker && live.Count - chunkFrom > 48)
        {
            chunk = null;
            chunkFrom = live.Count - 3;
        }
    }

    private void Rub(Point p)
    {
        var next = (rubbed ?? doc.Pages[Index]).ToList();
        var far = Math.Sqrt((p.X - last.X) * (p.X - last.X) + (p.Y - last.Y) * (p.Y - last.Y));
        var steps = Math.Max(1, (int)(far / 5));
        var gone = 0;
        for (var i = 1; i <= steps; i++)
        {
            double t = (double)i / steps, x = last.X + (p.X - last.X) * t, y = last.Y + (p.Y - last.Y) * t;
            gone += next.RemoveAll(s => s.Touches(x, y, 6));
        }
        last = p;
        if (gone == 0) return;
        rubbed = next;
        doc.Pages[Index] = next;
        Render();
    }

    private void End()
    {
        if (!drawing) return;
        drawing = false;
        if (erasing)
        {
            if (rubbed is { } next) doc.Change(Index, before, next);
            rubbed = null;
        }
        else if (live.Count > 0)
        {
            var s = new InkStroke(marker, color, live.ToList());
            wet.Children.Clear();
            live.Clear();
            doc.Change(Index, before, [.. before, s]);
        }
    }
}

/// Pen, highlighter, eraser, colours, thickness, undo and redo.
internal sealed class PenBar : UserControl
{
    private readonly Func<InkDoc?> doc;
    private readonly ToggleButton[] tools = new ToggleButton[3], sizes = new ToggleButton[3];
    private readonly Button[] colours = new Button[4];
    private readonly Ellipse[] dots = new Ellipse[4], rings = new Ellipse[4];
    private readonly Button undo, redo;

    public PenBar(Func<InkDoc?> doc)
    {
        this.doc = doc;
        var row = Ui.Row(2);
        row.VerticalAlignment = VerticalAlignment.Center;
        ToggleButton Toggle(UIElement content, string tip, Action click)
        {
            var b = new ToggleButton { Content = content, Padding = new Thickness(8, 5, 8, 5), MinWidth = 34, MinHeight = 32 };
            ToolTipService.SetToolTip(b, tip);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tip);
            b.Click += (_, _) => { click(); Paint(); };
            row.Children.Add(b);
            return b;
        }
        tools[0] = Toggle(new FontIcon { Glyph = "\uE70F", FontSize = 15 }, "Pen (P)", () => PenState.Tool = PenTool.Pen);
        tools[1] = Toggle(new FontIcon { Glyph = "\uE7E6", FontSize = 15 }, "Highlighter (H)", () => PenState.Tool = PenTool.Marker);
        tools[2] = Toggle(new FontIcon { Glyph = "\uE75C", FontSize = 15 }, "Eraser (E), or hold the pen's side button", () => PenState.Tool = PenTool.Eraser);
        for (var i = 0; i < 4; i++)
        {
            var n = i;
            dots[i] = new Ellipse { Width = 16, Height = 16, StrokeThickness = 1, Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(140, 255, 255, 255)) };
            rings[i] = new Ellipse { Width = 24, Height = 24, StrokeThickness = 2, OpacityTransition = new ScalarTransition() };
            var two = new Grid();
            two.Children.Add(rings[i]);
            two.Children.Add(dots[i]);
            colours[i] = new Button { Content = two, Padding = new Thickness(3), MinWidth = 32, MinHeight = 32, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0) };
            if (i == 0) colours[i].Margin = new Thickness(10, 0, 0, 0);
            colours[i].Click += (_, _) =>
            {
                PenState.Color = n;
                if (PenState.Tool == PenTool.Eraser) PenState.Tool = PenTool.Pen;
                Paint();
            };
            row.Children.Add(colours[i]);
        }
        for (var i = 0; i < 3; i++)
        {
            var n = i;
            sizes[i] = Toggle(new TextBlock { Text = "●", FontSize = 7 + 4.5 * i }, new[] { "Fine", "Medium", "Thick" }[i], () => PenState.Size = n);
        }
        sizes[0].Margin = new Thickness(10, 0, 0, 0);
        undo = Ui.Icon(Symbol.Undo, "Undo (Ctrl+Z)", () => doc()?.Undo());
        redo = Ui.Icon(Symbol.Redo, "Redo (Ctrl+Y)", () => doc()?.Redo());
        undo.Margin = new Thickness(10, 0, 0, 0);
        row.Children.Add(undo);
        row.Children.Add(redo);
        Content = row;
        Loaded += (_, _) => { PenState.Changed -= Paint; PenState.Changed += Paint; Paint(); };
        Unloaded += (_, _) => PenState.Changed -= Paint;
        Paint();
    }

    public void Paint()
    {
        var tool = PenState.Tool;
        var accent = Theme.Current.Glow is { } g ? new SolidColorBrush(Theme.Rgb(g)) : Theme.Current.Id != "system"
            ? new SolidColorBrush(Theme.Rgb(Theme.Current.Accent)) : (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"];
        for (var i = 0; i < 3; i++)
        {
            tools[i].IsChecked = (int)tool == i;
            sizes[i].IsChecked = PenState.Size == i;
            sizes[i].IsEnabled = tool == PenTool.Pen;
        }
        var names = tool == PenTool.Marker ? new[] { "Yellow", "Blue", "Pink", "Green" } : ["Black", "Blue", "Red", "Green"];
        for (var i = 0; i < 4; i++)
        {
            dots[i].Fill = new SolidColorBrush(Theme.Rgb((tool == PenTool.Marker ? InkStroke.Markers : InkStroke.Inks)[i]));
            rings[i].Stroke = accent;
            rings[i].Opacity = PenState.Color == i ? 1 : 0;
            ToolTipService.SetToolTip(colours[i], names[i]);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(colours[i], names[i]);
        }
        undo.IsEnabled = doc() is { CanUndo: true };
        redo.IsEnabled = doc() is { CanRedo: true };
    }

    /// A row that scrolls sideways instead of being cut off where there isn't room.
    public static ScrollViewer Sideways(UIElement content) => new()
    {
        Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, HorizontalScrollMode = ScrollMode.Enabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollMode = ScrollMode.Disabled,
    };
}

/// A writing pad kept in an .ink file: pages one under another, with a fresh one waiting below.
public sealed class PadView : UserControl
{
    private readonly InkDoc doc;
    private readonly Course? course;
    private readonly Lesson? lesson;
    private readonly ScrollViewer scroll = new()
    {
        ZoomMode = ZoomMode.Enabled, MinZoomFactor = 0.4f, MaxZoomFactor = 6f,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
    };
    private readonly StackPanel sheet = new() { Spacing = 14, Padding = new Thickness(14), HorizontalAlignment = HorizontalAlignment.Center };
    private readonly List<InkPage> pages = [];
    private readonly PenBar bar;
    private readonly StackPanel extra = Ui.Row(6);
    private readonly TextBlock hint = new() { Text = "Write here with a pen or the mouse", IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock problem = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(8), Visibility = Visibility.Collapsed };
    private readonly DispatcherTimer later = new() { Interval = TimeSpan.FromSeconds(0.8) };
    private bool fitted = true, dropped;
    private float target = 1;

    /// The course and lesson are for a pad that isn't in the vault yet: its note is made when it's first written on.
    public PadView(string inkFilePath, Course? course = null, Lesson? lesson = null)
    {
        this.course = course;
        this.lesson = lesson;
        doc = InkDoc.Pad(inkFilePath, PenState.Paper);
        bar = new PenBar(() => doc);

        var paper = new Button { Content = new SymbolIcon(Symbol.More), Padding = new Thickness(8, 6, 8, 6) };
        ToolTipService.SetToolTip(paper, "Paper");
        var menu = new MenuFlyout();
        menu.Opening += (_, _) => Menu(menu);
        paper.Flyout = menu;

        var top = Ui.Row(14, bar, extra, paper);
        top.Padding = new Thickness(10, 6, 10, 6);
        hint.Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(110, 0, 0, 0));
        scroll.Content = sheet;
        var body = new Grid();
        body.Children.Add(scroll);
        body.Children.Add(hint);
        var whole = new Grid();
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(PenBar.Sideways(top));
        Grid.SetRow(problem, 1);
        whole.Children.Add(problem);
        Grid.SetRow(body, 2);
        whole.Children.Add(body);
        Content = whole;
        if (doc.Problem is { } p) Say(p);
        Grow();
        hint.Visibility = doc.Empty ? Visibility.Visible : Visibility.Collapsed;

        doc.Changed += i =>
        {
            Grow();
            if (i < pages.Count) pages[i].Render();
            bar.Paint();
            hint.Visibility = doc.Empty ? Visibility.Visible : Visibility.Collapsed;
            later.Stop();
            later.Start();
        };
        later.Tick += (_, _) => { later.Stop(); Write(); };
        scroll.SizeChanged += (_, _) => { if (fitted) Fit(); };
        scroll.ViewChanged += (_, e) => { if (!e.IsIntermediate && Math.Abs(scroll.ZoomFactor - target) > 0.01f) fitted = false; };
        Loaded += (_, _) => Fit();
        Unloaded += (_, _) => Save();
    }

    private void Say(string what)
    {
        problem.Text = what;
        problem.Visibility = what.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Grow()
    {
        while (pages.Count < doc.Pages.Count)
        {
            var page = new InkPage(doc, pages.Count, InkDoc.Width, InkDoc.Height, true);
            page.Paper(doc.Paper);
            page.Render();
            if (pages.Count > 0 && IsLoaded)
            {
                page.Opacity = 0;
                page.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(350) };
                page.Loaded += (_, _) => page.Opacity = 1;
            }
            pages.Add(page);
            sheet.Children.Add(page);
        }
    }

    private void Fit()
    {
        fitted = true;
        if (scroll.ActualWidth <= 50) return;
        target = (float)Math.Clamp(Math.Min(1.9, scroll.ActualWidth / (InkDoc.Width + 28)), 0.4, 6);
        scroll.ChangeView(null, null, target, true);
    }

    private void Menu(MenuFlyout menu)
    {
        menu.Items.Clear();
        foreach (var name in new[] { "Ruled", "Grid", "Dots", "Blank" })
        {
            var item = new RadioMenuFlyoutItem { Text = name, GroupName = "paper", IsChecked = doc.Paper == name };
            item.Click += (_, _) =>
            {
                if (doc.Paper == name) return;
                doc.Paper = name;
                PenState.Paper = name;
                foreach (var p in pages) p.Paper(name);
                later.Stop();
                later.Start();
            };
            menu.Items.Add(item);
        }
        var fit = new MenuFlyoutItem { Text = "Fit to Width" };
        fit.Click += (_, _) => Fit();
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(fit);
        menu.Items.Add(new MenuFlyoutItem { Text = PenState.Seen ? "Pen pressure is working" : "No pen tablet seen yet", IsEnabled = false });
    }

    /// A button after the pen's own.
    public void AddTool(UIElement tool) => extra.Children.Add(tool);

    private async void Write()
    {
        if (dropped || doc.Pending() is not { } work) return;
        var ok = await Task.Run(work);
        if (dropped) return;
        if (ok) { Say(""); MakeNote(); }
        else Say("Your handwriting couldn't be saved. Check that the disk isn't full.");
    }

    /// Puts what's written on disk now.
    public void Save()
    {
        later.Stop();
        if (dropped) return;
        if (doc.Pending() is { } work && !work()) { Say("Your handwriting couldn't be saved. Check that the disk isn't full."); return; }
        MakeNote();
    }

    /// Puts an empty pad on disk straight away, for a note made on purpose.
    public void Start()
    {
        doc.Start();
        MakeNote();
    }

    /// The note was thrown away: don't bring it back.
    public void Discard()
    {
        dropped = true;
        later.Stop();
        doc.Drop();
    }

    // the first ink on a new note gives it its page in the vault
    private void MakeNote()
    {
        try
        {
            var vault = new Vault(Places.Vault);
            if (!File.Exists(doc.Path) || !vault.Inside(doc.Path) || !doc.Path.EndsWith(".ink", StringComparison.OrdinalIgnoreCase)) return;
            var stem = vault.Relative(doc.Path)[..^4];
            if (!File.Exists(vault.Full(stem + ".md"))) vault.Front(stem, lesson?.Id, course?.Title, null, false);
        }
        catch (IOException e) { Places.Log("A page for the handwriting: " + e.Message); }
        catch (UnauthorizedAccessException e) { Places.Log("A page for the handwriting: " + e.Message); }
    }

    /// The pad for a lecture: what was last written for it, or a new one that's kept once there's ink on it.
    public static string PathFor(Vault vault, Course? course, Lesson lesson)
    {
        var found = vault.Scan().FirstOrDefault(n => n.Written && n.Lesson == lesson.Id);
        return vault.Full((found?.Base ?? vault.Place(course?.Title, lesson.Title + " (handwritten)")) + ".ink");
    }
}

/// Writing on a PDF shown in a PdfView. MIT's files are never touched: the marks are kept in the vault, and
/// "Save Marked Copy" makes a PDF with the ink in it.
public sealed class PdfMarkup
{
    private sealed record Leaf(double Width, double Height, int Turn, double Top);

    private readonly MainWindow main;
    private PdfView view;
    private InkDoc? doc;
    private List<Leaf> leaves = [];
    private List<List<(double At, string Word)>>? words;   // only for a note's own PDF, which can change under the ink
    private readonly Dictionary<int, InkPage> live = [];
    private readonly Dictionary<int, Canvas> hosts = [];
    private readonly List<int> stale = [];
    private readonly PenBar pens;
    private readonly TextBlock problem = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(8), Visibility = Visibility.Collapsed };
    private readonly Button save;
    private string source = "", name = "";
    private int turn;

    public ToggleButton Button { get; }
    public FrameworkElement Bar { get; }
    public bool On => Button.IsChecked == true;
    public bool HasInk => doc is { Empty: false };
    public InkDoc? Document => doc;
    /// Pages whose text has changed beneath the ink.
    public IReadOnlyList<int> Stale => stale;
    public event Action? StaleChanged;

    public PdfMarkup(MainWindow main, PdfView view)
    {
        this.main = main;
        this.view = view;
        Button = new ToggleButton { Content = new FontIcon { Glyph = "\uE70F", FontSize = 15 }, Padding = new Thickness(8, 6, 8, 6) };
        ToolTipService.SetToolTip(Button, "Write on this PDF");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Button, "Mark Up");
        pens = new PenBar(() => doc);
        save = Ui.Icon(Symbol.Save, "Save a PDF with your marks in it", () => _ = SaveCopy());
        var row = Ui.Row(14, pens, save);
        row.Padding = new Thickness(6, 4, 6, 6);
        var box = new StackPanel();
        box.Children.Add(PenBar.Sideways(row));
        box.Children.Add(problem);
        box.Visibility = Visibility.Collapsed;
        box.Transitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition { FromVerticalOffset = -12, FromHorizontalOffset = 0 }];
        Bar = box;
        Button.Click += (_, _) =>
        {
            Bar.Visibility = On ? Visibility.Visible : Visibility.Collapsed;
            foreach (var h in hosts.Values) h.IsHitTestVisible = On;
            if (!On) Save();
            pens.Paint();
        };
        Bar.Unloaded += (_, _) => Save();
    }

    /// Moves the ink to another view of the same document.
    public void Attach(PdfView next)
    {
        if (ReferenceEquals(next, view)) return;
        view.Overlay = null;
        view = next;
        live.Clear();
        hosts.Clear();
        if (doc is not null) view.Overlay = Lay;
    }

    /// One of MIT's PDFs. `file` is its place in the library, as the catalog gives it.
    public Task Show(string fullPath, string file, string title) => Open(fullPath, Marked.Place(Places.Vault, file, title), title, false);

    /// Any PDF, with its marks kept in `marks`. With `watch`, it warns when the text under the ink changes.
    public async Task Open(string fullPath, string marks, string title, bool watch)
    {
        var mine = ++turn;
        Hide(keepTurn: true);
        source = fullPath;
        name = title;
        try
        {
            var found = await Leaves(fullPath);
            var text = watch ? await Task.Run(() => Words(fullPath)) : null;
            if (mine != turn) return;
            leaves = found;
            words = text;
            doc = InkDoc.Marks(marks, leaves.Count);
        }
        catch (Exception e)
        {
            Places.Log($"Getting ready to write on {fullPath}: {e.Message}");
            return;
        }
        doc.Changed += Inked;
        problem.Text = doc.Problem ?? "";
        problem.Visibility = doc.Problem is null ? Visibility.Collapsed : Visibility.Visible;
        Check();
        view.Overlay = Lay;
        pens.Paint();
        save.IsEnabled = !doc.Empty;
    }

    public void Hide(bool keepTurn = false)
    {
        if (!keepTurn) turn++;
        Save();
        view.Overlay = null;
        if (doc is not null) doc.Changed -= Inked;
        doc = null;
        words = null;
        live.Clear();
        hosts.Clear();
        if (stale.Count > 0) { stale.Clear(); StaleChanged?.Invoke(); }
        pens.Paint();
        save.IsEnabled = false;
    }

    public void Save()
    {
        if (doc?.Pending() is { } work && !work()) Places.Log("The marks on a PDF couldn't be saved.");
    }

    private async void Write()
    {
        if (doc?.Pending() is not { } work) return;
        if (await Task.Run(work)) return;
        problem.Text = "Your handwriting couldn't be saved. Check that the disk isn't full.";
        problem.Visibility = Visibility.Visible;
    }

    private void Inked(int page)
    {
        if (live.TryGetValue(page, out var p)) p.Render();
        Remember(page);
        pens.Paint();
        save.IsEnabled = HasInk;
        Write();
    }

    private UIElement? Lay(int page, double width, double height)
    {
        if (doc is null || page >= leaves.Count || page >= doc.Pages.Count) return null;
        var leaf = leaves[page];
        var ink = new InkPage(doc, page, leaf.Width, leaf.Height, false);
        ink.Render();
        // the ink is kept as the page is stored; a page that's shown turned turns its ink with it
        var shown = leaf.Turn % 180 == 0 ? leaf.Width : leaf.Height;
        var scale = width / Math.Max(shown, 1);
        var place = new TransformGroup();
        place.Children.Add(new RotateTransform { Angle = leaf.Turn });
        place.Children.Add(new TranslateTransform
        {
            X = leaf.Turn == 90 ? leaf.Height : leaf.Turn == 180 ? leaf.Width : 0,
            Y = leaf.Turn == 180 ? leaf.Height : leaf.Turn == 270 ? leaf.Width : 0,
        });
        place.Children.Add(new ScaleTransform { ScaleX = scale, ScaleY = scale });
        ink.RenderTransform = place;
        var host = new Canvas { Width = width, Height = height, IsHitTestVisible = On };
        host.Children.Add(ink);
        live[page] = ink;
        hosts[page] = host;
        return host;
    }

    private static async Task<List<Leaf>> Leaves(string path)
    {
        try
        {
            return await Task.Run(() =>
            {
                var pdf = new PdfStamp(File.ReadAllBytes(path));
                return Enumerable.Range(0, pdf.Count).Select(i => pdf.Box(i)).Select(b => new Leaf(b.Width, b.Height, b.Rotation, b.Top)).ToList();
            });
        }
        catch (InvalidDataException)
        {
            // a locked or unusual PDF: ask Windows what it looks like
            var file = await StorageFile.GetFileFromPathAsync(System.IO.Path.GetFullPath(path));
            var pdf = await Windows.Data.Pdf.PdfDocument.LoadFromFileAsync(file);
            var all = new List<Leaf>();
            for (uint i = 0; i < pdf.PageCount; i++)
            {
                using var p = pdf.GetPage(i);
                var angle = p.Rotation switch
                {
                    Windows.Data.Pdf.PdfPageRotation.Rotate90 => 90,
                    Windows.Data.Pdf.PdfPageRotation.Rotate180 => 180,
                    Windows.Data.Pdf.PdfPageRotation.Rotate270 => 270,
                    _ => 0,
                };
                double w = p.Size.Width * 0.75, h = p.Size.Height * 0.75;
                if (angle % 180 != 0) (w, h) = (h, w);
                all.Add(new Leaf(w, h, angle, h));
            }
            return all;
        }
    }

    // MARK: text under the ink

    private static List<List<(double At, string Word)>>? Words(string path)
    {
        try
        {
            using var pdf = UglyToad.PdfPig.PdfDocument.Open(path);
            return pdf.GetPages().Select(p => p.GetWords().Select(w => ((w.BoundingBox.Bottom + w.BoundingBox.Top) / 2, w.Text)).ToList()).ToList();
        }
        catch (Exception e)
        {
            Places.Log("Reading a PDF's words: " + e.Message);
            return null;
        }
    }

    private string Under(int i)
    {
        if (doc is null || words is null || i >= words.Count || i >= leaves.Count) return "";
        var ink = doc.Pages[i].Where(s => !s.Empty).ToList();
        if (ink.Count == 0) return "";
        double high = leaves[i].Top - ink.Min(s => s.Box.T) + 14, low = leaves[i].Top - ink.Max(s => s.Box.B) - 14;
        return string.Join(" ", words[i].Where(w => w.At >= low && w.At <= high).Select(w => w.Word));
    }

    private static string Key(int i) => i.ToString(CultureInfo.InvariantCulture);

    private void Check()
    {
        stale.Clear();
        if (doc is not null && words is not null)
            for (var i = 0; i < doc.Pages.Count; i++)
            {
                if (doc.Pages[i].Count == 0) continue;
                var known = doc.Under.TryGetValue(Key(i), out var was);
                if (i >= words.Count) { if (!known || was != "") stale.Add(i); }
                else if (!known) { doc.Under[Key(i)] = Under(i); doc.Touch(); }
                else if (Marked.Differ(was!, Under(i))) stale.Add(i);
            }
        Save();
        StaleChanged?.Invoke();
    }

    private void Remember(int i)
    {
        if (doc is null || words is null || i >= doc.Pages.Count) return;
        var empty = doc.Pages[i].Count == 0;
        if (stale.Contains(i) && !empty) return;
        if (empty) doc.Under.Remove(Key(i)); else doc.Under[Key(i)] = Under(i);
        doc.Touch();
        if (empty && stale.Remove(i)) StaleChanged?.Invoke();
    }

    /// The warning has been ticked: the ink is fine where it is, as of this version.
    public void Accept()
    {
        if (doc is null) return;
        foreach (var i in stale) doc.Under[Key(i)] = words is not null && i < words.Count ? Under(i) : "";
        stale.Clear();
        doc.Touch();
        Save();
        StaleChanged?.Invoke();
    }

    /// Removes the ink on the stale pages. It can be undone.
    public void Wipe()
    {
        if (doc is null) return;
        var pages = stale.ToList();
        stale.Clear();
        foreach (var i in pages) doc.Change(i, doc.Pages[i], []);
        StaleChanged?.Invoke();
    }

    // MARK: a copy with the ink in it

    /// Writes a copy of a PDF with ink drawn in. The text stays text.
    public static void Burn(string from, IReadOnlyList<List<InkStroke>> ink, string to)
    {
        var bytes = File.ReadAllBytes(from);
        string? Page(int i) => i < ink.Count && ink[i].Count > 0 ? PdfOut.Ink(ink[i]) : null;
        byte[] made;
        try { made = new PdfStamp(bytes).Add(Page); }
        catch (InvalidDataException)
        {
            // written out afresh by PdfPig, which can open more than we can add to
            using var pdf = UglyToad.PdfPig.PdfDocument.Open(bytes);
            using var plain = new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
            for (var i = 1; i <= pdf.NumberOfPages; i++) plain.AddPage(pdf, i);
            made = new PdfStamp(plain.Build()).Add(Page);
        }
        File.WriteAllBytes(to, made);
    }

    public async Task SaveCopy()
    {
        if (doc is null) return;
        Save();
        var from = source;
        var ink = doc.Pages.ToList();
        var to = await NoteShell.SaveAs(main, name + " (marked)", "PDF", ".pdf");
        if (to is null) return;
        try
        {
            await Task.Run(() => Burn(from, ink, to));
            NoteShell.Reveal(to);
        }
        catch (Exception e)
        {
            Places.Log("A marked copy: " + e);
            main.Say("The marked copy couldn't be saved", e.Message, InfoBarSeverity.Error);
        }
    }
}

/// The pad beside a lecture.
internal sealed class LessonPad : UserControl, ILeave
{
    private PadView? pad;
    private bool gone;

    public LessonPad(MainWindow main, Course course, Lesson lesson)
    {
        Content = new ProgressRing { Width = 32, Height = 32, IsActive = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        _ = Open(main, course, lesson);
    }

    private async Task Open(MainWindow main, Course course, Lesson lesson)
    {
        try
        {
            var path = await Task.Run(() => PadView.PathFor(new Vault(Places.Vault), course, lesson));
            if (gone) return;
            var view = new PadView(path, course, lesson);
            view.AddTool(Ui.Button("Open in Notes", () =>
            {
                view.Save();
                var vault = new Vault(Places.Vault);
                var md = path[..^4] + ".md";
                if (File.Exists(md)) main.OpenNotes(vault.Relative(md));
                else main.Say("Write something first, and this pad becomes a note.");
            }));
            Content = pad = view;
        }
        catch (Exception e)
        {
            Places.Log("The writing pad: " + e);
            Content = Ui.Quiet("The writing pad couldn't be opened.");
        }
    }

    public Task Leave()
    {
        pad?.Save();
        return Task.CompletedTask;
    }
    public void Release() => gone = true;
}

/// The lecture page's Write tab, and writing on its documents.
public sealed partial class LessonPage
{
    partial void AddExtraPanels()
    {
        AddPanel("Write", () => new LessonPad(main, Course, Lesson));
        var mark = new PdfMarkup(main, pdf);
        var added = false;
        AddDocumentBar(mark.Bar);
        DocumentShown += d =>
        {
            if (!added)
            {
                added = true;
                AddDocumentTool(mark.Button);
            }
            var isPdf = d.Kind == "pdf";
            mark.Button.Visibility = isPdf ? Visibility.Visible : Visibility.Collapsed;
            mark.Bar.Visibility = isPdf && mark.On ? Visibility.Visible : Visibility.Collapsed;
            if (isPdf) _ = mark.Show(Places.File(d.File), d.File, d.Title);
            else mark.Hide();
        };
    }
}
