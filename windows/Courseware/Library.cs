using System.Diagnostics;

namespace Courseware.App;

/// The courses on this PC and your progress through them.
public sealed class Library
{
    public List<Course> Courses { get; private set; } = [];
    public List<Passage> Passages { get; private set; } = [];
    public Progress Progress { get; } = new(Path.Combine(Places.Data, "progress.json"));

    public async Task Reload()
    {
        Directory.CreateDirectory(Places.Library);
        try
        {
            Courses = await Task.Run(() => Json.List<Course>(Path.Combine(Places.Root, "catalog.json")));
            Passages = await Task.Run(() => Json.List<Passage>(Path.Combine(Places.Root, "search.json")));
        }
        catch (Exception e) { Places.Log("The course list couldn't be read: " + e.Message); }
    }

    public (Course Course, Lesson Lesson)? Find(string lesson)
    {
        foreach (var c in Courses)
            foreach (var l in c.Lessons)
                if (l.Id == lesson) return (c, l);
        return null;
    }

    /// Where you were: the lesson watched most recently, or the first of the first course.
    public (Course Course, Lesson Lesson)? Now()
    {
        var all = Courses.SelectMany(c => c.Lessons.Select(l => (c, l))).ToList();
        if (all.Count == 0) return null;
        var last = all.MaxBy(x => Progress.Seen(x.l.Id));
        return Progress.Seen(last.l.Id) > 0 ? last : all[0];
    }

    /// Runs the same importer as the Mac app, passing on what it says.
    public static async Task<bool> Add(string address, Action<string, string> say)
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
        start.ArgumentList.Add(address);
        start.Environment["PYTHONUTF8"] = "1";
        start.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
        start.Environment["COURSEWARE_ROOT"] = Places.Root;
        start.Environment["COURSEWARE_APP"] = Environment.ProcessPath;
        Directory.CreateDirectory(Places.Library);
        using var p = Process.Start(start)!;
        var added = false;
        while (await p.StandardOutput.ReadLineAsync() is { } line)
        {
            var space = line.IndexOf(' ');
            var (kind, rest) = space < 0 ? (line, "") : (line[..space], line[(space + 1)..]);
            added |= kind == "added";
            say(kind, rest);
        }
        await p.WaitForExitAsync();
        return added;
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
