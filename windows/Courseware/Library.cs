using System.Diagnostics;

namespace Courseware.App;

/// The courses on this PC and your progress through them.
public sealed class Library
{
    public List<Course> Everyones { get; private set; } = [];
    public List<Course> Courses { get; private set; } = [];
    public List<Passage> Passages { get; private set; } = [];
    public Progress Progress { get; } = new(Path.Combine(Places.Data, "progress.json"));
    public Settings Settings { get; } = new(Path.Combine(Places.Data, "settings.json"));
    public Deck Deck { get; } = new(Places.Vault);
    private Dictionary<string, (Course Course, Lesson Lesson)> lessons = [];

    /// While you focus, one course is open and the rest are locked.
    public string? Locked { get; set; }
    public bool Shut(Course c) => Locked is not null && Locked != c.Id;
    public List<Course> Near => Locked is null ? Courses : [.. Courses.Where(c => c.Id == Locked)];

    public async Task Reload()
    {
        Directory.CreateDirectory(Places.Library);
        try
        {
            Everyones = await Task.Run(() => Json.List<Course>(Path.Combine(Places.Root, "catalog.json")));
            Passages = await Task.Run(() => Json.List<Passage>(Path.Combine(Places.Root, "search.json")));
        }
        catch (Exception e) { Places.Log("The course list couldn't be read: " + e.Message); }
        // The files of every course are shared; which are yours is not. The first person starts with all of them, anyone else with none.
        if (Progress.Mine is null)
        {
            if (Places.Me.Id != People.First) { Progress.SetMine([]); Progress.Save(); }
            else if (Everyones.Count > 0 && Places.Everyone.All(Places.FirstName).Count > 1) { Progress.SetMine(Everyones.Select(c => c.Id)); Progress.Save(); }
        }
        var mine = Progress.Mine;
        Courses = mine is null ? Everyones : [.. Everyones.Where(c => mine.Contains(c.Id))];
        lessons = [];
        foreach (var c in Courses)
            foreach (var l in c.Lessons) lessons[l.Id] = (c, l);
    }

    /// From the moment there's a second person, each list stands on its own.
    public void SettleCourses()
    {
        if (Progress.Mine is not null) return;
        Progress.SetMine(Courses.Select(c => c.Id));
        Progress.Save();
    }

    public (Course Course, Lesson Lesson)? Find(string lesson) => lessons.TryGetValue(lesson, out var x) ? x : null;

    // what the sidebar and Home say about courses
    public double Used(Course c) => Math.Max(Progress.Opened(c.Id), c.Lessons.Select(l => Progress.Seen(l.Id)).DefaultIfEmpty(0).Max());
    public bool Completed(Course c) => c.Lessons.Any() && c.Lessons.All(l => Progress.Done(l.Id));
    /// Unfinished courses used in the last week. They keep their order, so a row never moves as it's clicked.
    public List<Course> Recent => [.. Courses.Where(c => !Completed(c) && Used(c) > Progress.Now - 7 * 86400)];
    public double Left(Course c) => c.Lessons.Where(l => !Progress.Done(l.Id))
        .Sum(l => Math.Max((l.Seconds ?? 0) - Math.Max(Progress.Position(l.Id) - (l.Video?.Start ?? 0), 0), 0));
    public List<(Course Course, Lesson Lesson)> Watching => [.. lessons.Values.Where(x => !Progress.Done(x.Lesson.Id) && Progress.Seen(x.Lesson.Id) > 0).OrderByDescending(x => Progress.Seen(x.Lesson.Id))];
    public Lesson? Neighbour(Course c, Lesson l, int step)
    {
        var all = c.Lessons.ToList();
        var i = all.FindIndex(x => x.Id == l.Id);
        return i >= 0 && i + step >= 0 && i + step < all.Count ? all[i + step] : null;
    }
    /// Where you were: the lesson watched most recently, or the first one not done.
    public (Course Course, Lesson Lesson)? Now()
    {
        var watching = Watching.Where(x => !Shut(x.Course)).ToList();
        if (watching.Count > 0) return watching[0];
        foreach (var c in Near)
            if (c.Lessons.FirstOrDefault(l => !Progress.Done(l.Id)) is { } l) return (c, l);
        return null;
    }

    public static bool Has(Video v) => v.File is { } f && File.Exists(Places.File(f));

    /// Runs the same importer as the Mac app, passing on what it says. `args` is a course address, or --remove and an id.
    public static async Task<bool> Tool(Action<string, string> say, params string[] args)
    {
        var python = await Python();
        if (python is null)
        {
            say("error", "Adding courses needs Python. Run install.ps1 again, which offers to install it.");
            return false;
        }
        var start = new ProcessStartInfo(python.Value.File)
        {
            RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true,
            StandardOutputEncoding = System.Text.Encoding.UTF8,
        };
        foreach (var a in python.Value.Before) start.ArgumentList.Add(a);
        start.ArgumentList.Add(Path.Combine(Places.App, "tools", "add_course.py"));
        foreach (var a in args) start.ArgumentList.Add(a);
        start.Environment["PYTHONUTF8"] = "1";
        start.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
        start.Environment["COURSEWARE_ROOT"] = Places.Root;
        start.Environment["COURSEWARE_APP"] = Environment.ProcessPath;
        Directory.CreateDirectory(Places.Library);
        using var p = Process.Start(start)!;
        var ok = false;
        while (await p.StandardOutput.ReadLineAsync() is { } line)
        {
            var space = line.IndexOf(' ');
            var (kind, rest) = space < 0 ? (line, "") : (line[..space], line[(space + 1)..]);
            ok |= kind is "added" or "removed";
            say(kind, rest);
        }
        await p.WaitForExitAsync();
        return ok;
    }

    private static async Task<(string File, string[] Before)?> Python()
    {
        foreach (var (file, before) in new[] { ("py", new[] { "-3" }), ("python", Array.Empty<string>()) })
        {
            try
            {
                var start = new ProcessStartInfo(file) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true };
                foreach (var a in before) start.ArgumentList.Add(a);
                start.ArgumentList.Add("--version");
                using var p = Process.Start(start)!;
                await p.WaitForExitAsync();
                if (p.ExitCode == 0) return (file, before);
            }
            catch (System.ComponentModel.Win32Exception) { }
        }
        return null;
    }
}
