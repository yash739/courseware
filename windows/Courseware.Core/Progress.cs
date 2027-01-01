using System.Text.Json;
using System.Text.Json.Nodes;

namespace Courseware;

/// progress.json. It's kept as the JSON it is, so that whatever the Mac app wrote there survives being saved here.
public sealed class Progress
{
    private static readonly DateTime Epoch = new(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc);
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

    private JsonObject Table(string key) => all[key] as JsonObject ?? (JsonObject)(all[key] = new JsonObject());
    private JsonObject Lesson(string id) => Table("lessons")[id] as JsonObject ?? (JsonObject)(Table("lessons")[id] = new JsonObject());
    private static double Number(JsonNode? n) => n is JsonValue v && v.TryGetValue(out double d) ? d : 0;

    public double Position(string id) => Number((all["lessons"]?[id])?["position"]);
    public double Seen(string id) => Number((all["lessons"]?[id])?["seen"]);
    public bool Done(string id) => all["lessons"]?[id]?["done"] is JsonValue v && v.TryGetValue(out bool b) && b;

    public void Watch(string id, double position, double? length)
    {
        var l = Lesson(id);
        l["position"] = position;
        if (length is { } n) l["length"] = n;
        l["done"] = Done(id) || (length is { } all && all > 0 && position > all * 0.92);
        l["seen"] = (DateTime.UtcNow - Epoch).TotalSeconds;
    }

    public void SetDone(string id, bool done)
    {
        var l = Lesson(id);
        l["done"] = done;
        if (!l.ContainsKey("position")) l["position"] = 0.0;
        l["seen"] = (DateTime.UtcNow - Epoch).TotalSeconds;
    }

    public void AddSeconds(double s)
    {
        var day = DateTime.Now.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
        Table("days")[day] = Number(Table("days")[day]) + s;
    }

    public void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        // The Mac app expects every part of a lesson's record to be there.
        foreach (var (_, n) in Table("lessons"))
            if (n is JsonObject l)
            {
                if (!l.ContainsKey("position")) l["position"] = 0.0;
                if (!l.ContainsKey("done")) l["done"] = false;
                if (!l.ContainsKey("seen")) l["seen"] = -63114076800.0;
            }
        var temp = path + ".new";
        File.WriteAllText(temp, all.ToJsonString());
        File.Move(temp, path, true);
    }
}
