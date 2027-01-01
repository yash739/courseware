using System.Text.Json;
using System.Text.Json.Nodes;

namespace Courseware;

public sealed record PlanItem(string Id, string Lesson, string Day);
public sealed record Bookmark(string Id, string Lesson, double? Time, string? Doc, int? Page, string Label, double Made);
public sealed record Recall(string Due, double Days, double Ease, int Seen);

/// progress.json. It's kept as the JSON it is, so that whatever the Mac app wrote there survives being saved here.
/// The Mac app refuses a file that lacks "lessons" or "pages", or a record that lacks a part it expects: see Save.
public sealed class Progress
{
    private static readonly DateTime Epoch = new(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    private static readonly JsonSerializerOptions Camel = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull };
    private readonly string path;
    private readonly JsonObject all;

    public Progress(string path)
    {
        this.path = path;
        all = new JsonObject();
        if (!File.Exists(path)) return;
        try { all = JsonNode.Parse(File.ReadAllText(path)) as JsonObject ?? throw new JsonException(); }
        catch (JsonException) { File.Copy(path, Path.ChangeExtension(path, null) + "-unreadable.json", true); }
    }

    public static double Now => (DateTime.UtcNow - Epoch).TotalSeconds;
    public static DateTime Date(double since2001) => Epoch.AddSeconds(since2001);
    public static string Day(DateTime local) => local.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
    public static string Today => Day(DateTime.Now);

    private JsonObject Table(string key) => all[key] as JsonObject ?? (JsonObject)(all[key] = new JsonObject());
    private JsonArray List(string key) => all[key] as JsonArray ?? (JsonArray)(all[key] = new JsonArray());
    private JsonObject Lesson(string id) => Table("lessons")[id] as JsonObject ?? (JsonObject)(Table("lessons")[id] = new JsonObject());
    private static double Number(JsonNode? n) => n is JsonValue v && v.TryGetValue(out double d) ? d : 0;

    // lessons
    public double Position(string id) => Number(all["lessons"]?[id]?["position"]);
    public double? Length(string id) => all["lessons"]?[id]?["length"] is { } n ? Number(n) : null;
    public double Seen(string id) => all["lessons"]?[id]?["seen"] is { } n && Number(n) > -1e10 ? Number(n) : 0;
    public bool Done(string id) => all["lessons"]?[id]?["done"] is JsonValue v && v.TryGetValue(out bool b) && b;

    public void Watch(string id, double position, double? length)
    {
        var l = Lesson(id);
        l["position"] = position;
        if (length is { } n) l["length"] = n;
        l["done"] = Done(id) || (length is { } whole && whole > 0 && position > whole * 0.92);
        l["seen"] = Now;
    }

    public void SetDone(string id, bool done)
    {
        var l = Lesson(id);
        l["done"] = done;
        if (!l.ContainsKey("position")) l["position"] = 0.0;
        l["seen"] = Now;
    }

    // the page last read in each document
    public int PageOf(string doc) => (int)Number(all["pages"]?[doc]);
    public void SetPage(string doc, int page) => Table("pages")[doc] = page;

    // time watched, and focus sessions, by day
    public double Seconds(string day) => Number(all["days"]?[day]);
    public void AddSeconds(double s) => Table("days")[Today] = Seconds(Today) + s;
    public int Sessions(string day) => (int)Number(all["focus"]?[day]);
    public void Focused() => Table("focus")[Today] = Sessions(Today) + 1;

    // when each course was last used, and which courses are this person's
    public double Opened(string course) => Number(all["opened"]?[course]);
    public void Open(string course) => Table("opened")[course] = Now;
    public List<string>? Mine => all["mine"] is JsonArray a ? [.. a.Select(x => x!.GetValue<string>())] : null;
    public void SetMine(IEnumerable<string> ids) => all["mine"] = new JsonArray([.. ids.Select(i => (JsonNode)JsonValue.Create(i)!)]);

    private List<T> Read<T>(string key) => all[key] is JsonArray a ? [.. a.Select(x => x.Deserialize<T>(Camel)!)] : [];

    // study plan
    public List<PlanItem> Plan => Read<PlanItem>("plan");
    public void SetPlan(IEnumerable<PlanItem> items) => all["plan"] = new JsonArray([.. items.Select(i => JsonSerializer.SerializeToNode(i, Camel))]);
    public void Schedule(string lesson, string day)
    {
        if (!Plan.Any(p => p.Lesson == lesson && p.Day == day)) List("plan").Add(JsonSerializer.SerializeToNode(new PlanItem(NewId(), lesson, day), Camel));
    }
    public void Move(string id, string day) => SetPlan(Plan.Select(p => p.Id == id ? p with { Day = day } : p));
    public void Unplan(ISet<string> ids) => SetPlan(Plan.Where(p => !ids.Contains(p.Id)));

    // bookmarks
    public List<Bookmark> Bookmarks => Read<Bookmark>("bookmarks");
    public Bookmark Mark(string lesson, double? time, string? doc, int? page, string label)
    {
        var b = new Bookmark(NewId(), lesson, time, doc, page, label, Now);
        List("bookmarks").Add(JsonSerializer.SerializeToNode(b, Camel));
        return b;
    }
    public void Relabel(string id, string label) { if (List("bookmarks").FirstOrDefault(x => (string?)x?["id"] == id) is { } b) b["label"] = label; }
    public void Unmark(string id) { if (List("bookmarks").FirstOrDefault(x => (string?)x?["id"] == id) is { } b) List("bookmarks").Remove(b); }

    // flashcard schedule
    public Recall? RecallOf(string card) => all["recall"]?[card]?.Deserialize<Recall>(Camel);
    public void SetRecall(string card, Recall r) => Table("recall")[card] = JsonSerializer.SerializeToNode(r, Camel);

    // problem sets finished that aren't lessons of their own
    public bool Worked(string id) => all["worked"] is JsonArray a && a.Any(x => (string?)x == id);
    public void ToggleWorked(string id)
    {
        var a = List("worked");
        if (a.FirstOrDefault(x => (string?)x == id) is { } there) a.Remove(there); else a.Add(id);
    }

    public static string NewId() => Guid.NewGuid().ToString().ToUpperInvariant();

    public void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        Table("pages");
        foreach (var (_, n) in Table("lessons"))
            if (n is JsonObject l)
            {
                if (!l.ContainsKey("position")) l["position"] = 0.0;
                if (!l.ContainsKey("done")) l["done"] = false;
                if (!l.ContainsKey("seen")) l["seen"] = -63114076800.0;
            }
        var temp = path + ".new";
        File.WriteAllText(temp, all.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
        File.Move(temp, path, true);
    }
}
