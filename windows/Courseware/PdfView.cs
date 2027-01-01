using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Data.Pdf;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.System;

namespace Courseware.App;

/// A PDF, one page under another. Only the pages near what you're looking at are drawn, as sharp as the screen.
/// Pages are counted from 0.
public sealed class PdfView : UserControl
{
    private const double Gap = 12, Edge = 14;

    private sealed class Sheet
    {
        public required Grid Box;
        public required Image Picture;
        public required Grid Over;
        public double Aspect, Top, Height, OverWidth;
        public uint Drawn;
    }

    private readonly ScrollViewer scroll = new()
    {
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        HorizontalScrollMode = ScrollMode.Disabled, ZoomMode = ZoomMode.Disabled,
    };
    private readonly StackPanel pages = new() { Spacing = Gap, Padding = new Thickness(Edge), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
    private readonly TextBox number = new() { Width = 58, TextAlignment = TextAlignment.Center };
    private readonly TextBlock total = Ui.Quiet(""), trouble = Ui.Quiet("This PDF couldn't be opened.");
    private readonly ProgressRing ring = new() { Width = 32, Height = 32, IsActive = false };
    private readonly DispatcherTimer settle = new() { Interval = TimeSpan.FromMilliseconds(160) };
    private readonly SemaphoreSlim one = new(1);
    private readonly List<Sheet> sheets = [];
    private PdfDocument? document;
    private Func<int, double, double, UIElement?>? overlay;
    private double zoom = 1, width;
    private int current, turn;
    private int? waiting;        // a page to go to once there is room to show it
    private double? pinned;      // where a jump put us, so that scrolling it causes isn't read as the reader's

    public int Page => current;
    public int Count => sheets.Count;
    public event Action<int>? PageChanged;

    /// Something to lay over a page, given its number and the size it is shown at.
    public Func<int, double, double, UIElement?>? Overlay
    {
        get => overlay;
        set { overlay = value; RefreshOverlays(); }
    }

    public PdfView()
    {
        var back = Ui.Icon(Symbol.Back, "Previous page", () => GoTo(current - 1));
        var on = Ui.Icon(Symbol.Forward, "Next page", () => GoTo(current + 1));
        var smaller = Ui.Icon(Symbol.ZoomOut, "Zoom out", () => Zoom(zoom / 1.2));
        var fit = Ui.Button("Fit width", () => Zoom(1));
        var larger = Ui.Icon(Symbol.ZoomIn, "Zoom in", () => Zoom(zoom * 1.2));
        total.VerticalAlignment = VerticalAlignment.Center;
        number.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            e.Handled = true;
            if (int.TryParse(number.Text.Trim(), out var n)) GoTo(n - 1);
            Say();
        };
        number.LostFocus += (_, _) => Say();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(number, "Page number");

        var bar = new Grid { Padding = new Thickness(6, 4, 6, 4), ColumnSpacing = 8 };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.Children.Add(Ui.Row(6, back, number, total, on));
        var zooms = Ui.Row(6, smaller, fit, larger);
        Grid.SetColumn(zooms, 1);
        bar.Children.Add(zooms);

        scroll.Content = pages;
        ring.HorizontalAlignment = trouble.HorizontalAlignment = HorizontalAlignment.Center;
        ring.VerticalAlignment = trouble.VerticalAlignment = VerticalAlignment.Center;
        trouble.Visibility = Visibility.Collapsed;
        var body = new Grid();
        body.Children.Add(scroll);
        body.Children.Add(ring);
        body.Children.Add(trouble);

        var whole = new Grid();
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(bar);
        Grid.SetRow(body, 1);
        whole.Children.Add(body);
        Content = whole;

        scroll.ViewChanged += (_, _) => { Look(); _ = Draw(); };
        scroll.SizeChanged += (_, _) => Resize();
        pages.PointerWheelChanged += (_, e) =>
        {
            if ((e.KeyModifiers & VirtualKeyModifiers.Control) == 0) return;
            e.Handled = true;
            var turned = e.GetCurrentPoint(pages).Properties.MouseWheelDelta;
            Zoom(turned > 0 ? zoom * 1.1 : zoom / 1.1);
        };
        settle.Tick += (_, _) =>
        {
            settle.Stop();
            Overlays();
            _ = Draw();
        };
        Say();
    }

    /// Opens a file, on a given page or at the top.
    public async Task Load(string fullPath, int? page)
    {
        var mine = ++turn;
        Clear();
        ring.IsActive = true;
        PdfDocument? opened = null;
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(System.IO.Path.GetFullPath(fullPath));
            opened = await PdfDocument.LoadFromFileAsync(file);
        }
        catch (Exception e) { Places.Log($"Opening {fullPath}: {e.Message}"); }
        if (mine != turn) return;
        ring.IsActive = false;
        if (opened is null) { trouble.Visibility = Visibility.Visible; return; }
        document = opened;
        for (uint i = 0; i < opened.PageCount; i++)
        {
            double aspect = 1.414;
            using (var p = opened.GetPage(i))
                if (p.Size.Width > 0) aspect = p.Size.Height / p.Size.Width;
            var picture = new Image { Stretch = Stretch.Fill, Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) } };
            var over = new Grid { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
            var box = new Grid { HorizontalAlignment = HorizontalAlignment.Center, Background = new SolidColorBrush(Microsoft.UI.Colors.White) };
            box.Children.Add(picture);
            box.Children.Add(over);
            sheets.Add(new Sheet { Box = box, Picture = picture, Over = over, Aspect = aspect });
            pages.Children.Add(box);
        }
        waiting = Math.Clamp(page ?? 0, 0, Math.Max(sheets.Count - 1, 0));
        Say();
        Resize();
        await Draw();
    }

    /// Lets go of the pages.
    public void Close()
    {
        turn++;
        settle.Stop();
        Clear();
    }

    private void Clear()
    {
        foreach (var s in sheets)
        {
            s.Picture.Source = null;
            s.Over.Children.Clear();
        }
        sheets.Clear();
        pages.Children.Clear();
        document = null;
        current = 0;
        pinned = null;
        waiting = null;
        width = 0;
        trouble.Visibility = Visibility.Collapsed;
        ring.IsActive = false;
        scroll.ChangeView(0, 0, null, true);
        Say();
    }

    private void Say()
    {
        number.Text = sheets.Count == 0 ? "" : (current + 1).ToString();
        total.Text = sheets.Count == 0 ? "" : $"of {sheets.Count}";
    }

    private void SetCurrent(int n)
    {
        if (n == current) return;
        current = n;
        Say();
        PageChanged?.Invoke(n);
    }

    public void GoTo(int page)
    {
        if (sheets.Count == 0) return;
        var n = Math.Clamp(page, 0, sheets.Count - 1);
        if (width <= 0) { waiting = n; return; }
        var last = sheets[^1];
        var most = Math.Max(0, last.Top + last.Height + Edge - scroll.ActualHeight);
        var to = Math.Clamp(sheets[n].Top - 6, 0, most);
        pinned = to;
        scroll.UpdateLayout();
        scroll.ChangeView(null, to, null, true);
        SetCurrent(n);
        _ = Draw();
    }

    private void Zoom(double to)
    {
        var next = Math.Clamp(to, 0.5, 4);
        if (Math.Abs(next - 1) < 0.06) next = 1;
        if (next == zoom) return;
        zoom = next;
        scroll.HorizontalScrollMode = zoom > 1 ? ScrollMode.Enabled : ScrollMode.Disabled;
        scroll.HorizontalScrollBarVisibility = zoom > 1 ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled;
        Resize();
    }

    /// Sizes the pages to the space, keeping the same line at the top. Old drawings stretch until things settle.
    private void Resize()
    {
        var room = scroll.ActualWidth - 2 * Edge;
        if (sheets.Count == 0 || room <= 20) return;
        var w = Math.Floor(room * zoom);
        var at = width > 0 ? scroll.VerticalOffset : 0;
        var anchor = width > 0 ? sheets.FindIndex(s => s.Top + s.Height > at) : -1;
        var part = anchor >= 0 && sheets[anchor].Height > 0 ? (at - sheets[anchor].Top) / sheets[anchor].Height : 0;
        width = w;
        var y = Edge;
        foreach (var s in sheets)
        {
            s.Top = y;
            s.Height = Math.Round(w * s.Aspect);
            s.Box.Width = w;
            s.Box.Height = s.Height;
            y += s.Height + Gap;
            if (s.OverWidth > 0) s.Over.RenderTransform = new ScaleTransform { ScaleX = w / s.OverWidth, ScaleY = w / s.OverWidth };
        }
        if (waiting is { } page)
        {
            waiting = null;
            GoTo(page);
            Overlays();
        }
        else if (anchor >= 0)
        {
            var to = Math.Max(0, sheets[anchor].Top + part * sheets[anchor].Height);
            pinned = to;
            scroll.UpdateLayout();
            scroll.ChangeView(null, to, null, true);
        }
        settle.Stop();
        settle.Start();
    }

    /// The page that fills most of what's showing.
    private void Look()
    {
        if (sheets.Count == 0 || width <= 0) return;
        var top = scroll.VerticalOffset;
        if (pinned is { } at)
        {
            if (Math.Abs(top - at) < 2) return;
            pinned = null;
        }
        var bottom = top + scroll.ActualHeight;
        int best = current;
        var most = 0.0;
        for (var i = 0; i < sheets.Count; i++)
        {
            var s = sheets[i];
            if (s.Top > bottom) break;
            var seen = Math.Min(bottom, s.Top + s.Height) - Math.Max(top, s.Top);
            if (seen > most + 1) { most = seen; best = i; }
        }
        SetCurrent(best);
    }

    private bool Within(Sheet s, double before, double after)
    {
        var top = scroll.VerticalOffset;
        var tall = Math.Max(scroll.ActualHeight, 200);
        return s.Top + s.Height >= top - before * tall && s.Top <= top + after * tall;
    }

    private uint Pixels => (uint)Math.Clamp(width * (XamlRoot?.RasterizationScale ?? 1), 64, 4096);

    /// The next page that wants drawing: one on screen first, then its neighbours.
    private int? Next()
    {
        if (document is null || width <= 0) return null;
        var px = Pixels;
        bool Wants(Sheet s) => s.Drawn == 0 || Math.Abs((double)s.Drawn - px) > px * 0.08;
        for (var i = 0; i < sheets.Count; i++)
            if (Within(sheets[i], 0, 1) && Wants(sheets[i])) return i;
        for (var i = 0; i < sheets.Count; i++)
            if (Within(sheets[i], 1, 2) && Wants(sheets[i])) return i;
        return null;
    }

    private async Task Draw()
    {
        // far pages are let go, so that a long document doesn't fill the memory
        foreach (var s in sheets)
            if (s.Drawn != 0 && !Within(s, 3, 4))
            {
                s.Picture.Opacity = 0;
                s.Picture.Source = null;
                s.Drawn = 0;
            }
        Overlays(onlyNew: true);
        await one.WaitAsync();
        try
        {
            while (Next() is { } i) await Render(i);
        }
        finally { one.Release(); }
    }

    private async Task Render(int i)
    {
        if (document is not { } doc) return;
        var mine = turn;
        var sheet = sheets[i];
        var px = Pixels;
        try
        {
            using var page = doc.GetPage((uint)i);
            using var stream = new InMemoryRandomAccessStream();
            await page.RenderToStreamAsync(stream, new PdfPageRenderOptions { DestinationWidth = px, BackgroundColor = Microsoft.UI.Colors.White });
            stream.Seek(0);
            var image = new BitmapImage();
            await image.SetSourceAsync(stream);
            if (mine != turn) return;
            sheet.Picture.Source = image;
            sheet.Picture.Opacity = 1;
        }
        catch (Exception e) { Places.Log($"Drawing page {i + 1}: {e.Message}"); }
        sheet.Drawn = px;
    }

    /// A page as a PNG picture of the given width.
    public async Task<byte[]?> PagePng(int page, uint width)
    {
        if (document is not { } doc || page < 0 || page >= sheets.Count) return null;
        await one.WaitAsync();
        try
        {
            using var p = doc.GetPage((uint)page);
            using var stream = new InMemoryRandomAccessStream();
            await p.RenderToStreamAsync(stream, new PdfPageRenderOptions { DestinationWidth = width, BackgroundColor = Microsoft.UI.Colors.White });
            var size = (uint)stream.Size;
            var bytes = new byte[size];
            using var reader = new DataReader(stream.GetInputStreamAt(0));
            await reader.LoadAsync(size);
            reader.ReadBytes(bytes);
            return bytes;
        }
        catch (Exception e)
        {
            Places.Log($"Picturing page {page + 1}: {e.Message}");
            return null;
        }
        finally { one.Release(); }
    }

    /// Asks for every overlay again.
    public void RefreshOverlays()
    {
        foreach (var s in sheets)
        {
            s.Over.Children.Clear();
            s.OverWidth = 0;
        }
        Overlays();
    }

    private void Overlays(bool onlyNew = false)
    {
        if (overlay is null || width <= 0) return;
        for (var i = 0; i < sheets.Count; i++)
        {
            var s = sheets[i];
            if (!Within(s, 1, 2) && s.OverWidth == 0) continue;
            if (s.OverWidth > 0 && (onlyNew || Math.Abs(s.OverWidth - width) < 0.5)) continue;
            s.Over.Children.Clear();
            s.Over.RenderTransform = null;
            s.Over.Width = width;
            s.Over.Height = s.Height;
            s.OverWidth = width;
            if (overlay(i, width, s.Height) is { } element) s.Over.Children.Add(element);
        }
    }
}
