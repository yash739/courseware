using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Courseware.App;

/// Search results for everything: by course, then by lecture.
public sealed class SearchPage : UserControl, ISearch
{
    private readonly SearchResults results;
    private readonly TextBlock title;
    private readonly DispatcherTimer wait = new() { Interval = TimeSpan.FromMilliseconds(120) };
    private string words;

    /// How many matches, once `Done` has finished.
    public int Count => results.Count;
    public Task Done { get; private set; }
    public string Hint => "Search everything";

    public SearchPage(MainWindow main, string query)
    {
        words = query.Trim();
        results = new SearchResults(main, null);
        title = Ui.Title($"Results for “{words}”");
        Content = Ui.Page(Ui.Column(14, title, results.View));
        wait.Tick += (_, _) =>
        {
            wait.Stop();
            title.Text = $"Results for “{words}”";
            Done = results.Find(words);
        };
        Done = results.Find(words);
    }

    public void Search(string text)
    {
        var next = text.Trim();
        if (next.Length < 2 || next == words) return;
        words = next;
        wait.Stop();
        wait.Start();
    }
}

/// The list of matches, for everything or for one course.
internal sealed class SearchResults(MainWindow main, Course? only)
{
    private sealed class Pile(string lesson, string? doc)
    {
        public string Lesson = lesson;
        public string? Doc = doc;
        public List<Passage> Hits = [];
    }

    public StackPanel View { get; } = new() { Spacing = 30, ChildrenTransitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition()] };
    public int Count { get; private set; }
    private int turn;

    public void Clear()
    {
        turn++;
        View.Children.Clear();
    }

    public async Task Find(string query)
    {
        var mine = ++turn;
        try
        {
            var lib = main.Library;
            var courses = only is null ? lib.Near : new List<Course> { only };
            var of = new Dictionary<string, (Course Course, Lesson Lesson)>();
            foreach (var c in courses)
                foreach (var l in c.Lessons) of[l.Id] = (c, l);
            var passages = lib.Passages;
            var words = Text.Fold(query).Split(' ', StringSplitOptions.RemoveEmptyEntries);
            var (groups, total) = await Task.Run(() => Match(passages.Where(p => of.ContainsKey(p.L)), words));
            var all = await VaultGlance.Scan();
            if (mine != turn) return;   // a later search has started
            var notes = all.Where(n => words.Length > 0 &&
                (only is null ? VaultGlance.Near(lib, n) : VaultGlance.CourseOf(lib, n)?.Id == only.Id) && Vault.Matches(n, query)).ToList();
            Count = total;
            Show(query, words, courses, of, groups, total, notes);
        }
        catch (Exception e) { Places.Log("Search: " + e); }
    }

    /// Passages with every word, the exact phrase first, gathered by lecture and by document.
    private static (List<Pile>, int) Match(IEnumerable<Passage> all, string[] words)
    {
        var groups = new List<Pile>();
        if (words.Length == 0) return (groups, 0);
        var phrase = string.Join(" ", words);
        var exact = new List<Passage>();
        var loose = new List<Passage>();
        foreach (var p in all)
        {
            if (!words.All(w => p.Low.Contains(w, StringComparison.Ordinal))) continue;
            (words.Length == 1 || p.Low.Contains(phrase, StringComparison.Ordinal) ? exact : loose).Add(p);
        }
        var at = new Dictionary<string, Pile>();
        foreach (var p in exact.Concat(loose))
        {
            var key = p.L + "|" + (p.D ?? (p.T is null ? "title" : "video"));
            if (!at.TryGetValue(key, out var g))
            {
                if (groups.Count == 150) continue;
                at[key] = g = new Pile(p.L, p.D);
                groups.Add(g);
            }
            g.Hits.Add(p);
        }
        return (groups, exact.Count + loose.Count);
    }

    private void Show(string query, string[] words, List<Course> courses, Dictionary<string, (Course Course, Lesson Lesson)> of,
        List<Pile> groups, int total, List<VaultNote> notes)
    {
        View.Children.Clear();
        var pattern = words.Length == 0 ? null : new Regex(string.Join("[^a-z0-9]{1,3}", words.Select(Regex.Escape)), RegexOptions.IgnoreCase);
        var byLesson = groups.GroupBy(g => g.Lesson).ToDictionary(g => g.Key, g => g.ToList());
        var found = courses.Select(c => (Course: c, Lectures: c.Lessons.Where(l => byLesson.ContainsKey(l.Id)).ToList())).Where(x => x.Lectures.Count > 0).ToList();
        var few = found.Sum(x => x.Lectures.Count) <= 3;

        if (total == 0 && notes.Count == 0)
        {
            View.Children.Add(Ui.Column(6, Ui.Heading($"No results for “{query}”"), Ui.Quiet("Check the spelling or try a new search.")));
            return;
        }
        var said = main.Library.Locked is not null && only is null ? "Only your focus course while you focus"
            : $"{total} match{(total == 1 ? "" : "es")}" + (only is null && found.Count > 1 ? $" in {found.Count} courses" : "")
                + (notes.Count == 0 ? "" : $", and {notes.Count} of your notes");
        View.Children.Add(Ui.Quiet(said));

        if (notes.Count > 0)
        {
            var icon = new SymbolIcon(Symbol.Page2) { Foreground = Bits.Accent, Width = 52 };
            var count = Ui.Quiet($"{notes.Count}");
            count.VerticalAlignment = VerticalAlignment.Center;
            var head = Bits.Cols(14, (icon, GridLength.Auto), (Big("Your Notes"), new GridLength(1, GridUnitType.Star)), (count, GridLength.Auto));
            var list = new StackPanel { Spacing = 2 };
            foreach (var n in notes.Take(8))
            {
                var row = Line(VaultGlance.Icon(n), n.Title, Snippet(n.Preview, words, null), n.Course ?? n.Kind ?? "", 2);
                list.Children.Add(Bits.Plain(row, () => main.OpenNotes(n.Rel, only), n.Title, new Thickness(14, 9, 14, 9)));
            }
            View.Children.Add(Ui.Column(12, head, Ui.Panel(list, 6)));
        }

        foreach (var (course, lectures) in found)
        {
            var block = new StackPanel { Spacing = 6 };
            if (only is null) block.Children.Add(Heading(course, lectures.Count, lectures.Sum(l => byLesson[l.Id].Sum(g => g.Hits.Count))));
            foreach (var l in lectures) block.Children.Add(Lecture(course, l, byLesson[l.Id], words, pattern, few));
            View.Children.Add(block);
        }
    }

    private static TextBlock Big(string s)
    {
        var t = Ui.Heading(s);
        t.FontSize = 23;
        t.VerticalAlignment = VerticalAlignment.Center;
        return t;
    }

    /// The course, large enough that you always know whose results you're reading.
    private FrameworkElement Heading(Course c, int lectures, int matches)
    {
        var picture = Ui.Picture(c.Image, 52);
        picture.Width = 52;
        var title = Big(c.Title);
        title.TextWrapping = TextWrapping.NoWrap;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var words = new StackPanel { Spacing = 2 };
        words.Children.Add(title);
        words.Children.Add(Ui.Quiet($"{c.Number ?? c.Id}, {lectures} lecture{(lectures == 1 ? "" : "s")}"));
        var pill = new Border
        {
            Child = Ui.Strong($"{matches}"), CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 4, 12, 4),
            Background = Bits.Faint, VerticalAlignment = VerticalAlignment.Center,
        };
        var b = Bits.Plain(Bits.Cols(14, (picture, GridLength.Auto), (words, new GridLength(1, GridUnitType.Star)), (pill, GridLength.Auto)),
            () => main.Open(c), "Open " + c.Title, new Thickness(0, 4, 0, 4));
        ToolTipService.SetToolTip(b, $"Open {c.Title}");
        return b;
    }

    /// A lecture. With one match it opens it; with more, it unfolds to list them.
    private FrameworkElement Lecture(Course course, Lesson lesson, List<Pile> groups, string[] words, Regex? pattern, bool few)
    {
        var total = groups.Sum(g => g.Hits.Count);
        var first = groups[0].Hits[0];
        void Go(Passage p) => main.Open(course, lesson, p.T, p.D, p.P);
        if (total == 1)
        {
            var row = Line(IconOf(first), lesson.Title, Snippet(first.X, words, pattern), Place(lesson, first), 2);
            var card = Ui.Card(row, () => Go(first), 12);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(card, lesson.Title);
            return card;
        }

        var title = Bits.OneLine(lesson.Title);
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        var peek = Marked(Snippet(first.X, words, pattern), 1);
        var headWords = new StackPanel { Spacing = 3 };
        headWords.Children.Add(title);
        headWords.Children.Add(peek);
        var count = Ui.Quiet($"{total} matches");
        count.VerticalAlignment = VerticalAlignment.Center;
        var head = Bits.Cols(8, (headWords, new GridLength(1, GridUnitType.Star)), (count, GridLength.Auto));
        head.Padding = new Thickness(0, 10, 0, 10);

        var inside = new StackPanel { Spacing = 2, ChildrenTransitions = [new Microsoft.UI.Xaml.Media.Animation.EntranceThemeTransition()] };
        Button Hit(Passage p)
        {
            var line = Bits.Cols(10,
                (new SymbolIcon(IconOf(p)) { Foreground = Bits.Accent, VerticalAlignment = VerticalAlignment.Top }, GridLength.Auto),
                (Marked(Snippet(p.X, words, pattern), 2), new GridLength(1, GridUnitType.Star)),
                (Ui.Quiet(Place(lesson, p)), GridLength.Auto));
            return Bits.Plain(line, () => Go(p), Place(lesson, p));
        }
        foreach (var g in groups)
        {
            foreach (var p in g.Hits.Take(4)) inside.Children.Add(Hit(p));
            if (g.Hits.Count <= 4) continue;
            var name = lesson.Docs.FirstOrDefault(d => d.Id == g.Doc)?.Title ?? "this lecture";
            var more = new HyperlinkButton { Content = $"Show {g.Hits.Count - 4} more in {name}" };
            more.Click += (_, _) =>
            {
                var at = inside.Children.IndexOf(more);
                if (at < 0) return;
                inside.Children.RemoveAt(at);
                foreach (var p in g.Hits.Skip(4)) inside.Children.Insert(at++, Hit(p));
            };
            inside.Children.Add(more);
        }

        var box = new Expander
        {
            Header = head, Content = inside, IsExpanded = few,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        if (Theme.Current.Id != "system")
        {
            var panel = new SolidColorBrush(Theme.Rgb(Theme.Current.Panel));
            box.Resources["ExpanderHeaderBackground"] = panel;
            box.Resources["ExpanderContentBackground"] = panel;
        }
        if (few) peek.Visibility = Visibility.Collapsed;
        box.Expanding += (_, _) => peek.Visibility = Visibility.Collapsed;
        box.Collapsed += (_, _) => peek.Visibility = Visibility.Visible;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, $"{lesson.Title}, {total} matches");
        return box;
    }

    private static Symbol IconOf(Passage p) => p.T is not null ? Symbol.Play : p.D is not null ? Symbol.Document : Symbol.Library;

    private static string Place(Lesson l, Passage p) =>
        p.T is { } t ? Text.Clock(t)
        : l.Docs.FirstOrDefault(d => d.Id == p.D) is { } d ? $"{d.Title}, page {(p.P ?? 0) + 1}"
        : "Title";

    private static Grid Line(Symbol icon, string title, (string Said, List<(int At, int Length)> Bold) text, string place, int lines)
    {
        var name = Bits.OneLine(title);
        name.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        var words = new StackPanel { Spacing = 3 };
        words.Children.Add(name);
        words.Children.Add(Marked(text, lines));
        var where = Ui.Quiet(place);
        where.TextWrapping = TextWrapping.NoWrap;
        where.TextTrimming = TextTrimming.CharacterEllipsis;
        where.MaxWidth = 260;
        return Bits.Cols(12,
            (new SymbolIcon(icon) { VerticalAlignment = VerticalAlignment.Top }, GridLength.Auto),
            (words, new GridLength(1, GridUnitType.Star)),
            (where, GridLength.Auto));
    }

    /// The words around the first match, and where the matched words are in them.
    private static (string Said, List<(int At, int Length)> Bold) Snippet(string s, string[] words, Regex? phrase)
    {
        var bold = new List<(int At, int Length)>();
        if (words.Length == 0) return (s[..Math.Min(160, s.Length)], bold);
        var whole = phrase?.Match(s);
        int at, length;
        if (whole is { Success: true }) (at, length) = (whole.Index, whole.Length);
        else
        {
            (at, length) = (s.IndexOf(words[0], StringComparison.OrdinalIgnoreCase), words[0].Length);
            if (at < 0) return (s.Length > 230 ? s[..230] + "…" : s, bold);
        }
        var from = Math.Max(at - 70, 0);
        var to = Math.Min(at + length + 160, s.Length);
        var said = (from > 0 ? "…" : "") + s[from..to] + (to < s.Length ? "…" : "");
        foreach (var w in whole is { Success: true } ? new[] { whole.Value } : words)
        {
            var x = said.IndexOf(w, StringComparison.OrdinalIgnoreCase);
            if (x >= 0) bold.Add((x, w.Length));
        }
        bold.Sort();
        return (said, bold);
    }

    private static TextBlock Marked((string Said, List<(int At, int Length)> Bold) text, int lines)
    {
        var t = new TextBlock { TextWrapping = TextWrapping.Wrap, MaxLines = lines, TextTrimming = TextTrimming.CharacterEllipsis, Opacity = 0.78 };
        var done = 0;
        foreach (var (at, length) in text.Bold)
        {
            if (at < done) continue;
            t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text.Said[done..at] });
            t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text.Said.Substring(at, length), FontWeight = Microsoft.UI.Text.FontWeights.Bold });
            done = at + length;
        }
        t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text.Said[done..] });
        return t;
    }
}

/// A look through the vault for Home, the course page and search, using the same reader as the Notes page.
internal static class VaultGlance
{
    /// What the last look found, to show at once while looking again.
    public static List<VaultNote>? Last { get; private set; }

    public static async Task<List<VaultNote>> Scan()
    {
        var found = await Task.Run(() => new Vault(Places.Vault).Scan());
        Last = found;
        return found;
    }

    public static Course? CourseOf(Library lib, VaultNote n) =>
        n.Lesson is { } l && lib.Find(l) is { } x ? x.Course : lib.Courses.FirstOrDefault(c => c.Title == n.Course);

    /// While you focus, only that course's notes and ones that belong to none.
    public static bool Near(Library lib, VaultNote n) => lib.Locked is null || CourseOf(lib, n) is not { } c || c.Id == lib.Locked;

    /// An empty note, with its course or among your own. Returns its path from the top of the vault.
    public static string Create(Course? course) => new Vault(Places.Vault).Create(course?.Title);

    public static Symbol Icon(VaultNote n) => n.Written ? Symbol.Edit : n.Original ? Symbol.Camera : n.Latex ? Symbol.Calculator : Symbol.Page2;
}
