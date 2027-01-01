using Microsoft.UI.Windowing;

namespace Courseware.App;

/// `Courseware.exe --shots <folder>`: visits each kind of page and checks it works. It leaves `<name>.ready` while a page is
/// on screen, so that whatever is running it can photograph the window.
public static class Shots
{
    /// `--tour <folder>`: walks through the app at a person's pace, for a screen recording. `start.ready` says to start filming.
    public static async Task Tour(MainWindow main, string folder)
    {
        Directory.CreateDirectory(folder);
        static Task Rest(double s) => Task.Delay(TimeSpan.FromSeconds(s));
        void Scroll(double to) => ((main.Shown as Microsoft.UI.Xaml.Controls.UserControl)?.Content as Microsoft.UI.Xaml.Controls.ScrollViewer)?.ChangeView(null, to, null);
        try
        {
            if (main.AppWindow.Presenter is OverlappedPresenter p) p.Maximize();
            await main.Ready;
            var course = main.Library.Courses.First(c => c.Lessons.Any(l => l.Video is not null && l.Docs.Any(d => d.Kind == "pdf")));
            var lesson = course.Lessons.First(l => l.Video is not null && l.Docs.Any(d => d.Kind == "pdf"));
            main.Go(() => new SearchPage(main, "zzzzzz"), false);   // an empty page, so that Home's entrance is filmed
            await Rest(2);
            File.WriteAllText(Path.Combine(folder, "start.ready"), "");
            await Rest(3);
            main.Home(); await Rest(5);
            Scroll(500); await Rest(2); Scroll(0); await Rest(1.5);
            main.Open(course); await Rest(4);
            Scroll(600); await Rest(2); Scroll(1300); await Rest(2.5);
            main.Open(course, lesson); await Rest(1);
            var page = (LessonPage)main.Shown!;
            await Task.WhenAny(Task.WhenAll(page.NoteShown, page.VideoOpened, page.SlidesShown), Rest(20));
            await Rest(1); page.Play(); await Rest(4);
            await page.Script("note.add('## Present value',false)"); await Rest(1.2);
            await page.Script("note.add('A dollar today is worth more than a dollar next year.',false)"); await Rest(1.5);
            await page.Script("note.stamp('0:12','courseware://lesson/" + lesson.Id + "?t=12')"); await Rest(3);
            main.Pane(false); await Rest(2.5);
            main.Pane(true); await Rest(2);
            main.Go(() => new SearchPage(main, "present value")); await Rest(4);
            Scroll(600); await Rest(2.5);
            main.Home(); await Rest(5);
        }
        catch (Exception e) { Places.Log("Tour: " + e); }
        File.WriteAllText(Path.Combine(folder, "end.ready"), "");
        await Rest(4);   // stay on screen until the recording has stopped
        await main.Quit();
    }

    public static async Task Run(MainWindow main, string folder)
    {
        Directory.CreateDirectory(folder);
        var report = new List<string>();
        var failed = 0;
        void Ok(string what, bool good, string detail = "")
        {
            if (!good) failed++;
            report.Add($"{(good ? "ok  " : "FAIL")} {what}{(good || detail.Length == 0 ? "" : ": " + detail)}");
            File.WriteAllLines(Path.Combine(folder, "report.txt"), report);
        }
        async Task Photograph(string name)
        {
            Places.Log("step " + name);
            await Task.Delay(2500);
            File.WriteAllText(Path.Combine(folder, name + ".ready"), "");
            await Task.Delay(3000);
        }
        static async Task<bool> Within(int seconds, Task<bool> t) => await Task.WhenAny(t, Task.Delay(seconds * 1000)) == t && t.Result;
        try
        {
            if (main.AppWindow.Presenter is OverlappedPresenter p) p.Maximize();
            await main.Ready;
            var lib = main.Library;
            Ok("courses load", lib.Courses.Count > 0, "none in " + Places.Root);
            await Photograph("1-home");
            var course = lib.Courses.First(c => c.Lessons.Any(l => l.Video is not null && l.Docs.Any(d => d.Kind == "pdf")));
            main.Open(course);
            await Photograph("2-course");
            var lesson = course.Lessons.First(l => l.Video is not null && l.Docs.Any(d => d.Kind == "pdf"));
            main.Open(course, lesson);
            await Task.Delay(500);
            var page = (LessonPage)main.Shown!;
            Ok("the notes editor opens", await Within(60, page.NoteShown));
            Ok("the slides open", await Within(30, page.SlidesShown));
            var video = await Within(45, page.VideoOpened);
            report.Add(video ? "ok   the lecture opens" : "note the lecture didn't open here (it streams from archive.org)");
            await page.Script("note.stamp('0:10','courseware://lesson/" + lesson.Id + "?t=10')");
            await page.Script("note.add('Typed by the check',false)");
            await Task.Delay(1500);
            var saved = File.Exists(page.NotePath) ? File.ReadAllText(page.NotePath) : "";
            Ok("what's typed is saved with its lesson", saved.Contains("Typed by the check") && saved.Contains($"lesson: \"{lesson.Id}\""), saved);
            await Task.Delay(3000);
            await Photograph("3-lesson");
            main.Notice.IsOpen = false;
            main.Go(() => new SearchPage(main, "present value"));
            await Task.Delay(1000);
            if (main.Shown is SearchPage searched) await searched.Done;
            Ok("search finds things", main.Shown is SearchPage { Count: > 0 });
            await Photograph("4-search");
            foreach (var (name, make) in new (string, Func<Microsoft.UI.Xaml.UIElement>)[]
            {
                ("5-calendar", () => new CalendarPage(main)), ("6-cards", () => new CardsPage(main)), ("7-work", () => new WorkPage(main)),
                ("8-bookmarks", () => new BookmarksPage(main)), ("9-store", () => new StorePage(main)), ("10-course", () => new CoursePage(main, course)), ("11-notes", () => new NotesPage(main, null, null)), ("12-together", () => new TogetherPage(main)), ("13-who", () => new WhoPage(null, _ => { })),
            })
            {
                main.Go(make);
                await Task.Delay(1500);
                Ok(name + " opens", main.Shown is not null);
                await Photograph(name);
            }
            foreach (var theme in new[] { "ember", "neon", "paper" })
            {
                main.Home();
                await Task.Delay(500);
                main.Wear(theme);
                await Task.Delay(1500);
                await Photograph("theme-" + theme);
                main.Open(course, lesson);
                await Task.Delay(6000);
                await Photograph("theme-" + theme + "-lesson");
            }
            main.Wear("system");
            main.Size(1);
            main.Size(1);
            main.Open(course, lesson);
            await Task.Delay(6000);
            await Photograph("zoom-lesson");
            main.Home();
            await Photograph("zoom-home");
            main.Size(0);
        }
        catch (Exception e) { Ok("the run finishes", false, e.ToString()); }
        var log = Path.Combine(Places.Data, "errors.log");
        if (File.Exists(log)) report.AddRange(File.ReadAllLines(log).Take(40).Select(l => "log  " + l));
        report.Add(failed == 0 ? "app: no problems" : $"app: {failed} PROBLEMS");
        File.WriteAllLines(Path.Combine(folder, "report.txt"), report);
        Environment.ExitCode = failed == 0 ? 0 : 1;
        await main.Quit();
    }
}
