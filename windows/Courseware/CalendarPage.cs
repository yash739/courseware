using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.ApplicationModel.DataTransfer;

namespace Courseware.App;

/// The study plan: lessons on days, by month or week, with the chosen day at the side.
public sealed class CalendarPage : UserControl, ISearch
{
    private static readonly uint[] Tints = [0x007AFF, 0xFF9500, 0x34C759, 0xAF52DE, 0xFF2D55, 0x30B0C7, 0x5856D6, 0xA2845E];
    private static CultureInfo Culture => CultureInfo.CurrentCulture;

    private sealed record Cell(Border Box, List<PlanItem> Items, List<FrameworkElement> Chips, TextBlock More);

    private readonly MainWindow main;
    private DateTime focus = DateTime.Today;
    private string day = Progress.Today;
    private string words = "";
    private readonly Dictionary<string, Cell> cells = [];
    private int rows = 1;

    private readonly TextBlock about = Ui.Quiet(""), month = Ui.Heading("");
    private readonly Grid weekdays = new(), holder = new();
    private readonly StackPanel side = new() { Spacing = 14, Padding = new Thickness(16, 20, 16, 24) };
    private readonly ColumnDefinition sideColumn = new() { Width = new GridLength(300) };
    private readonly Button export;
    private readonly DropDownButton addLesson;

    public string Hint => "Search your plan";

    private bool ByWeek => main.Library.Settings.On("calendarWeeks", false);

    public CalendarPage(MainWindow main)
    {
        this.main = main;
        export = Ui.Button("Add to Calendar App", () => _ = Export());
        ToolTipService.SetToolTip(export, "Save your plan as a calendar file");
        var plan = Ui.Button("Plan a Course", () => _ = PlanCourse(), true);
        ToolTipService.SetToolTip(plan, "Spread a course over the days you can study");
        var head = Ui.Head("Calendar", "", export, plan);
        ((StackPanel)head.Children[0]).Children.Add(about);

        var views = new SelectorBar();
        var byMonth = new SelectorBarItem { Text = "Month" };
        var byWeek = new SelectorBarItem { Text = "Week" };
        views.Items.Add(byMonth);
        views.Items.Add(byWeek);
        views.SelectedItem = ByWeek ? byWeek : byMonth;
        views.SelectionChanged += (_, _) =>
        {
            main.Library.Settings.Set("calendarWeeks", views.SelectedItem == byWeek);
            Draw(true);
        };
        var earlier = Chevron("\uE76B", "Earlier", () => Step(-1));
        var later = Chevron("\uE76C", "Later", () => Step(1));
        var today = Ui.Button("Today", () => { focus = DateTime.Today; day = Progress.Today; Draw(true); });
        month.VerticalAlignment = VerticalAlignment.Center;
        var bar = StudyUi.Columns("*aaaa", 8, month, earlier, today, later, views);

        var left = new Grid { RowSpacing = 8, Padding = new Thickness(24, 20, 16, 16) };
        foreach (var h in new[] { GridLength.Auto, GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star) })
            left.RowDefinitions.Add(new RowDefinition { Height = h });
        left.Children.Add(head);
        Grid.SetRow(bar, 1);
        left.Children.Add(bar);
        for (var i = 0; i < 7; i++) weekdays.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(weekdays, 2);
        left.Children.Add(weekdays);
        Grid.SetRow(holder, 3);
        left.Children.Add(holder);

        var panel = new Border { Child = new ScrollViewer { Content = side }, BorderBrush = StudyUi.Line, BorderThickness = new Thickness(1, 0, 0, 0) };
        var whole = new Grid();
        whole.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        whole.ColumnDefinitions.Add(sideColumn);
        whole.Children.Add(left);
        Grid.SetColumn(panel, 1);
        whole.Children.Add(panel);
        Content = whole;
        SizeChanged += (_, e) => sideColumn.Width = new GridLength(e.NewSize.Width < 820 ? 216 : 300);
        holder.SizeChanged += (_, _) => Fit();

        addLesson = AddMenu();
        Draw(true);
    }

    private static Button Chevron(string glyph, string tip, Action click)
    {
        var b = new Button { Content = new FontIcon { Glyph = glyph, FontSize = 12 }, Padding = new Thickness(10, 8, 10, 8) };
        ToolTipService.SetToolTip(b, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tip);
        b.Click += (_, _) => click();
        return b;
    }

    private void Step(int n)
    {
        focus = ByWeek ? focus.AddDays(7 * n) : focus.AddMonths(n);
        Draw(true);
    }

    public void Search(string text)
    {
        words = Text.Fold(text).Trim();
        Draw(false);
    }

    // what's planned

    private Course? CourseOf(string lesson) => main.Library.Find(lesson)?.Course;
    private double Time(IEnumerable<PlanItem> items) => items.Sum(i => main.Library.Find(i.Lesson)?.Lesson.Seconds ?? 0);
    private List<PlanItem> Late => [.. main.Library.Progress.Plan.Where(p => string.CompareOrdinal(p.Day, Progress.Today) < 0
        && main.Library.Find(p.Lesson) is not null && !main.Library.Progress.Done(p.Lesson))];

    private Dictionary<string, List<PlanItem>> ByDay()
    {
        var wanted = words.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return main.Library.Progress.Plan.Where(p =>
        {
            if (main.Library.Find(p.Lesson) is not var (course, lesson)) return false;
            var t = Text.Fold(lesson.Title + " " + course.Title);
            return wanted.All(w => t.Contains(w, StringComparison.Ordinal));
        }).GroupBy(p => p.Day).ToDictionary(g => g.Key, g => g.ToList());
    }

    private Windows.UI.Color Tint(string lesson, byte alpha = 255)
    {
        var id = CourseOf(lesson)?.Id;
        return Theme.Rgb(Tints[Math.Max(main.Library.Courses.FindIndex(c => c.Id == id), 0) % Tints.Length], alpha);
    }

    private static DateTime StartOfWeek(DateTime d) => d.Date.AddDays(-((7 + (int)d.DayOfWeek - (int)Culture.DateTimeFormat.FirstDayOfWeek) % 7));

    private List<DateTime> Days()
    {
        if (ByWeek)
        {
            var from = StartOfWeek(focus);
            return [.. Enumerable.Range(0, 7).Select(i => from.AddDays(i))];
        }
        var first = new DateTime(focus.Year, focus.Month, 1);
        var start = StartOfWeek(first);
        var n = (first.AddMonths(1) - start).Days;
        return [.. Enumerable.Range(0, (n + 6) / 7 * 7).Select(i => start.AddDays(i))];
    }

    private void Changed()
    {
        main.Library.Progress.Save();
        Draw(false);
    }

    // the grid

    private void Draw(bool turn)
    {
        var late = Late.Count;
        about.Text = late == 0 ? "" : $"{late} lesson{(late == 1 ? "" : "s")} left from earlier";
        export.IsEnabled = main.Library.Progress.Plan.Count > 0;
        month.Text = focus.ToString("MMMM yyyy", Culture);

        var days = Days();
        weekdays.Children.Clear();
        for (var i = 0; i < 7; i++)
        {
            var name = Ui.Quiet(Culture.DateTimeFormat.GetAbbreviatedDayName(days[i].DayOfWeek));
            name.HorizontalAlignment = HorizontalAlignment.Center;
            Grid.SetColumn(name, i);
            weekdays.Children.Add(name);
        }

        var items = ByDay();
        rows = days.Count / 7;
        cells.Clear();
        var grid = new Grid { BorderBrush = StudyUi.Line, BorderThickness = new Thickness(1, 1, 0, 0) };
        for (var c = 0; c < 7; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (var r = 0; r < rows; r++) grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        for (var i = 0; i < days.Count; i++)
        {
            var k = Progress.Day(days[i]);
            var cell = MakeCell(days[i], items.TryGetValue(k, out var there) ? there : []);
            cells[k] = cell;
            Grid.SetColumn(cell.Box, i % 7);
            Grid.SetRow(cell.Box, i / 7);
            grid.Children.Add(cell.Box);
        }
        // turning to another month eases in; ticking or moving a lesson doesn't
        holder.ChildrenTransitions = turn ? [new EntranceThemeTransition { FromVerticalOffset = 10, FromHorizontalOffset = 0 }] : [];
        holder.Children.Clear();
        holder.Children.Add(grid);
        Fit();
        Select(day);
        DrawSide();
    }

    private Cell MakeCell(DateTime d, List<PlanItem> items)
    {
        var k = Progress.Day(d);
        var outside = !ByWeek && d.Month != focus.Month;
        var today = d.Date == DateTime.Today;

        var number = new TextBlock { Text = d.Day.ToString(Culture), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var circle = new Border { Child = number, MinWidth = 24, Height = 24, CornerRadius = new CornerRadius(12), HorizontalAlignment = HorizontalAlignment.Left };
        if (today)
        {
            circle.Background = new SolidColorBrush(Theme.Rgb(0xFF3B30));
            number.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
            number.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        }
        var time = Ui.Quiet(items.Count == 0 ? "" : Spans.Of(Time(items)));
        time.FontSize = 11;
        time.TextWrapping = TextWrapping.NoWrap;
        time.VerticalAlignment = VerticalAlignment.Center;
        var top = StudyUi.Columns("*a", 4, circle, time);

        var chips = new List<FrameworkElement>();
        var column = new StackPanel { Spacing = 2 };
        foreach (var i in items)
            if (Chip(i) is { } chip) { chips.Add(chip); column.Children.Add(chip); }
        var more = Ui.Quiet("");
        more.FontSize = 11;
        more.Margin = new Thickness(5, 0, 0, 0);
        column.Children.Add(more);

        var content = new Grid { RowSpacing = 3, Opacity = outside ? 0.55 : 1 };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.Children.Add(top);
        Grid.SetRow(column, 1);
        content.Children.Add(column);

        var box = new Border
        {
            Child = content, Padding = new Thickness(5), BorderBrush = StudyUi.Line, BorderThickness = new Thickness(0, 0, 1, 1),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), AllowDrop = true,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, d.ToString("D", Culture));
        box.Tapped += (_, _) => { Select(k); DrawSide(); };
        box.DragOver += (_, e) =>
        {
            if (e.DataView.Contains(StandardDataFormats.Text)) e.AcceptedOperation = DataPackageOperation.Move;
        };
        box.Drop += async (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.Text)) return;
            var wait = e.GetDeferral();
            try
            {
                var id = await e.DataView.GetTextAsync();
                if (main.Library.Progress.Plan.Any(p => p.Id == id))
                {
                    main.Library.Progress.Move(id, k);
                    day = k;
                    Changed();
                }
            }
            catch (Exception x) { Places.Log("Moving a lesson: " + x.Message); }
            finally { wait.Complete(); }
        };
        return new Cell(box, items, chips, more);
    }

    private FrameworkElement? Chip(PlanItem item)
    {
        if (main.Library.Find(item.Lesson) is not var (course, lesson)) return null;
        var done = main.Library.Progress.Done(lesson.Id);
        var mark = new Border { Width = 3, Height = 14, CornerRadius = new CornerRadius(1.5), Background = new SolidColorBrush(Tint(lesson.Id)) };
        var title = new TextBlock { Text = lesson.Title, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
        if (done)
        {
            title.TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough;
            title.Opacity = 0.6;
        }
        var row = StudyUi.Columns("a*", 5, mark, title);
        var chip = new Border { Child = row, Height = 21, CornerRadius = new CornerRadius(4), Padding = new Thickness(3, 0, 3, 0), Background = new SolidColorBrush(Tint(lesson.Id, 42)), CanDrag = true };
        ToolTipService.SetToolTip(chip, $"{lesson.Title}. Click to open, or drag to another day.");
        chip.Tapped += (_, e) => { e.Handled = true; main.Open(course, lesson); };
        chip.DragStarting += (_, e) =>
        {
            e.Data.SetText(item.Id);
            e.Data.RequestedOperation = DataPackageOperation.Move;
        };
        return chip;
    }

    /// Shows as many lessons in each day as its height holds, and counts the rest.
    private void Fit()
    {
        var height = holder.ActualHeight / Math.Max(rows, 1);
        var fit = Math.Max((int)((height - 38) / 23), 1);
        foreach (var cell in cells.Values)
        {
            var show = cell.Chips.Count <= fit ? cell.Chips.Count : Math.Max(fit - 1, 0);
            for (var i = 0; i < cell.Chips.Count; i++) cell.Chips[i].Visibility = i < show ? Visibility.Visible : Visibility.Collapsed;
            cell.More.Text = cell.Chips.Count > show ? $"{cell.Chips.Count - show} more" : "";
            cell.More.Visibility = cell.Chips.Count > show ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    private void Select(string k)
    {
        day = k;
        var accent = Theme.Current.Id == "system" ? (Windows.UI.Color)Application.Current.Resources["SystemAccentColor"] : Theme.Rgb(Theme.Current.Accent);
        accent.A = 38;
        foreach (var (date, cell) in cells)
            cell.Box.Background = new SolidColorBrush(date == k ? accent : Microsoft.UI.Colors.Transparent);
    }

    // the chosen day

    private void DrawSide()
    {
        var d = Planner.Date(day);
        var items = ByDay().TryGetValue(day, out var there) ? there : [];
        var late = Late;
        side.Children.Clear();

        var name = Ui.Strong(d.ToString("dddd, d MMMM", Culture));
        var count = Ui.Quiet(items.Count == 0 ? "Nothing planned" : $"{items.Count} lesson{(items.Count == 1 ? "" : "s")}, about {Spans.Of(Time(items))}");
        side.Children.Add(StudyUi.Stack(2, name, count));

        if (day == Progress.Today && late.Count > 0)
        {
            var move = Ui.Button("Move to Today", () =>
            {
                var ids = late.Select(p => p.Id).ToHashSet();
                main.Library.Progress.SetPlan(main.Library.Progress.Plan.Select(p => ids.Contains(p.Id) ? p with { Day = day } : p).ToList());
                Changed();
            });
            var box = StudyUi.Stack(8, Ui.Body($"{late.Count} lesson{(late.Count == 1 ? " is" : "s are")} left from earlier days."), move);
            side.Children.Add(new Border { Child = box, Padding = new Thickness(12), CornerRadius = new CornerRadius(8), Background = new SolidColorBrush(Theme.Rgb(0xFF9500, 38)) });
        }

        // grouped under the course week or topic they come from, which is a link too
        var groups = items.GroupBy(i => main.Library.Find(i.Lesson) is var (c, _)
            ? c.Id + "/" + c.Sections.FindIndex(s => s.Lessons.Any(l => l.Id == i.Lesson)) : "");
        foreach (var group in groups)
        {
            var first = group.First();
            if (main.Library.Find(first.Lesson) is not var (course, lesson)) continue;
            var section = course.Sections.FirstOrDefault(s => s.Lessons.Any(l => l.Id == lesson.Id));
            var from = Ui.Quiet(course.Title);
            from.FontSize = 12;
            var link = StudyUi.Plain(StudyUi.Stack(1, Ui.Strong(section?.Title ?? ""), from), () => main.Open(course, lesson));
            var block = StudyUi.Stack(4, link);
            foreach (var item in group)
                if (SideRow(item, d) is { } row) block.Children.Add(row);
            side.Children.Add(block);
        }

        side.Children.Add(addLesson);
        if (main.Library.Progress.Plan.Count == 0) side.Children.Add(Ui.Button("Plan a Course", () => _ = PlanCourse(), true));
    }

    private FrameworkElement? SideRow(PlanItem item, DateTime d)
    {
        if (main.Library.Find(item.Lesson) is not var (course, lesson)) return null;
        var done = main.Library.Progress.Done(lesson.Id);
        var tick = StudyUi.Tick(done, () =>
        {
            main.Library.Progress.SetDone(lesson.Id, !main.Library.Progress.Done(lesson.Id));
            main.Courses();
            Changed();
        });
        var title = Ui.Body(lesson.Title);
        title.MaxLines = 2;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var said = StudyUi.Stack(1, title);
        if (lesson.Seconds is { } s && s > 0)
        {
            var length = Ui.Quiet(Spans.Of(s));
            length.FontSize = 12;
            said.Children.Add(length);
        }
        var row = StudyUi.Columns("a*", 4, tick, StudyUi.Plain(said, () => main.Open(course, lesson)));
        row.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        var menu = new MenuFlyout();
        menu.Items.Add(StudyUi.Item("Move to Tomorrow", () => { main.Library.Progress.Move(item.Id, Progress.Day(d.AddDays(1))); Changed(); }));
        menu.Items.Add(StudyUi.Item("Remove from Calendar", () => { main.Library.Progress.Unplan(new HashSet<string> { item.Id }); Changed(); }));
        row.ContextFlyout = menu;
        return row;
    }

    private DropDownButton AddMenu()
    {
        var menu = new MenuFlyout();
        void Schedule(IEnumerable<Lesson> lessons)
        {
            foreach (var l in lessons) main.Library.Progress.Schedule(l.Id, day);
            Changed();
        }
        foreach (var c in main.Library.Courses)
        {
            var course = new MenuFlyoutSubItem { Text = c.Title };
            foreach (var s in c.Sections)
            {
                var part = new MenuFlyoutSubItem { Text = s.Title.Length > 0 ? s.Title : c.Title };
                if (s.Lessons.Count > 1)
                {
                    part.Items.Add(StudyUi.Item($"All {s.Lessons.Count} lessons", () => Schedule(s.Lessons)));
                    part.Items.Add(new MenuFlyoutSeparator());
                }
                foreach (var l in s.Lessons) part.Items.Add(StudyUi.Item(l.Title, () => Schedule([l])));
                course.Items.Add(part);
            }
            menu.Items.Add(course);
        }
        return new DropDownButton { Content = "Add Lesson", Flyout = menu };
    }

    // calendar file

    private async Task Export()
    {
        try
        {
            var lib = main.Library;
            var picker = new Windows.Storage.Pickers.FileSavePicker
            {
                SuggestedFileName = "Study plan", SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary,
            };
            picker.FileTypeChoices.Add("Calendar", new List<string> { ".ics" });
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(main));
            var file = await picker.PickSaveFileAsync();
            if (file is null) return;
            var path = file.Path;
            await File.WriteAllTextAsync(path, Planner.Calendar(lib.Progress.Plan, lib.Find, lib.Settings.Number("studyHour", 18)));
            main.Say("Study plan saved", path, InfoBarSeverity.Success);
            var open = new Button { Content = "Open" };
            open.Click += (_, _) =>
            {
                try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path) { UseShellExecute = true }); }
                catch (Exception e) { Places.Log("Opening the calendar file: " + e.Message); }
            };
            main.Notice.ActionButton = open;
        }
        catch (Exception e)
        {
            Places.Log("Saving the calendar file: " + e);
            main.Say("The calendar file couldn't be saved", e.Message, InfoBarSeverity.Error);
        }
    }

    // planning a whole course

    private async Task PlanCourse()
    {
        var lib = main.Library;
        if (lib.Courses.Count == 0) return;
        try
        {
            var current = lib.Watching.Select(x => x.Course.Id).FirstOrDefault() ?? lib.Courses[0].Id;
            var course = Ui.Pick(lib.Courses.Select(c => c.Title), Math.Max(lib.Courses.FindIndex(c => c.Id == current), 0), _ => { });
            course.Header = "Course";
            course.HorizontalAlignment = HorizontalAlignment.Stretch;
            var start = new CalendarDatePicker { Header = "Start on", Date = DateTimeOffset.Now };

            var chosen = lib.Settings.Text("studyDays", "23456");    // weekday numbers; Sunday is 1
            var toggles = new List<(ToggleButton Button, DayOfWeek Day)>();
            var week = Ui.Row(4);
            for (var i = 0; i < 7; i++)
            {
                var weekday = (DayOfWeek)(((int)Culture.DateTimeFormat.FirstDayOfWeek + i) % 7);
                var b = new ToggleButton
                {
                    Content = Culture.DateTimeFormat.GetAbbreviatedDayName(weekday), MinWidth = 56,
                    IsChecked = chosen.Contains((char)('1' + (int)weekday)),
                };
                toggles.Add((b, weekday));
                week.Children.Add(b);
            }

            int[] minutes = [30, 45, 60, 90, 120, 180, 240];
            var each = Ui.Pick(minutes.Select(m => Spans.Of(m * 60)), 3, _ => { });
            each.Header = "Time each day";
            var hours = Enumerable.Range(0, 35).Select(i => 6 + i * 0.5).ToList();
            var hour = lib.Settings.Number("studyHour", 18);
            var at = Ui.Pick(hours.Select(h => DateTime.Today.AddHours(h).ToString("t", Culture)), Math.Max(hours.IndexOf(hour), 0), _ => { });
            at.Header = "Starting at";

            var says = Ui.Quiet("");
            var replaces = Ui.Quiet("This replaces the course's current plan.");
            var content = StudyUi.Stack(14, course, start,
                StudyUi.Stack(6, Ui.Body("Study on"), week), Ui.Row(12, each, at), says, replaces);
            content.MinWidth = 440;
            var d = new ContentDialog
            {
                XamlRoot = main.Root.XamlRoot, RequestedTheme = main.Root.RequestedTheme, Title = "Plan a course", Content = new ScrollViewer { Content = content },
                PrimaryButtonText = "Add to Calendar", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary,
            };

            List<PlanItem> made = [];
            Course Picked() => lib.Courses[Math.Max(course.SelectedIndex, 0)];
            void Think()
            {
                var on = toggles.Where(t => t.Button.IsChecked == true).Select(t => t.Day).ToHashSet();
                var from = (start.Date ?? DateTimeOffset.Now).DateTime;
                var c = Picked();
                made = Planner.Spread(c.Lessons.Where(l => !lib.Progress.Done(l.Id)), from, on, minutes[Math.Max(each.SelectedIndex, 0)] * 60.0);
                says.Text = on.Count == 0 ? "Choose at least one day."
                    : made.Count == 0 ? "Every lesson in this course is done."
                    : $"{made.Count} lessons over {made.Select(p => p.Day).Distinct().Count()} days, finishing {Planner.Date(made[^1].Day).ToString("D", Culture)}.";
                replaces.Visibility = lib.Progress.Plan.Any(p => CourseOf(p.Lesson)?.Id == c.Id) ? Visibility.Visible : Visibility.Collapsed;
                d.IsPrimaryButtonEnabled = made.Count > 0;
            }
            course.SelectionChanged += (_, _) => Think();
            each.SelectionChanged += (_, _) => Think();
            start.DateChanged += (_, _) => Think();
            foreach (var t in toggles) t.Button.Click += (_, _) => Think();
            Think();

            var result = await d.ShowAsync();
            lib.Settings.Set("studyDays", string.Concat(toggles.Where(t => t.Button.IsChecked == true).Select(t => (int)t.Day + 1).Order()));
            if (at.SelectedIndex >= 0) lib.Settings.Set("studyHour", hours[at.SelectedIndex]);
            if (result != ContentDialogResult.Primary) return;
            var id = Picked().Id;
            lib.Progress.SetPlan(lib.Progress.Plan.Where(p => CourseOf(p.Lesson)?.Id != id || lib.Progress.Done(p.Lesson)).Concat(made).ToList());
            Changed();
        }
        catch (Exception e) { Places.Log("Planning a course: " + e); }
    }
}
