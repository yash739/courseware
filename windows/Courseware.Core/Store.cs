using System.Text.Json;
using System.Text.Json.Nodes;

namespace Courseware;

/// A course in MIT's own search results.
public sealed record Listing(string Slug, string Title, string Line, string Description, string? Image, List<string> Has);

public static class Catalogue
{
    public static readonly (string Name, string Topic)[] Subjects =
    [
        ("Finance", ""), ("Business", "Business & Management"), ("Economics", "Economics"), ("Mathematics", "Mathematics"),
        ("Data and AI", "Data Science, Analytics & Computer Technology"), ("Computer science", "Computer Science"),
        ("Physics", "Physics"), ("Everything", "*"),
    ];

    public static Uri Query(string text, string subject, bool videos, int offset)
    {
        var topic = Subjects.FirstOrDefault(s => s.Name == subject).Topic ?? "";
        var words = text.Trim();
        if (topic.Length == 0)
        {
            if (words.Length == 0) words = "finance"; else topic = "*";
        }
        var q = new List<string> { "platform=ocw", "resource_type=course", "limit=24", $"offset={offset}" };
        if (words.Length > 0) q.Add("q=" + Uri.EscapeDataString(words));
        if (topic.Length > 0 && topic != "*") q.Add("topic=" + Uri.EscapeDataString(topic));
        if (videos) q.Add("course_feature=" + Uri.EscapeDataString("Lecture Videos"));
        return new Uri("https://api.learn.mit.edu/api/v1/learning_resources_search/?" + string.Join("&", q));
    }

    public static (int Count, List<Listing> Found) Read(string json)
    {
        var page = JsonNode.Parse(json)!;
        var found = new List<Listing>();
        foreach (var r in page["results"]!.AsArray())
        {
            var slug = ((string?)r?["url"] ?? "").Split('/', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "";
            if (slug.Length == 0) continue;
            var run = (r!["runs"] as JsonArray)?.FirstOrDefault();
            var teachers = (run?["instructors"] as JsonArray)?.Select(i => (string?)i?["full_name"]).Where(n => n is not null).Take(3) ?? [];
            var line = string.Join("  ·  ", new[]
            {
                ((string?)r["readable_id"])?.Split('+')[0],
                string.Join(" ", new[] { (string?)run?["semester"], run?["year"]?.ToString() }.Where(x => x is not null)),
                string.Join(", ", teachers),
            }.Where(x => !string.IsNullOrEmpty(x)));
            var features = new HashSet<string>((r["course_feature"] as JsonArray)?.Select(f => (string)f!) ?? []);
            var has = new[]
            {
                ("Lecture Videos", "Videos"), ("Lecture Notes", "Notes"), ("Problem Sets", "Problem sets"),
                ("Problem Set Solutions", "Solutions"), ("Exams", "Exams"), ("Exam Solutions", "Exam solutions"),
            }.Where(x => features.Contains(x.Item1)).Select(x => x.Item2).ToList();
            found.Add(new Listing(slug, (string?)r["title"] ?? slug, line, (string?)r["description"] ?? "", (string?)r["image"]?["url"], has));
        }
        return ((int?)page["count"] ?? found.Count, found);
    }
}
