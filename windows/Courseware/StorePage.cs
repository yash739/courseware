using System.Globalization;
using System.Net;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Animation;

namespace Courseware.App;

/// "Get More Courses": MIT's own course search, and tools/add_course.py to fetch and unpack what's chosen.
/// What was found and what's being added are kept here, so both carry on while you're elsewhere.
public sealed class StorePage : UserControl, ILeave, ISearch
{
    private enum State { Waiting, Busy, Failed }
    private sealed record Job(State State, string Words = "", double? Part = null);

    // kept while you're away
    private static readonly HttpClient Web = new() { Timeout = TimeSpan.FromSeconds(30) };
    private static string query = "", subject = "Finance", looked = "";
    private static bool videos, loading;
    private static List<Listing> found = [];
    private static int total, batch;
    private static string? problem;
    private static CancellationTokenSource? asking;
    private static readonly Dictionary<string, Job> jobs = [];
    private static readonly Queue<Func<Task>> waiting = new();
    private static event Action? Listed;
    private static event Action? Worked;
    /// A course is being added or removed right now.
    public static bool Active { get; private set; }

    private readonly MainWindow main;
    private readonly TextBlock about = Ui.Quiet("");
    private readonly StackPanel pasted = new(), more = new() { Spacing = 8, Margin = new Thickness(0, 16, 0, 24), HorizontalAlignment = HorizontalAlignment.Center };
    private readonly StackPanel list = new()
    {
        ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }],
        OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(220) },
    };
    private readonly StackPanel nothing = new() { Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly List<(string Slug, ContentControl Holder)> buttons = [];
    private readonly ScrollViewer scroll;
    private int shownBatch = -1, shownRows;
    private string? shownPasted;

    public string Hint => "Search MIT's courses, or paste an address";

    public StorePage(MainWindow main)
    {
        this.main = main;

        var head = Ui.Head("Get More Courses", "");
        ((StackPanel)head.Children[0]).Children.Add(about);

        // the row of subjects when it fits, a menu when it doesn't
        var names = Catalogue.Subjects.Select(s => s.Name).ToList();
        var row = new SelectorBar();
        foreach (var name in names) row.Items.Add(new SelectorBarItem { Text = name });
        row.SelectedItem = row.Items[Math.Max(names.IndexOf(subject), 0)];
        var menu = Ui.Pick(names, Math.Max(names.IndexOf(subject), 0), _ => { });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(menu, "Subject");
        void Choose(int i)
        {
            if (i < 0 || names[i] == subject) return;
            subject = names[i];
            row.SelectedItem = row.Items[i];
            menu.SelectedIndex = i;
            Look();
        }
        row.SelectionChanged += (_, _) => Choose(row.Items.IndexOf(row.SelectedItem));
        menu.SelectionChanged += (_, _) => Choose(menu.SelectedIndex);
        var withVideos = new CheckBox { Content = "With lecture videos", IsChecked = videos, VerticalAlignment = VerticalAlignment.Center };
        withVideos.Click += (_, _) => { videos = withVideos.IsChecked == true; Look(); };
        var subjects = new Grid();
        row.HorizontalAlignment = menu.HorizontalAlignment = HorizontalAlignment.Left;
        subjects.Children.Add(row);
        subjects.Children.Add(menu);
        var filters = StudyUi.Columns("*a", 16, subjects, withVideos);

        var top = StudyUi.Stack(14, head, filters);
        top.Padding = new Thickness(32, 20, 32, 12);
        top.MaxWidth = 1320;

        var results = StudyUi.Stack(0, pasted, list, more);
        results.MaxWidth = 1320;
        results.Padding = new Thickness(16, 0, 16, 0);
        scroll = new ScrollViewer { Content = results };

        var page = new Grid();
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        page.Children.Add(top);
        var under = new Border { Child = scroll, BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, 1, 0, 0) };
        Grid.SetRow(under, 1);
        page.Children.Add(under);
        Grid.SetRow(nothing, 1);
        page.Children.Add(nothing);
        Content = page;

        void Fit(double width)
        {
            var wide = width >= 1040;
            row.Visibility = wide ? Visibility.Visible : Visibility.Collapsed;
            menu.Visibility = wide ? Visibility.Collapsed : Visibility.Visible;
        }
        Fit(0);
        SizeChanged += (_, e) => Fit(e.NewSize.Width);

        Listed += Draw;
        Worked += DrawButtons;
        // the search box starts empty on a new page, so an old search for words is looked up again without them
        var stale = query.Length > 0;
        query = "";
        if (stale || (found.Count == 0 && !loading)) Look();
        else Draw();
    }

    public void Search(string words)
    {
        if (words == query) return;
        query = words;
        Look();
    }

    public Task Leave() => Task.CompletedTask;

    public void Release()
    {
        Listed -= Draw;
        Worked -= DrawButtons;
    }

    // searching

    /// A pasted ocw.mit.edu address, which can be added directly.
    private static string? Pasted
    {
        get
        {
            var m = Regex.Match(query, @"ocw\.mit\.edu/courses/([a-z0-9-]+)");
            return m.Success ? m.Groups[1].Value : null;
        }
    }

    private static async void Look(bool further = false)
    {
        asking?.Cancel();   // what's already listed stays, dimmed, until the new results are in
        var mine = asking = new CancellationTokenSource();
        loading = true;
        problem = null;
        try
        {
            Listed?.Invoke();
            if (!further && query.Length > 0) await Task.Delay(300, mine.Token);
            looked = query;
            using var response = await Web.GetAsync(Catalogue.Query(query, subject, videos, further ? found.Count : 0), mine.Token);
            response.EnsureSuccessStatusCode();
            var (count, results) = Catalogue.Read(await response.Content.ReadAsStringAsync(mine.Token));
            if (mine.IsCancellationRequested) return;
            var known = further ? found.Select(f => f.Slug).ToHashSet() : [];
            var fresh = results.Where(r => !known.Contains(r.Slug)).ToList();
            if (further) found = [.. found, .. fresh];
            else { batch++; found = fresh; }
            total = count;
        }
        catch (Exception e)
        {
            if (mine.IsCancellationRequested) return;
            Places.Log("Searching MIT's courses: " + e.Message);
            if (!further) { batch++; found = []; total = 0; }
            problem = "MIT's course list couldn't be reached. Check your connection and try again.";
        }
        loading = false;
        Listed?.Invoke();
    }

    // showing

    private void Draw()
    {
        about.Text = total > 0 && !loading ? $"{total.ToString("N0", CultureInfo.CurrentCulture)} courses" : "MIT OpenCourseWare";

        var address = Pasted;
        if (address != shownPasted)
        {
            shownPasted = address;
            pasted.Children.Clear();
            if (address is not null)
            {
                var name = Ui.Strong(address);
                name.VerticalAlignment = VerticalAlignment.Center;
                var line = StudyUi.Columns("*a", 14, name, Holder(address));
                line.Padding = new Thickness(16);
                pasted.Children.Add(new Border { Child = line, BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, 0, 0, 1) });
            }
        }

        if (shownBatch != batch)
        {
            shownBatch = batch;
            shownRows = 0;
            list.Children.Clear();
            buttons.RemoveAll(b => b.Slug != shownPasted);
            scroll.ChangeView(null, 0, null, true);
        }
        for (; shownRows < found.Count; shownRows++) list.Children.Add(Row(found[shownRows]));
        list.Opacity = loading && found.Count > 0 ? 0.45 : 1;

        more.Children.Clear();
        if (loading && found.Count == 0) more.Children.Add(new ProgressRing { IsActive = true, Width = 28, Height = 28 });
        else if (!loading && problem is not null && found.Count > 0)
        {
            more.Children.Add(Ui.Quiet(problem));
            var again = Ui.Button("Try Again", () => Look(true));
            again.HorizontalAlignment = HorizontalAlignment.Center;
            more.Children.Add(again);
        }
        else if (!loading && found.Count < total) more.Children.Add(Ui.Button("Show More", () => Look(true)));

        nothing.Children.Clear();
        if (found.Count == 0 && !loading && (problem is not null || address is null))
        {
            var heading = Ui.Heading(problem is not null ? "Can't search right now" : looked.Trim().Length > 0 ? $"No results for “{looked.Trim()}”" : "No results");
            heading.HorizontalAlignment = HorizontalAlignment.Center;
            var why = Ui.Quiet(problem ?? "Check the spelling or try a new search.");
            why.TextAlignment = TextAlignment.Center;
            why.MaxWidth = 420;
            nothing.Children.Add(heading);
            nothing.Children.Add(why);
            if (problem is not null)
            {
                var retry = Ui.Button("Try Again", () => Look(), true);
                retry.HorizontalAlignment = HorizontalAlignment.Center;
                nothing.Children.Add(retry);
            }
        }
    }

    private FrameworkElement Row(Listing c)
    {
        var picture = Ui.Picture(c.Image, 80);
        picture.Width = 128;
        picture.VerticalAlignment = VerticalAlignment.Top;

        static TextBlock Lines(TextBlock t, int n)
        {
            t.MaxLines = n;
            t.TextTrimming = TextTrimming.CharacterEllipsis;
            return t;
        }
        var blurb = WebUtility.HtmlDecode(Regex.Replace(c.Description, "<[^>]+>", "")).Replace('\n', ' ').Trim();
        var has = Lines(Ui.Quiet(string.Join(", ", c.Has)), 1);
        has.FontSize = 12;
        var text = StudyUi.Stack(4, Lines(Ui.Strong(c.Title), 2), Lines(Ui.Quiet(c.Line), 1), Lines(Ui.Quiet(blurb), 2), has);

        var row = StudyUi.Columns("a*a", 14, picture, text, Holder(c.Slug));
        row.Padding = new Thickness(4, 14, 4, 14);
        return new Border { Child = row, BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, 0, 0, 1) };
    }

    private ContentControl Holder(string slug)
    {
        var holder = new ContentControl
        {
            Width = 150, IsTabStop = false, VerticalAlignment = VerticalAlignment.Top,
            HorizontalContentAlignment = HorizontalAlignment.Right,
        };
        buttons.Add((slug, holder));
        Fill(slug, holder);
        return holder;
    }

    private void DrawButtons()
    {
        foreach (var (slug, holder) in buttons) Fill(slug, holder);
    }

    /// Add, waiting, how far along, what went wrong, or in your library.
    private void Fill(string slug, ContentControl holder)
    {
        var column = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Right };
        static TextBlock Small(string s)
        {
            var t = Ui.Quiet(s);
            t.FontSize = 12;
            t.TextAlignment = TextAlignment.Right;
            t.HorizontalAlignment = HorizontalAlignment.Right;
            return t;
        }
        static Button Right(Button b)
        {
            b.HorizontalAlignment = HorizontalAlignment.Right;
            return b;
        }

        if (main.Library.Courses.FirstOrDefault(c => c.Site == slug) is { } have)
        {
            column.Children.Add(Right(Ui.Button("Open", () => main.Open(have))));
            column.Children.Add(Small("In your library"));
        }
        else if (!jobs.TryGetValue(slug, out var job))
        {
            column.Children.Add(Right(Ui.Button("Add", () =>
            {
                if (main.Library.Everyones.FirstOrDefault(c => c.Site == slug) is { } here) _ = Take(here);
                else Add(main, slug);
            }, true)));
        }
        else if (job.State == State.Waiting) column.Children.Add(Small("Waiting"));
        else if (job.State == State.Busy)
        {
            // the same bar is moved along, rather than a new one drawn each time
            if (holder.Content is StackPanel { Tag: "busy" } busy && busy.Children[0] is ProgressBar bar && busy.Children[1] is TextBlock said)
            {
                Move(bar, job.Part);
                said.Text = job.Words;
                return;
            }
            var fresh = new ProgressBar { Maximum = 1, Width = 140, Margin = new Thickness(0, 8, 0, 4) };
            Move(fresh, job.Part);
            column.Children.Add(fresh);
            column.Children.Add(Small(job.Words));
            column.Tag = "busy";
        }
        else
        {
            column.Children.Add(Right(Ui.Button("Try Again", () => Add(main, slug))));
            var why = Small(job.Words);
            why.Opacity = 1;
            why.Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["SystemFillColorCriticalBrush"];
            column.Children.Add(why);
        }
        holder.Content = column;

        static void Move(ProgressBar bar, double? part)
        {
            bar.IsIndeterminate = part is null;
            if (part is { } p) bar.Value = p;
        }
    }

    // adding and removing, one at a time

    private static async void Next()
    {
        if (Active || waiting.Count == 0) return;
        Active = true;
        var step = waiting.Dequeue();
        try { await step(); }
        catch (Exception e) { Places.Log("Adding or removing a course: " + e); }
        Active = false;
        Next();
    }

    /// Fetches a course from MIT, after any already on the way.
    public static void Add(MainWindow main, string slug)
    {
        if (jobs.TryGetValue(slug, out var there) && there.State != State.Failed) return;
        jobs[slug] = new Job(State.Waiting);
        waiting.Enqueue(() => Fetch(main, slug));
        Worked?.Invoke();
        Next();
    }

    private static async Task Fetch(MainWindow main, string slug)
    {
        jobs[slug] = new Job(State.Busy, "Starting");
        Worked?.Invoke();
        string? added = null;
        try
        {
            await Library.Tool((kind, rest) =>
            {
                switch (kind)
                {
                    case "status": jobs[slug] = new Job(State.Busy, rest); break;
                    case "progress":
                        jobs[slug] = new Job(State.Busy, "Downloading", double.TryParse(rest, CultureInfo.InvariantCulture, out var v) ? v : null);
                        break;
                    case "added": added = rest; break;
                    case "error": jobs[slug] = new Job(State.Failed, rest); break;
                    default: return;
                }
                Worked?.Invoke();
            }, slug);
        }
        catch (Exception e)
        {
            Places.Log("The course importer: " + e);
            jobs[slug] = new Job(State.Failed, "The course importer couldn't start: " + e.Message);
        }
        if (added is not null)
        {
            var progress = main.Library.Progress;
            if (progress.Mine is { } mine && !mine.Contains(added)) progress.SetMine(mine.Append(added));
            progress.Open(added);    // a new course starts out as recent
            progress.Save();
            await main.Library.Reload();
            main.Courses();
            jobs.Remove(slug);
        }
        else if (!jobs.TryGetValue(slug, out var job) || job.State != State.Failed)
            jobs[slug] = new Job(State.Failed, "Something went wrong while adding this course. Try again.");
        Worked?.Invoke();
    }

    /// Already on this PC for someone else: it only has to join your list.
    private async Task Take(Course c)
    {
        try
        {
            var progress = main.Library.Progress;
            var mine = progress.Mine ?? main.Library.Courses.Select(x => x.Id).ToList();
            if (!mine.Contains(c.Id)) mine.Add(c.Id);
            progress.SetMine(mine);
            progress.Open(c.Id);
            progress.Save();
            await main.Library.Reload();
            main.Courses();
            Worked?.Invoke();
        }
        catch (Exception e) { Places.Log("Taking a course: " + e); }
    }

    /// With several people here, a course only leaves your own list; someone else may be using its files.
    /// The task ends when the course has gone.
    public static Task Remove(MainWindow main, Course course)
    {
        var done = new TaskCompletionSource();
        waiting.Enqueue(async () =>
        {
            try
            {
                if (People() > 1)
                {
                    var progress = main.Library.Progress;
                    var mine = progress.Mine ?? main.Library.Courses.Select(x => x.Id).ToList();
                    mine.Remove(course.Id);
                    progress.SetMine(mine);
                    progress.Save();
                }
                else
                {
                    var said = "";
                    if (!await Library.Tool((kind, rest) => { if (kind == "error") said = rest; }, "--remove", course.Id))
                        main.Say("The course couldn't be removed", said, InfoBarSeverity.Error);
                }
                await main.Library.Reload();
                main.Courses();
                Worked?.Invoke();
            }
            catch (Exception e)
            {
                Places.Log("Removing a course: " + e);
                main.Say("The course couldn't be removed", e.Message, InfoBarSeverity.Error);
            }
            finally { done.TrySetResult(); }
        });
        Next();
        return done.Task;
    }

    private static int People()
    {
        try
        {
            var list = Path.Combine(Places.Root, "People", "people.json");
            return File.Exists(list) && JsonNode.Parse(File.ReadAllText(list)) is JsonArray a ? a.Count : 1;
        }
        catch (Exception e) when (e is IOException or System.Text.Json.JsonException) { return 1; }
    }
}
