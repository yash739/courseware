using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Courseware;

// Sharing notes between people, as the Mac app's Notes/Sharing.swift does it. A `.coursenote` file holds one or more notes
// with their text, pictures, ink and original pages. Nothing from someone else's file is trusted: everything is checked
// first, and only then written, into a new folder of its own.

public sealed class SharedItem
{
    public string? Title { get; set; }
    public string? Kind { get; set; }
    public string? Course { get; set; }
    public string? Lesson { get; set; }
    public List<string>? Tags { get; set; }
    public string? Markdown { get; set; }
    public string? Latex { get; set; }
    public byte[]? Ink { get; set; }
    public byte[]? Original { get; set; }
    public byte[]? Marks { get; set; }
    public Dictionary<string, byte[]>? Pictures { get; set; }
}

public sealed class SharedNotes
{
    public const string Kind = "courseware-note";
    public const int Latest = 1;
    public string? Format { get; set; }
    public string? App { get; set; }
    public int Version { get; set; }
    public List<SharedItem>? Notes { get; set; }
}

public sealed class Refused(string why) : Exception(why);

public static class Sharing
{
    public static readonly JsonSerializerOptions Wire = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull,
    };

    /// Whether pages open. The app replaces this with a fuller reader.
    public static Func<byte[], bool> PagesOpen { get; set; } = d =>
    {
        try { return new PdfStamp(d).Count > 0; }
        catch (InvalidDataException) { return false; }
    };
    /// Whether bytes are a picture this can use. The app replaces this with one that decodes them.
    public static Func<byte[], bool> IsPicture { get; set; } = d => Pictures.Kind(d) is not null;

    public static byte[] Pack(Vault vault, IReadOnlyList<VaultNote> notes)
    {
        var items = new List<SharedItem>();
        foreach (var n in notes)
        {
            if (!File.Exists(vault.Full(n.Rel))) throw new Refused($"“{n.Title}” couldn't be read.");
            var body = Note.Split(File.ReadAllText(vault.Full(n.Rel))).Body;
            var pictures = new Dictionary<string, byte[]>();
            if (!n.Latex && !n.Unread)   // pictures kept elsewhere in the vault come along under their own names
            {
                var found = Regex.Matches(body, @"!\[[^\]\n]*\]\(<?([^)>\n]+?)>?\)|!\[\[([^\]|\n]+)(?:\|[^\]\n]*)?\]\]").ToList();
                found.Reverse();
                foreach (var m in found)
                {
                    var raw = m.Groups[1].Success ? m.Groups[1].Value : m.Groups[2].Value;
                    var u = Uri.UnescapeDataString(raw);
                    if (u.Contains(':')) continue;
                    foreach (var f in new[] { vault.Full(n.Folder.Length == 0 ? u : n.Folder + "/" + u), vault.Full(u) })
                    {
                        if (!vault.Inside(f) || !File.Exists(f) || new FileInfo(f).LinkTarget is not null) continue;
                        var data = File.ReadAllBytes(f);
                        var name = Clean(System.IO.Path.GetFileName(f));
                        if (pictures.TryGetValue(name, out var was) && !was.AsSpan().SequenceEqual(data)) name = $"{pictures.Count}-{name}";
                        pictures[name] = data;
                        body = body[..m.Index] + $"![](pictures/{Uri.EscapeDataString(name)})" + body[(m.Index + m.Length)..];
                        break;
                    }
                }
            }
            else
            {
                var folder = vault.Full(n.Folder.Length == 0 ? "pictures" : n.Folder + "/pictures");
                if (Directory.Exists(folder))
                    foreach (var f in Directory.GetFiles(folder)) pictures[System.IO.Path.GetFileName(f)] = File.ReadAllBytes(f);
            }
            byte[]? Bytes(string end) => File.Exists(vault.Full(n.Base + end)) ? File.ReadAllBytes(vault.Full(n.Base + end)) : null;
            items.Add(new SharedItem
            {
                Title = n.Title, Kind = n.Kind, Course = n.Course, Lesson = n.Lesson, Tags = n.Tags,
                Markdown = n.Latex || n.Unread ? null : body,
                Latex = n.Latex ? Vault.Read(vault.Full(n.Base + ".tex")) : null,
                Ink = n.Written ? Bytes(".ink") : null,
                Original = n.Original ? Bytes(" (original).pdf") : null,
                Marks = Bytes(" (on the PDF).ink"),
                Pictures = pictures.Count == 0 ? null : pictures,
            });
        }
        return JsonSerializer.SerializeToUtf8Bytes(new SharedNotes { Format = SharedNotes.Kind, App = "Courseware", Version = SharedNotes.Latest, Notes = items }, Wire);
    }

    private static string Clean(string name)
    {
        var s = Regex.Replace(name, @"[^\w. -]", "-");
        return s.StartsWith('.') ? "x" + s : s;
    }

    /// Opens a shared file and checks all of it. Throws, in words, at the first thing that isn't right.
    public static List<SharedItem> Unpack(byte[] data)
    {
        if (data.Length >= 400_000_000) throw new Refused("This file is too large.");
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("format", out var f) || f.ValueKind != JsonValueKind.String || f.GetString() != SharedNotes.Kind)
                throw new Refused("This isn't a Courseware note.");
            if (root.TryGetProperty("version", out var v) && v.ValueKind == JsonValueKind.Number && v.GetDouble() > SharedNotes.Latest)
                throw new Refused("This was made by a newer Courseware. Update yours to open it.");
        }
        catch (JsonException) { throw new Refused("This isn't a Courseware note."); }
        SharedNotes? s;
        try { s = JsonSerializer.Deserialize<SharedNotes>(data, Wire); }
        catch (JsonException) { throw new Refused("This Courseware note is damaged."); }
        if (s?.App is null || s.Notes is not { Count: > 0 and <= 500 } || s.Notes.Any(n => n?.Title is null))
            throw new Refused("This Courseware note is damaged.");
        return [.. s.Notes.Select(Check)];
    }

    private static string? Line(string? s) => s is null ? null : Cut(Regex.Replace(s, "[\\r\\n\"]", " "), 200);
    private static string Cut(string s, int n) => s.Length <= n ? s : s[..(char.IsHighSurrogate(s[n - 1]) ? n - 1 : n)];

    public static SharedItem Check(SharedItem i)
    {
        var title = Vault.Safe(Cut(i.Title ?? "", 120));
        var n = new SharedItem
        {
            Title = title, Kind = Line(i.Kind), Course = Line(i.Course), Lesson = Line(i.Lesson),
            Tags = i.Tags?.Take(40).Select(t => Vault.Safe(t ?? "").Replace(",", " ")).ToList(),
            Markdown = i.Markdown, Latex = i.Latex, Ink = i.Ink, Original = i.Original, Marks = i.Marks,
        };
        if (i.Markdown is null && i.Latex is null && i.Ink is null && i.Original is null) throw new Refused($"“{title}” is empty.");
        foreach (var t in new[] { i.Markdown, i.Latex })
            if (t is not null && Encoding.UTF8.GetByteCount(t) > 8_000_000) throw new Refused($"“{title}” has too much text.");
        if (i.Markdown is { } md) n.Markdown = Note.Split(md).Body;
        if (i.Latex is { } tex) CheckTex(tex, title);
        foreach (var d in new[] { i.Ink, i.Marks })
        {
            if (d is null) continue;
            InkFile? f = null;
            try { f = InkFile.Parse(Encoding.UTF8.GetString(d)); }
            catch (InvalidDataException) { }
            if (f is null || f.Pages.Count > 1000 || !f.Pages.All(p => p.All(s =>
                s.Empty || (Math.Abs(s.Box.L + s.Box.R) < 10000 && Math.Abs(s.Box.T + s.Box.B) < 10000 && s.Box.R - s.Box.L < 5000 && s.Box.B - s.Box.T < 5000))))
                throw new Refused($"The handwriting in “{title}” is damaged.");
        }
        if (i.Original is { } original && !PagesOpen(original)) throw new Refused($"The original pages of “{title}” couldn't be opened.");
        var pictures = new Dictionary<string, byte[]>();
        foreach (var (name, d) in i.Pictures ?? [])
        {
            if (!Regex.IsMatch(name, @"^[\w\- ][\w.\- ]*\.(png|jpe?g|gif|webp|heic|tiff?)\z", RegexOptions.IgnoreCase)
                || name != System.IO.Path.GetFileName(name) || Regex.IsMatch(name, @"^(con|prn|aux|nul|com\d|lpt\d)\.", RegexOptions.IgnoreCase)
                || d is null || !IsPicture(d))
                throw new Refused($"A picture in “{title}” isn't a picture this can use.");
            pictures[name] = d;
        }
        n.Pictures = pictures.Count == 0 ? null : pictures;
        return n;
    }

    /// LaTeX can read and write files. Notes from someone else have no business doing either.
    public static void CheckTex(string t, string title)
    {
        if (!t.Contains("\\begin{document}", StringComparison.Ordinal) || !t.Contains("\\end{document}", StringComparison.Ordinal))
            throw new Refused($"The LaTeX of “{title}” isn't a complete document.");
        var bare = Regex.Replace(t.Replace("\r", "\n"), @"(?m)(?<!\\)%.*$", "");
        var m = Regex.Match(bare, @"\\(input|include|openin|openout|write|immediate|read|readline|csname|catcode|directlua|special|InputIfFileExists|lstinputlisting|verbatiminput|subfile|import|includepdf|XeTeXpicfile|XeTeXpdffile|@@input|@input|usepackage\s*(?:\[[^\]]*\])?\s*\{[^}]*(?:shellesc|minted|pythontex|bashful)[^}]*\})(?![A-Za-z])");
        if (m.Success) throw new Refused($"“{title}” uses \\{m.Groups[1].Value}, which can reach other files on your PC, so it wasn't added.");
        // ^^ spells any character another way, which would get a command past the list above.
        if (bare.Contains("^^", StringComparison.Ordinal)) throw new Refused($"“{title}” spells commands in a way that hides them, so it wasn't added.");
        foreach (Match g in Regex.Matches(bare, @"\\includegraphics\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"))
        {
            var p = g.Groups[1].Value.Trim();
            if (p.Contains("..", StringComparison.Ordinal) || p.StartsWith('/') || p.StartsWith('~') || p.Contains('\\') || p.Contains(':'))
                throw new Refused($"“{title}” asks for a picture outside its own folder, so it wasn't added.");
        }
    }

    /// Writes a checked note into a folder of its own, all or nothing. Returns where it is.
    public static string Place(Vault vault, SharedItem n, string? lesson, string? course)
    {
        var stem = vault.Place(course ?? "Shared notes", n.Title ?? "Untitled");
        var title = stem[(stem.LastIndexOf('/') + 1)..];
        var temp = vault.Full(".import-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(temp);
            var text = n.Latex is not null || n.Markdown is null;
            var front = Vault.Edit("", new()
            {
                ["courseware"] = text ? "paper" : null, ["lesson"] = lesson, ["course"] = course, ["type"] = n.Kind,
                ["tags"] = string.Join(",", new[] { "courseware" }.Concat(n.Tags ?? [])),
                ["source"] = lesson is null ? null : Vault.LessonLink(lesson),
            });
            if (n.Pictures is { } pictures)
            {
                Directory.CreateDirectory(System.IO.Path.Combine(temp, "pictures"));
                foreach (var (k, d) in pictures) File.WriteAllBytes(System.IO.Path.Combine(temp, "pictures", k), d);
            }
            void Put(string end, byte[]? d) { if (d is not null) File.WriteAllBytes(System.IO.Path.Combine(temp, title + end), d); }
            Put(".tex", n.Latex is null ? null : new UTF8Encoding(false).GetBytes(n.Latex));
            Put(".ink", n.Ink);
            Put(" (original).pdf", n.Original);
            Put(" (on the PDF).ink", n.Marks);
            var body = text ? (n.Latex is not null ? $"![[{stem}.pdf]]\n" : $"![[{stem} (original).pdf]]\n") : n.Markdown!;
            Put(".md", new UTF8Encoding(false).GetBytes(front + body));
            var to = System.IO.Path.GetDirectoryName(vault.Full(stem))!;
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(to)!);
            Directory.Move(temp, to);
            return stem + ".md";
        }
        finally
        {
            if (Directory.Exists(temp)) Directory.Delete(temp, true);
        }
    }

    /// Brings in notes that are already text: shared Courseware notes, Markdown or LaTeX. `lesson` and `course` are where
    /// they were dropped; `courseOf` gives the course of a lesson you have, or null.
    public static (List<string> Added, List<string> Refusals) Bring(Vault vault, IEnumerable<string> files, string? lesson, string? course, Func<string, string?> courseOf)
    {
        var added = new List<string>();
        var refused = new List<string>();
        foreach (var f in files)
        {
            var name = System.IO.Path.GetFileName(f);
            try
            {
                var info = new FileInfo(f);
                if (!info.Exists) throw new Refused($"“{name}” couldn't be opened.");
                if (info.Length >= 400_000_000) throw new Refused("This file is too large.");
                var data = File.ReadAllBytes(f);
                List<SharedItem> items;
                var kind = System.IO.Path.GetExtension(f).ToLowerInvariant();
                if (kind == ".coursenote") items = Unpack(data);
                else
                {
                    string s;
                    try { s = new UTF8Encoding(false, true).GetString(data).TrimStart('\uFEFF'); }
                    catch (ArgumentException) { throw new Refused($"“{name}” isn't text."); }
                    var front = Note.Split(s).Front;
                    var title = System.IO.Path.GetFileNameWithoutExtension(f);
                    items = [Check(kind == ".tex"
                        ? new SharedItem { Title = title, Latex = s }
                        : new SharedItem { Title = title, Kind = Vault.Property("type", front), Tags = Vault.Tags(front), Markdown = s })];
                }
                foreach (var i in items)   // a link to a lesson is kept only if you have that lesson
                {
                    var l = lesson ?? (i.Lesson is { } x && courseOf(x) is not null ? x : null);
                    var c = course ?? (l is null ? null : courseOf(l)) ?? (string.IsNullOrEmpty(i.Course) ? null : i.Course);
                    added.Add(Place(vault, i, l, c));
                }
            }
            catch (Refused e) { refused.Add(e.Message); }
            catch (IOException e) { refused.Add($"“{name}” couldn't be added: {e.Message}"); }
            catch (UnauthorizedAccessException e) { refused.Add($"“{name}” couldn't be added: {e.Message}"); }
        }
        return (added, refused);
    }

    /// Notes put out for everyone on this PC. Each person adds their own copy.
    public static List<string> Shelf(string folder) => Directory.Exists(folder)
        ? [.. Directory.GetFiles(folder, "*.coursenote").OrderBy(f => System.IO.Path.GetFileName(f), StringComparer.Ordinal)]
        : [];

    public static string PutOut(Vault vault, VaultNote n, string folder, string who)
    {
        var data = Pack(vault, [n]);
        Directory.CreateDirectory(folder);
        var to = System.IO.Path.Combine(folder, $"{n.Title}, from {Vault.Safe(who)}.coursenote");
        File.WriteAllBytes(to + ".new", data);
        File.Move(to + ".new", to, true);
        return to;
    }
}
