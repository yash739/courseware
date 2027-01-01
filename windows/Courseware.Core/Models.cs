using System.Text.Json;

namespace Courseware;

// The shapes in catalog.json and search.json. docs/FORMATS.md is the contract, shared with the Mac app.

public sealed record Page(string Title, string Path);

public sealed record Reading(string Text, string? Url);

public sealed record Course(string Id, string Title, string Term, string Level, string About, string? Site, string? Image,
    List<string> Instructors, List<Section> Sections)
{
    public string? Number { get; init; }
    public string Home { get; init; } = "";
    public List<Page> Pages { get; init; } = [];
    public IEnumerable<Lesson> Lessons => Sections.SelectMany(s => s.Lessons);
}

public sealed record Section(string Title, List<Lesson> Lessons, string? When);

public sealed record Doc(string Id, string Title, string File, string Kind);

public sealed record Video(string Youtube, string Url, string? File, string? Captions, string? Transcript, double Start, double? End, long Bytes);

public sealed record Lesson(string Id, string Title, string By, string Summary, Video? Video, List<Doc> Docs, double? Seconds)
{
    public List<Reading>? Readings { get; init; }
    public string? When { get; init; }
    public string? Due { get; init; }
}

/// A line of text that can be found: in a lecture at T seconds, or on page P of document D.
public sealed record Passage(string L, string? D, int? P, double? T, string X)
{
    private string? low;
    public string Low => low ??= Text.Fold(X);
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };

    public static List<T> List<T>(string path) =>
        File.Exists(path) ? JsonSerializer.Deserialize<List<T>>(File.ReadAllText(path), Options) ?? [] : [];
}
