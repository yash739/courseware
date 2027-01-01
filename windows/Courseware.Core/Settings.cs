using System.Text.Json.Nodes;

namespace Courseware;

/// The choices made on this PC: theme, text size, the focus timer.
public sealed class Settings(string path)
{
    private readonly JsonObject all = File.Exists(path) ? Read(path) : [];
    private static JsonObject Read(string p)
    {
        try { return JsonNode.Parse(File.ReadAllText(p)) as JsonObject ?? []; }
        catch (System.Text.Json.JsonException) { return []; }
    }
    public string Text(string key, string otherwise) => (string?)all[key] ?? otherwise;
    public double Number(string key, double otherwise) => all[key] is JsonValue v && v.TryGetValue(out double d) ? d : otherwise;
    public bool On(string key, bool otherwise) => all[key] is JsonValue v && v.TryGetValue(out bool b) ? b : otherwise;
    public void Set(string key, JsonNode value)
    {
        all[key] = value;
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        File.WriteAllText(path, all.ToJsonString());
    }
}
