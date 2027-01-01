using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Media.Editing;
using Windows.Storage;

namespace Courseware.App;

/// Home: carry on where you stopped, this week, and your courses.
public sealed class HomePage : UserControl, ISearch
{
    private readonly MainWindow main;

    public string Hint => "Search everything";
    public void Search(string words) { }   // the window searches everything from here

    public HomePage(MainWindow main)
    {
        this.main = main;
        var lib = main.Library;
        var page = Ui.Column(28, Ui.Head("Home", DateTime.Now.ToString("dddd d MMMM"), ThemeButton(), PeopleMenu.For(main)));
        if (lib.Now() is var (course, lesson))
            page.Children.Add(Bits.Beside(Hero(course, lesson), Side(course, lesson), new GridLength(1, GridUnitType.Star), new GridLength(280), 820, 20));
        page.Children.Add(Courses());
        page.Children.Add(Notes());
        page.Children.Add(Ui.Quiet("Course materials are from MIT OpenCourseWare (ocw.mit.edu), licensed CC BY-NC-SA. Courseware isn't endorsed by MIT."));
        Content = Ui.Page(page);
    }

    /// The lesson you were on, with its picture and how far you got.
    private Button Hero(Course course, Lesson lesson)
    {
        var lib = main.Library;
        var v = lesson.Video;
        var position = lib.Progress.Position(lesson.Id);
        var at = Math.Max(position - (v?.Start ?? 0), 0);
        var untouched = lib.Progress.Seen(lesson.Id) == 0;

        var art = new Grid { Height = 250 };
        var picture = Ui.Picture(course.Image, 250);
        picture.CornerRadius = new CornerRadius(11, 11, 0, 0);
        art.Children.Add(picture);
        if (v is not null && !untouched && Library.Has(v)) _ = Stills.Put(art, v, position);
        var length = lib.Progress.Length(lesson.Id);
        if (length is { } whole && whole > 0 && at > 0)
        {
            var share = Math.Min(at / whole, 1);
            var bar = new Grid { Height = 4, VerticalAlignment = VerticalAlignment.Bottom, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(110, 0, 0, 0)) };
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(share, GridUnitType.Star) });
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - share, GridUnitType.Star) });
            bar.Children.Add(new Border { Background = Bits.Accent });
            art.Children.Add(bar);
        }

        var title = Ui.Heading(lesson.Title);
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Ui.Quiet(course.Title));
        words.Children.Add(title);

        var label = untouched ? "Start" : v is not null ? "Resume" : "Open";
        var white = new SolidColorBrush(Microsoft.UI.Colors.White);
        var pill = new Border
        {
            Background = Bits.Accent, CornerRadius = new CornerRadius(18), Padding = new Thickness(16, 7, 18, 7), HorizontalAlignment = HorizontalAlignment.Right,
            Child = Ui.Row(8,
                new SymbolIcon(v is not null ? Symbol.Play : Symbol.Document) { Foreground = white },
                new TextBlock { Text = label, Foreground = white, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center }),
        };
        var go = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        go.Children.Add(pill);
        if (v is not null && !untouched && at > 0)
        {
            var spot = Ui.Quiet(length is { } l ? $"{Text.Clock(at)} of {Text.Clock(l)}" : $"At {Text.Clock(at)}");
            spot.FontSize = 12;
            spot.HorizontalAlignment = HorizontalAlignment.Right;
            go.Children.Add(spot);
        }
        var foot = Bits.Cols(16, (words, new GridLength(1, GridUnitType.Star)), (go, GridLength.Auto));
        foot.Padding = new Thickness(18);

        var all = new StackPanel();
        all.Children.Add(art);
        all.Children.Add(foot);
        var card = Ui.Card(all, () => main.Open(course, lesson, v is null ? (double?)null : Math.Max(position, v.Start)), 0);
        card.CornerRadius = new CornerRadius(12);
        card.VerticalAlignment = VerticalAlignment.Stretch;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(card, $"{label} {lesson.Title}, {course.Title}");
        return card;
    }

    /// Beside the continue card: the week, and what's planned today or what comes next.
    private StackPanel Side(Course course, Lesson lesson)
    {
        var lib = main.Library;
        var side = Ui.Column(18, Week());
        var today = lib.Progress.Plan.Where(p => p.Day == Progress.Today).Select(p => lib.Find(p.Lesson)).Where(x => x is not null).Select(x => x!.Value).ToList();
        if (today.Count > 0)
        {
            var link = new HyperlinkButton { Content = "Calendar", Padding = new Thickness(0) };
            link.Click += (_, _) => main.Go(() => new CalendarPage(main));
            var list = Ui.Column(2, Bits.Cols(8, (Bits.Section("Today"), new GridLength(1, GridUnitType.Star)), (link, GridLength.Auto)));
            foreach (var (c, l) in today.Take(5))
            {
                var done = lib.Progress.Done(l.Id);
                list.Children.Add(Next(c, l, done ? Symbol.Accept : l.Video is null ? Symbol.Document : Symbol.Play, done));
            }
            side.Children.Add(list);
        }
        else
        {
            var next = course.Lessons.SkipWhile(l => l.Id != lesson.Id).Skip(1).Where(l => !lib.Progress.Done(l.Id)).Take(4).ToList();
            if (next.Count > 0)
            {
                var list = Ui.Column(2, Bits.Section("Up next"));
                foreach (var l in next) list.Children.Add(Next(course, l, l.Video is null ? Symbol.Document : Symbol.Play, false));
                side.Children.Add(list);
            }
        }
        return side;
    }

    private Button Next(Course c, Lesson l, Symbol icon, bool done)
    {
        var line = Bits.Cols(10, (new SymbolIcon(icon), GridLength.Auto), (Bits.OneLine(l.Title), new GridLength(1, GridUnitType.Star)));
        if (done) line.Opacity = 0.6;
        var b = Bits.Plain(line, () => main.Open(c, l), l.Title);
        ToolTipService.SetToolTip(b, l.Title);
        return b;
    }

    /// The last seven days of watching, quietly.
    private Border Week()
    {
        var days = Enumerable.Range(0, 7).Select(i => DateTime.Now.Date.AddDays(i - 6)).ToList();
        var seconds = days.Select(d => main.Library.Progress.Seconds(Progress.Day(d))).ToList();
        var top = Math.Max(seconds.Max(), 1800);
        var all = (int)(seconds.Sum() / 60);

        var bars = new Grid { ColumnSpacing = 8 };
        for (var i = 0; i < 7; i++)
        {
            bars.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var bar = new Border
            {
                Height = Math.Max(4, 64 * seconds[i] / top), CornerRadius = new CornerRadius(3), VerticalAlignment = VerticalAlignment.Bottom,
                Background = seconds[i] > 0 ? Bits.Accent : Bits.Faint,
            };
            var slot = new Grid { Height = 64 };
            slot.Children.Add(bar);
            var letter = new TextBlock { Text = System.Globalization.CultureInfo.CurrentCulture.DateTimeFormat.GetAbbreviatedDayName(days[i].DayOfWeek)[..1], FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center };
            if (i < 6) letter.Opacity = 0.6;
            else letter.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            var column = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
            column.Children.Add(slot);
            column.Children.Add(letter);
            ToolTipService.SetToolTip(column, $"{days[i]:dddd}: {(int)(seconds[i] / 60)} min");
            Grid.SetColumn(column, i);
            bars.Children.Add(column);
        }
        var said = all == 0 ? "Nothing watched yet" : all >= 60 ? $"{all / 60} h {all % 60} min watched" : $"{all} min watched";
        return Ui.Panel(Ui.Column(10, Bits.Section("This week"), Ui.Quiet(said), bars));
    }

    private StackPanel Courses()
    {
        var lib = main.Library;
        var others = lib.Everyones.Where(e => lib.Courses.All(c => c.Id != e.Id)).ToList();
        var tiles = lib.Courses.Select(c => CourseCard(c)).ToList();
        if (lib.Courses.Count == 0) tiles.AddRange(others.Select(c => TakeCard(c)));
        tiles.Add(StoreTile());
        var list = Ui.Column(12, Bits.Section("Courses"), Ui.Tiles(tiles, 215, 18));
        if (others.Count > 0 && lib.Courses.Count > 0)
        {
            var menu = new MenuFlyout();
            foreach (var c in others)
            {
                var item = new MenuFlyoutItem { Text = c.Title };
                item.Click += (_, _) => _ = Take(c);
                menu.Items.Add(item);
            }
            list.Children.Add(new DropDownButton { Content = "Add a course already on this PC", Flyout = menu });
        }
        return list;
    }

    private FrameworkElement CourseCard(Course c)
    {
        var lib = main.Library;
        var total = c.Lessons.Count();
        var done = c.Lessons.Count(l => lib.Progress.Done(l.Id));
        var picture = Ui.Picture(c.Image, 120);
        picture.CornerRadius = new CornerRadius(9, 9, 0, 0);
        var words = new StackPanel { Padding = new Thickness(14), Spacing = 5 };
        words.Children.Add(TwoLines(c.Title));
        var from = Ui.Quiet($"{c.Number ?? c.Id}, {c.Term}");
        from.TextWrapping = TextWrapping.NoWrap;
        from.TextTrimming = TextTrimming.CharacterEllipsis;
        words.Children.Add(from);
        if (done > 0) words.Children.Add(Bits.Meter((double)done / Math.Max(total, 1)));
        words.Children.Add(Ui.Quiet(done > 0 ? $"{done} of {total} lessons done, {Spans.Of(lib.Left(c))} left" : $"{total} lessons, about {Spans.Of(lib.Left(c))}"));
        var all = new StackPanel();
        all.Children.Add(picture);
        all.Children.Add(words);
        var card = Ui.Card(all, () => main.Open(c), 0);
        card.VerticalAlignment = VerticalAlignment.Stretch;
        card.MinHeight = 236;
        if (lib.Shut(c))
        {
            card.Opacity = 0.45;
            ToolTipService.SetToolTip(card, "Locked while you focus");
        }
        else ToolTipService.SetToolTip(card, $"{c.Number ?? c.Id}, {c.Term}. {Bits.SpanHelp}");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(card, c.Title);
        return card;
    }

    /// A course someone else has already put on this PC: one click and it's yours too, with nothing to download.
    private FrameworkElement TakeCard(Course c)
    {
        var picture = Ui.Picture(c.Image, 120);
        picture.CornerRadius = new CornerRadius(9, 9, 0, 0);
        picture.Opacity = 0.6;
        var words = new StackPanel { Padding = new Thickness(14), Spacing = 5 };
        words.Children.Add(TwoLines(c.Title));
        words.Children.Add(Ui.Quiet($"{c.Number ?? c.Id}, {c.Term}"));
        words.Children.Add(Ui.Row(8, new SymbolIcon(Symbol.Add) { Foreground = Bits.Accent }, Ui.Strong("Add to My Courses")));
        var all = new StackPanel();
        all.Children.Add(picture);
        all.Children.Add(words);
        var card = Ui.Card(all, () => _ = Take(c), 0);
        card.VerticalAlignment = VerticalAlignment.Stretch;
        card.MinHeight = 236;
        ToolTipService.SetToolTip(card, "Already on this PC, so there's nothing to download");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(card, "Add " + c.Title);
        return card;
    }

    private static TextBlock TwoLines(string s)
    {
        var t = Ui.Strong(s);
        t.MaxLines = 2;
        t.MinHeight = 40;
        t.TextTrimming = TextTrimming.CharacterEllipsis;
        return t;
    }

    private async Task Take(Course c)
    {
        try
        {
            var progress = main.Library.Progress;
            var mine = progress.Mine ?? [.. main.Library.Courses.Select(x => x.Id)];
            if (!mine.Contains(c.Id)) mine.Add(c.Id);
            progress.SetMine(mine);
            progress.Open(c.Id);
            progress.Save();
            await main.Library.Reload();
            main.Courses();
            main.Home();
        }
        catch (Exception e) { Places.Log("Adding a course: " + e); main.Say("That course couldn't be added", e.Message, InfoBarSeverity.Error); }
    }

    private FrameworkElement StoreTile()
    {
        var outline = new Microsoft.UI.Xaml.Shapes.Rectangle { RadiusX = 10, RadiusY = 10, Stroke = Bits.Faint, StrokeThickness = 1.5, StrokeDashArray = new DoubleCollection { 5, 4 } };
        var words = new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center, Padding = new Thickness(14) };
        UIElement[] lines = [new SymbolIcon(Symbol.Add), Ui.Strong("Get more courses"), Ui.Quiet("Search 2,500 free MIT courses")];
        foreach (var line in lines)
        {
            if (line is TextBlock t) { t.TextAlignment = TextAlignment.Center; t.HorizontalAlignment = HorizontalAlignment.Center; }
            words.Children.Add(line);
        }
        var inside = new Grid { MinHeight = 236 };
        inside.Children.Add(outline);
        inside.Children.Add(words);
        var b = Bits.Plain(inside, main.OpenStore, "Get more courses", new Thickness(0));
        b.VerticalAlignment = VerticalAlignment.Stretch;
        b.VerticalContentAlignment = VerticalAlignment.Stretch;
        b.CornerRadius = new CornerRadius(10);
        if (main.Library.Locked is not null) b.Opacity = 0.45;
        return b;
    }

    // recent notes

    private StackPanel Notes()
    {
        var all = Ui.Button("All Notes", () => main.OpenNotes());
        var create = Ui.Button("New Note", () =>
        {
            try { main.OpenNotes(VaultGlance.Create(null)); }
            catch (Exception e) { main.Say("That note couldn't be made", e.Message, InfoBarSeverity.Error); }
        });
        var head = Bits.Cols(8, (Bits.Section("Recent notes"), new GridLength(1, GridUnitType.Star)), (create, GridLength.Auto), (all, GridLength.Auto));
        var body = new StackPanel { MinHeight = 124, ChildrenTransitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition()] };
        var shown = "";
        void Show(List<VaultNote> notes)
        {
            notes = [.. notes.Where(n => VaultGlance.Near(main.Library, n)).Take(4)];
            all.Visibility = notes.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            var now = notes.Count == 0 ? "none" : string.Join("|", notes.Select(n => n.Signature));
            if (now == shown) return;
            shown = now;
            body.Children.Clear();
            if (notes.Count == 0) body.Children.Add(Ui.Quiet("Notes you take beside a lecture show up here, and in your Obsidian vault."));
            else body.Children.Add(Ui.Tiles([.. notes.Select(n => NoteCard(n))], 220, 18));
        }
        // what was there last time shows at once, and is looked at again off the screen's thread
        if (VaultGlance.Last is { } last) Show(last);
        else all.Visibility = Visibility.Collapsed;
        _ = Load();
        async Task Load()
        {
            try { Show(await VaultGlance.Scan()); }
            catch (Exception e) { Places.Log("Reading notes: " + e.Message); }
        }
        return Ui.Column(12, head, body);
    }

    private FrameworkElement NoteCard(VaultNote n)
    {
        var title = Ui.Strong(n.Title);
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var preview = Ui.Quiet(n.Preview.Length == 0 ? "Empty" : n.Preview);
        preview.MaxLines = 3;
        preview.TextTrimming = TextTrimming.CharacterEllipsis;
        var when = Ui.Quiet(Bits.Ago(n.Changed.ToLocalTime()));
        when.FontSize = 12;
        var card = Ui.Card(Ui.Column(6, title, preview, when), () => main.OpenNotes(n.Rel));
        card.VerticalAlignment = VerticalAlignment.Stretch;
        card.MinHeight = 124;
        return card;
    }

    // the theme

    private Button ThemeButton()
    {
        var button = Ui.Button("Theme", () => { });
        var flyout = new Flyout { Placement = FlyoutPlacementMode.BottomEdgeAlignedRight };
        var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
        for (var c = 0; c < 3; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        for (var i = 0; i < Theme.All.Length; i++)
        {
            if (i % 3 == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var t = Theme.All[i];
            var swatch = Swatch(t, () => { flyout.Hide(); main.Wear(t.Id); });
            Grid.SetColumn(swatch, i % 3);
            Grid.SetRow(swatch, i / 3);
            grid.Children.Add(swatch);
        }
        flyout.Content = grid;
        button.Flyout = flyout;
        ToolTipService.SetToolTip(button, "Choose a colour theme");
        return button;
    }

    private static Button Swatch(Theme t, Action click)
    {
        var dark = Application.Current.RequestedTheme == ApplicationTheme.Dark;
        var system = t.Id == "system";
        var accent = system ? new Windows.UI.ViewManagement.UISettings().GetColorValue(Windows.UI.ViewManagement.UIColorType.Accent) : Theme.Rgb(t.Accent);
        var side = Theme.Rgb(system ? (dark ? 0x202020u : 0xF3F3F3u) : t.Side);
        var page = Theme.Rgb(system ? (dark ? 0x2B2B2Bu : 0xFFFFFFu) : t.Page);
        var panel = Theme.Rgb(system ? (dark ? 0x373737u : 0xEBEBEBu) : t.Panel);

        var right = new StackPanel { Spacing = 6, Padding = new Thickness(9), Background = new SolidColorBrush(page) };
        right.Children.Add(new Border { Background = new SolidColorBrush(accent), Width = 44, Height = 9, CornerRadius = new CornerRadius(4.5), HorizontalAlignment = HorizontalAlignment.Left });
        right.Children.Add(new Border { Background = new SolidColorBrush(panel), Height = 24, CornerRadius = new CornerRadius(3) });
        right.Children.Add(new Border { Background = new SolidColorBrush(panel), Height = 10, CornerRadius = new CornerRadius(3) });
        var picture = Bits.Cols(0, (new Border { Background = new SolidColorBrush(side) }, new GridLength(30)), (right, new GridLength(1, GridUnitType.Star)));
        var chosen = Theme.Current.Id == t.Id;
        var frame = new Border
        {
            Child = picture, Width = 126, Height = 76, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(chosen ? 3 : 1),
            BorderBrush = chosen ? new SolidColorBrush(accent) : Bits.Faint,
        };
        var name = new TextBlock { Text = t.Name, HorizontalAlignment = HorizontalAlignment.Center };
        if (chosen) name.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        var all = new StackPanel { Spacing = 7 };
        all.Children.Add(frame);
        all.Children.Add(name);
        return Bits.Plain(all, click, chosen ? t.Name + ", chosen" : t.Name);
    }
}

/// Small pieces that Home, the course page and search share.
internal static class Bits
{
    public const string SpanHelp = "An estimate: lecture length, about two minutes a page for reading, and an hour for each problem set, case or exam.";

    public static Brush Accent => Theme.Current.Id == "system"
        ? (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"]
        : new SolidColorBrush(Theme.Rgb(Theme.Current.Accent));

    /// A faint wash that shows on the theme's page, for tracks and outlines.
    public static Brush Faint => new SolidColorBrush(Theme.Current.Dark ?? Application.Current.RequestedTheme == ApplicationTheme.Dark
        ? Windows.UI.Color.FromArgb(48, 255, 255, 255)
        : Windows.UI.Color.FromArgb(40, 0, 0, 0));

    public static TextBlock Section(string s)
    {
        var t = Ui.Heading(s);
        t.FontSize = 18;
        t.VerticalAlignment = VerticalAlignment.Center;
        return t;
    }

    public static TextBlock OneLine(string s) => new() { Text = s, TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = TextWrapping.NoWrap, VerticalAlignment = VerticalAlignment.Center };

    /// A row with a width for each thing in it.
    public static Grid Cols(double gap, params (FrameworkElement Item, GridLength Width)[] items)
    {
        var g = new Grid { ColumnSpacing = gap };
        for (var i = 0; i < items.Length; i++)
        {
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = items[i].Width });
            Grid.SetColumn(items[i].Item, i);
            g.Children.Add(items[i].Item);
        }
        return g;
    }

    /// Two things side by side, or one above the other when there isn't room.
    public static Grid Beside(FrameworkElement first, FrameworkElement second, GridLength firstWidth, GridLength secondWidth, double breakAt, double gap)
    {
        var g = new Grid { ColumnSpacing = gap };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = firstWidth });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = secondWidth });
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.Children.Add(first);
        g.Children.Add(second);
        bool? wide = null;
        void Lay(bool now)
        {
            if (now == wide) return;
            wide = now;
            g.RowSpacing = now ? 0 : gap;
            Grid.SetColumnSpan(first, now ? 1 : 2);
            Grid.SetColumnSpan(second, now ? 1 : 2);
            Grid.SetColumn(second, now ? 1 : 0);
            Grid.SetRow(second, now ? 0 : 1);
        }
        Lay(true);
        g.SizeChanged += (_, e) => Lay(e.NewSize.Width >= breakAt);
        return g;
    }

    /// A progress bar whose track can be seen on every theme.
    public static Grid Meter(double share, double height = 6)
    {
        share = Math.Clamp(share, 0, 1);
        var g = new Grid { Height = height, CornerRadius = new CornerRadius(height / 2), Background = Faint, VerticalAlignment = VerticalAlignment.Center };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(share, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - share, GridUnitType.Star) });
        if (share > 0) g.Children.Add(new Border { Background = Accent, CornerRadius = new CornerRadius(height / 2) });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(g, $"Progress, {(int)(share * 100)} percent");
        return g;
    }

    /// A row that is a button, without a button's box.
    public static Button Plain(UIElement content, Action click, string name, Thickness? padding = null)
    {
        var b = new Button
        {
            Content = content, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = padding ?? new Thickness(6, 5, 6, 5),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, name);
        b.Click += (_, _) => click();
        return b;
    }

    public static string Ago(DateTime when)
    {
        var t = DateTime.Now - when;
        static string N(int n, string what) => $"{n} {what}{(n == 1 ? "" : "s")} ago";
        if (t.TotalMinutes < 1) return "just now";
        if (t.TotalHours < 1) return N((int)t.TotalMinutes, "minute");
        var days = (DateTime.Now.Date - when.Date).Days;
        if (days == 0) return N((int)t.TotalHours, "hour");
        if (days == 1) return "yesterday";
        if (days < 7) return N(days, "day");
        if (days < 31) return N(days / 7, "week");
        return days < 365 ? N(Math.Max(days / 30, 1), "month") : N(days / 365, "year");
    }
}

/// The frame where a downloaded lecture was left, laid over the course picture when it's ready.
internal static class Stills
{
    private static readonly Dictionary<string, BitmapImage> kept = [];

    public static async Task Put(Grid over, Video v, double position)
    {
        var image = new Image { Stretch = Stretch.UniformToFill, Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(300) } };
        over.Children.Insert(1, image);   // above the course picture, below the watched bar
        var key = $"{v.File}@{(int)position}";
        try
        {
            if (!kept.TryGetValue(key, out var bitmap))
            {
                var file = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(Places.File(v.File!)));
                var clip = await MediaClip.CreateFromFileAsync(file);
                var reel = new MediaComposition();
                reel.Clips.Add(clip);
                var at = Math.Min(Math.Max(position, v.Start + 20), Math.Max(clip.OriginalDuration.TotalSeconds - 1, 0));
                using var still = await reel.GetThumbnailAsync(TimeSpan.FromSeconds(at), 1000, 0, VideoFramePrecision.NearestKeyFrame);
                bitmap = new BitmapImage();
                await bitmap.SetSourceAsync(still);
                kept[key] = bitmap;
            }
            image.Source = bitmap;
            image.Opacity = 1;
        }
        catch (Exception e) { Places.Log("A still from the lecture: " + e.Message); }   // the course picture stays
    }
}
