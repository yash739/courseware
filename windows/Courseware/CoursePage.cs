using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Courseware.App;

/// A course's page: its lessons, its notes and its downloads.
public sealed class CoursePage : UserControl, ISearch
{
    private readonly MainWindow main;
    private readonly ScrollViewer scroll;
    private readonly StackPanel lessons;
    private readonly SearchResults found;
    private readonly Grid progressLine = new();
    private readonly Button carryOn;
    private readonly DispatcherTimer wait = new() { Interval = TimeSpan.FromMilliseconds(120) };
    private string words = "";

    public Course Course { get; }
    public string Hint => "Search this course";

    public CoursePage(MainWindow main, Course course)
    {
        this.main = main;
        Course = course;
        found = new SearchResults(main, course);
        found.View.Visibility = Visibility.Collapsed;
        carryOn = Ui.Button("Start", () => { if (Course.Lessons.FirstOrDefault(l => !main.Library.Progress.Done(l.Id)) is { } l) main.Open(Course, l); }, true);

        var about = string.Join("  ·  ", new[] { course.Number ?? course.Id, course.Term, course.Level, string.Join(", ", course.Instructors) }.Where(x => !string.IsNullOrEmpty(x)));
        var notes = Ui.Button("Notes", () => main.OpenNotes(null, Course));
        var page = Ui.Column(18, Ui.Head(course.Title, about, notes));

        // Back can bring up a course that has since been removed.
        var gone = main.Library.Courses.All(c => c.Id != course.Id);
        lessons = Ui.Column(18);
        if (gone) lessons.Children.Add(Ui.Quiet("This course isn't in your courses any more."));
        else
        {
            lessons.Children.Add(Intro());
            lessons.Children.Add(Strip(notes));
            if (Recordings() is { } bar) lessons.Children.Add(bar);
            lessons.Children.Add(Sections());
        }
        page.Children.Add(lessons);
        page.Children.Add(found.View);
        Content = scroll = Ui.Page(page);
        if (!gone) Count();

        wait.Tick += (_, _) => { wait.Stop(); _ = found.Find(words); };
    }

    public void Search(string text)
    {
        words = text.Trim();
        wait.Stop();
        var looking = words.Length > 0;
        if (looking && found.View.Visibility == Visibility.Collapsed) scroll.ChangeView(null, 0, null, true);
        lessons.Visibility = looking ? Visibility.Collapsed : Visibility.Visible;
        found.View.Visibility = looking ? Visibility.Visible : Visibility.Collapsed;
        if (looking) wait.Start();
        else found.Clear();
    }

    private Grid Intro()
    {
        var about = Ui.Body(Course.About);
        about.IsTextSelectionEnabled = true;
        about.LineHeight = 22;

        var buttons = Ui.Row(8, carryOn);
        var site = Ui.Button("Course site, offline", () => main.Go(() => new LocalPage(main, Course.Title, Course.Home)));
        site.IsEnabled = Course.Home.Length > 0;
        buttons.Children.Add(site);
        if (Course.Pages.Count > 0)
        {
            var menu = new MenuFlyout();
            foreach (var p in Course.Pages)
            {
                var item = new MenuFlyoutItem { Text = p.Title };
                item.Click += (_, _) => main.Go(() => new LocalPage(main, p.Title, p.Path));
                menu.Items.Add(item);
            }
            buttons.Children.Add(new DropDownButton { Content = "MIT's pages", Flyout = menu });
        }
        var remove = Ui.Button("Remove course…", () => { });
        remove.Click += (_, _) => _ = Remove(remove);
        var actions = Bits.Cols(8, (buttons, new GridLength(1, GridUnitType.Star)), (remove, GridLength.Auto));

        var intro = Ui.Column(12, about, progressLine, actions);
        if (Course.Image is null)
        {
            var alone = new Grid();
            alone.Children.Add(intro);
            return alone;
        }

        // the picture stands beside the words when there's room for both
        var picture = Ui.Picture(Course.Image, 168);
        picture.Width = 250;
        picture.VerticalAlignment = VerticalAlignment.Top;
        var both = Bits.Cols(0, (picture, GridLength.Auto), (intro, new GridLength(1, GridUnitType.Star)));
        intro.Margin = new Thickness(20, 0, 0, 0);
        both.SizeChanged += (_, e) =>
        {
            var room = e.NewSize.Width >= 830;
            picture.Visibility = room ? Visibility.Visible : Visibility.Collapsed;
            intro.Margin = new Thickness(room ? 20 : 0, 0, 0, 0);
        };
        return both;
    }

    /// The bar, the words beside it and the Continue button, from where you are now.
    private void Count()
    {
        var lib = main.Library;
        var total = Course.Lessons.Count();
        var done = Course.Lessons.Count(l => lib.Progress.Done(l.Id));
        var all = Course.Lessons.Sum(l => l.Seconds ?? 0);
        var left = lib.Left(Course);
        var share = (double)done / Math.Max(total, 1);

        var meter = Bits.Meter(share);
        var said = Ui.Quiet($"{done} of {total} lessons done. " + (left < all ? $"{Spans.Of(left)} left of about {Spans.Of(all)}" : $"About {Spans.Of(all)} in all"));
        ToolTipService.SetToolTip(said, Bits.SpanHelp);
        Grid.SetColumn(said, 1);
        progressLine.ColumnSpacing = 14;
        progressLine.ColumnDefinitions.Clear();
        progressLine.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MaxWidth = 320 });
        progressLine.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Auto) });
        progressLine.Children.Clear();
        progressLine.Children.Add(meter);
        progressLine.Children.Add(said);

        carryOn.Content = share > 0 ? "Continue" : "Start";
        carryOn.Visibility = done < total ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task Remove(Button button)
    {
        if (!await Ui.Ask(main, $"Remove {Course.Title}?",
                "Its files and downloaded videos move out of your library, into the “removed” folder of your Courseware folder. Your notes and progress are kept.", "Remove")) return;
        button.IsEnabled = false;
        main.Say($"Removing {Course.Title}…");
        // a recording still arriving would keep its folder from moving
        await Downloads.Stop(Course.Lessons.Select(l => l.Video).OfType<Video>());
        await StorePage.Remove(main, Course);   // says so itself if it fails
        if (main.Library.Courses.Any(c => c.Id == Course.Id)) { button.IsEnabled = true; return; }
        main.Notice.IsOpen = false;
        if (main.Library.Locked == Course.Id) main.Focus.Stop();
        main.Home();
    }

    /// The latest notes for this course, a click away from its lessons.
    private Border Strip(Button count)
    {
        var type = Ui.Button("Type a note", () =>
        {
            try { main.OpenNotes(VaultGlance.Create(Course), Course); }
            catch (Exception e) { main.Say("That note couldn't be made", e.Message, InfoBarSeverity.Error); }
        });
        var see = Ui.Button("See All", () => main.OpenNotes(null, Course));
        see.Visibility = Visibility.Collapsed;
        var head = Bits.Cols(8, (Bits.Section("Your Notes"), new GridLength(1, GridUnitType.Star)), (type, GridLength.Auto), (see, GridLength.Auto));
        var body = new StackPanel { MinHeight = 60, ChildrenTransitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition()] };
        var shown = "";
        void Show(List<VaultNote> all)
        {
            var notes = all.Where(n => VaultGlance.CourseOf(main.Library, n)?.Id == Course.Id).ToList();
            count.Content = notes.Count == 0 ? "Notes" : $"Notes ({notes.Count})";
            see.Content = $"See All {notes.Count}";
            see.Visibility = notes.Count > 3 ? Visibility.Visible : Visibility.Collapsed;
            var latest = notes.Take(3).ToList();
            var now = latest.Count == 0 ? "none" : string.Join("|", latest.Select(n => n.Signature));
            if (now == shown) return;
            shown = now;
            body.Children.Clear();
            if (latest.Count == 0) body.Children.Add(Ui.Quiet("Nothing yet. Notes you take for this course show up here."));
            else body.Children.Add(Ui.Tiles([.. latest.Select(n => NoteTile(n))], 240, 12));
        }
        if (VaultGlance.Last is { } last) Show(last);
        _ = Load();
        async Task Load()
        {
            try { Show(await VaultGlance.Scan()); }
            catch (Exception e) { Places.Log("Reading notes: " + e.Message); }
        }
        return Ui.Panel(Ui.Column(10, head, body), 14);
    }

    private FrameworkElement NoteTile(VaultNote n)
    {
        var title = Bits.OneLine(n.Title);
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        var preview = Ui.Quiet(n.Unread ? (n.Written ? "Handwriting" : "Pages, not read yet") : n.Preview.Length == 0 ? "Empty" : n.Preview);
        preview.MaxLines = 2;
        preview.MinHeight = 38;
        preview.TextTrimming = TextTrimming.CharacterEllipsis;
        var words = new StackPanel { Spacing = 3 };
        words.Children.Add(title);
        words.Children.Add(preview);
        var icon = new SymbolIcon(VaultGlance.Icon(n)) { Foreground = Bits.Accent, VerticalAlignment = VerticalAlignment.Top };
        var tile = Ui.Card(Bits.Cols(9, (icon, GridLength.Auto), (words, new GridLength(1, GridUnitType.Star))), () => main.OpenNotes(n.Rel, Course), 11);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(tile, n.Title);
        return tile;
    }

    /// The course's recordings: how many are on this PC, and one button for the rest.
    private Border? Recordings()
    {
        // several lessons can share a recording
        var all = Course.Lessons.Select(l => l.Video).OfType<Video>().Where(v => v.File is not null).DistinctBy(v => v.File).ToList();
        if (all.Count == 0) return null;

        var heading = Ui.Strong("");
        var about = Ui.Quiet("");
        var bar = new ProgressBar { Maximum = 1, Width = 320, HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed };
        var words = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(heading);
        words.Children.Add(about);
        words.Children.Add(bar);
        var buttons = Ui.Row(8);
        buttons.VerticalAlignment = VerticalAlignment.Center;
        var icon = new SymbolIcon(Symbol.Download) { Foreground = Bits.Accent };
        var panel = Ui.Panel(Bits.Cols(16, (icon, GridLength.Auto), (words, new GridLength(1, GridUnitType.Star)), (buttons, GridLength.Auto)));

        var shown = "";
        var had = -1;
        void Update()
        {
            var have = all.Where(Downloads.Has).ToList();
            var rest = all.Where(v => !Downloads.Has(v)).ToList();
            var busy = rest.Where(v => Downloads.Share(v) is not null).ToList();
            var why = rest.Select(v => Downloads.Failed(v)).FirstOrDefault(x => x is not null);
            had = have.Count;
            heading.Text = rest.Count == 0 ? $"All {all.Count} recordings are on this PC"
                : have.Count == 0 ? $"{all.Count} recordings, streaming from the web"
                : $"{have.Count} of {all.Count} recordings on this PC";
            about.Text = rest.Count == 0 ? $"{Downloads.Size(have.Sum(v => v.Bytes))}, ready to watch offline"
                : why is not null ? "Not every download worked: " + why
                : "Download them to watch offline";
            about.Visibility = busy.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            bar.Visibility = busy.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            bar.Value = (have.Count + busy.Sum(v => Downloads.Share(v) ?? 0)) / all.Count;

            // the buttons are only made again when what they'd do has changed
            var now = $"{have.Count} {rest.Count} {busy.Count > 0}";
            if (now == shown) return;
            shown = now;
            buttons.Children.Clear();
            if (busy.Count > 0)
                buttons.Children.Add(Ui.Button("Stop", () => { foreach (var v in all) Downloads.Cancel(v); }));
            else if (rest.Count > 0)
                buttons.Children.Add(Ui.Button($"Download {(have.Count == 0 ? "All" : "the Rest")} ({Downloads.Size(rest.Sum(v => v.Bytes))})",
                    () => { foreach (var v in rest) Downloads.Start(v); }));
            if (have.Count > 0 && busy.Count == 0)
                buttons.Children.Add(Ui.Button("Remove…", () => _ = Clear(have)));
        }

        void On(string file) => Update();
        // files can also arrive from tools/get_videos.py
        var look = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
        look.Tick += (_, _) => { if (all.Count(Downloads.Has) != had) Downloads.Refresh(); };
        panel.Loaded += (_, _) => { Downloads.Changed -= On; Downloads.Changed += On; look.Start(); Update(); };
        panel.Unloaded += (_, _) => { Downloads.Changed -= On; look.Stop(); };
        Update();
        return panel;
    }

    private async Task Clear(List<Video> have)
    {
        if (!await Ui.Ask(main, $"Remove this course's {have.Count} downloaded recordings?",
                $"This frees {Downloads.Size(have.Sum(v => v.Bytes))} once the Recycle Bin is emptied. You can still stream them, or download them again.",
                "Move to Recycle Bin")) return;
        foreach (var v in have) Downloads.Remove(v);
    }

    /// Two columns when there's room, split so they end at about the same height.
    private Grid Sections()
    {
        static int Size(Section s) => s.Lessons.Count + 2;
        var all = Course.Sections.Sum(Size);
        var (sum, n) = (0, 0);
        foreach (var s in Course.Sections)
        {
            if (sum + Size(s) / 2 >= all / 2 && n > 0) break;
            sum += Size(s);
            n++;
        }
        var first = Ui.Column(18);
        var second = Ui.Column(18);
        var recorded = Course.Lessons.Any(l => l.Video?.File is not null);
        for (var i = 0; i < Course.Sections.Count; i++)
            (i < n ? first : second).Children.Add(Panel(Course.Sections[i], recorded));
        var star = new GridLength(1, GridUnitType.Star);
        if (second.Children.Count == 0)
        {
            var one = new Grid();
            one.Children.Add(first);
            return one;
        }
        return Bits.Beside(first, second, star, star, 878, 18);
    }

    private Border Panel(Section s, bool recorded)
    {
        var heading = Bits.Section(s.Title);
        heading.FontSize = 16;
        var when = Ui.Quiet(s.When ?? "");
        when.VerticalAlignment = VerticalAlignment.Bottom;
        var head = Bits.Cols(8, (heading, new GridLength(1, GridUnitType.Star)), (when, GridLength.Auto));
        head.Margin = new Thickness(6, 0, 6, 4);
        var list = new StackPanel { Spacing = 2 };
        list.Children.Add(head);
        foreach (var l in s.Lessons) list.Children.Add(Row(l, s.Lessons.Count > 1, recorded));
        return Ui.Panel(list, 10);
    }

    private Grid Row(Lesson l, bool several, bool recorded)
    {
        var progress = main.Library.Progress;
        var icon = new SymbolIcon();
        void Mark()
        {
            var done = progress.Done(l.Id);
            icon.Symbol = done ? Symbol.Accept : l.Video is not null ? Symbol.Play : l.Docs.Count == 0 ? Symbol.People : Symbol.Document;
            if (done) icon.Foreground = Bits.Accent;
            else { icon.ClearValue(IconElement.ForegroundProperty); }
        }
        Mark();
        var title = Ui.Body(l.Title);
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        title.VerticalAlignment = VerticalAlignment.Center;
        var when = Ui.Quiet(several ? l.When ?? "" : "");
        when.VerticalAlignment = VerticalAlignment.Center;
        var length = Ui.Quiet(l.Seconds is { } s && s > 0 ? Spans.Of(s) : "");
        length.VerticalAlignment = VerticalAlignment.Center;
        var line = Bits.Cols(10, (icon, GridLength.Auto), (title, new GridLength(1, GridUnitType.Star)), (when, GridLength.Auto), (length, GridLength.Auto));
        var open = Bits.Plain(line, () => main.Open(Course, l), l.Title, new Thickness(6, 7, 6, 7));

        var finished = new MenuFlyoutItem();
        finished.Click += (_, _) =>
        {
            progress.SetDone(l.Id, !progress.Done(l.Id));
            progress.Save();
            Mark();
            Count();
            main.Courses();
        };
        var today = new MenuFlyoutItem { Text = "Study Today" };
        today.Click += (_, _) => { progress.Schedule(l.Id, Progress.Today); progress.Save(); };
        var tomorrow = new MenuFlyoutItem { Text = "Study Tomorrow" };
        tomorrow.Click += (_, _) => { progress.Schedule(l.Id, Progress.Day(DateTime.Now.AddDays(1))); progress.Save(); };
        var menu = new MenuFlyout();
        menu.Opening += (_, _) => finished.Text = progress.Done(l.Id) ? "Mark as Not Done" : "Mark as Done";
        menu.Items.Add(finished);
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(today);
        menu.Items.Add(tomorrow);
        open.ContextFlyout = menu;

        FrameworkElement end = l.Video is { File: not null } v ? Downloads.Dot(v) : new Grid { Width = recorded ? 40 : 0 };
        return Bits.Cols(4, (open, new GridLength(1, GridUnitType.Star)), (end, GridLength.Auto));
    }
}
