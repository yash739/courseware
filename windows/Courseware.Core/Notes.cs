using System.Text;

namespace Courseware;

/// A lesson's note: a Markdown file in a folder that is also an Obsidian vault, tied to the lesson by its properties.
public sealed class Note
{
    private static readonly UTF8Encoding Utf8 = new(false);
    public string Path { get; private set; }
    public string Body { get; private set; }
    private string front;
    private readonly string vault;

    private Note(string vault, string path, string front, string body) => (this.vault, Path, this.front, Body) = (vault, path, front, body);

    public static (string Front, string Body) Split(string s)
    {
        var t = s.Replace("\r\n", "\n");
        var end = t.StartsWith("---\n") ? t.IndexOf("\n---\n", 3, StringComparison.Ordinal) : -1;
        return end < 0 ? ("", t) : (t[..(end + 5)], t[(end + 5)..]);
    }

    /// The lesson's note, wherever it's been renamed or moved to; or where a new one will go.
    public static Note Open(string vault, Course course, Lesson lesson)
    {
        Directory.CreateDirectory(vault);
        var mark = $"lesson: \"{lesson.Id}\"";
        var found = Directory.EnumerateFiles(vault, "*.md", SearchOption.AllDirectories)
            .Where(f => System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(f)) != System.IO.Path.GetFileNameWithoutExtension(f))
            .OrderBy(f => f, StringComparer.Ordinal)
            .FirstOrDefault(f => Split(File.ReadAllText(f)).Front.Split('\n').Any(l => l.Trim() == mark));
        if (found is not null)
        {
            var (f, b) = Split(File.ReadAllText(found));
            return new Note(vault, found, f, b);
        }
        var folder = System.IO.Path.Combine(vault, Text.SafeName(course.Title));
        var name = Text.SafeName(lesson.Title);
        var path = System.IO.Path.Combine(folder, name + ".md");
        for (var n = 2; File.Exists(path); n++) path = System.IO.Path.Combine(folder, $"{name} {n}.md");
        var props = $"---\n{mark}\ncourse: \"{course.Title.Replace('"', '\'')}\"\n" +
            (lesson.By.Length > 0 ? $"lecturer: \"{lesson.By}\"\n" : "") +
            $"source: \"courseware://lesson/{lesson.Id}\"\ntags:\n  - courseware\n---\n";
        return new Note(vault, path, props, "");
    }

    public void Save(string text)
    {
        if (text == Body) return;
        if (File.Exists(Path))
        {
            var (f, b) = Split(File.ReadAllText(Path));
            if (b != Body)
            {
                // Changed in Obsidian since we last looked: keep both rather than overwrite either.
                Path = System.IO.Path.ChangeExtension(Path, null) + " (edited in Courseware).md";
                front = "";
            }
            else front = f;
        }
        else if (string.IsNullOrWhiteSpace(text)) return;
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!);
        File.WriteAllText(Path, front + text, Utf8);
        Body = text;
    }
}
