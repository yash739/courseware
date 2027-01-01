using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;

namespace Courseware.App;

/// A few pieces the study pages share.
internal static class StudyUi
{
    /// A column with no entrance of its own, for things that are redrawn while you look at them.
    public static StackPanel Stack(double gap, params UIElement[] items)
    {
        var p = new StackPanel { Spacing = gap };
        foreach (var i in items) p.Children.Add(i);
        return p;
    }

    public static MenuFlyoutItem Item(string text, Action click)
    {
        var i = new MenuFlyoutItem { Text = text };
        i.Click += (_, _) => click();
        return i;
    }

    public static Brush Line => (Brush)Application.Current.Resources["DividerStrokeColorDefaultBrush"];

    /// A button that looks like plain content until pointed at.
    public static Button Plain(UIElement content, Action click)
    {
        var b = new Button
        {
            Content = content, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left, Padding = new Thickness(6, 4, 6, 4),
        };
        b.Click += (_, _) => click();
        return b;
    }

    /// A circle to tick: filled and green once done.
    public static Button Tick(bool done, Action click)
    {
        var icon = new FontIcon { Glyph = done ? "\uEC61" : "\uEA3A", FontSize = 18 };
        if (done) icon.Foreground = new SolidColorBrush(Theme.Rgb(0x34C759));
        else icon.Opacity = 0.6;
        var tip = done ? "Mark as not done" : "Mark as done";
        var b = Plain(icon, click);
        b.HorizontalAlignment = HorizontalAlignment.Left;
        b.VerticalAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(b, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tip);
        return b;
    }

    /// Fades something out and closes the space it took, before it's taken away.
    public static Task Collapse(FrameworkElement e)
    {
        var done = new TaskCompletionSource();
        var time = new Duration(TimeSpan.FromMilliseconds(220));
        var shrink = new DoubleAnimation
        {
            From = e.ActualHeight, To = 0, Duration = time, EnableDependentAnimation = true,
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut },
        };
        var fade = new DoubleAnimation { To = 0, Duration = time };
        Storyboard.SetTarget(shrink, e);
        Storyboard.SetTargetProperty(shrink, "Height");
        Storyboard.SetTarget(fade, e);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var board = new Storyboard();
        board.Children.Add(shrink);
        board.Children.Add(fade);
        board.Completed += (_, _) => done.TrySetResult();
        board.Begin();
        return done.Task;
    }

    /// A grid with one stretching column between fixed ones: "a*a" is auto, star, auto.
    public static Grid Columns(string shape, double gap, params FrameworkElement[] items)
    {
        var g = new Grid { ColumnSpacing = gap };
        for (var i = 0; i < items.Length; i++)
        {
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = shape[i] == '*' ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            Grid.SetColumn(items[i], i);
            g.Children.Add(items[i]);
        }
        return g;
    }
}

/// Problem sets, exams and cases from every course.
public sealed class WorkPage : UserControl, ISearch
{
    private readonly MainWindow main;
    private List<Work> all = [];
    private WorkKind? kind;
    private string words = "";
    private bool ready, busy;
    private readonly TextBlock about = Ui.Quiet("");
    private readonly StackPanel list = new() { Spacing = 28, ChildrenTransitions = [new EntranceThemeTransition { IsStaggeringEnabled = true }] };

    public string Hint => "Search problem sets and exams";

    public WorkPage(MainWindow main)
    {
        this.main = main;
        var head = Ui.Head("Problem Sets & Exams", "");
        ((StackPanel)head.Children[0]).Children.Add(about);

        var kinds = new SelectorBar();
        foreach (var name in new[] { "All", "Problem sets", "Exams", "Cases" }) kinds.Items.Add(new SelectorBarItem { Text = name });
        kinds.SelectedItem = kinds.Items[0];
        kinds.SelectionChanged += (_, _) =>
        {
            var i = kinds.Items.IndexOf(kinds.SelectedItem);
            kind = i <= 0 ? null : i == 1 ? WorkKind.Sets : i == 2 ? WorkKind.Exams : WorkKind.Cases;
            Draw();
        };
        var hide = new CheckBox { Content = "Hide finished", IsChecked = main.Library.Settings.On("workHideDone", false), VerticalAlignment = VerticalAlignment.Center };
        hide.Click += (_, _) => { main.Library.Settings.Set("workHideDone", hide.IsChecked == true); Draw(); };

        var page = StudyUi.Stack(20, head, Ui.Row(20, kinds, hide), list);
        Content = Ui.Page(page);
        _ = Load();
    }

    private async Task Load()
    {
        try
        {
            var courses = main.Library.Courses;
            all = await Task.Run(() => Works.Find(courses));
            ready = true;
            Draw();
        }
        catch (Exception e) { Places.Log("Problem sets: " + e); }
    }

    public void Search(string text)
    {
        words = Text.Fold(text).Trim();
        if (ready) Draw();
    }

    private bool Finished(Work w) => w.Own ? main.Library.Progress.Done(w.Lesson) : main.Library.Progress.Worked(w.Id);

    private bool Matches(Work w)
    {
        if (words.Length == 0) return true;
        var at = main.Library.Find(w.Lesson);
        var t = Text.Fold($"{w.Title} {at?.Lesson.Title} {at?.Course.Title}");
        return words.Split(' ', StringSplitOptions.RemoveEmptyEntries).All(word => t.Contains(word, StringComparison.Ordinal));
    }

    private void Draw()
    {
        var hide = main.Library.Settings.On("workHideDone", false);
        var some = all.Where(w => (kind is null || w.Kind == kind) && !(hide && Finished(w)) && Matches(w)).ToList();
        var todo = all.Count(w => !Finished(w));
        about.Text = all.Count == 0 ? "" : $"{todo} to do";

        list.Children.Clear();
        foreach (var c in main.Library.Near)
        {
            var mine = some.Where(w => w.Course == c.Id).ToList();
            if (mine.Count == 0) continue;
            var every = all.Where(w => w.Course == c.Id && (kind is null || w.Kind == kind)).ToList();
            var title = Ui.Heading(c.Title);
            title.TextWrapping = TextWrapping.NoWrap;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var count = Ui.Quiet($"{every.Count(Finished)} of {every.Count} done");
            count.VerticalAlignment = VerticalAlignment.Bottom;
            var rows = new StackPanel();
            for (var i = 0; i < mine.Count; i++)
                rows.Children.Add(new Border { Child = Row(c, mine[i]), BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, i == 0 ? 0 : 1, 0, 0) });
            list.Children.Add(StudyUi.Stack(10, StudyUi.Columns("*a", 12, title, count), Ui.Panel(rows, 6)));
        }
        if (some.Count == 0 && all.Count > 0)
        {
            var nothing = Ui.Heading("Nothing left here");
            nothing.HorizontalAlignment = HorizontalAlignment.Center;
            nothing.Margin = new Thickness(0, 48, 0, 0);
            list.Children.Add(nothing);
        }
        // only the first drawing makes an entrance
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => list.ChildrenTransitions = []);
    }

    private FrameworkElement Row(Course c, Work w)
    {
        var done = Finished(w);
        var at = main.Library.Find(w.Lesson);
        var title = Ui.Strong(w.Title);
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        title.Opacity = done ? 0.6 : 1;
        var line = Ui.Quiet(string.Join(", ", new[]
        {
            w.Kind == WorkKind.Sets ? "" : w.Kind == WorkKind.Exams ? "Exam" : "Case",
            "about " + Spans.Of(w.Seconds),
            at?.Lesson.Due ?? "",
            w.Title.Contains("with solution", StringComparison.OrdinalIgnoreCase) ? "" : w.Answers.Count == 0 ? "no solutions from MIT" : "",
        }.Where(s => s.Length > 0)));

        var open = StudyUi.Plain(StudyUi.Stack(2, title, line), () => Open(c, w, w.Tasks.FirstOrDefault() ?? w.Answers.FirstOrDefault()));
        var extras = Ui.Row(8);
        extras.VerticalAlignment = VerticalAlignment.Center;
        if (w.Tasks.Count > 1) extras.Children.Add(Files("Files", c, w, w.Tasks));
        if (w.Answers.Count == 1) extras.Children.Add(Ui.Button("Solutions", () => Open(c, w, w.Answers[0])));
        else if (w.Answers.Count > 1) extras.Children.Add(Files("Solutions", c, w, w.Answers));

        FrameworkElement? row = null;
        var tick = StudyUi.Tick(done, () => _ = Finish(w, row!));
        var grid = StudyUi.Columns("a*a", 8, tick, open, extras);
        grid.Padding = new Thickness(6, 8, 10, 8);
        var menu = new MenuFlyout();
        menu.Items.Add(StudyUi.Item("Study Today", () => Plan(w, DateTime.Now)));
        menu.Items.Add(StudyUi.Item("Study Tomorrow", () => Plan(w, DateTime.Now.AddDays(1))));
        grid.ContextFlyout = menu;
        grid.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        row = grid;
        return grid;
    }

    private DropDownButton Files(string label, Course c, Work w, List<Doc> docs)
    {
        var menu = new MenuFlyout();
        foreach (var d in docs) menu.Items.Add(StudyUi.Item(d.Title, () => Open(c, w, d)));
        return new DropDownButton { Content = label, Flyout = menu };
    }

    private void Open(Course c, Work w, Doc? d)
    {
        if (main.Library.Find(w.Lesson) is var (_, lesson)) main.Open(c, lesson, doc: d?.Id);
    }

    private void Plan(Work w, DateTime day)
    {
        main.Library.Progress.Schedule(w.Lesson, Progress.Day(day));
        main.Library.Progress.Save();
    }

    private async Task Finish(Work w, FrameworkElement row)
    {
        if (busy) return;
        busy = true;
        try
        {
            var progress = main.Library.Progress;
            if (w.Own) progress.SetDone(w.Lesson, !progress.Done(w.Lesson));
            else progress.ToggleWorked(w.Id);
            progress.Save();
            if (w.Own) main.Courses();
            if (main.Library.Settings.On("workHideDone", false) && Finished(w)) await StudyUi.Collapse(row);
            Draw();
        }
        catch (Exception e) { Places.Log("Ticking: " + e.Message); }
        finally { busy = false; }
    }
}
