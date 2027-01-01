using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics.Imaging;
using Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.System;

namespace Courseware.App;

/// What the notes need from Windows: pickers, Explorer, Obsidian, the Recycle Bin, and where things are.
internal static class NoteShell
{
    public static string Shared => System.IO.Path.Combine(Places.Root, "Shared Notes");
    public static string Pdfs => Places.Pdfs;
    public static string Copies => System.IO.Path.Combine(Places.Data, "shown");
    public static string? Tool(string name) => Typeset.Find(name, System.IO.Path.Combine(Places.Root, "tools", "handwriting"), System.IO.Path.Combine(Places.App, "tools"));

    private static void Own(object picker, Window window) =>
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(window));

    public static async Task<string?> SaveAs(Window window, string name, string kind, string extension)
    {
        try
        {
            var picker = new FileSavePicker { SuggestedFileName = Vault.Safe(name) };
            picker.FileTypeChoices.Add(kind, new List<string> { extension });
            Own(picker, window);
            var file = await picker.PickSaveFileAsync();
            return file?.Path;
        }
        catch (Exception e) { Places.Log("Saving a file: " + e.Message); return null; }
    }

    public static async Task<List<string>> Choose(Window window, params string[] extensions)
    {
        try
        {
            var picker = new FileOpenPicker();
            foreach (var x in extensions) picker.FileTypeFilter.Add(x);
            Own(picker, window);
            var files = await picker.PickMultipleFilesAsync();
            return [.. files.Select(f => f.Path)];
        }
        catch (Exception e) { Places.Log("Choosing files: " + e.Message); return []; }
    }

    public static void Reveal(string path)
    {
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{System.IO.Path.GetFullPath(path)}\"") { UseShellExecute = false }); }
        catch (Exception e) { Places.Log("Showing in Explorer: " + e.Message); }
    }

    public static async Task Obsidian(string path)
    {
        using var known = Microsoft.Win32.Registry.ClassesRoot.OpenSubKey("obsidian");
        if (known is not null) await Launcher.LaunchUriAsync(new Uri("obsidian://open?path=" + Uri.EscapeDataString(path)));
        else Reveal(path);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct FileOperation
    {
        public IntPtr Window;
        public uint What;
        public string From;
        public string? To;
        public ushort Flags;
        public int Aborted;
        public IntPtr Mappings;
        public string? Title;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHFileOperationW(ref FileOperation operation);

    /// Puts a file or folder in the Recycle Bin.
    public static bool Recycle(string path)
    {
        // delete, allowing undo, without asking or showing anything
        var operation = new FileOperation { What = 3, From = System.IO.Path.GetFullPath(path) + "\0", Flags = 0x40 | 0x10 | 0x4 | 0x400 };
        var result = SHFileOperationW(ref operation);
        if (result != 0) Places.Log($"The Recycle Bin wouldn't take {path} ({result}).");
        return result == 0 && operation.Aborted == 0;
    }

    // MARK: pictures

    /// A picture as PNG or JPEG, turned the right way up and no longer than `longest` on a side.
    public static async Task<(byte[] Data, int Width, int Height)> Encode(IRandomAccessStream from, bool jpeg, uint longest)
    {
        var decoder = await BitmapDecoder.CreateAsync(from);
        var k = Math.Min(1.0, (double)longest / Math.Max(decoder.PixelWidth, decoder.PixelHeight));
        var transform = new BitmapTransform
        {
            ScaledWidth = (uint)Math.Max(1, decoder.PixelWidth * k), ScaledHeight = (uint)Math.Max(1, decoder.PixelHeight * k),
            InterpolationMode = BitmapInterpolationMode.Fant,
        };
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
        var data = pixels.DetachPixelData();
        var turned = decoder.OrientedPixelWidth != decoder.PixelWidth;
        var width = turned ? transform.ScaledHeight : transform.ScaledWidth;
        var height = turned ? transform.ScaledWidth : transform.ScaledHeight;
        if (jpeg)   // on white paper
            for (var i = 0; i + 3 < data.Length; i += 4)
            {
                var clear = 255 - data[i + 3];
                if (clear == 0) continue;
                for (var c = 0; c < 3; c++) data[i + c] = (byte)Math.Min(255, data[i + c] + clear);
                data[i + 3] = 255;
            }
        using var to = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(jpeg ? BitmapEncoder.JpegEncoderId : BitmapEncoder.PngEncoderId, to);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, jpeg ? BitmapAlphaMode.Ignore : BitmapAlphaMode.Premultiplied, width, height, 96, 96, data);
        await encoder.FlushAsync();
        var size = (uint)to.Size;
        var bytes = new byte[size];
        using var reader = new DataReader(to.GetInputStreamAt(0));
        await reader.LoadAsync(size);
        reader.ReadBytes(bytes);
        return (bytes, (int)width, (int)height);
    }

    /// Gives the shared logic the fuller readers that Windows and PdfPig have. Called once.
    public static void Teach()
    {
        Sharing.PagesOpen = d =>
        {
            try
            {
                using var pdf = UglyToad.PdfPig.PdfDocument.Open(d);
                return pdf.NumberOfPages > 0;
            }
            catch (Exception) { return false; }
        };
        Sharing.IsPicture = d =>
        {
            var kind = Pictures.Kind(d);
            if (kind is null) return false;
            if (kind is "webp" or "heic") return true;   // Windows may have no reader for these
            try
            {
                using var memory = new MemoryStream(d);
                var decoder = BitmapDecoder.CreateAsync(memory.AsRandomAccessStream()).AsTask().GetAwaiter().GetResult();
                return decoder.PixelWidth > 0;
            }
            catch (Exception) { return false; }
        };
        MarkdownTex.ToPng = (picture, png) =>
        {
            try
            {
                using var file = File.OpenRead(picture);
                using var stream = file.AsRandomAccessStream();
                File.WriteAllBytes(png, Task.Run(() => Encode(stream, false, 4000)).GetAwaiter().GetResult().Data);
                return true;
            }
            catch (Exception e) { Places.Log("A picture for a PDF: " + e.Message); return false; }
        };
    }

    /// Puts photos, scans and PDFs into one PDF, which is kept as the original.
    public static async Task Merge(List<string> files, string to)
    {
        var parts = new List<byte[]>();
        var pictures = new List<(byte[] Jpeg, int Width, int Height, bool Grey)>();
        void Close()
        {
            if (pictures.Count == 0) return;
            parts.Add(PdfOut.Pictures(pictures));
            pictures.Clear();
        }
        foreach (var f in files)
        {
            if (f.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase))
            {
                Close();
                parts.Add(await File.ReadAllBytesAsync(f));
            }
            else
            {
                using var file = File.OpenRead(f);
                using var stream = file.AsRandomAccessStream();
                var p = await Encode(stream, true, 2800);
                pictures.Add((p.Data, p.Width, p.Height, false));
            }
        }
        Close();
        byte[] all;
        if (parts.Count == 1) all = parts[0];
        else
        {
            using var whole = new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
            foreach (var part in parts)
            {
                using var pdf = UglyToad.PdfPig.PdfDocument.Open(part);
                for (var i = 1; i <= pdf.NumberOfPages; i++) whole.AddPage(pdf, i);
            }
            all = whole.Build();
        }
        using (var check = UglyToad.PdfPig.PdfDocument.Open(all))
            if (check.NumberOfPages == 0) throw new InvalidDataException("No pages.");
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(to)!);
        await File.WriteAllBytesAsync(to, all);
    }

    /// A copy of a PDF to show, so that the real one can be made again while it's open.
    public static string Copy(string pdf)
    {
        Directory.CreateDirectory(Copies);
        var prefix = Vault.PdfName(pdf)[..^4] + "-";
        var to = System.IO.Path.Combine(Copies, prefix + File.GetLastWriteTimeUtc(pdf).Ticks.ToString(CultureInfo.InvariantCulture) + ".pdf");
        if (!File.Exists(to)) File.Copy(pdf, to, true);
        foreach (var old in Directory.GetFiles(Copies, prefix + "*.pdf"))
            if (old != to)
                try { File.Delete(old); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
        return to;
    }
}

/// Every note, however it began: typed, written by hand, or made from pages. With a course, just that course's.
public sealed class NotesPage : UserControl, ILeave, ISearch
{
    /// Who "Share with Everyone" says a note is from.
    public static Func<string> Who { get; set; } = () => Environment.UserName.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "Me";
    static NotesPage() => NoteShell.Teach();

    private readonly MainWindow main;
    private readonly Settings settings;
    private readonly Vault vault = new(Places.Vault);
    private readonly Course? course;
    private List<VaultNote> all = [];
    private List<VaultNote> shown = [];
    private string words = "", filtered = "", shownAs = "";
    private string? selected;
    private bool ready, filling, dressing, scanning, again, gone;

    // the list
    private readonly ListView list = new() { SelectionMode = ListViewSelectionMode.Single };
    private readonly Dictionary<string, (ListViewItem Item, string Sign)> rows = [];
    private readonly TextBlock count = Ui.Quiet(""), nothing = Ui.Quiet("");
    private readonly ComboBox group = new(), filter = new();
    private readonly List<(string Label, string Key)> filters = [];
    private readonly InfoBar trouble = new() { IsOpen = false, Severity = InfoBarSeverity.Warning };
    private readonly StackPanel empty = new() { Spacing = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed, MaxWidth = 520 };
    private FrameworkElement columns = new Grid();

    // reading pages
    private readonly Grid reading = new() { ChildrenTransitions = [new Microsoft.UI.Xaml.Media.Animation.AddDeleteThemeTransition()] };
    private readonly TextBlock readingTitle = Ui.Strong(""), readingStatus = Ui.Quiet("");
    private readonly ProgressBar readingBar = new() { Maximum = 1 };
    private FrameworkElement? readingCard;
    private Button? getReader, turnInto;
    private string turnOf = "";
    private string? told;   // the reader's problem, as last shown

    // one note
    private readonly Grid detail = new() { RowSpacing = 6, Visibility = Visibility.Collapsed };
    private readonly TextBlock choose = Ui.Quiet("Choose a note");
    private readonly TextBox title = new() { PlaceholderText = "Title", FontSize = 20, BorderThickness = new Thickness(0), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
    private readonly SelectorBar views = new();
    private readonly StackPanel labels = Ui.Row(8);
    private readonly InfoBar remark = new() { IsOpen = false, IsClosable = false }, fault = new() { IsOpen = false, IsClosable = false, Severity = InfoBarSeverity.Warning }, stale = new() { IsOpen = false, IsClosable = false, Severity = InfoBarSeverity.Warning };
    private readonly Button recompile = new(), more = new() { Content = new SymbolIcon(Symbol.More), Padding = new Thickness(8, 6, 8, 6) };
    private readonly ProgressRing spinner = new() { Width = 14, Height = 14, IsActive = false };
    private readonly Grid body = new();
    private readonly Grip grip = new(true);
    private readonly Grid editorHost = new(), pagesHost = new(), padHost = new(), madeHost = new();
    private readonly SourceEditor source = new();
    private readonly ProgressRing waitingRing = new() { Width = 32, Height = 32, IsActive = false, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock noPdf = Ui.Quiet("");
    private readonly PdfMarkup mark;
    private PdfView? made;
    private PadView? pad;
    private double share, dragged;
    private int turn;

    // the editor
    private readonly WebView2 editor = new() { Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) } };
    private readonly Dictionary<string, VaultDoc> docs = [];
    private string? editing;
    private int opened;
    private bool editorStarted, editorLoaded;

    // the source and its PDF
    private VaultNote? sourceNote;
    private VaultDoc? sourceDoc;
    private string kept = "", onDisk = "";   // the source as the editor has it, and as the file had it
    private readonly DispatcherTimer typing = new(), soon = new() { Interval = TimeSpan.FromMilliseconds(400) };
    private string? building, next;
    private readonly Dictionary<string, string> faults = [], remarks = [];
    private FileSystemWatcher? watcher;
    private readonly SemaphoreSlim gate = new(1);

    public string Hint => "Search your notes";

    public NotesPage(MainWindow main, string? notePath, Course? course)
    {
        this.main = main;
        this.course = course;
        settings = main.Library.Settings;
        selected = notePath;
        share = Math.Clamp(settings.Number("split-paperpage", 0.5), 0.2, 0.8);
        mark = new PdfMarkup(main, new PdfView());
        mark.StaleChanged += Stale;

        var left = ListPane();
        var right = DetailPane();
        var split = new Split(settings, "notes", 0.28, 230, 420, left, right);
        columns = split;

        var head = Ui.Head("Notes", course?.Title ?? "", NewButton(), Ui.Button("Upload", () => _ = Upload()), ReadingButton());
        ((StackPanel)head.Children[0]).Children.Add(count);
        ToolTipService.SetToolTip(head, "Drop Markdown, LaTeX, shared notes, photos or PDFs here");

        var middle = new Grid();
        middle.Children.Add(split);
        middle.Children.Add(Empty());

        var whole = new Grid { Padding = new Thickness(24, 14, 24, 16), RowSpacing = 10, AllowDrop = true, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        whole.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        whole.Children.Add(head);
        Grid.SetRow(trouble, 1);
        whole.Children.Add(trouble);
        Grid.SetRow(reading, 2);
        whole.Children.Add(reading);
        Grid.SetRow(middle, 3);
        whole.Children.Add(middle);
        trouble.CloseButtonClick += (_, _) => Reader.Dismiss();
        Reader.Changed += ReaderChanged;
        Reader.Done += ReaderDone;
        whole.DragOver += (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            e.AcceptedOperation = DataPackageOperation.Copy;
            e.DragUIOverride.Caption = "Add to your notes";
        };
        whole.Drop += async (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            try
            {
                var items = await e.DataView.GetStorageItemsAsync();
                await Take([.. items.OfType<Windows.Storage.StorageFile>().Select(f => f.Path)]);
            }
            catch (Exception ex) { Problem("Those files couldn't be added: " + ex.Message); }
        };
        Content = whole;

        typing.Tick += (_, _) => { typing.Stop(); KeepSource(settings.On("autoCompile", true)); };
        source.Edited += () =>
        {
            typing.Stop();
            typing.Interval = TimeSpan.FromSeconds(settings.On("autoCompile", true) ? 0.9 : 0.5);
            typing.Start();
        };
        source.Recompile += () => _ = Now();
        soon.Tick += (_, _) => { soon.Stop(); _ = Rescan(); };
        _ = Start();
    }

    private async Task Start()
    {
        try
        {
            await Task.Run(vault.Prepare);
            var queue = DispatcherQueue;
            void Changed(object sender, FileSystemEventArgs e)
            {
                if (e.Name is { } n && n.StartsWith('.')) return;
                queue.TryEnqueue(() => { if (!gone) { soon.Stop(); soon.Start(); } });
            }
            watcher = new FileSystemWatcher(vault.Root) { IncludeSubdirectories = true, NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite };
            watcher.Changed += Changed;
            watcher.Created += Changed;
            watcher.Deleted += Changed;
            watcher.Renamed += Changed;
            watcher.EnableRaisingEvents = true;
        }
        catch (Exception e) { Places.Log("Watching the notes: " + e.Message); }
        await Rescan();
        ReaderChanged();   // pages may be being read already
    }

    private void Problem(string what)
    {
        trouble.Message = what;
        trouble.ActionButton = what == Reader.NeedsSetup ? Ui.Button("Get the Reader", () => _ = GetReader()) : null;
        trouble.IsOpen = what.Length > 0;
    }

    private Course? CourseOf(VaultNote n) =>
        n.Lesson is { } l && main.Library.Find(l) is { } x ? x.Course : main.Library.Courses.FirstOrDefault(c => c.Title == n.Course);

    // MARK: the list

    private FrameworkElement ListPane()
    {
        foreach (var g in new[] { "Course", "Type", "Tag", "Newest" }) group.Items.Add("By " + (g == "Course" && course is not null ? "lesson" : g.ToLowerInvariant()));
        group.SelectedIndex = Math.Max(0, Array.IndexOf(new[] { "Course", "Type", "Tag", "Newest" }, settings.Text("noteGroup", "Course")));
        group.SelectionChanged += (_, _) =>
        {
            if (group.SelectedIndex < 0) return;
            settings.Set("noteGroup", new[] { "Course", "Type", "Tag", "Newest" }[group.SelectedIndex]);
            Fill();
        };
        filter.SelectionChanged += (_, _) =>
        {
            if (filling || filter.SelectedIndex < 0 || filter.SelectedIndex >= filters.Count) return;
            filtered = filters[filter.SelectedIndex].Key;
            Fill();
        };
        filter.HorizontalAlignment = HorizontalAlignment.Stretch;
        ToolTipService.SetToolTip(filter, "Show only one course, type or tag");

        var options = new Button { Content = new SymbolIcon(Symbol.More), Padding = new Thickness(8, 6, 8, 6) };
        ToolTipService.SetToolTip(options, "Share and open");
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var export = Item("Share All These…", () => _ = Export(shown.ToList()));
            export.IsEnabled = shown.Count > 0;
            menu.Items.Add(export);
            var shelf = Sharing.Shelf(NoteShell.Shared);
            if (shelf.Count > 0)
            {
                var sub = new MenuFlyoutSubItem { Text = "Shared on This PC" };
                foreach (var f in shelf) sub.Items.Add(Item(System.IO.Path.GetFileNameWithoutExtension(f), () => _ = Bring([f])));
                menu.Items.Add(sub);
            }
            menu.Items.Add(Item("Open Vault in Obsidian", () => _ = NoteShell.Obsidian(vault.Root)));
        };
        options.Flyout = menu;

        var top = new Grid { ColumnSpacing = 6 };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.Children.Add(group);
        Grid.SetColumn(filter, 1);
        top.Children.Add(filter);
        Grid.SetColumn(options, 2);
        top.Children.Add(options);

        list.SelectionChanged += (_, _) =>
        {
            if (filling || list.SelectedItem is not ListViewItem { Tag: string rel } || rel == selected) return;
            selected = rel;
            _ = Open();
        };

        var pane = new Grid { RowSpacing = 8 };
        pane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        pane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        pane.Children.Add(top);
        Grid.SetRow(list, 1);
        pane.Children.Add(list);
        Grid.SetRow(nothing, 1);
        nothing.HorizontalAlignment = HorizontalAlignment.Center;
        nothing.VerticalAlignment = VerticalAlignment.Center;
        nothing.IsHitTestVisible = false;
        pane.Children.Add(nothing);
        return pane;
    }

    private static MenuFlyoutItem Item(string text, Action click)
    {
        var i = new MenuFlyoutItem { Text = text };
        i.Click += (_, _) => click();
        return i;
    }

    public void Search(string typed)
    {
        words = typed;
        Fill();
    }

    private List<VaultNote> Mine => [.. all.Where(n => (CourseOf(n) is var c && (course is null || c?.Id == course.Id) && (c is null || !main.Library.Shut(c))))];

    private List<(string Name, List<VaultNote> Notes)> Groups()
    {
        var by = new[] { "Course", "Type", "Tag", "Newest" }[Math.Max(0, group.SelectedIndex)];
        if (by == "Newest") return shown.Count == 0 ? [] : [("", shown)];
        if (by == "Tag")
            return [.. shown.SelectMany(n => (n.Tags.Count == 0 ? [""] : n.Tags).Select(t => (Tag: t, Note: n))).GroupBy(x => x.Tag)
                .OrderBy(g => g.Key.Length == 0 ? 1 : 0).ThenBy(g => g.Key, StringComparer.CurrentCulture)
                .Select(g => (g.Key.Length == 0 ? "No tags" : "#" + g.Key, g.Select(x => x.Note).ToList()))];
        if (by == "Course" && course is not null)
            return [.. shown.GroupBy(n => n.Lesson is { } l && main.Library.Find(l) is { } x ? x.Lesson.Title : "The whole course")
                .OrderBy(g => g.Key == "The whole course" ? 0 : 1).ThenBy(g => g.Key, StringComparer.CurrentCulture)
                .Select(g => (g.Key, g.ToList()))];
        var other = by == "Type" ? "Not sorted yet" : "Your own";
        return [.. shown.GroupBy(n => (by == "Type" ? n.Kind : n.Course) ?? other)
            .OrderBy(g => g.Key == other ? 1 : 0).ThenBy(g => g.Key, StringComparer.CurrentCulture)
            .Select(g => (g.Key, g.ToList()))];
    }

    private static string Ago(DateTime utc)
    {
        var s = (DateTime.UtcNow - utc).TotalSeconds;
        var day = utc.ToLocalTime().Date;
        return s < 60 ? "just now" : s < 3600 ? $"{(int)(s / 60)} min ago" : day == DateTime.Today ? $"{(int)(s / 3600)} h ago"
            : day == DateTime.Today.AddDays(-1) ? "yesterday" : s < 7 * 86400 ? $"{(int)(DateTime.Today - day).TotalDays} days ago"
            : day.ToString(day.Year == DateTime.Today.Year ? "d MMM" : "d MMM yyyy", CultureInfo.CurrentCulture);
    }

    private static string Glyph(VaultNote n) => n.Written ? "\uE70F" : n.Original ? "\uE722" : n.Latex ? "\uE8EF" : "\uE8A5";

    private UIElement Row(VaultNote n, bool showKind)
    {
        var words = new StackPanel { Spacing = 2 };
        words.Children.Add(new TextBlock { Text = n.Title, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis });
        words.Children.Add(new TextBlock
        {
            Text = n.Unread ? n.Written ? "Handwriting" : "Pages" : n.Preview.Length == 0 ? "Empty" : n.Preview,
            Opacity = 0.68, FontSize = 12.5, TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis,
        });
        var line = Ui.Row(6);
        if (showKind && n.Kind is { } k)
            line.Children.Add(new Border { Child = new TextBlock { Text = k, FontSize = 11 }, Padding = new Thickness(6, 1, 6, 1), CornerRadius = new CornerRadius(8), Background = Tint() });
        line.Children.Add(new TextBlock { Text = Ago(n.Changed), FontSize = 11, Opacity = 0.55, VerticalAlignment = VerticalAlignment.Center });
        words.Children.Add(line);
        var row = new Grid { ColumnSpacing = 10, Padding = new Thickness(0, 7, 0, 7) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new FontIcon { Glyph = Glyph(n), FontSize = 15, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
        Grid.SetColumn(words, 1);
        row.Children.Add(words);
        return row;
    }

    private static Brush Tint() => new SolidColorBrush(Theme.Current.Id == "system"
        ? Windows.UI.Color.FromArgb(46, 110, 130, 180) : Theme.Rgb(Theme.Current.Accent, 60));

    private void Filters()
    {
        var mine = Mine;
        var want = new List<(string Label, string Key)> { ("All notes", "") };
        if (course is null) want.AddRange(mine.Select(n => n.Course).OfType<string>().Distinct().Order().Select(c => (c, "c:" + c)));
        want.AddRange(mine.Select(n => n.Kind).OfType<string>().Distinct().Order().Select(k => (k, "k:" + k)));
        want.AddRange(mine.SelectMany(n => n.Tags).Distinct().Order().Select(t => ("#" + t, "t:" + t)));
        if (want.All(w => w.Key != filtered)) filtered = "";
        var chosen = want.FindIndex(w => w.Key == filtered);
        if (want.SequenceEqual(filters) && filter.SelectedIndex == chosen) return;
        filters.Clear();
        filters.AddRange(want);
        filter.Items.Clear();
        foreach (var f in filters) filter.Items.Add(f.Label);
        filter.SelectedIndex = chosen;
    }

    private void Fill()
    {
        if (!ready) return;
        filling = true;
        try
        {
            var mine = Mine;
            Filters();
            shown = [.. mine.Where(n => (words.Length == 0 || Vault.Matches(n, words)) && filtered switch
            {
                "" => true,
                var f when f.StartsWith("c:", StringComparison.Ordinal) => n.Course == f[2..],
                var f when f.StartsWith("k:", StringComparison.Ordinal) => n.Kind == f[2..],
                var f => n.Tags.Contains(f[2..]),
            })];
            count.Text = mine.Count == 1 ? "1 note" : $"{mine.Count} notes";
            var showKind = group.SelectedIndex != 1;
            var want = new List<ListViewItem>();
            var used = new HashSet<string>();
            ListViewItem? chosen = null;
            foreach (var (name, notes) in Groups())
            {
                if (name.Length > 0)
                {
                    var key = "h\n" + name;
                    if (!rows.TryGetValue(key, out var h))
                        rows[key] = h = (new ListViewItem { Content = new TextBlock { Text = name, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Opacity = 0.75, TextWrapping = TextWrapping.Wrap }, IsHitTestVisible = false, IsTabStop = false, MinHeight = 30 }, name);
                    used.Add(key);
                    want.Add(h.Item);
                }
                foreach (var n in notes)
                {
                    var key = name + "\n" + n.Rel;
                    var sign = n.Signature + showKind + Ago(n.Changed);
                    if (!rows.TryGetValue(key, out var r))
                    {
                        var item = new ListViewItem { Tag = n.Rel, HorizontalContentAlignment = HorizontalAlignment.Stretch };
                        rows[key] = r = (item, "");
                    }
                    if (r.Sign != sign)
                    {
                        r.Item.Content = Row(n, showKind);
                        r.Item.ContextFlyout = Context(n);
                        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(r.Item, n.Title);
                        rows[key] = (r.Item, sign);
                    }
                    used.Add(key);
                    want.Add(r.Item);
                    if (n.Rel == selected) chosen ??= r.Item;
                }
            }
            for (var i = 0; i < want.Count; i++)
            {
                if (i < list.Items.Count && ReferenceEquals(list.Items[i], want[i])) continue;
                var at = list.Items.IndexOf(want[i]);
                if (at >= 0) list.Items.RemoveAt(at);
                list.Items.Insert(i, want[i]);
            }
            while (list.Items.Count > want.Count) list.Items.RemoveAt(list.Items.Count - 1);
            foreach (var key in rows.Keys.Where(k => !used.Contains(k)).ToList()) rows.Remove(key);
            list.SelectedItem = chosen;
            nothing.Text = shown.Count == 0 && mine.Count > 0 ? words.Length > 0 ? $"Nothing for “{words}”" : "No notes like that" : "";
            empty.Visibility = mine.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            columns.Visibility = mine.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        }
        finally { filling = false; }
    }

    private MenuFlyout Context(VaultNote n)
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var link = new MenuFlyoutSubItem { Text = "Lesson or Course" };
            LinkItems(link.Items, n);
            menu.Items.Add(link);
            var kinds = new MenuFlyoutSubItem { Text = "Type" };
            foreach (var k in VaultNote.Kinds)
            {
                var t = new ToggleMenuFlyoutItem { Text = k, IsChecked = n.Kind == k };
                t.Click += (_, _) => Classify(n, new() { ["type"] = t.IsChecked ? k : null });
                kinds.Items.Add(t);
            }
            menu.Items.Add(kinds);
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Item("Share Note…", () => _ = Export([n])));
            menu.Items.Add(Item("Open in Obsidian", () => _ = NoteShell.Obsidian(vault.Full(n.Rel))));
            menu.Items.Add(Item("Show in Explorer", () => NoteShell.Reveal(vault.Full(n.Rel))));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(Item("Move to Recycle Bin", () => _ = Trash(n)));
        };
        menu.Items.Add(new MenuFlyoutItem { Text = "…" });   // so that it opens; filled in as it does
        return menu;
    }

    /// The courses and their lessons, to link a note to.
    private void LinkItems(IList<MenuFlyoutItemBase> items, VaultNote n)
    {
        foreach (var c in main.Library.Courses)
        {
            var one = new MenuFlyoutSubItem { Text = c.Title };
            one.Items.Add(Item("The Whole Course", () => Link(n, null, c)));
            one.Items.Add(new MenuFlyoutSeparator());
            foreach (var s in c.Sections)
            {
                var part = new MenuFlyoutSubItem { Text = s.Title };
                foreach (var l in s.Lessons) part.Items.Add(Item(l.Title, () => Link(n, l, c)));
                one.Items.Add(part);
            }
            items.Add(one);
        }
        if (n.Lesson is not null || n.Course is not null)
        {
            items.Add(new MenuFlyoutSeparator());
            items.Add(Item("Unlink", () => Link(n, null, null)));
        }
    }

    private void Link(VaultNote n, Lesson? l, Course? c) =>
        Change(() => vault.Link(n, l?.Id, c?.Title));
    private void Classify(VaultNote n, Dictionary<string, string?> set) => Change(() => vault.Classify(n, set));

    private async void Change(Action what)
    {
        try
        {
            await Flush();   // so that what's being typed isn't taken for a clash
            what();
        }
        catch (IOException e) { Problem("This note couldn't be changed: " + e.Message); }
        catch (UnauthorizedAccessException e) { Problem("This note couldn't be changed: " + e.Message); }
        await Rescan();
    }

    private UIElement Empty()
    {
        var head = Ui.Heading(course is null ? "Notes, however you take them" : "No notes for this course yet");
        var about = Ui.Quiet("Type them, write them with a pen, or bring in Markdown, LaTeX, shared notes, photos and PDFs. Everything stays on this PC, in your Obsidian vault.");
        head.TextAlignment = about.TextAlignment = TextAlignment.Center;
        var buttons = Ui.Row(8, Ui.Button("Type", () => _ = NewTyped(), true), Ui.Button("Write by Hand", () => _ = NewHandwritten()),
            Ui.Button("LaTeX", () => _ = NewLatex()), Ui.Button("Upload", () => _ = Upload()));
        getReader = Ui.Button("Get the Reader", () => _ = GetReader());
        getReader.Visibility = Reader.Ready ? Visibility.Collapsed : Visibility.Visible;
        buttons.Children.Add(getReader);
        buttons.HorizontalAlignment = HorizontalAlignment.Center;
        empty.Children.Add(head);
        empty.Children.Add(about);
        empty.Children.Add(buttons);
        return empty;
    }

    private Button NewButton()
    {
        var menu = new MenuFlyout();
        menu.Items.Add(Item("Typed Note", () => _ = NewTyped()));
        menu.Items.Add(Item("Handwritten Note", () => _ = NewHandwritten()));
        menu.Items.Add(Item("LaTeX Note", () => _ = NewLatex()));
        var b = new Button { Content = "New Note", Flyout = menu };
        b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        return b;
    }

    // MARK: finding and opening

    private async Task Rescan()
    {
        if (gone) return;
        if (scanning) { again = true; return; }
        scanning = true;
        try
        {
            do
            {
                again = false;
                var found = await Task.Run(vault.Scan);
                if (gone) return;
                all = found;
                ready = true;
            } while (again);
        }
        catch (Exception e) { Places.Log("Reading the notes: " + e.Message); }
        finally { scanning = false; }
        if (gone) return;
        Fill();
        if (selected is null || Mine.All(n => n.Rel != selected))
        {
            selected = Groups().FirstOrDefault().Notes?.FirstOrDefault()?.Rel;
            Fill();
        }
        await Open();
    }

    private VaultNote? Current => selected is null ? null : Mine.FirstOrDefault(n => n.Rel == selected);

    private static List<(string Id, string Label)> ViewsFor(VaultNote n)
    {
        if (n.Unread) return n.Written ? [("Pad", "Pad")] : [("Original", "Pages")];
        var v = new List<(string, string)> { ("Edit", n.Latex ? "LaTeX" : "Edit") };
        if (!n.Latex) v.Add(("Source", "Source"));
        if (n.Original) v.Add(("Original", "Compare"));
        if (n.Written) v.Add(("Pad", "Pad"));
        v.Add(("PDF", "PDF"));
        return v;
    }

    private string View(VaultNote n)
    {
        var list = ViewsFor(n);
        var want = settings.Text("noteView", "Edit");
        return list.Any(v => v.Id == want) ? want : list[0].Id;
    }

    private bool IsTypeset(VaultNote n)
    {
        var view = View(n);
        var isSource = n.Latex ? view == "Edit" : view == "Source";
        return !n.Unread && (isSource || view == "PDF" || (n.Latex && view == "Original"));
    }

    /// Shows the selected note, changing only what is different from what's already on screen.
    private async Task Open()
    {
        await gate.WaitAsync();
        try
        {
            if (gone) return;
            var n = Current;
            if (n is null)
            {
                await CloseViews();
                detail.Visibility = Visibility.Collapsed;
                choose.Visibility = Visibility.Visible;
                return;
            }
            detail.Visibility = Visibility.Visible;
            choose.Visibility = Visibility.Collapsed;
            Dress(n);
            var view = View(n);
            var now = string.Join("|", n.Rel, view, n.Latex, n.Unread);
            if (now != shownAs)
            {
                await CloseViews();
                shownAs = now;
                await Show(n, view);
            }
            else await Refresh(n, view);
        }
        catch (Exception e) { Places.Log("Showing a note: " + e); }
        finally { gate.Release(); }
    }

    /// Saves and lets go of whatever is showing a note.
    private async Task CloseViews()
    {
        if (shownAs.Length == 0) return;
        await Flush();
        shownAs = "";
        turn++;
        sourceNote = null;
        sourceDoc = null;
        editing = null;
        pad?.Discard();   // it has just been saved; a late save mustn't bring back a note that has moved
        pad = null;
        padHost.Children.Clear();
        mark.Hide();
        pagesHost.Children.Clear();
        if (made is not null) { made.Close(); madeHost.Children.Remove(made); made = null; }
        editor.Opacity = 0;
        stale.IsOpen = false;
    }

    private async Task Show(VaultNote n, string view)
    {
        var typeset = IsTypeset(n);
        mark.Button.Visibility = recompile.Visibility = typeset ? Visibility.Visible : Visibility.Collapsed;
        mark.Bar.Visibility = typeset && mark.On ? Visibility.Visible : Visibility.Collapsed;
        switch (view)
        {
            case "Pad":
                pad = new PadView(vault.Full(n.Base + ".ink"));
                padHost.Children.Add(pad);
                Lay(padHost, null);
                break;
            case "PDF":
                Lay(madeHost, null);
                await Made(n);
                break;
            case "Original":
                Pages(n);
                if (n.Unread) Lay(pagesHost, null);
                else if (n.Latex)
                {
                    Lay(pagesHost, madeHost);
                    await Made(n);
                }
                else
                {
                    Lay(pagesHost, editorHost);
                    await Words(n);
                }
                break;
            case "Edit" when !n.Latex:
                Lay(editorHost, null);
                await Words(n);
                break;
            default:
                Source(n);
                Lay(source, madeHost);
                if (n.Latex) source.ToNotes();
                await Made(n);
                break;
        }
        Tell();
    }

    /// The same note and view: bring in what changed on disk.
    private async Task Refresh(VaultNote n, string view)
    {
        if (editorHost.Visibility == Visibility.Visible && !n.Latex && !n.Unread) await Words(n);
        if (sourceNote is not null && source.Value == kept && SourceText(n) != onDisk) Source(n);
        if (view == "Original" && pagesHost.Tag is long seen && File.Exists(vault.Full(n.Base + " (original).pdf"))
            && File.GetLastWriteTimeUtc(vault.Full(n.Base + " (original).pdf")).Ticks != seen) Pages(n);
        Tell();
    }

    private void Lay(FrameworkElement one, FrameworkElement? two)
    {
        foreach (var e in new FrameworkElement[] { editorHost, pagesHost, padHost, madeHost, source })
        {
            var on = e == one || e == two;
            e.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (!on) continue;
            Grid.SetColumn(e, e == one ? 0 : 2);
            Grid.SetColumnSpan(e, two is null ? 3 : 1);
        }
        grip.Visibility = two is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Pages(VaultNote n)
    {
        var original = vault.Full(n.Base + " (original).pdf");
        pagesHost.Children.Clear();
        pagesHost.Tag = null;
        if (!File.Exists(original)) { pagesHost.Children.Add(Ui.Quiet("The original pages are missing.")); return; }
        try
        {
            var view = new PdfView();
            pagesHost.Tag = File.GetLastWriteTimeUtc(original).Ticks;
            pagesHost.Children.Add(view);
            _ = view.Load(NoteShell.Copy(original), null);
        }
        catch (IOException e) { Places.Log("The original pages: " + e.Message); }
        if (!n.Unread) return;
        turnInto = Ui.Button("Turn into Text", () => ReadAgain(n, null), true);
        turnOf = n.Rel;
        turnInto.HorizontalAlignment = HorizontalAlignment.Center;
        turnInto.VerticalAlignment = VerticalAlignment.Bottom;
        turnInto.Margin = new Thickness(20);
        pagesHost.Children.Add(turnInto);
        Offer();
    }

    private void Source(VaultNote n)
    {
        sourceNote = n;
        source.Markdown = !n.Latex;
        sourceDoc = n.Latex ? null : new VaultDoc(vault, n.Rel);
        onDisk = sourceDoc?.Known ?? SourceText(n);
        source.Load(onDisk);
        kept = source.Value;
    }

    private string SourceText(VaultNote n) =>
        n.Latex ? Vault.Read(vault.Full(n.Base + ".tex")) : Note.Split(Vault.Read(vault.Full(n.Rel))).Body;

    // MARK: the PDF

    /// Shows the note's PDF, making it first if it's older than the text.
    private async Task Made(VaultNote n)
    {
        if (File.Exists(vault.Pdf(n, NoteShell.Pdfs))) await ShowPdf(n);
        if (vault.Stale(n, NoteShell.Pdfs) && building != n.Rel) Compile(n);
        Tell();
    }

    /// Puts the newest PDF on screen, over the old one, keeping your place.
    private async Task ShowPdf(VaultNote n)
    {
        var pdf = vault.Pdf(n, NoteShell.Pdfs);
        if (!File.Exists(pdf)) return;
        var mine = turn;
        var copy = await Task.Run(() => NoteShell.Copy(pdf));
        if (mine != turn || gone) return;
        var view = new PdfView { Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) } };
        madeHost.Children.Add(view);
        await view.Load(copy, made?.Page);
        if (mine != turn || gone) { view.Close(); madeHost.Children.Remove(view); return; }
        var old = made;
        mark.Attach(view);
        made = view;
        view.Opacity = 1;
        await mark.Open(copy, vault.Full(n.Base + " (on the PDF).ink"), n.Title, true);
        if (old is null) return;
        await Task.Delay(260);
        old.Close();
        madeHost.Children.Remove(old);
    }

    private async void Compile(VaultNote n)
    {
        if (Reader.Current?.Rel == n.Rel) return;   // the reader is writing it, and makes its PDF itself
        var tectonic = NoteShell.Tool("tectonic");
        if (tectonic is null)
        {
            faults[n.Rel] = Typeset.NoTectonic;
            Tell();
            return;
        }
        if (building is not null)
        {
            next = n.Rel;   // made again afterwards, with the latest text
            return;
        }
        building = n.Rel;
        Tell();
        (string? Error, string? Note) result;
        try
        {
            var md = vault.Full(n.Rel);
            var tex = vault.Full(n.Base + ".tex");
            var pdf = vault.Pdf(n, NoteShell.Pdfs);
            var root = vault.Root;
            result = await Task.Run(() => n.Latex ? Typeset.Build(tectonic, tex) : Typeset.Pdf(tectonic, md, pdf, root));
        }
        catch (Exception e) { result = (e.Message, null); }
        building = null;
        if (result.Error is null)
        {
            faults.Remove(n.Rel);
            if (result.Note is { } note) remarks[n.Rel] = note; else remarks.Remove(n.Rel);
        }
        else faults[n.Rel] = result.Error;
        if (gone) return;
        if (result.Error is null && selected == n.Rel && madeHost.Visibility == Visibility.Visible)
        {
            try { await ShowPdf(n); }
            catch (Exception e) { Places.Log("Showing the new PDF: " + e.Message); }
        }
        Tell();
        if (next is { } rel)
        {
            next = null;
            if (all.FirstOrDefault(x => x.Rel == rel) is { } waiting) Compile(waiting);
        }
    }

    /// Says how the PDF is getting on.
    private void Tell()
    {
        var n = Current;
        var busy = n is not null && building == n.Rel;
        spinner.IsActive = busy;
        recompile.IsEnabled = !busy;
        string? problem = null;
        if (n is not null) faults.TryGetValue(n.Rel, out problem);
        var typeset = n is not null && IsTypeset(n);
        fault.Message = problem is null ? "" : made is null ? problem : problem + ". The PDF is from before this change.";
        fault.IsOpen = typeset && problem is not null;
        var line = n is { Latex: true } && problem is not null && Regex.Match(problem, @"^Line (\d+):") is { Success: true } m ? int.Parse(m.Groups[1].Value) : (int?)null;
        source.Fault(line);
        string? said = null;
        if (n is not null)
        {
            var both = string.Join(" ", new[] { Reader.Remarks.GetValueOrDefault(n.Rel), remarks.GetValueOrDefault(n.Rel) }.OfType<string>());
            if (both.Length > 0) said = both;
        }
        remark.Message = said ?? "";
        remark.IsOpen = said is not null;
        waitingRing.IsActive = typeset && made is null && problem is null;
        noPdf.Text = typeset && made is null && problem is not null ? "No PDF yet" : "";
    }

    private void Stale()
    {
        var pages = mark.Stale.Select(p => (p + 1).ToString()).ToList();
        if (pages.Count == 0) { stale.IsOpen = false; return; }
        var many = pages.Count > 1;
        var list = many ? string.Join(", ", pages.Take(pages.Count - 1)) + " and " + pages[^1] : pages[0];
        stale.Message = $"The text under your ink on page{(many ? "s" : "")} {list} changed in the last recompile, so those marks may be out of date.";
        var clear = Ui.Button($"Clear {(many ? "Those Pages" : "That Page")}", mark.Wipe);
        ToolTipService.SetToolTip(clear, "Removes the ink there. You can undo it");
        var fine = Ui.Button("Still Fine", mark.Accept, true);
        ToolTipService.SetToolTip(fine, "Keep the ink where it is and stop warning about this change");
        var buttons = Ui.Row(8, clear, fine);
        buttons.Margin = new Thickness(0, 0, 0, 10);
        stale.Content = buttons;
        stale.IsOpen = true;
    }

    // MARK: the rich editor

    private static string Quoted(string s) => JsonSerializer.Serialize(s);

    /// Puts a Markdown note in the editor, or brings it up to date.
    private async Task Words(VaultNote n)
    {
        if (editing is { } key && docs.TryGetValue(key, out var doc) && doc.Rel == n.Rel)
        {
            var path = vault.Full(doc.Rel);
            if (File.Exists(path) && Note.Split(File.ReadAllText(path)).Body != doc.Known)
            {
                await Flush();   // anything just typed goes into a copy, so neither is lost
                if (doc.Rel == n.Rel && doc.Refresh()) await Send(key, doc);
            }
            return;
        }
        var fresh = new VaultDoc(vault, n.Rel);
        editing = "n" + (++opened).ToString(CultureInfo.InvariantCulture);
        docs[editing] = fresh;
        if (!editorStarted) await StartEditor();
        else await Send(editing, fresh);
    }

    private async Task Send(string key, VaultDoc doc)
    {
        if (!editorLoaded || editor.CoreWebView2 is not { } core) return;
        var slash = doc.Rel.LastIndexOf('/');
        await core.ExecuteScriptAsync($"note.open({Quoted(key)},{Quoted(doc.Known)},{Quoted(slash < 0 ? "" : doc.Rel[..slash])})");
    }

    private async Task StartEditor()
    {
        editorStarted = true;
        try
        {
            editor.DefaultBackgroundColor = Theme.Current.Id == "system" ? Microsoft.UI.Colors.Transparent : Theme.Rgb(Theme.Current.Page);
            await editor.EnsureCoreWebView2Async();
            if (gone) return;
            var core = editor.CoreWebView2;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Profile.PreferredColorScheme = Theme.Current.Dark switch
            {
                true => CoreWebView2PreferredColorScheme.Dark,
                false => CoreWebView2PreferredColorScheme.Light,
                _ => CoreWebView2PreferredColorScheme.Auto,
            };
            core.SetVirtualHostNameToFolderMapping("editor.courseware", System.IO.Path.Combine(Places.App, "web", "editor"), CoreWebView2HostResourceAccessKind.Allow);
            // pictures are served by hand: one may be beside the note, or named from the top of the vault
            core.AddWebResourceRequestedFilter("https://vault.courseware/*", CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += Picture;
            // The editor is the Mac app's. This gives it the same way to talk to us as it has there.
            await core.AddScriptToExecuteOnDocumentCreatedAsync(
                "window.notePictures='https://vault.courseware/';window.webkit={messageHandlers:{note:{postMessage:m=>window.chrome.webview.postMessage(JSON.stringify(m))}}};");
            core.WebMessageReceived += (_, a) => Message(a.TryGetWebMessageAsString());
            core.NewWindowRequested += (_, a) => a.Handled = true;
            editor.Source = new Uri("https://editor.courseware/index.html");
        }
        catch (Exception e)
        {
            Places.Log("Notes: " + e);
            Problem("The note editor couldn't start. The Source view still works.");
        }
    }

    private async void Picture(CoreWebView2 core, CoreWebView2WebResourceRequestedEventArgs a)
    {
        var deferral = a.GetDeferral();
        try
        {
            var address = new Uri(a.Request.Uri);
            var other = address.Query.StartsWith("?alt=", StringComparison.Ordinal) ? Uri.UnescapeDataString(address.Query[5..]) : null;
            var file = vault.PictureFile(Uri.UnescapeDataString(address.AbsolutePath.TrimStart('/')), other);
            if (file is null) { a.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", ""); return; }
            var kind = System.IO.Path.GetExtension(file).ToLowerInvariant() switch
            {
                ".jpg" or ".jpeg" => "image/jpeg", ".gif" => "image/gif", ".svg" => "image/svg+xml", ".webp" => "image/webp", _ => "image/png",
            };
            var bytes = await File.ReadAllBytesAsync(file);
            var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                writer.DetachStream();
            }
            stream.Seek(0);
            a.Response = core.Environment.CreateWebResourceResponse(stream, 200, "OK", "Content-Type: " + kind);
        }
        catch (Exception e) { Places.Log("A picture in a note: " + e.Message); }
        finally { deferral.Complete(); }
    }

    private async void Message(string json)
    {
        try
        {
            using var m = JsonDocument.Parse(json);
            var r = m.RootElement;
            if (r.TryGetProperty("loaded", out _))
            {
                editorLoaded = true;
                var css = Theme.Current.EditorCss;
                if (css.Length > 0) await editor.CoreWebView2.ExecuteScriptAsync($"note.theme({Quoted(css)})");
                if (editing is { } key && docs.TryGetValue(key, out var doc)) await Send(key, doc);
            }
            else if (r.TryGetProperty("ready", out var which))
            {
                if (which.GetString() == editing) editor.Opacity = 1;
            }
            else if (r.TryGetProperty("text", out var text))
            {
                if (r.TryGetProperty("id", out var id) && id.GetString() is { } i && docs.TryGetValue(i, out var doc)) Save(doc, text.GetString() ?? "");
            }
            else if (r.TryGetProperty("image", out var ask))
            {
                var number = ask.GetInt32();
                string? path = null;
                if (r.TryGetProperty("data", out var data) && data.GetString() is { } d)
                {
                    var name = r.TryGetProperty("name", out var x) ? x.GetString() ?? "Image.png" : "Image.png";
                    path = vault.Attach(Convert.FromBase64String(d), name);
                }
                await editor.CoreWebView2.ExecuteScriptAsync($"note.image({number},{(path is null ? "null" : Quoted(path))})");
            }
            else if (r.TryGetProperty("link", out var link) && link.GetString() is { } href) Follow(href);
        }
        catch (Exception e) { Places.Log("From the editor: " + e.Message); }
    }

    private void Follow(string href)
    {
        if (!Uri.TryCreate(href, UriKind.Absolute, out var address)) return;
        if (address.Scheme == "courseware")
        {
            if (address.Host != "lesson") return;
            var lesson = Uri.UnescapeDataString(address.AbsolutePath.TrimStart('/'));
            double? at = address.Query.StartsWith("?t=", StringComparison.Ordinal) && double.TryParse(address.Query[3..], NumberStyles.Float, CultureInfo.InvariantCulture, out var t) ? t : null;
            if (main.Library.Find(lesson) is { } found) main.Open(found.Course, found.Lesson, at);
        }
        else if (address.Scheme is "http" or "https" or "mailto" or "obsidian") _ = Launcher.LaunchUriAsync(address);
    }

    private void Save(VaultDoc doc, string text)
    {
        try { doc.Save(text); }
        catch (IOException e) { Problem("This note couldn't be saved: " + e.Message); }
        catch (UnauthorizedAccessException e) { Problem("This note couldn't be saved: " + e.Message); }
    }

    /// Puts on disk everything that's been typed or written, including in the last moment.
    private async Task Flush()
    {
        KeepSource(false);
        pad?.Save();
        mark.Save();
        if (!editorLoaded || editing is not { } key || !docs.TryGetValue(key, out var doc) || editor.CoreWebView2 is not { } core) return;
        try
        {
            var typed = await core.ExecuteScriptAsync("window.note&&window.note.save()");
            if (typed != "null" && JsonSerializer.Deserialize<string>(typed) is { } text) Save(doc, text);
        }
        catch (Exception e) { Places.Log("Saving a note: " + e.Message); }
    }

    private void KeepSource(bool build)
    {
        typing.Stop();
        if (sourceNote is not { } n) return;
        var text = source.Value;
        if (text == kept) return;
        kept = onDisk = text;
        try
        {
            if (n.Latex) Vault.Write(vault.Full(n.Base + ".tex"), text);
            else if (sourceDoc is not null)
            {
                sourceDoc.Save(text);
                if (sourceDoc.Rel != n.Rel) { selected = sourceDoc.Rel; shownAs = string.Join("|", sourceDoc.Rel, "Source", false, false); sourceNote = n with { Rel = sourceDoc.Rel }; }
            }
        }
        catch (IOException e) { Problem("This note couldn't be saved: " + e.Message); return; }
        catch (UnauthorizedAccessException e) { Problem("This note couldn't be saved: " + e.Message); return; }
        if (build) Compile(sourceNote);
    }

    /// Recompile: save, then make the PDF again.
    private async Task Now()
    {
        if (Current is not { } n) return;
        await Flush();
        Compile(n);
    }

    // MARK: the bar

    private FrameworkElement DetailPane()
    {
        var label = Ui.Row(6, new Grid { Width = 16, Height = 16 }, new TextBlock { Text = "Recompile" });
        var icon = (Grid)label.Children[0];
        var arrows = new FontIcon { Glyph = "\uE72C", FontSize = 14 };
        icon.Children.Add(arrows);
        icon.Children.Add(spinner);
        spinner.RegisterPropertyChangedCallback(ProgressRing.IsActiveProperty, (_, _) => arrows.Opacity = spinner.IsActive ? 0 : 1);
        recompile.Content = label;
        recompile.Click += (_, _) => _ = Now();
        var key = new KeyboardAccelerator { Key = VirtualKey.R, Modifiers = VirtualKeyModifiers.Control };
        key.Invoked += (sender, a) => { a.Handled = true; _ = Now(); };
        recompile.KeyboardAccelerators.Add(key);
        var tip = new MenuFlyout();
        var auto = new ToggleMenuFlyoutItem { Text = "Recompile as I Type" };
        tip.Opening += (_, _) => auto.IsChecked = settings.On("autoCompile", true);
        auto.Click += (_, _) => settings.Set("autoCompile", auto.IsChecked);
        tip.Items.Add(auto);
        recompile.ContextFlyout = tip;
        ToolTipService.SetToolTip(recompile, "Make the PDF again (Ctrl+R). Right-click to recompile as you type");

        var menu = new MenuFlyout();
        menu.Opening += (_, _) => More(menu);
        menu.Items.Add(new MenuFlyoutItem { Text = "…" });
        more.Flyout = menu;
        ToolTipService.SetToolTip(more, "More");

        title.KeyDown += (sender, e) => { if (e.Key == VirtualKey.Enter) { e.Handled = true; _ = Rename(); } };
        title.LostFocus += (_, _) => _ = Rename();

        views.SelectionChanged += (_, _) =>
        {
            if (dressing || views.SelectedItem?.Tag is not string id) return;
            settings.Set("noteView", id);
            _ = Open();
        };

        var top = new Grid { ColumnSpacing = 8 };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.Children.Add(title);
        var actions = Ui.Row(6, mark.Button, recompile, more);
        Grid.SetColumn(actions, 1);
        top.Children.Add(actions);

        grip.Visibility = Visibility.Collapsed;
        var one = new ColumnDefinition { Width = new GridLength(share, GridUnitType.Star) };
        var two = new ColumnDefinition { Width = new GridLength(1 - share, GridUnitType.Star) };
        body.ColumnDefinitions.Add(one);
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.ColumnDefinitions.Add(two);
        Grid.SetColumn(grip, 1);
        var start = 0.0;
        grip.Began += () => start = one.ActualWidth;
        grip.Moved += d =>
        {
            var room = body.ActualWidth - Grip.Wide;
            if (room <= 360) return;
            var at = Math.Clamp(start + d, 180, room - 180);
            one.Width = new GridLength(at, GridUnitType.Star);
            two.Width = new GridLength(room - at, GridUnitType.Star);
            dragged = at / room;
        };
        grip.Done += () => { if (dragged > 0) settings.Set("split-paperpage", share = dragged); };
        grip.Reset += () =>
        {
            one.Width = two.Width = new GridLength(1, GridUnitType.Star);
            settings.Set("split-paperpage", share = 0.5);
        };

        editorHost.Children.Add(editor);
        noPdf.HorizontalAlignment = HorizontalAlignment.Center;
        noPdf.VerticalAlignment = VerticalAlignment.Center;
        madeHost.Children.Add(waitingRing);
        madeHost.Children.Add(noPdf);
        foreach (var e in new FrameworkElement[] { editorHost, pagesHost, padHost, madeHost, source, grip })
        {
            if (e != grip) e.Visibility = Visibility.Collapsed;
            body.Children.Add(e);
        }

        var under = Ui.Column(4, fault, remark, stale, mark.Bar);
        under.ChildrenTransitions = null;
        foreach (var row in new[] { GridLength.Auto, GridLength.Auto, GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star) })
            detail.RowDefinitions.Add(new RowDefinition { Height = row });
        FrameworkElement[] parts = [top, views, PenBar.Sideways(labels), under, body];
        for (var i = 0; i < parts.Length; i++)
        {
            Grid.SetRow(parts[i], i);
            detail.Children.Add(parts[i]);
        }

        choose.HorizontalAlignment = HorizontalAlignment.Center;
        choose.VerticalAlignment = VerticalAlignment.Center;
        var pane = new Grid();
        pane.Children.Add(choose);
        pane.Children.Add(detail);
        return pane;
    }

    /// The title, the views there are, and what the note is filed under.
    private void Dress(VaultNote n)
    {
        dressing = true;
        try
        {
            if (title.FocusState == FocusState.Unfocused || title.Tag as string != n.Rel) title.Text = n.Title;
            title.Tag = n.Rel;
            var want = ViewsFor(n);
            var now = string.Join("|", want.Select(v => v.Id + v.Label));
            if (views.Tag as string != now)
            {
                views.Tag = now;
                views.Items.Clear();
                foreach (var (id, label) in want) views.Items.Add(new SelectorBarItem { Text = label, Tag = id });
            }
            var view = View(n);
            views.SelectedItem = views.Items.FirstOrDefault(i => i.Tag as string == view);
            views.Visibility = want.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
            var filed = string.Join("|", n.Rel, n.Lesson, n.Course, n.Kind, string.Join(",", n.Tags));
            if (labels.Tag as string == filed) return;
            labels.Tag = filed;
            Labels(n);
        }
        finally { dressing = false; }
    }

    private void Labels(VaultNote n)
    {
        labels.Children.Clear();
        var link = new MenuFlyout();
        link.Opening += (_, _) => { link.Items.Clear(); LinkItems(link.Items, n); };
        link.Items.Add(new MenuFlyoutItem { Text = "…" });
        var linked = n.Lesson is { } l && main.Library.Find(l) is { } found ? found.Lesson.Title : n.Course ?? "Link to a lesson";
        labels.Children.Add(new Button { Content = Ui.Row(6, new FontIcon { Glyph = "\uE71B", FontSize = 13 }, new TextBlock { Text = linked, MaxWidth = 300, TextTrimming = TextTrimming.CharacterEllipsis }), Flyout = link });

        var kinds = new MenuFlyout();
        foreach (var k in VaultNote.Kinds) kinds.Items.Add(Item(k, () => Classify(n, new() { ["type"] = k })));
        if (n.Kind is not null)
        {
            kinds.Items.Add(new MenuFlyoutSeparator());
            kinds.Items.Add(Item("No Type", () => Classify(n, new() { ["type"] = null })));
        }
        labels.Children.Add(new Button { Content = n.Kind ?? "Type", Flyout = kinds });

        void Tags(IEnumerable<string> tags) => Classify(n, new() { ["tags"] = string.Join(",", new[] { "courseware" }.Concat(tags)) });
        foreach (var tag in n.Tags)
        {
            var chip = new Button { Content = Ui.Row(6, new TextBlock { Text = "#" + tag }, new FontIcon { Glyph = "\uE711", FontSize = 10 }), CornerRadius = new CornerRadius(14), Background = Tint() };
            ToolTipService.SetToolTip(chip, $"Remove {tag}");
            chip.Click += (_, _) => Tags(n.Tags.Where(t => t != tag));
            labels.Children.Add(chip);
        }
        var add = new TextBox { PlaceholderText = "Add a tag", Width = 120 };
        add.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            e.Handled = true;
            var typed = add.Text.Trim(' ', '#');
            add.Text = "";
            if (typed.Length == 0) return;
            var tag = Vault.Safe(typed).Replace(",", " ").Replace(" ", "-");
            if (!n.Tags.Contains(tag)) Tags(n.Tags.Append(tag));
        };
        labels.Children.Add(add);
    }

    private void More(MenuFlyout menu)
    {
        menu.Items.Clear();
        if (Current is not { } n) return;
        void Gap() => menu.Items.Add(new MenuFlyoutSeparator());
        if (n.Lesson is { } l && main.Library.Find(l) is { } found)
        {
            menu.Items.Add(Item("Go to Lesson", () => main.Open(found.Course, found.Lesson)));
            Gap();
        }
        var auto = new ToggleMenuFlyoutItem { Text = "Recompile as I Type", IsChecked = settings.On("autoCompile", true) };
        auto.Click += (_, _) => settings.Set("autoCompile", auto.IsChecked);
        menu.Items.Add(auto);
        if (!n.Unread)
        {
            var convert = Item(n.Latex ? "Convert to Markdown" : "Convert to LaTeX", () => _ = Convert_(n));
            convert.IsEnabled = building is null && Reader.Current is null;
            menu.Items.Add(convert);
            if (vault.CanUndoConversion(n)) menu.Items.Add(Item("Undo Conversion", () => _ = Undo(n)));
        }
        if (n.Original || n.Written)
        {
            var read = Item(n.Unread ? "Turn into Text" : "Read Again…", () => { if (n.Unread) ReadAgain(n, null); else _ = AskAgain(n); });
            read.IsEnabled = Reader.Current is null;
            menu.Items.Add(read);
        }
        Gap();
        if (!n.Unread)
        {
            var inked = File.Exists(vault.Full(n.Base + " (on the PDF).ink")) && !InkDoc.Marks(vault.Full(n.Base + " (on the PDF).ink"), 0).Empty;
            menu.Items.Add(Item(inked ? "Save PDF with Ink…" : "Save PDF…", () => _ = SavePdf(n, true)));
            if (inked) menu.Items.Add(Item("Save PDF without Ink…", () => _ = SavePdf(n, false)));
        }
        menu.Items.Add(Item("Share Note…", () => _ = Export([n])));
        menu.Items.Add(Item("Share with Everyone on This PC", () => _ = PutOut(n)));
        menu.Items.Add(Item("Open in Obsidian", async () => { await Flush(); await NoteShell.Obsidian(vault.Full(n.Rel)); }));
        menu.Items.Add(Item("Show in Explorer", () => NoteShell.Reveal(vault.Full(n.Rel))));
        Gap();
        menu.Items.Add(Item("Move to Recycle Bin", () => _ = Trash(n)));
    }

    // MARK: things done to notes

    private async Task NewTyped()
    {
        try
        {
            settings.Set("noteView", "Edit");
            selected = vault.Create(course?.Title);
            Clear();
            await Rescan();
        }
        catch (IOException e) { Problem("That note couldn't be made: " + e.Message); }
    }

    private async Task NewHandwritten()
    {
        try
        {
            var stem = vault.Place(course?.Title, "Handwriting, " + DateTime.Now.ToString("d MMMM", CultureInfo.CurrentCulture));
            new PadView(vault.Full(stem + ".ink"), course).Start();
            settings.Set("noteView", "Pad");
            selected = stem + ".md";
            Clear();
            await Rescan();
        }
        catch (IOException e) { Problem("That note couldn't be made: " + e.Message); }
    }

    private async Task NewLatex()
    {
        try
        {
            settings.Set("noteView", "Edit");
            var rel = vault.NewLatex();
            if (course is not null)
            {
                var (f, b) = Note.Split(Vault.Read(vault.Full(rel)));
                Vault.Write(vault.Full(rel), Vault.Edit(f, new() { ["course"] = course.Title }) + b);
            }
            selected = rel;
            Clear();
            await Rescan();
        }
        catch (IOException e) { Problem("That note couldn't be made: " + e.Message); }
    }

    /// A note just made or brought in must not be hidden by what was being looked for.
    private void Clear()
    {
        words = "";
        filtered = "";
    }

    private async Task Upload()
    {
        var files = await NoteShell.Choose(main, ".md", ".markdown", ".tex", ".txt", ".coursenote", ".pdf", ".png", ".jpg", ".jpeg", ".heic", ".tif", ".tiff", ".gif", ".bmp", ".webp");
        await Take(files);
    }

    /// Notes that are already text come in as they are; photos, scans and PDFs become one note that keeps its pages.
    private async Task Take(List<string> files)
    {
        string Kind(string f) => System.IO.Path.GetExtension(f).ToLowerInvariant();
        var text = files.Where(f => Kind(f) is ".md" or ".markdown" or ".tex" or ".txt" or ".coursenote").ToList();
        if (text.Count > 0) await Bring(text);
        var pages = files.Where(f => Kind(f) is ".pdf" or ".png" or ".jpg" or ".jpeg" or ".heic" or ".tif" or ".tiff" or ".gif" or ".bmp" or ".webp")
            .OrderBy(f => System.IO.Path.GetFileName(f), StringComparer.CurrentCultureIgnoreCase).ToList();
        if (pages.Count > 0) await BringPages(pages);
    }

    private async Task Bring(List<string> files)
    {
        var library = main.Library;
        var onto = course?.Title;
        var (added, refused) = await Task.Run(() => Sharing.Bring(vault, files, null, onto, id => library.Find(id)?.Course.Title));
        Problem(string.Join(" ", refused));
        if (added.Count == 0) return;
        settings.Set("noteView", "Edit");
        selected = added[^1];
        Clear();
        await Rescan();
    }

    private async Task BringPages(List<string> files)
    {
        var first = System.IO.Path.GetFileNameWithoutExtension(files[0]);
        var camera = Regex.IsMatch(first, @"^(IMG|DSC|Scan|Photo|image|Screenshot|PXL|signal)[-_ ]?\d*", RegexOptions.IgnoreCase);
        var stem = vault.Place(course?.Title, camera ? "Notes from " + DateTime.Now.ToString("d MMMM", CultureInfo.CurrentCulture) : first);
        var reading = files.Any(f => f.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase));
        try
        {
            await NoteShell.Merge(files, vault.Full(stem + " (original).pdf"));
            vault.Front(stem, null, course?.Title, reading ? "Reading" : null, false);
        }
        catch (Exception e)
        {
            Places.Log("Bringing in pages: " + e.Message);
            Problem("Those files couldn't be opened as pages.");
            var folder = System.IO.Path.GetDirectoryName(vault.Full(stem))!;
            if (Directory.Exists(folder) && !Directory.EnumerateFileSystemEntries(folder).Any()) Directory.Delete(folder);
            return;
        }
        selected = stem + ".md";
        Clear();
        await Rescan();
        if (all.FirstOrDefault(x => x.Rel == stem + ".md") is { } brought) Read(brought, null);
    }

    // MARK: reading pages

    private void Read(VaultNote n, bool? latex)
    {
        told = null;   // say it again if it's the same problem as before
        Reader.Read(vault, settings, n, latex);
    }

    /// What's on screen is saved first, so that nothing half typed is written over the new text.
    private async void ReadAgain(VaultNote n, bool? latex)
    {
        try { await Flush(); }
        catch (Exception e) { Places.Log("Saving before reading: " + e.Message); }
        Read(n, latex);
    }

    private async Task AskAgain(VaultNote n)
    {
        try
        {
            var d = new ContentDialog
            {
                XamlRoot = main.Root.XamlRoot, RequestedTheme = main.Root.RequestedTheme, Title = "Read these pages again?",
                Content = Ui.Body("The text will be made again from the original pages, using your Reading Settings. Anything you changed in it by hand will be lost."),
                PrimaryButtonText = "As Markdown", SecondaryButtonText = "As LaTeX", CloseButtonText = "Cancel",
            };
            var chosen = await d.ShowAsync();
            if (chosen != ContentDialogResult.None) ReadAgain(n, chosen == ContentDialogResult.Secondary);
        }
        catch (Exception e) { Places.Log("Asking to read again: " + e.Message); }
    }

    private async Task GetReader()
    {
        try
        {
            if (!await Ui.Ask(main, "Get the reader?", "This downloads about 3.2 GB, or up to 6 GB on a PC with an NVIDIA graphics card: Python, PyTorch, the GLM-OCR and PP-DocLayoutV3 models, Pandoc and Tectonic. It all goes in your Courseware folder, and pages are then read on this PC.", "Download")) return;
            told = null;
            Reader.SetUp();
        }
        catch (Exception e) { Places.Log("Getting the reader: " + e.Message); }
    }

    /// The button over pages that haven't been read.
    private void Offer()
    {
        if (turnInto is null) return;
        turnInto.Visibility = Reader.Current?.Rel == turnOf ? Visibility.Collapsed : Visibility.Visible;
        turnInto.IsEnabled = Reader.Current is null;
    }

    private void ReaderChanged()
    {
        if (gone) return;
        if (Reader.Problem != told)
        {
            told = Reader.Problem;
            Problem(told ?? "");
        }
        if (getReader is not null) getReader.Visibility = Reader.Ready || Reader.Current is not null ? Visibility.Collapsed : Visibility.Visible;
        if (Reader.Current is { } job)
        {
            if (readingCard is null)
            {
                var stop = Ui.Button("Stop", () => _ = Reader.Stop());
                var line = new Grid { ColumnSpacing = 8 };
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                readingStatus.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(stop, 1);
                line.Children.Add(readingStatus);
                line.Children.Add(stop);
                readingCard = Ui.Panel(Ui.Column(8, readingTitle, readingBar, line), 12);
            }
            readingTitle.Text = job.Title;
            readingStatus.Text = job.Status;
            readingBar.IsIndeterminate = job.Progress is null;
            readingBar.Value = job.Progress ?? 0;
            if (reading.Children.Count == 0) reading.Children.Add(readingCard);
        }
        else reading.Children.Clear();
        Offer();
        Tell();
    }

    /// A note has been read: shows its new text.
    private async void ReaderDone(string rel)
    {
        if (gone) return;
        try
        {
            await gate.WaitAsync();
            try
            {
                if (shownAs.StartsWith(rel + "|", StringComparison.Ordinal))
                {
                    typing.Stop();
                    sourceNote = null;   // the old source must not be saved over the new
                    await CloseViews();
                }
                foreach (var key in docs.Where(d => d.Value.Rel == rel).Select(d => d.Key).ToList()) docs.Remove(key);
                faults.Remove(rel);
                if (Mine.Any(n => n.Rel == rel)) selected = rel;
            }
            finally { gate.Release(); }
            await Rescan();
        }
        catch (Exception e) { Places.Log("Showing what was read: " + e.Message); }
    }

    private Button ReadingButton()
    {
        var button = new Button { Content = "Reading Settings", Flyout = new Flyout { Content = ReadingSettings() } };
        ToolTipService.SetToolTip(button, "How uploaded pages become notes");
        return button;
    }

    /// How uploaded pages become notes.
    private FrameworkElement ReadingSettings()
    {
        var about = Ui.Quiet("");
        void About() => about.Text = settings.On("readLatex", false)
            ? "Best for long, formula-heavy notes. You edit the source beside its PDF."
            : "Best for everyday notes. You edit them like a document, and can still make a PDF.";
        About();
        var into = Ui.Pick(["Markdown", "LaTeX"], settings.On("readLatex", false) ? 1 : 0, i => { settings.Set("readLatex", i == 1); About(); });
        into.Header = "Turn pages into";

        var pictures = new CheckBox { Content = "Bring pictures and drawings across", IsChecked = settings.On("readPictures", true) };
        var take = Ui.Pick(["Just the picture", "The whole page"], settings.On("readWholePage", false) ? 1 : 0, i => settings.Set("readWholePage", i == 1));
        take.Header = "Take";
        var look = Ui.Pick(["As it is", "Clean white paper"], settings.On("readClean", false) ? 1 : 0, i => settings.Set("readClean", i == 1));
        look.Header = "Look";
        var size = new Slider { Minimum = 0.3, Maximum = 1, StepFrequency = 0.1, Value = settings.Number("readWidth", 0.8) };
        void Sized() => size.Header = $"Size in the PDF: {Math.Round(size.Value * 100)}%";
        Sized();
        size.ValueChanged += (_, _) => { settings.Set("readWidth", Math.Round(size.Value, 2)); Sized(); };
        into.HorizontalAlignment = take.HorizontalAlignment = look.HorizontalAlignment = HorizontalAlignment.Stretch;

        var ofPictures = new StackPanel { Spacing = 10 };
        ofPictures.Children.Add(take);
        ofPictures.Children.Add(look);
        ofPictures.Children.Add(size);
        void Allow()
        {
            var on = pictures.IsChecked == true;
            take.IsEnabled = look.IsEnabled = size.IsEnabled = on;
            ofPictures.Opacity = on ? 1 : 0.45;
        }
        Allow();
        pictures.Click += (_, _) => { settings.Set("readPictures", pictures.IsChecked == true); Allow(); };

        var all = new StackPanel { Spacing = 12, Width = 320 };
        all.Children.Add(Ui.Strong("Reading Settings"));
        all.Children.Add(into);
        all.Children.Add(about);
        all.Children.Add(pictures);
        all.Children.Add(ofPictures);
        all.Children.Add(Ui.Quiet("These apply the next time pages are read. Use Read Again on a note to redo it."));
        return all;
    }

    private async Task Rename()
    {
        if (Current is not { } n || title.Tag as string != n.Rel) return;
        var name = title.Text.Trim();
        if (name.Length == 0 || name == n.Title) { title.Text = n.Title; return; }
        if (building == n.Rel || Reader.Busy(n.Rel)) { title.Text = n.Title; return; }
        title.Tag = null;
        await gate.WaitAsync();
        try
        {
            await CloseViews();
            foreach (var key in docs.Where(d => d.Value.Rel == n.Rel).Select(d => d.Key).ToList()) docs.Remove(key);
            if (vault.Rename(n, name) is { } rel)
            {
                if (selected == n.Rel) selected = rel;
                faults.Remove(n.Rel);
                remarks.Remove(n.Rel);
            }
        }
        catch (IOException e) { Problem("That note couldn't be renamed: " + e.Message); }
        catch (UnauthorizedAccessException e) { Problem("That note couldn't be renamed: " + e.Message); }
        finally { gate.Release(); }
        await Rescan();
    }

    private async Task Trash(VaultNote n)
    {
        if (Reader.Busy(n.Rel)) await Reader.Stop(n.Rel);
        await gate.WaitAsync();
        try
        {
            if (selected == n.Rel)
            {
                await CloseViews();
                selected = null;
            }
            foreach (var key in docs.Where(d => d.Value.Rel == n.Rel).Select(d => d.Key).ToList()) docs.Remove(key);
            var left = vault.Trashing(n).Where(p => !NoteShell.Recycle(p)).ToList();
            if (left.Count > 0) Problem($"“{n.Title}” couldn't be moved to the Recycle Bin. Something may have it open.");
        }
        catch (IOException e) { Problem("That note couldn't be removed: " + e.Message); }
        finally { gate.Release(); }
        await Rescan();
    }

    private async Task Convert_(VaultNote n)
    {
        if (building is not null || Reader.Current is not null) return;
        var tectonic = NoteShell.Tool("tectonic");
        var pandoc = NoteShell.Tool("pandoc");
        await gate.WaitAsync();
        try
        {
            await CloseViews();
            foreach (var key in docs.Where(d => d.Value.Rel == n.Rel).Select(d => d.Key).ToList()) docs.Remove(key);
            building = n.Rel;
            Tell();
            var (rel, problem) = await Task.Run(() => vault.Convert(n, tectonic, pandoc));
            Problem(problem ?? "");
            faults.Remove(rel);
            selected = rel;
            settings.Set("noteView", "Edit");
        }
        catch (Exception e)
        {
            Places.Log("Converting: " + e);
            Problem("The note couldn't be converted: " + e.Message);
        }
        finally
        {
            building = null;
            gate.Release();
        }
        await Rescan();
    }

    private async Task Undo(VaultNote n)
    {
        await gate.WaitAsync();
        try
        {
            await CloseViews();
            foreach (var key in docs.Where(d => d.Value.Rel == n.Rel).Select(d => d.Key).ToList()) docs.Remove(key);
            vault.UndoConversion(n);
        }
        catch (IOException e) { Problem("The conversion couldn't be undone: " + e.Message); }
        finally { gate.Release(); }
        await Rescan();
    }

    private async Task SavePdf(VaultNote n, bool withInk)
    {
        await Flush();
        var to = await NoteShell.SaveAs(main, n.Title, "PDF", ".pdf");
        if (to is null) return;
        if (vault.Stale(n, NoteShell.Pdfs))
        {
            Compile(n);
            for (var i = 0; i < 1200 && building is not null; i++) await Task.Delay(100);
        }
        var pdf = vault.Pdf(n, NoteShell.Pdfs);
        var marks = vault.Full(n.Base + " (on the PDF).ink");
        try
        {
            if (!File.Exists(pdf)) throw new IOException(faults.GetValueOrDefault(n.Rel) ?? "There is no PDF yet.");
            if (withInk && File.Exists(marks))
            {
                var ink = InkDoc.Marks(marks, 0).Pages;
                await Task.Run(() => PdfMarkup.Burn(pdf, ink, to));
            }
            else File.Copy(pdf, to, true);
            NoteShell.Reveal(to);
        }
        catch (Exception e) { Problem("The PDF couldn't be saved. " + e.Message); }
    }

    private async Task Export(List<VaultNote> notes)
    {
        if (notes.Count == 0) return;
        await Flush();
        var to = await NoteShell.SaveAs(main, notes.Count == 1 ? notes[0].Title : "Courseware notes", "Courseware note", ".coursenote");
        if (to is null) return;
        try
        {
            var data = await Task.Run(() => Sharing.Pack(vault, notes));
            await File.WriteAllBytesAsync(to, data);
            NoteShell.Reveal(to);
        }
        catch (Refused e) { Problem(e.Message); }
        catch (Exception e) { Problem("The note couldn't be saved: " + e.Message); }
    }

    private async Task PutOut(VaultNote n)
    {
        await Flush();
        try
        {
            var who = Who();
            await Task.Run(() => Sharing.PutOut(vault, n, NoteShell.Shared, who));
            remarks[n.Rel] = "Everyone on this PC can now add a copy of this note.";
            Tell();
        }
        catch (Refused e) { Problem(e.Message); }
        catch (Exception e) { Problem("The note couldn't be shared: " + e.Message); }
    }

    // MARK: leaving

    public async Task Leave()
    {
        if (gone) return;
        soon.Stop();
        try { await Flush(); }
        catch (Exception e) { Places.Log("Leaving the notes: " + e.Message); }
    }

    public void Release()
    {
        gone = true;
        turn++;
        Reader.Changed -= ReaderChanged;
        Reader.Done -= ReaderDone;
        typing.Stop();
        soon.Stop();
        watcher?.Dispose();
        pad?.Discard();
        mark.Hide();
        made?.Close();
        editor.Close();
    }
}
