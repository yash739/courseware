using Microsoft.UI.Windowing;

namespace Courseware.App;

/// `Courseware.exe --shots <folder>`: visits each kind of page and checks it works. It leaves `<name>.ready` while a page is
/// on screen, so that whatever is running it can photograph the window.
public static class Shots
{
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
            Ok("search finds things", main.Shown is SearchPage { Count: > 0 });
            await Photograph("4-search");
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
