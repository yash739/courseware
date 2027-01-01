using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;

namespace Courseware;

// The vault: Markdown files in a folder that is also an Obsidian vault. The same rules as the Mac app's Notes/Vault.swift,
// and its typesetting (tools/handwriting/transcribe.py) for the parts that need no reading model.

/// One note as the list shows it. `Rel` is its .md file, from the top of the vault, with / between folders.
public sealed record VaultNote(string Rel, string Title, string Folder, string? Lesson, string? Course, string? Kind, List<string> Tags,
    DateTime Changed, string Preview, string Low, bool Own, bool Latex, bool Written, bool Original, bool Unread)
{
    public static readonly string[] Kinds = ["Lecture", "Reading", "Problem Set", "Exam Prep", "Summary", "Research Paper", "Personal"];
    public string Base => Rel[..^3];
    /// Changes when anything the list or the page shows about the note does.
    public string Signature => string.Join("\u0001", Rel, Lesson, Course, Kind, string.Join(",", Tags), Changed.Ticks, Preview, Own, Latex, Written, Original, Unread);
}

public sealed class Vault(string root)
{
    private static readonly UTF8Encoding Utf8 = new(false);
    public string Root { get; } = System.IO.Path.GetFullPath(root);

    public string Full(string rel) => System.IO.Path.Combine(Root, rel.Replace('/', System.IO.Path.DirectorySeparatorChar));
    public string Relative(string full) => System.IO.Path.GetRelativePath(Root, full).Replace('\\', '/');
    private bool Exists(string rel) => File.Exists(Full(rel)) || Directory.Exists(Full(rel));

    public static string Read(string path) => File.Exists(path) ? File.ReadAllText(path) : "";
    public static void Write(string path, string text)
    {
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(path)!);
        var temp = path + ".new";
        File.WriteAllText(temp, text, Utf8);
        File.Move(temp, path, true);
    }

    /// Tells Obsidian where pictures go, the first time.
    public void Prepare()
    {
        var settings = Full(".obsidian/app.json");
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(settings)!);
        if (!File.Exists(settings)) File.WriteAllText(settings, "{\n  \"attachmentFolderPath\": \"Attachments\"\n}\n", Utf8);
    }

    // MARK: the list

    public List<VaultNote> Scan()
    {
        var found = new List<VaultNote>();
        if (!Directory.Exists(Root)) return found;
        var all = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, AttributesToSkip = FileAttributes.System };
        foreach (var file in Directory.EnumerateFiles(Root, "*.md", all))
        {
            var rel = Relative(file);
            if (!rel.EndsWith(".md", StringComparison.OrdinalIgnoreCase) || rel.Split('/').Any(p => p.StartsWith('.'))) continue;
            try { if (Entry(rel) is { } n) found.Add(n); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return [.. found.OrderByDescending(n => n.Changed).ThenBy(n => n.Rel, StringComparer.Ordinal)];
    }

    private VaultNote? Entry(string rel)
    {
        var (front, body) = Note.Split(File.ReadAllText(Full(rel)));
        var mark = Property("courseware", front);
        if (mark == "cards") return null;   // flashcards have their own page
        var stem = rel[..^3];
        var slash = stem.LastIndexOf('/');
        var title = stem[(slash + 1)..];
        var folder = slash < 0 ? "" : stem[..slash];
        var named = folder[(folder.LastIndexOf('/') + 1)..] == title;
        DateTime? When(string end) => named && File.Exists(Full(stem + end)) ? File.GetLastWriteTimeUtc(Full(stem + end)) : null;
        var tex = When(".tex");
        var ink = When(".ink");
        var original = When(" (original).pdf") is not null;
        var cover = mark == "paper";
        var latex = cover && tex is not null;
        var text = latex ? PlainTex(Read(Full(stem + ".tex"))) : cover ? "" : Plain(body);
        var course = Property("course", front);
        var kind = Property("type", front);
        var tags = Tags(front);
        var changed = File.GetLastWriteTimeUtc(Full(rel));
        if (latex && tex > changed) changed = tex!.Value;
        if (ink > changed) changed = ink!.Value;
        var low = Text.Fold(string.Join(" ", new[] { text, course ?? "", kind ?? "" }.Concat(tags)));
        return new VaultNote(rel, title, folder, Property("lesson", front), string.IsNullOrEmpty(course) ? null : course,
            string.IsNullOrEmpty(kind) ? null : kind, tags, changed, text[..Math.Min(text.Length, 220)], low,
            named && (cover || tex is not null || ink is not null || original || Directory.Exists(Full(folder + "/pictures"))),
            latex, ink is not null, original, cover && tex is null);
    }

    /// Whether every word typed is in the note.
    public static bool Matches(VaultNote n, string words)
    {
        var title = Text.Fold(n.Title);
        return Text.Fold(words).Split(' ', StringSplitOptions.RemoveEmptyEntries).All(w => n.Low.Contains(w) || title.Contains(w));
    }

    private static string PlainTex(string s)
    {
        var at = s.LastIndexOf("\\begin{document}", StringComparison.Ordinal);
        if (at >= 0) s = s[(at + "\\begin{document}".Length)..];
        s = Regex.Replace(s, @"(?m)^%.*$|\\(begin|end)\{[^}]*\}(\[[^\]]*\])?|\\includegraphics\[[^\]]*\]\{[^}]*\}|\\[a-zA-Z]+\*?|[{}$\\&]", " ");
        return Regex.Replace(s, @"\s+", " ").Trim();
    }

    /// Readable text without the Markdown marks, for previews and search.
    private static string Plain(string s)
    {
        foreach (var (a, b) in new[]
        {
            (@"!\[[^\]]*\]\([^)]*\)|!\[\[[^\]]*\]\]", ""), (@"\[([^\]]*)\]\([^)]*\)", "$1"),
            (@"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", "$1"), (@"(?m)^\s{0,3}(#{1,6}|>|[-*+]|\d+\.)\s+(\[[ xX]\]\s)?", ""),
            (@"\*\*|__|==|`", ""), (@"\s+", " "),
        }) s = Regex.Replace(s, a, b);
        return s.Trim();
    }

    // MARK: properties

    /// The tags in the properties, written either way Obsidian writes them. The one this app adds to its own notes isn't shown.
    public static List<string> Tags(string front)
    {
        var lines = front.Split('\n');
        var i = Array.FindIndex(lines, l => l.StartsWith("tags:", StringComparison.Ordinal));
        if (i < 0) return [];
        var same = lines[i][5..].Trim(' ', '[', ']');
        var all = same.Length == 0
            ? lines.Skip(i + 1).TakeWhile(l => l.StartsWith(' ') || l.StartsWith('-')).Select(l => l.Trim(' ', '-', '"', '\''))
            : same.Split(',').Select(t => t.Trim(' ', '"', '\''));
        return [.. all.Where(t => t.Length > 0 && t != "courseware")];
    }

    /// The properties with some changed; null takes one out. Everything else in them stays as it was.
    public static string Edit(string front, Dictionary<string, string?> set)
    {
        List<string> lines = front.Length == 0 ? ["---", "---"] : front.Split('\n', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var (k, v) in set.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            var i = lines.FindIndex(l => l.StartsWith(k + ":", StringComparison.Ordinal));
            if (i >= 0)
            {
                var j = i + 1;
                while (j < lines.Count - 1 && (lines[j].StartsWith(' ') || lines[j].StartsWith("- ", StringComparison.Ordinal))) j++;
                lines.RemoveRange(i, j - i);
            }
            if (v is not null)
                lines.Insert(lines.Count - 1, k == "tags"
                    ? "tags:" + string.Concat(v.Split(',', StringSplitOptions.RemoveEmptyEntries).Select(t => "\n  - " + t))
                    : $"{k}: \"{v.Replace('"', '\'')}\"");
        }
        return lines.Count == 2 ? "" : string.Join("\n", lines) + "\n";
    }

    public static string? Property(string key, string front) =>
        front.Split('\n').FirstOrDefault(l => l.StartsWith(key + ":", StringComparison.Ordinal))?[(key.Length + 1)..].Trim(' ', '"', '\'');

    public static string LessonLink(string lesson, double? time = null) =>
        "courseware://lesson/" + Uri.EscapeDataString(lesson).Replace("%2F", "/") + (time is { } t ? $"?t={(int)t}" : "");

    public void Classify(VaultNote n, Dictionary<string, string?> set)
    {
        var (f, b) = Note.Split(Read(Full(n.Rel)));
        Write(Full(n.Rel), Edit(f, set) + b);
    }

    public void Link(VaultNote n, string? lesson, string? course) =>
        Classify(n, new() { ["lesson"] = lesson, ["course"] = course, ["source"] = lesson is null ? null : LessonLink(lesson) });

    // MARK: names and places

    /// A name that's safe as a file on a Mac and on Windows.
    public static string Safe(string s)
    {
        var t = new string(Text.SafeName(s).Select(c => char.IsControl(c) ? ' ' : c).ToArray()).Trim(' ', '.');
        if (t.Length == 0) return "Untitled";
        return Regex.IsMatch(t, @"^(con|prn|aux|nul|com\d|lpt\d)(\.|\z)", RegexOptions.IgnoreCase) ? "_" + t : t;
    }

    public string Free(string folder, string name, string ext)
    {
        for (var n = 1; ; n++)
        {
            var p = (folder.Length == 0 ? "" : folder + "/") + name + (n == 1 ? "" : $" {n}") + "." + ext;
            if (!Exists(p)) return p;
        }
    }

    /// Where a note with its own folder goes: with its course, or among your own. Returns it without an ending.
    public string Place(string? course, string name)
    {
        var f = Safe(course ?? "My notes");
        var t = Safe(name);
        for (var n = 1; ; n++)
        {
            var u = t + (n == 1 ? "" : $" {n}");
            var d = f + "/" + u;
            if (!Exists(d) && !Exists(d + ".md")) return d + "/" + u;
        }
    }

    /// What Obsidian shows for a note whose text isn't Markdown: its PDF, with a link to the pages it came from.
    public string Cover(string stem, bool made) => made
        ? $"![[{stem}.pdf]]\n" + (File.Exists(Full(stem + " (original).pdf")) ? $"\nFrom these pages: [[{stem} (original).pdf|the original]]\n" : "")
        : $"![[{stem} (original).pdf]]\n";

    /// A new typed note. Returns its path.
    public string Create(string? course)
    {
        var p = Free(course is null ? "My notes" : Safe(course), "Untitled", "md");
        Write(Full(p), course is null ? "" : Edit("", new() { ["course"] = course, ["tags"] = "courseware" }));
        return p;
    }

    /// The page in the vault for a note made of pages, ink or LaTeX. Keeps properties it already has.
    public void Front(string stem, string? lesson, string? course, string? kind, bool made)
    {
        var f = Edit("", new()
        {
            ["courseware"] = "paper", ["lesson"] = lesson, ["course"] = course,
            ["source"] = lesson is null ? null : LessonLink(lesson), ["type"] = kind, ["tags"] = "courseware",
        });
        Write(Full(stem + ".md"), f + Cover(stem, made));
    }

    public const string Blank = "\\documentclass[11pt]{article}\n\\usepackage[a4paper, margin=24mm]{geometry}\n\\usepackage{amsmath, amssymb, graphicx}\n\\usepackage[skip=7pt, indent=0pt]{parskip}\n\\begin{document}\n\\section*{Untitled}\n\nWrite here: $e^{i\\pi} + 1 = 0$.\n\n\\end{document}\n";

    public string NewLatex()
    {
        var stem = Place(null, "Untitled");
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Full(stem))!);
        Write(Full(stem + ".tex"), Blank);
        Front(stem, null, null, null, true);
        return stem + ".md";
    }

    /// Renames a note and everything that belongs to it. Returns its new path, or null if nothing changed.
    public string? Rename(VaultNote n, string name)
    {
        var t = Safe(name);
        if (t == n.Title) return null;
        var caseOnly = string.Equals(t, n.Title, StringComparison.OrdinalIgnoreCase);
        if (!n.Own)
        {
            var p = caseOnly ? (n.Folder.Length == 0 ? "" : n.Folder + "/") + t + ".md" : Free(n.Folder, t, "md");
            File.Move(Full(n.Rel), Full(p));
            var marks = Full(n.Base + " (on the PDF).ink");
            if (File.Exists(marks)) File.Move(marks, Full(p[..^3] + " (on the PDF).ink"), true);
            return p;
        }
        var up = n.Folder.LastIndexOf('/') is var s && s >= 0 ? n.Folder[..s] : "";
        var d = (up.Length == 0 ? "" : up + "/") + t;
        if (!caseOnly && Exists(d)) return null;
        var hold = d;
        if (caseOnly)
        {
            hold = d + " renaming";
            Directory.Move(Full(n.Folder), Full(hold));
            Directory.Move(Full(hold), Full(d));
        }
        else Directory.Move(Full(n.Folder), Full(d));
        foreach (var e in new[] { ".md", ".tex", ".pdf", ".ink", " (original).pdf", " (on the PDF).ink" })
        {
            var from = Full($"{d}/{n.Title}{e}");
            if (File.Exists(from)) File.Move(from, Full($"{d}/{t}{e}"), true);
        }
        var md = Full($"{d}/{t}.md");
        var (f, b) = Note.Split(Read(md));
        if (Property("courseware", f) == "paper") Write(md, f + Cover($"{d}/{t}", n.Latex));
        else if (b.Contains(n.Folder + "/", StringComparison.Ordinal)) Write(md, f + b.Replace(n.Folder + "/", d + "/"));
        return $"{d}/{t}.md";
    }

    /// What goes to the Recycle Bin with a note: its folder if that holds only the note's things, else just those.
    public List<string> Trashing(VaultNote n)
    {
        bool Mine(string f) => f == "pictures" || f.StartsWith('.') || f.StartsWith(n.Title + ".", StringComparison.Ordinal)
            || f == n.Title + " (original).pdf" || f == n.Title + " (on the PDF).ink";
        if (n.Own)
        {
            var folder = Full(n.Folder);
            var all = Directory.Exists(folder) ? Directory.EnumerateFileSystemEntries(folder).Select(e => System.IO.Path.GetFileName(e)!).ToList() : [];
            if (all.All(Mine)) return [folder];
            return [.. all.Where(f => Mine(f) && !f.StartsWith('.')).Select(f => System.IO.Path.Combine(folder, f))];
        }
        return [.. new[] { Full(n.Rel), Full(n.Base + " (on the PDF).ink") }.Where(File.Exists)];
    }

    // MARK: pictures

    /// Saves a picture beside the notes and returns the path to write in the note.
    public string? Attach(byte[] data, string name)
    {
        var ext = System.IO.Path.GetExtension(name).TrimStart('.').ToLowerInvariant();
        if (ext.Length == 0) ext = "png";
        if (!Regex.IsMatch(ext, @"^[a-z0-9]{1,6}\z")) return null;
        var p = Free("Attachments", Safe(System.IO.Path.GetFileNameWithoutExtension(name)), ext);
        try
        {
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Full(p))!);
            File.WriteAllBytes(Full(p), data);
        }
        catch (IOException) { return null; }
        return string.Join("/", p.Split('/').Select(Uri.EscapeDataString));
    }

    public bool Inside(string full) =>
        System.IO.Path.GetFullPath(full).StartsWith(System.IO.Path.TrimEndingDirectorySeparator(Root) + System.IO.Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);

    /// The file for a picture the editor asks for: beside the note, or else named from the top of the vault. Never outside it.
    public string? PictureFile(string path, string? alt)
    {
        foreach (var p in new[] { path, alt })
        {
            if (string.IsNullOrEmpty(p) || p.Contains(':')) continue;
            var f = Full(p.TrimStart('/'));
            if (Inside(f) && File.Exists(f)) return System.IO.Path.GetFullPath(f);
        }
        return null;
    }

    // MARK: PDFs

    /// A Markdown note's typeset PDF is kept out of the vault, since it can always be made again.
    public static string PdfName(string rel)
    {
        var h = 5381UL;
        foreach (var b in Encoding.UTF8.GetBytes(rel)) h = unchecked(h * 33 + b);
        return h.ToString(System.Globalization.CultureInfo.InvariantCulture) + ".pdf";
    }

    public string Pdf(VaultNote n, string pdfs) => n.Latex ? Full(n.Base + ".pdf") : System.IO.Path.Combine(pdfs, PdfName(n.Rel));

    /// Whether a note's PDF is older than its text.
    public bool Stale(VaultNote n, string pdfs)
    {
        var pdf = Pdf(n, pdfs);
        var source = Full(n.Latex ? n.Base + ".tex" : n.Rel);
        return !File.Exists(pdf) || (File.Exists(source) && File.GetLastWriteTimeUtc(source) > File.GetLastWriteTimeUtc(pdf));
    }

    // MARK: between the two formats

    public bool CanUndoConversion(VaultNote n) => n.Own && File.Exists(Full(n.Folder + "/.before.md"));

    /// Markdown to LaTeX, or back. The text it had is kept beside it, so the change can be undone.
    /// Returns the note's path afterwards, and what went wrong if anything did.
    public (string Rel, string? Problem) Convert(VaultNote n, string? tectonic, string? pandoc)
    {
        if (!n.Latex && tectonic is null) return (n.Rel, Typeset.NoTectonic);
        if (n.Latex && pandoc is null) return (n.Rel, "Converting LaTeX to Markdown needs Pandoc. Put pandoc.exe in the tools\\handwriting folder in your Courseware folder, or on your PATH.");
        var stem = n.Base;
        if (!n.Own)
        {
            var here = (n.Folder.Length == 0 ? "" : n.Folder + "/") + n.Title;
            var to = Exists(here) ? Place(n.Course, n.Title) : here + "/" + n.Title;
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Full(to))!);
            File.Move(Full(n.Rel), Full(to + ".md"));
            var marks = Full(n.Base + " (on the PDF).ink");
            if (File.Exists(marks)) File.Move(marks, Full(to + " (on the PDF).ink"), true);
            stem = to;
        }
        var md = Full(stem + ".md");
        var tex = Full(stem + ".tex");
        var dir = System.IO.Path.GetDirectoryName(md)!;
        File.Delete(System.IO.Path.Combine(dir, ".before.md"));
        File.Delete(System.IO.Path.Combine(dir, ".before.tex"));
        File.Copy(md, System.IO.Path.Combine(dir, ".before.md"));
        if (n.Latex) File.Copy(tex, System.IO.Path.Combine(dir, ".before.tex"));
        var (front, body) = Note.Split(Read(md));
        string? fault = null;
        if (n.Latex)
        {
            var (text, why) = Typeset.ToMarkdown(pandoc!, Read(tex));
            fault = why;
            if (text is not null)
            {
                Write(md, Edit(front, new() { ["courseware"] = null }) + text);
                File.Delete(tex);
                File.Delete(Full(stem + ".pdf"));
            }
        }
        else
        {
            var title = System.IO.Path.GetFileName(tex)[..^4];
            Write(tex, MarkdownTex.Whole(title, MarkdownTex.Gather(body, dir, Root, System.IO.Path.Combine(dir, "pictures"))));
            fault = Typeset.Build(tectonic!, tex, true).Error;
            if (fault is null) Write(md, Edit(front, new() { ["courseware"] = "paper" }) + Cover(stem, true));
            else File.Delete(tex);
        }
        return (stem + ".md", fault is null ? null : "The note couldn't be converted: " + fault);
    }

    public void UndoConversion(VaultNote n)
    {
        var dir = Full(n.Folder);
        var a = System.IO.Path.Combine(dir, ".before.md");
        var b = System.IO.Path.Combine(dir, ".before.tex");
        if (!File.Exists(a)) return;
        File.Delete(Full(n.Base + ".tex"));
        File.Delete(Full(n.Base + ".pdf"));
        File.Move(a, Full(n.Rel), true);
        File.SetLastWriteTimeUtc(Full(n.Rel), DateTime.UtcNow);
        if (File.Exists(b)) File.Move(b, Full(n.Base + ".tex"), true);
    }
}

/// A Markdown note being edited. If it changed on disk since it was read, what's typed goes into a copy beside it.
public sealed class VaultDoc
{
    private readonly Vault vault;
    private string front = "";
    public string Rel { get; private set; }
    /// The text last seen on disk.
    public string Known { get; private set; } = "";

    public VaultDoc(Vault vault, string rel)
    {
        this.vault = vault;
        Rel = rel;
        Refresh();
    }

    /// Reads the file again. True if the text is not what it was.
    public bool Refresh()
    {
        var path = vault.Full(Rel);
        if (!File.Exists(path)) return false;
        var (f, b) = Note.Split(File.ReadAllText(path));
        front = f;
        if (b == Known) return false;
        Known = b;
        return true;
    }

    public void Save(string text)
    {
        if (text == Known) return;
        var path = vault.Full(Rel);
        if (File.Exists(path))
        {
            var (f, b) = Note.Split(File.ReadAllText(path));
            if (b != Known)
            {
                // Changed in Obsidian since we last looked: keep both rather than overwrite either.
                var stem = Rel[..^3];
                var slash = stem.LastIndexOf('/');
                Rel = vault.Free(slash < 0 ? "" : stem[..slash], stem[(slash + 1)..] + " (edited in Courseware)", "md");
                front = "";
            }
            else front = f;
        }
        else if (string.IsNullOrWhiteSpace(text)) return;
        Vault.Write(vault.Full(Rel), front + text);
        Known = text;
    }
}

/// Making PDFs with Tectonic, if it's on this PC.
public static class Typeset
{
    public const string NoTectonic = "Making PDFs needs Tectonic. Put tectonic.exe in the tools\\handwriting folder in your Courseware folder, or on your PATH.";

    /// A program in one of these folders, or on the PATH.
    public static string? Find(string name, params string[] folders)
    {
        var file = OperatingSystem.IsWindows() ? name + ".exe" : name;
        var path = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(System.IO.Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries);
        foreach (var d in folders.Concat(path))
        {
            var f = System.IO.Path.Combine(d.Trim('"'), file);
            if (File.Exists(f)) return f;
        }
        return null;
    }

    private static (int Code, string Output, string Errors)? Run(string file, string[] args, string? input, string? folder, int seconds)
    {
        var start = new ProcessStartInfo(file)
        {
            RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true, UseShellExecute = false, CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, StandardInputEncoding = new UTF8Encoding(false),
        };
        foreach (var a in args) start.ArgumentList.Add(a);
        if (folder is not null) start.WorkingDirectory = folder;
        using var p = Process.Start(start)!;
        var o = p.StandardOutput.ReadToEndAsync();
        var e = p.StandardError.ReadToEndAsync();
        if (input is not null) p.StandardInput.Write(input);
        p.StandardInput.Close();
        if (!p.WaitForExit(seconds * 1000))
        {
            p.Kill(true);
            return null;
        }
        p.WaitForExit();
        return (p.ExitCode, o.Result, e.Result);
    }

    /// One run of Tectonic: whether it worked, the line of the problem, and what it said.
    private static (bool Ok, int? Line, string Why) Once(string tectonic, string tex, string source)
    {
        var dir = System.IO.Path.GetDirectoryName(tex)!;
        var work = System.IO.Path.Combine(dir, ".build.tex");
        File.WriteAllText(work, source, new UTF8Encoding(false));
        var r = Run(tectonic, ["--untrusted", "--chatter", "minimal", "--outdir", dir, work], null, dir, 300);
        if (r is not { } x) return (false, null, "Making the PDF took too long, so it was stopped.");
        if (x.Code == 0)
        {
            File.Move(System.IO.Path.ChangeExtension(work, ".pdf"), System.IO.Path.ChangeExtension(tex, ".pdf"), true);
            return (true, null, "");
        }
        var t = x.Errors + x.Output;
        var m = Regex.Match(t, @"\.build\.tex:(\d+): (.+)");
        var n = Regex.Match(t, @"error: !?\s*(.+)");
        var why = (m.Success ? m.Groups[2].Value : n.Success ? n.Groups[1].Value : "The PDF couldn't be made.").Trim();
        return (false, m.Success ? int.Parse(m.Groups[1].Value) : null, why[..Math.Min(why.Length, 200)]);
    }

    private static readonly Regex Maths = new(@"(?s)\\\[.*?\\\]|\\begin\{(align\*|tabular)\}.*?\\end\{\1\}|(?<!\\)\$[^$]+\$");
    private static string Typed(string m) =>
        "\\texttt{" + string.Concat(Regex.Replace(m, @"\s+", " ").Trim().Select(c => "\\{}%&#_$^~".Contains(c) ? MarkdownTex.Escape(c) : c.ToString())) + "}";

    /// Typesets a .tex file, leaving the .pdf beside it. With `mend`, a formula that can't be typeset is shown as typed
    /// instead of losing the whole PDF; without it the problem is reported and the last good PDF stays.
    public static (string? Error, string? Note) Build(string tectonic, string tex, bool mend = false)
    {
        tex = System.IO.Path.GetFullPath(tex);
        var dir = System.IO.Path.GetDirectoryName(tex)!;
        var bad = 0;
        try
        {
            var src = File.ReadAllText(tex);
            while (true)
            {
                var (ok, line, why) = Once(tectonic, tex, src);
                if (ok) break;
                if (!mend || bad >= 12) return ((line is { } l ? $"Line {l}: " : "") + why, null);
                // find the first formula without which everything before it works
                var found = Maths.Matches(src).ToList();
                string Upto(int k)
                {
                    var o = new StringBuilder();
                    var at = 0;
                    foreach (var m in found.Skip(k))
                    {
                        o.Append(src, at, m.Index - at).Append('x');
                        at = m.Index + m.Length;
                    }
                    return o.Append(src, at, src.Length - at).ToString();
                }
                if (found.Count == 0 || !Once(tectonic, tex, Upto(0)).Ok) return (why, null);
                int lo = 0, hi = found.Count;
                while (hi - lo > 1)
                {
                    var mid = (lo + hi) / 2;
                    if (Once(tectonic, tex, Upto(mid)).Ok) lo = mid; else hi = mid;
                }
                var f = found[hi - 1];
                src = src[..f.Index] + Typed(f.Value) + src[(f.Index + f.Length)..];
                bad++;
                File.WriteAllText(tex, src, new UTF8Encoding(false));
            }
            return (null, bad == 0 ? null : $"{bad} formula{(bad > 1 ? "s" : "")} couldn't be typeset, so {(bad > 1 ? "they are" : "it is")} shown as typed. You can correct {(bad > 1 ? "them" : "it")} in the LaTeX.");
        }
        catch (System.ComponentModel.Win32Exception) { return (NoTectonic, null); }
        catch (IOException e) { return ("The PDF couldn't be saved. " + e.Message, null); }
        catch (UnauthorizedAccessException e) { return ("The PDF couldn't be saved. " + e.Message, null); }
        finally
        {
            try { foreach (var f in Directory.GetFiles(dir, ".build.*")) File.Delete(f); }
            catch (IOException) { }
        }
    }

    /// A PDF of a Markdown note.
    public static (string? Error, string? Note) Pdf(string tectonic, string md, string pdf, string vault)
    {
        var temp = Directory.CreateTempSubdirectory("courseware-pdf").FullName;
        try
        {
            var body = Note.Split(File.ReadAllText(md)).Body;
            var tex = System.IO.Path.Combine(temp, "note.tex");
            var home = System.IO.Path.GetDirectoryName(System.IO.Path.GetFullPath(md))!;
            File.WriteAllText(tex, MarkdownTex.Whole(System.IO.Path.GetFileNameWithoutExtension(md),
                MarkdownTex.Gather(body, home, vault, System.IO.Path.Combine(temp, "pictures"))), new UTF8Encoding(false));
            var r = Build(tectonic, tex, true);
            if (r.Error is null)
            {
                Directory.CreateDirectory(System.IO.Path.GetDirectoryName(pdf)!);
                File.Move(System.IO.Path.ChangeExtension(tex, ".pdf"), pdf, true);
            }
            return r;
        }
        catch (IOException e) { return ("The PDF couldn't be saved. " + e.Message, null); }
        finally
        {
            try { Directory.Delete(temp, true); }
            catch (IOException) { }
        }
    }

    /// LaTeX back to Markdown, by Pandoc, tidied the way transcribe.py tidies it.
    public static (string? Markdown, string? Error) ToMarkdown(string pandoc, string source)
    {
        var src = Regex.Replace(source, @"(?s)\\adjustbox\{[^}]*\}\{\$\\displaystyle\s*(.*?)\s*\$\}", m => m.Groups[1].Value);
        src = Regex.Replace(src, @"(?s)(\\begin\{document\}\s*)\{\\Large\\bfseries .*?\}\s*(?:\\\\\[2pt\]\s*\{\\small .*?\}\s*)?\\medskip", "$1");
        try
        {
            var r = Run(pandoc, ["-f", "latex", "-t",
                "markdown-raw_html-raw_tex-raw_attribute-fenced_divs-bracketed_spans-header_attributes-simple_tables-multiline_tables-grid_tables-implicit_figures-link_attributes-smart+pipe_tables+tex_math_dollars+hard_line_breaks",
                "--wrap=none", "--sandbox"], src, null, 60);
            if (r is not { } x) return (null, "Pandoc took too long.");
            if (x.Code != 0) return (null, x.Errors.Trim());
            var md = x.Output.Replace("\r", "");
            md = Regex.Replace(md, @"(?m)^(!\[[^\]]*\]\([^)]*\))\\?\n(?=\S)(.+)$", "$1\n\n*$2*");
            md = Regex.Replace(md, @"(!\[)image(\]\()", "$1$2");
            md = Regex.Replace(md, @"(?m)\\$", "");
            md = Regex.Replace(md, @"(?m)^</?div[^>]*>\n?", "");
            md = Regex.Replace(md, @"(?s)([^\n])[ \n]*(\$\$.+?\$\$)[ \t]*\n?(?=[^\n])", "$1\n\n$2\n\n");
            md = Regex.Replace(md, @"(?m)^(\s*[-*+]|\s*\d+[.)])\s{2,}", "$1 ");
            md = Regex.Replace(md, @"(?m)^(\s*(?:[-*+]|\d+[.)]) .*)\n\n(?=\s*(?:[-*+]|\d+[.)]) )", "$1\n");
            md = Regex.Replace(md, @"\n{3,}", "\n\n");
            return (md.Trim() + "\n", null);
        }
        catch (System.ComponentModel.Win32Exception e) { return (null, "Pandoc couldn't start: " + e.Message); }
    }
}

/// Markdown with LaTeX maths, as the notes editor writes it, to LaTeX. A port of the same part of transcribe.py.
public static class MarkdownTex
{
    private const string Head = "\\documentclass[11pt]{article}\n\\usepackage[a4paper, margin=24mm]{geometry}\n\\usepackage{amsmath, amssymb, array, booktabs, adjustbox, graphicx}\n\\usepackage[hidelinks]{hyperref}\n\\usepackage[skip=7pt, indent=0pt]{parskip}\n\\usepackage{enumitem}\n\\setlist{nosep, leftmargin=*}\n\\allowdisplaybreaks\n\\begin{document}\n";

    private static readonly Dictionary<char, string> Special = Specials();
    private static Dictionary<char, string> Specials()
    {
        var d = new Dictionary<char, string>
        {
            ['\\'] = "\\textbackslash{}", ['{'] = "\\{", ['}'] = "\\}", ['%'] = "\\%", ['&'] = "\\&", ['#'] = "\\#", ['_'] = "\\_",
            ['$'] = "\\$", ['^'] = "\\^{}", ['~'] = "\\textasciitilde{}", ['→'] = "$\\to$", ['⇒'] = "$\\Rightarrow$", ['≤'] = "$\\le$",
            ['≥'] = "$\\ge$", ['≠'] = "$\\ne$", ['≈'] = "$\\approx$", ['∞'] = "$\\infty$", ['•'] = "$\\bullet$", ['□'] = "$\\square$", ['✓'] = "$\\checkmark$",
        };
        var names = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi pi rho sigma tau upsilon phi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Phi Psi Omega".Split(' ');
        const string greek = "αβγδεζηθικλμνξπρστυφχψωΓΔΘΛΞΠΣΦΨΩ";
        for (var i = 0; i < names.Length && i < greek.Length; i++) d[greek[i]] = $"$\\{names[i]}$";
        return d;
    }
    public static string Escape(char c) => Special.TryGetValue(c, out var s) ? s : c.ToString();
    private static string Safe(string s) => string.Concat(s.Select(Escape));

    /// Plain text with inline maths: the maths is kept, everything else is made safe for LaTeX.
    public static string Words(string s)
    {
        var o = new StringBuilder();
        var pieces = Regex.Split(s.Replace("\\(", "$").Replace("\\)", "$"), @"(?<!\\)\$((?:(?!\s)(?:\\.|[^$\\])+?(?<!\s)|\s(?:\\.|[^$\\])+?\s))\$(?!\d)");
        for (var i = 0; i < pieces.Length; i++)
        {
            var p = pieces[i];
            if (i % 2 == 1) { o.Append('$').Append(p.Trim()).Append('$'); continue; }
            p = Regex.Replace(p, @"!\[[^\]]*\]\([^)]*\)|!\[\[[^\]]*\]\]", "");
            p = Regex.Replace(p, @"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", "$1").Replace("->", "→").Replace("=>", "⇒");
            foreach (var part in Regex.Split(p, @"(\*\*.+?\*\*|(?<!\*)\*[^*\s][^*]*\*(?!\*)|(?<!\w)_[^_\s][^_]*_(?!\w)|`[^`]+`|==.+?==|~~.+?~~|\[[^\]]*\]\([^)\s]+\)|<https?://[^>\s]+>)"))
            {
                var q = part;
                var link = Regex.Match(q, @"^\[([^\]]*)\]\(([^)\s]+)\)\z");
                if (link.Success)
                {
                    var t = Words(link.Groups[1].Value);
                    var u = link.Groups[2].Value.Replace("%", "\\%").Replace("#", "\\#").Replace("&", "\\&").Replace("_", "\\_");
                    o.Append(Regex.IsMatch(u, "^(https?|mailto):") ? $"\\href{{{u}}}{{{t}}}" : t);
                    continue;
                }
                var url = Regex.Match(q, @"^<(https?://[^>]+)>\z");
                if (url.Success) { o.Append("\\url{").Append(url.Groups[1].Value.Replace("%", "\\%").Replace("#", "\\#")).Append('}'); continue; }
                if (q.Length > 4 && q[..2] == q[^2..] && q[..2] is "==" or "~~")
                {
                    o.Append(q[0] == '~' ? Words(q[2..^2]) : "\\textbf{" + Words(q[2..^2]) + "}");
                    continue;
                }
                if (q.Length > 2 && q[0] == '_' && q[^1] == '_') q = "*" + q[1..^1] + "*";
                if (q.Length > 4 && q.StartsWith("**", StringComparison.Ordinal) && q.EndsWith("**", StringComparison.Ordinal)) o.Append("\\textbf{").Append(Safe(q[2..^2])).Append('}');
                else if (q.Length > 2 && q[0] == '*' && q[^1] == '*') o.Append("\\emph{").Append(Safe(q[1..^1])).Append('}');
                else if (q.Length > 2 && q[0] == '`' && q[^1] == '`') o.Append("\\texttt{").Append(Safe(q[1..^1])).Append('}');
                else o.Append(Safe(q));
            }
        }
        return Regex.Replace(o.ToString(), "(^|[\\s(])\"", "$1``").Replace("\"", "''");
    }

    /// Roughly how wide a formula prints, so that only the long ones are shrunk to the page.
    private static bool Wide(string b)
    {
        var t = Regex.Replace(b, @"\\d?frac\{([^{}]*)\}\{([^{}]*)\}", m => m.Groups[1].Length >= m.Groups[2].Length ? m.Groups[1].Value : m.Groups[2].Value);
        t = Regex.Replace(t, @"\\(left|right|mathbb|mathcal|mathbf|mathrm|text|hat|bar|tilde|displaystyle|sqrt|big|Big)\b", "");
        t = Regex.Replace(t, @"\\[a-zA-Z]+|[{}^_&\\ ]", m => m.Length > 1 ? "x" : "");
        return t.Length > 78 && !b.Contains("\\tag");
    }

    private static string Fit(string b) => "\\adjustbox{max width=\\linewidth}{$\\displaystyle\n" + b + "\n$}";

    /// Display formulas; a run of steps that each start with a relation is lined up on it.
    private static string Display(List<string> raw)
    {
        const string rel = @"^\s*(=|<|>|\\(?:leq?|geq?|approx|sim|equiv|propto|Rightarrow|implies|iff|to|le|ge|neq?)\b)";
        var blocks = raw.Where(b => b.Trim().Length > 0).Select(b => Regex.Replace(b.Trim(), @"\\tag\*?\{([^}]*)\}", @"\tag{$1}")).ToList();
        if (blocks.Count > 1 && blocks.Skip(1).All(b => Regex.IsMatch(b, rel)) && !blocks.Any(b => b.Contains("\\\\") || b.Contains('&') || b.Contains("\\begin")))
        {
            var first = blocks[0];
            var depth = 0;
            var cut = -1;
            foreach (Match m in Regex.Matches(first, @"\\left|\\right|[{}()\[\]]|=|\\leq?\b|\\geq?\b|\\approx\b"))
            {
                var t = m.Value;
                if (t is "{" or "(" or "[") depth++;
                else if (t is "}" or ")" or "]") depth--;
                else if (depth == 0 && !t.StartsWith("\\left", StringComparison.Ordinal) && !t.StartsWith("\\right", StringComparison.Ordinal) || depth == 0 && t is "\\le" or "\\leq")
                {
                    cut = m.Index;
                    break;
                }
            }
            var rows = string.Join(" \\\\\n", new[] { cut >= 0 ? first[..cut] + "&" + first[cut..] : "&" + first }.Concat(blocks.Skip(1).Select(b => "&" + b)));
            return blocks.Any(Wide)
                ? "\\[\n" + Fit("\\begin{aligned}\n" + rows + "\n\\end{aligned}") + "\n\\]"
                : "\\begin{align*}\n" + rows + "\n\\end{align*}";
        }
        return string.Join("\n", blocks.Select(b => "\\[\n" + (Wide(b) ? Fit(b) : b) + "\n\\]"));
    }

    private static string Table(List<string[]> rows)
    {
        var n = rows.Max(r => r.Length);
        string Line(string[] r) => string.Join(" & ", r.Concat(Enumerable.Repeat("", n - r.Length)).Select(c => Words(c.Trim()))) + " \\\\";
        return "\\begin{center}\n\\begin{tabular}{" + new string('l', n) + "}\n\\toprule\n" + Line(rows[0]) + "\n\\midrule\n"
            + string.Join("\n", rows.Skip(1).Select(Line)) + "\n\\bottomrule\n\\end{tabular}\n\\end{center}";
    }

    private static string Picture(string path, string caption) =>
        "\\begin{center}\n\\includegraphics[width=0.8\\linewidth, height=0.45\\textheight, keepaspectratio]{" + path + "}"
        + (caption.Length > 0 ? "\\\\[4pt]\n{\\small " + Words(caption) + "}" : "") + "\n\\end{center}";

    private static readonly Regex Item = new(@"^(\s*)(?:(\d{1,3})[.)]|[-*+•])\s+(.*)");
    private static int Depth(Match m) => m.Groups[1].Value.Replace("\t", "    ").Length;

    /// A list, nested by its indentation, from line i.
    private static (string, int) Bullets(string[] lines, int i, int nest)
    {
        var head = Item.Match(lines[i]);
        var depth = Depth(head);
        var num = head.Groups[2].Success;
        var kind = num ? "enumerate" : "itemize";
        var o = new List<string> { "\\begin{" + kind + "}" + (num && head.Groups[2].Value != "1" ? $"[start={head.Groups[2].Value}]" : "") };
        while (i < lines.Length)
        {
            if (lines[i].Trim().Length == 0)
            {
                var next = i + 1 < lines.Length ? Item.Match(lines[i + 1]) : Match.Empty;
                if (next.Success && (Depth(next) > depth || Depth(next) == depth && next.Groups[2].Success == num)) { i++; continue; }
                break;
            }
            var m = Item.Match(lines[i]);
            if (m.Success)
            {
                var d = Depth(m);
                if (d > depth + 1 && o.Count > 1 && nest < 3)
                {
                    var (inner, after) = Bullets(lines, i, nest + 1);
                    o.Add(inner);
                    i = after;
                    continue;
                }
                if (d < depth - 1 || m.Groups[2].Success != num && d <= depth + 1) break;
                var t = m.Groups[3].Value;
                var box = "";
                var c = Regex.Match(t, @"^\[([ xX])\]\s+(.*)");
                if (c.Success) (box, t) = (c.Groups[1].Value == " " ? "[$\\square$] " : "[$\\boxtimes$] ", c.Groups[2].Value);
                o.Add("  \\item" + (box.Length > 0 ? box : " ") + Words(t));
                i++;
            }
            else if ((lines[i].StartsWith(' ') || lines[i].StartsWith('\t')) && !(lines[i].Trim() is var s && (s.StartsWith('#') || s.StartsWith('|') || s.StartsWith("```", StringComparison.Ordinal))))
            {
                o.Add("  " + Words(lines[i].Trim()));
                i++;
            }
            else break;
        }
        o.Add("\\end{" + kind + "}");
        return (string.Join("\n", o), i);
    }

    /// A Markdown body to a LaTeX body.
    public static string Latex(string md)
    {
        md = md.Replace("\r", "");
        var code = new List<string>();
        md = Regex.Replace(md, @"(?ms)^(```+|~~~+)[^\n]*\n(.*?)^\1\s*$", m =>
        {
            code.Add(m.Groups[2].Value);
            return $"\n\n@@CODE{code.Count - 1}@@\n\n";
        });
        md = Regex.Replace(md, @"(?s)\\\[(.+?)\\\]", "$$$$$1$$$$");
        md = Regex.Replace(md, @"(?is)<table.*?</table>", m => "\n\n" + string.Join("\n",
            Regex.Matches(m.Value, @"(?is)<tr[^>]*>(.*?)</tr>").Select(r => "|" + string.Join("|",
                Regex.Matches(r.Groups[1].Value, @"(?is)<t[dh][^>]*>(.*?)</t[dh]>")
                    .Select(c => Regex.Replace(c.Groups[1].Value, "<[^>]+>", "").Replace("|", "/").Replace("\n", " "))) + "|")) + "\n\n");
        md = Regex.Replace(md, @"<br\s*/?>", "\n");
        var o = new List<string>();
        var run = new List<string>();
        void Flush()
        {
            if (run.Count == 0) return;
            o.Add(Display(run));
            run.Clear();
        }
        foreach (var c in Regex.Split(md, @"(?s)(\$\$.+?\$\$)"))
        {
            if (c.Length > 4 && c.StartsWith("$$", StringComparison.Ordinal) && c.EndsWith("$$", StringComparison.Ordinal))
            {
                run.Add(Regex.Replace(c[2..^2], @"(?m)^\s*>\s?", ""));
                continue;
            }
            if (c.Trim().Length == 0) continue;
            Flush();
            var lines = c.Trim('\n').Split('\n');
            var i = 0;
            while (i < lines.Length)
            {
                var l = lines[i].TrimEnd();
                var s = l.Trim();
                if (s.Length == 0) { o.Add(""); i++; continue; }
                var m = Regex.Match(s, @"^@@CODE(\d+)@@\z");
                if (m.Success && int.Parse(m.Groups[1].Value) < code.Count)
                {
                    o.Add("\\begin{verbatim}\n" + code[int.Parse(m.Groups[1].Value)].TrimEnd('\n').Replace("\\end{verbatim}", "\\end {verbatim}") + "\n\\end{verbatim}");
                    i++;
                    continue;
                }
                m = Regex.Match(s, @"^(#{1,6})\s+(.*?)\s*#*\z");
                if (m.Success)
                {
                    o.Add(new[] { "\\section*{", "\\subsection*{", "\\subsubsection*{" }[Math.Min(m.Groups[1].Length, 3) - 1] + Words(m.Groups[2].Value) + "}");
                    i++;
                    continue;
                }
                if (Regex.IsMatch(s, @"^[-*_]{3,}\z")) { o.Add("\\medskip\\hrule\\medskip"); i++; continue; }
                m = Regex.Match(s, "^(?:!\\[([^\\]]*)\\]\\(<?([^)>]+?)>?(?:\\s+\"([^\"]*)\")?\\)|!\\[\\[([^\\]|]+)(?:\\|[^\\]]*)?\\]\\])\\z");
                if (m.Success)
                {
                    var path = (m.Groups[2].Success ? m.Groups[2].Value : m.Groups[4].Value).Trim();
                    var alt = m.Groups[1].Value;
                    var cap = m.Groups[3].Value.Length > 0 ? m.Groups[3].Value : alt.Length > 0 && !Regex.IsMatch(alt, @"^[\d.]+\z") ? alt : "";
                    var j = i + 1;
                    while (j < lines.Length && lines[j].Trim().Length == 0) j++;
                    if (j < lines.Length && Regex.Match(lines[j].Trim(), @"^\*([^*].*[^*])\*\z") is { Success: true } k)
                        (cap, i) = (k.Groups[1].Value, j);   // an italic line under a picture is its caption
                    o.Add("\n" + Picture(path, cap) + "\n");
                    i++;
                    continue;
                }
                if (s.StartsWith('|') && s.Count(x => x == '|') > 1)
                {
                    var rows = new List<string[]>();
                    while (i < lines.Length && lines[i].Trim().StartsWith('|'))
                    {
                        var r = lines[i].Trim().Trim('|').Split('|');
                        i++;
                        if (!r.All(x => Regex.IsMatch(x, @"^\s*:?-{2,}:?\s*\z"))) rows.Add(r);
                    }
                    if (rows.Count > 0) o.Add(Table(rows));
                    continue;
                }
                if (s.StartsWith('>'))
                {
                    var q = new List<string>();
                    while (i < lines.Length && lines[i].Trim().StartsWith('>'))
                    {
                        q.Add(Regex.Replace(lines[i], @"^\s*>\s?", ""));
                        i++;
                    }
                    var note = Regex.Match(q[0], @"^\[!(\w+)\][+-]?\s*(.*)");
                    if (note.Success)
                    {
                        var name = note.Groups[1].Value.ToLowerInvariant();
                        q[0] = $"**{(note.Groups[2].Value.Length > 0 ? note.Groups[2].Value : char.ToUpperInvariant(name[0]) + name[1..])}**\n";
                    }
                    o.Add("\\begin{quote}\n" + Latex(string.Join("\n", q)) + "\n\\end{quote}");
                    continue;
                }
                if (Item.IsMatch(l))
                {
                    var (t, after) = Bullets(lines, i, 0);
                    o.Add(t);
                    i = after;
                    continue;
                }
                o.Add(Words(s));
                i++;
            }
        }
        Flush();
        return string.Join("\n", o).Trim();
    }

    /// An equation's number, typed as a line of its own, goes back beside the equation.
    private static string Numbered(string t) =>
        Regex.Replace(t, @"(?<!\$\})\n\\\]\s*\n\((\d+[a-z]?)\)[ .]*(?=\n|$)", m => $"\\tag{{{m.Groups[1].Value}}}\n\\]");

    public static string Whole(string title, string md) =>
        Head + "{\\Large\\bfseries " + Words(title) + "}\n\n\\medskip\n\n" + Numbered(Latex(md)) + "\n\n\\end{document}\n";

    /// For pictures XeTeX can't read (GIF, WebP, HEIC, TIFF): the app can turn one into a PNG here.
    public static Func<string, string, bool>? ToPng { get; set; }

    /// Copies a note's pictures next to the LaTeX and points to the copies; anything that isn't a picture it can use is left out.
    public static string Gather(string md, string home, string vault, string into)
    {
        var n = 0;
        var roots = new[] { System.IO.Path.GetFullPath(home), System.IO.Path.GetFullPath(vault) };
        return Regex.Replace(md, "!\\[([^\\]]*)\\]\\(<?([^)>\\s]+(?: [^)>\"]+)*)>?(?:\\s+\"[^\"]*\")?\\)|!\\[\\[([^\\]|]+)(?:\\|[^\\]]*)?\\]\\]", m =>
        {
            var u = Uri.UnescapeDataString((m.Groups[2].Success ? m.Groups[2].Value : m.Groups[3].Value).Trim());
            var name = u[(u.LastIndexOf('/') + 1)..];
            var none = $"*[Picture: {name}]*";
            if (Regex.IsMatch(u, @"^\w+:")) return none;
            var f = roots.Select(r => System.IO.Path.GetFullPath(System.IO.Path.Combine(r, u))).FirstOrDefault(File.Exists);
            if (f is null || !roots.Any(r => f.StartsWith(System.IO.Path.TrimEndingDirectorySeparator(r) + System.IO.Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))) return none;
            var kind = Pictures.Kind(f);
            var direct = kind is "png" or "jpg";
            Directory.CreateDirectory(into);
            var file = $"{++n}-{Regex.Replace(System.IO.Path.GetFileNameWithoutExtension(f), @"[^\w-]", "-")}{(kind == "jpg" ? ".jpg" : ".png")}";
            var to = System.IO.Path.Combine(into, file);
            if (direct) File.Copy(f, to, true);
            else if (kind is null || ToPng?.Invoke(f, to) != true) return none;
            return $"![{m.Groups[1].Value}]({System.IO.Path.GetFileName(into)}/{file})";
        });
    }
}

/// What a file of bytes really is, whatever it's called.
public static class Pictures
{
    public static string? Kind(byte[] d)
    {
        bool At(int i, params byte[] b) => d.Length >= i + b.Length && d.AsSpan(i, b.Length).SequenceEqual(b);
        if (d.Length < 16) return null;
        if (At(0, 0x89, (byte)'P', (byte)'N', (byte)'G', 13, 10, 26, 10) && At(12, "IHDR"u8.ToArray())) return "png";
        if (At(0, 0xFF, 0xD8, 0xFF)) return "jpg";
        if (At(0, "GIF87a"u8.ToArray()) || At(0, "GIF89a"u8.ToArray())) return "gif";
        if (At(0, "RIFF"u8.ToArray()) && At(8, "WEBP"u8.ToArray())) return "webp";
        if (At(4, "ftyp"u8.ToArray())) return "heic";
        if (At(0, (byte)'I', (byte)'I', 42, 0) || At(0, (byte)'M', (byte)'M', 0, 42)) return "tiff";
        return null;
    }
    public static string? Kind(string file)
    {
        var head = new byte[32];
        using var s = File.OpenRead(file);
        var n = s.ReadAtLeast(head, head.Length, false);
        return Kind(head[..n]);
    }
}
