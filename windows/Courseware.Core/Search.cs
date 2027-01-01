namespace Courseware;

public static class Search
{
    /// Passages that contain every word, best first: a few from each lesson so one long lecture doesn't fill the page.
    public static List<Passage> Find(IEnumerable<Passage> passages, string query, int perLesson = 3, int most = 120)
    {
        var words = Text.Fold(query).Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (words.Length == 0 || words.All(w => w.Length < 2)) return [];
        var count = new Dictionary<string, int>();
        var found = new List<Passage>();
        foreach (var p in passages)
        {
            if (!words.All(w => p.Low.Contains(w, StringComparison.Ordinal))) continue;
            count.TryGetValue(p.L, out var n);
            if (n >= perLesson) continue;
            count[p.L] = n + 1;
            found.Add(p);
            if (found.Count >= most) break;
        }
        return found;
    }
}
