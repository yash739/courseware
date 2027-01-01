using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Courseware;

// Flashcards, planning and problem sets: the same rules as the Mac app's Study folder.

public sealed record Card(string Id, string Front, string Back, bool Formula, string Course, string? Lesson, double? Time);

public enum Grade { Again = 1, Hard, Good, Easy }

public static class Recalls
{
    /// When to see the card next: further apart each time it's remembered.
    public static Recall Next(Grade g, Recall? r, DateTime today)
    {
        var (days, ease, seen) = r is null ? (0.0, 2.5, 0) : (r.Days, r.Ease, r.Seen);
        switch (g)
        {
            case Grade.Again: days = 0; ease -= 0.2; break;
            case Grade.Hard: days = Math.Max(1, days * 1.2); ease -= 0.15; break;
            case Grade.Good: days = days == 0 ? 1 : days < 2 ? 3 : days * ease; break;
            default: days = days == 0 ? 3 : Math.Max(days, 1) * ease * 1.3; ease += 0.1; break;
        }
        ease = Math.Min(Math.Max(ease, 1.3), 3);
        days = Math.Min(Math.Round(days, MidpointRounding.AwayFromZero), 365);
        return new Recall(Progress.Day(today.AddDays((int)days)), days, ease, seen + 1);
    }
}

/// One course's cards: a Markdown file with a "## Front" heading, the back below it, and a comment holding the card's id.
public sealed class CardFile
{
    public string Course = "", Head = "";
    public List<Card> Cards = [];

    public static CardFile Parse(string text)
    {
        var (front, body) = Note.Split(text);
        var f = new CardFile();
        f.Course = front.Split('\n').FirstOrDefault(l => l.StartsWith("course:", StringComparison.Ordinal))?[7..].Trim(' ', '"', '\'') ?? "";
        string? name = null;
        var lines = new List<string>();
        var fence = false;
        void Close()
        {
            if (name is null) { f.Head = string.Join("\n", lines).Trim(); return; }
            var c = new Card("", name, "", false, f.Course, null, null);
            var i = lines.FindLastIndex(l => l.StartsWith("%% card", StringComparison.Ordinal));
            if (i >= 0)
            {
                foreach (var word in lines[i].Split(' ', StringSplitOptions.RemoveEmptyEntries))
                {
                    var p = word.Split('=', 2);
                    if (p.Length != 2) continue;
                    c = p[0] switch
                    {
                        "id" => c with { Id = p[1] },
                        "kind" => c with { Formula = p[1] == "formula" },
                        "lesson" => c with { Lesson = Uri.UnescapeDataString(p[1]) },
                        "t" => c with { Time = double.Parse(p[1], CultureInfo.InvariantCulture) },
                        _ => c,
                    };
                }
                lines.RemoveAt(i);
            }
            c = c with { Back = string.Join("\n", lines).Trim() };
            if (c.Id.Length == 0)
            {
                var h = 0xcbf29ce484222325UL;   // typed in Obsidian: a steady id until it's next saved
                foreach (var b in Encoding.UTF8.GetBytes(f.Course + name)) h = unchecked((h ^ b) * 0x100000001b3UL);
                c = c with { Id = "x" + Base36(h) };
            }
            f.Cards.Add(c);
        }
        foreach (var l in body.Split('\n'))
        {
            if (l.StartsWith("```", StringComparison.Ordinal)) fence = !fence;
            if (!fence && l.StartsWith("## ", StringComparison.Ordinal)) { Close(); name = l[3..].Trim(); lines = []; }
            else lines.Add(l);
        }
        Close();
        return f;
    }

    private static string Base36(ulong n)
    {
        var s = "";
        do { s = "0123456789abcdefghijklmnopqrstuvwxyz"[(int)(n % 36)] + s; n /= 36; } while (n > 0);
        return s;
    }

    public string Write()
    {
        var s = new StringBuilder($"---\ncourse: \"{Course}\"\ncourseware: cards\ntags:\n  - courseware\n  - flashcards\n---\n");
        if (Head.Length > 0) s.Append(Head).Append("\n\n");
        foreach (var c in Cards)
        {
            var title = string.Join(" ", c.Front.Split(['\n', '\r'], StringSplitOptions.RemoveEmptyEntries));
            s.Append($"## {title}\n\n{Regex.Replace(c.Back, "(?m)^## ", "### ")}\n\n%% card id={c.Id} kind={(c.Formula ? "formula" : "card")}");
            if (c.Lesson is { } l) s.Append(" lesson=").Append(Uri.EscapeDataString(l).Replace("%2F", "/"));
            if (c.Time is { } t) s.Append(CultureInfo.InvariantCulture, $" t={(int)t}");
            s.Append(" %%\n\n");
        }
        return s.ToString();
    }
}

/// Every course's cards, read from the vault's Flashcards folder and written back there.
public sealed class Deck(string vault)
{
    private string Folder => Path.Combine(vault, "Flashcards");

    public List<Card> All() => Directory.Exists(Folder)
        ? [.. Directory.GetFiles(Folder, "*.md").Order(StringComparer.Ordinal).SelectMany(f => CardFile.Parse(File.ReadAllText(f)).Cards)]
        : [];

    /// Every change starts from what's in the file now, so nothing added in Obsidian is lost.
    private void Change(string course, string title, Action<CardFile> change)
    {
        var path = Path.Combine(Folder, Text.SafeName(title.Length > 0 ? title : course.Length > 0 ? course : "General") + ".md");
        var file = File.Exists(path) ? CardFile.Parse(File.ReadAllText(path)) : new CardFile { Course = course };
        if (file.Course.Length == 0) file.Course = course;
        change(file);
        Directory.CreateDirectory(Folder);
        File.WriteAllText(path, file.Write());
    }

    public void Save(Card c, Func<string, string> title)
    {
        if (All().FirstOrDefault(x => x.Id == c.Id) is { } old && old.Course != c.Course) Delete(old, title);
        Change(c.Course, title(c.Course), f =>
        {
            var i = f.Cards.FindIndex(x => x.Id == c.Id);
            if (i >= 0) f.Cards[i] = c; else f.Cards.Add(c);
        });
    }
    public void Delete(Card c, Func<string, string> title) => Change(c.Course, title(c.Course), f => f.Cards.RemoveAll(x => x.Id == c.Id));

    public static Card New(bool formula = false, string course = "", string? lesson = null, double? time = null, string back = "") =>
        new(Guid.NewGuid().ToString("N")[..10], "", back, formula, course, lesson, time);
}

public static class Planner
{
    public static DateTime Date(string day) => DateTime.ParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// A course's unfinished lessons, in order, over the chosen weekdays: as many a day as fit in the time, and at least one.
    public static List<PlanItem> Spread(IEnumerable<Lesson> lessons, DateTime start, ISet<DayOfWeek> weekdays, double perDay)
    {
        var plan = new List<PlanItem>();
        if (weekdays.Count == 0) return plan;
        var day = start.Date;
        var used = 0.0;
        while (!weekdays.Contains(day.DayOfWeek)) day = day.AddDays(1);
        foreach (var l in lessons.Where(l => l.Video is not null || l.Docs.Count > 0))
        {
            var s = l.Seconds ?? 0;
            if (used > 0 && used + s > perDay * 1.1)
            {
                used = 0;
                do day = day.AddDays(1); while (!weekdays.Contains(day.DayOfWeek));
            }
            plan.Add(new PlanItem(Progress.NewId(), l.Id, Progress.Day(day)));
            used += Math.Max(s, 60);
        }
        return plan;
    }

    /// The plan from today on as a calendar file, each lesson linking back to the app.
    public static string Calendar(IEnumerable<PlanItem> plan, Func<string, (Course Course, Lesson Lesson)?> find, double hour)
    {
        static string Escape(string s) => s.Replace("\\", "\\\\").Replace(";", "\\;").Replace(",", "\\,").Replace("\n", "\\n");
        static string Stamp(DateTime d) => d.ToString("yyyyMMdd'T'HHmmss", CultureInfo.InvariantCulture);
        var o = new List<string> { "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Courseware//Study plan//EN" };
        foreach (var group in plan.Where(p => string.CompareOrdinal(p.Day, Progress.Today) >= 0).GroupBy(p => p.Day).OrderBy(g => g.Key, StringComparer.Ordinal))
        {
            var t = Date(group.Key).AddHours(hour);
            foreach (var i in group)
            {
                if (find(i.Lesson) is not var (course, lesson)) continue;
                var end = t.AddSeconds(Math.Max(lesson.Seconds ?? 0, 600));
                var link = "courseware://lesson/" + lesson.Id;
                o.AddRange(["BEGIN:VEVENT", $"UID:{i.Id}@courseware", $"DTSTAMP:{Stamp(DateTime.Now)}", $"DTSTART:{Stamp(t)}", $"DTEND:{Stamp(end)}",
                    $"SUMMARY:{Escape(lesson.Title)}", $"DESCRIPTION:{Escape(course.Title + "\nOpen in Courseware: " + link)}", $"URL:{link}", "END:VEVENT"]);
                t = end;
            }
        }
        o.AddRange(["END:VCALENDAR", ""]);
        return string.Join("\r\n", o);
    }
}

public enum WorkKind { Sets, Exams, Cases }

/// A problem set, exam or case: a lesson that is one, or files tucked inside a lecture.
public sealed record Work(string Id, string Title, string Lesson, string Course, WorkKind Kind, List<Doc> Tasks, List<Doc> Answers, double Seconds, bool Own);

public static class Works
{
    private static WorkKind? Kind(string title)
    {
        var t = title.ToLowerInvariant();
        return Regex.IsMatch(t, @"\b(exams?|midterm|quiz|practice final)\b|^(practice )?final\b") ? WorkKind.Exams
            : Regex.IsMatch(t, @"\b(problem sets?|assignments?|homework|practice problems)\b") ? WorkKind.Sets
            : Regex.IsMatch(t, @"\bcase:") ? WorkKind.Cases : null;
    }
    private static bool Solved(Doc d) => Regex.IsMatch(d.Title.ToLowerInvariant(), "solution|answer") && !d.Title.ToLowerInvariant().Contains("with solution");

    public static List<Work> Find(IEnumerable<Course> courses)
    {
        var o = new List<Work>();
        var used = new HashSet<string>();
        foreach (var c in courses)
            foreach (var l in c.Lessons)
            {
                if (l.Video is null && Kind(l.Title) is { } k && l.Docs.Count > 0)
                {
                    foreach (var d in l.Docs) used.Add(d.File);
                    o.Add(new Work(l.Id, l.Title, l.Id, c.Id, k, [.. l.Docs.Where(d => !Solved(d))], [.. l.Docs.Where(Solved)], l.Seconds ?? 3600, true));
                    continue;
                }
                var groups = new List<(string Title, List<Doc> Docs)>();
                foreach (var d in l.Docs.Where(d => !used.Contains(d.File)))
                {
                    if (Kind(d.Title) is not { } kind || kind == WorkKind.Cases) continue;
                    used.Add(d.File);
                    var name = Regex.Replace(d.Title, @"[\s,:(-]*\b(with )?(solutions?|answers?)\b\)?", "", RegexOptions.IgnoreCase).Trim();
                    var i = groups.FindIndex(g => g.Title == name);
                    if (i >= 0) groups[i].Docs.Add(d); else groups.Add((name, [d]));
                }
                foreach (var (title, docs) in groups)
                    o.Add(new Work(l.Id + "#" + title, title, l.Id, c.Id, Kind(title) ?? WorkKind.Sets, [.. docs.Where(d => !Solved(d))], [.. docs.Where(Solved)], 3600, false));
            }
        return o;
    }
}

public static class Spans
{
    /// "45 min", "4 h 20 min", "31 h"
    public static string Of(double seconds)
    {
        var m = (int)Math.Round(seconds / 60, MidpointRounding.AwayFromZero);
        return m < 60 ? $"{Math.Max(m, 1)} min" : m < 600 && m % 60 >= 5 ? $"{m / 60} h {m % 60 / 5 * 5} min" : $"{(int)Math.Round(m / 60.0, MidpointRounding.AwayFromZero)} h";
    }
}
