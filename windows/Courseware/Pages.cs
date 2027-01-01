using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Courseware.App;

public sealed class HomePage : UserControl
{
    public HomePage(MainWindow main)
    {
        var lib = main.Library;
        var page = Ui.Column(20, Ui.Title("Home"));
        if (lib.Now() is var (course, lesson))
        {
            var seen = lib.Progress.Seen(lesson.Id) > 0;
            page.Children.Add(Ui.Card(Ui.Column(4, Ui.Quiet(course.Title), Ui.Heading(lesson.Title), Ui.Quiet(seen ? "Continue where you stopped" : "Start here")),
                () => main.Open(course, lesson)));
        }
        if (lib.Courses.Count > 0)
        {
            var list = Ui.Column(8, Ui.Heading("Your courses"));
            foreach (var c in lib.Courses)
            {
                var done = c.Lessons.Count(l => lib.Progress.Done(l.Id));
                var total = c.Lessons.Count();
                var bar = new ProgressBar { Maximum = Math.Max(total, 1), Value = done, Width = 260, HorizontalAlignment = HorizontalAlignment.Left };
                list.Children.Add(Ui.Card(Ui.Column(6, Ui.Strong(c.Title), Ui.Quiet($"{c.Id} · {c.Term} · {done} of {total} lessons done"), bar), () => main.Open(c)));
            }
            page.Children.Add(list);
        }
        page.Children.Add(AddCourse(main));
        page.Children.Add(Ui.Quiet("Course materials are from MIT OpenCourseWare (ocw.mit.edu), licensed CC BY-NC-SA. Courseware isn't endorsed by MIT."));
        Content = Ui.Page(page);
    }

    private static UIElement AddCourse(MainWindow main)
    {
        var address = new TextBox { PlaceholderText = "ocw.mit.edu/courses/…", Width = 460 };
        var status = Ui.Quiet("Open a course at ocw.mit.edu, copy its address, and paste it here.");
        var bar = new ProgressBar { Maximum = 1, Width = 460, HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed };
        Button? add = null;
        add = Ui.Button("Add course", async () =>
        {
            if (address.Text.Trim().Length == 0) return;
            add!.IsEnabled = false;
            bar.Visibility = Visibility.Visible;
            bar.IsIndeterminate = true;
            var ok = await Library.Add(address.Text.Trim(), (kind, rest) =>
            {
                if (kind is "status" or "error" or "note") status.Text = rest;
                if (kind == "status") bar.IsIndeterminate = true;
                if (kind == "progress" && double.TryParse(rest, System.Globalization.CultureInfo.InvariantCulture, out var v)) { bar.IsIndeterminate = false; bar.Value = v; }
            });
            add.IsEnabled = true;
            bar.Visibility = Visibility.Collapsed;
            if (!ok) return;
            await main.Library.Reload();
            main.Courses();
            main.Home();
        }, true);
        return Ui.Column(8, Ui.Heading("Add a course"), status, Ui.Row(8, address, add), bar);
    }
}

public sealed class CoursePage : UserControl
{
    public CoursePage(MainWindow main, Course course)
    {
        var page = Ui.Column(18, Ui.Title(course.Title), Ui.Quiet($"{course.Id} · {course.Term} · {string.Join(", ", course.Instructors)}"), Ui.Body(course.About));
        foreach (var section in course.Sections)
        {
            var list = Ui.Column(4, Ui.Heading(section.Title));
            if (section.When is { Length: > 0 } when) list.Children.Add(Ui.Quiet(when));
            foreach (var l in section.Lessons)
            {
                var done = main.Library.Progress.Done(l.Id);
                var icon = new SymbolIcon(done ? Symbol.Accept : l.Video is null ? Symbol.Document : Symbol.Play);
                var about = l.Seconds is { } s && s > 60 ? $"about {Math.Round(s / 60)} min" : "";
                list.Children.Add(Ui.Card(Ui.Row(12, icon, Ui.Column(0, Ui.Body(l.Title), Ui.Quiet(about))), () => main.Open(course, l)));
            }
            page.Children.Add(list);
        }
        Content = Ui.Page(page);
    }
}

public sealed class SearchPage : UserControl
{
    public int Count { get; }
    public SearchPage(MainWindow main, string query)
    {
        var found = Search.Find(main.Library.Passages, query);
        Count = found.Count;
        var page = Ui.Column(18, Ui.Title(found.Count == 0 ? $"Nothing found for “{query}”" : $"Results for “{query}”"));
        var results = found.Select(p => (p, at: main.Library.Find(p.L))).Where(x => x.at is not null);
        foreach (var byCourse in results.GroupBy(x => x.at!.Value.Course))
        {
            var block = Ui.Column(8, Ui.Heading(byCourse.Key.Title));
            foreach (var byLesson in byCourse.GroupBy(x => x.at!.Value.Lesson))
            {
                block.Children.Add(Ui.Strong(byLesson.Key.Title));
                foreach (var (p, _) in byLesson)
                {
                    var where = p.T is { } t ? Text.Clock(t) : p.P is { } n ? $"page {n + 1}" : "";
                    var line = p.X.Length > 220 ? p.X[..220] + "…" : p.X;
                    var card = where.Length > 0 ? Ui.Column(2, Ui.Quiet(where), Ui.Body(line)) : Ui.Column(2, Ui.Body(line));
                    block.Children.Add(Ui.Card(card,
                        () => main.Open(byCourse.Key, byLesson.Key, p.T, p.D, p.P)));
                }
            }
            page.Children.Add(block);
        }
        Content = Ui.Page(page);
    }
}
