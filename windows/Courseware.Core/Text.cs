using System.Globalization;
using System.Text;

namespace Courseware;

public sealed record Cue(double Time, double End, string Line);

public static class Text
{
    /// Lower case, with every kind of dash and slash read as a space, so "put-call" finds "Put‐Call" and "put call".
    public static string Fold(string s)
    {
        var o = new StringBuilder(s.Length);
        var gap = true;
        foreach (var c in s.ToLowerInvariant())
        {
            if (c is ' ' or '\t' or '\n' or '\r' or '\u00A0' or '\u00AD' or '-' or '/' or (>= '\u2010' and <= '\u2015') or '\u2212')
            {
                if (!gap) { o.Append(' '); gap = true; }
                continue;
            }
            o.Append(c is '\u2018' or '\u2019' ? '\'' : c is '\u201C' or '\u201D' ? '"' : c);
            gap = false;
        }
        return o.ToString();
    }

    public static string Clock(double seconds)
    {
        var t = (int)Math.Max(0, seconds);
        return t >= 3600 ? $"{t / 3600}:{t / 60 % 60:00}:{t % 60:00}" : $"{t / 60}:{t % 60:00}";
    }

    /// A WebVTT file's captions, limited to one lesson's stretch of a recording.
    public static List<Cue> Captions(string vtt, double from = 0, double? to = null)
    {
        var cues = new List<Cue>();
        foreach (var block in vtt.Replace("\r\n", "\n").Split("\n\n", StringSplitOptions.RemoveEmptyEntries))
        {
            var lines = block.Split('\n');
            var i = Array.FindIndex(lines, l => l.Contains("-->"));
            if (i < 0) continue;
            var ends = lines[i].Split("-->");
            var a = Seconds(ends[0]);
            var b = Seconds(ends[1].Trim().Split(' ')[0]);
            var words = string.Join(" ", lines.Skip(i + 1)).Trim();
            if (words.Length == 0 || b <= from || (to is { } end && a >= end)) continue;
            cues.Add(new Cue(a, b, System.Net.WebUtility.HtmlDecode(words)));
        }
        return cues;
    }

    private static double Seconds(string stamp)
    {
        double t = 0;
        foreach (var part in stamp.Trim().Split(':')) t = t * 60 + double.Parse(part.Replace(',', '.'), CultureInfo.InvariantCulture);
        return t;
    }

    /// A name that's safe as a file, the same way the Mac app does it.
    public static string SafeName(string s)
    {
        var t = string.Join(" ", s.Split(['/', '\\', ':', '*', '?', '"', '<', '>', '|', '#', '^', '[', ']', '\n']));
        while (t.Contains("  ")) t = t.Replace("  ", " ");
        t = t.Trim(' ', '.');
        return t.Length == 0 ? "Untitled" : t[..Math.Min(t.Length, 120)];
    }
}
