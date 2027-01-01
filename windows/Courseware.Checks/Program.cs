using Courseware;

// Checks of the parts that have no window. Given a folder with real courses in it, it checks those too.
//   dotnet run --project windows/Courseware.Checks [-- <folder>]

var failed = 0;
void Ok(string what, bool good, string detail = "")
{
    if (!good) failed++;
    Console.WriteLine($"{(good ? "  ok  " : "  FAIL")} {what}{(good || detail.Length == 0 ? "" : ": " + detail)}");
}

var temp = Directory.CreateTempSubdirectory("courseware").FullName;

Ok("dashes and quotes fold", Text.Fold("Put‐Call / Parity’s") == "put call parity's", Text.Fold("Put‐Call / Parity’s"));
Ok("clock", Text.Clock(65) == "1:05" && Text.Clock(3725) == "1:02:05");
var cues = Text.Captions("WEBVTT\r\n\r\n1\r\n00:00:01.000 --> 00:00:04.500\r\nFirst &amp; second\r\nline\r\n\r\n00:01:00.000 --> 00:01:02.000\r\nLater", 0, 30);
Ok("captions", cues.Count == 1 && cues[0].Line == "First & second line" && cues[0].End == 4.5, string.Join("|", cues));
Ok("safe names", Text.SafeName("A/B: what?  ") == "A B what", Text.SafeName("A/B: what?  "));

var file = Path.Combine(temp, "progress.json");
File.WriteAllText(file, """{"lessons":{"a/b":{"position":5,"done":true,"seen":10,"length":100}},"bookmarks":[{"id":"x"}]}""");
var p = new Progress(file);
p.Watch("a/b", 40, 100);
p.Watch("a/c", 95, 100);
p.Save();
var q = new Progress(file);
Ok("progress keeps what it doesn't know", File.ReadAllText(file).Contains("bookmarks"));
Ok("done stays done, and near the end counts as done", q.Done("a/b") && q.Done("a/c") && q.Position("a/b") == 40);

var lesson = new Lesson("9.99/intro", "Intro: one", "A Person", "", null, [], null);
var course = new Course("9.99", "A \"Course\"", "", "", "", null, null, [], [new Section("S", [lesson], null)]);
var vault = Path.Combine(temp, "vault");
var note = Note.Open(vault, course, lesson);
note.Save("Hello");
var again = Note.Open(vault, course, lesson);
Ok("a note is found again by its lesson", again.Body == "Hello" && again.Path == note.Path && File.ReadAllText(note.Path).StartsWith("---\nlesson: \"9.99/intro\""));
File.WriteAllText(note.Path, File.ReadAllText(note.Path).Replace("Hello", "Changed elsewhere"));
again.Save("Typed here");
Ok("a clash keeps both", again.Path != note.Path && File.ReadAllText(note.Path).EndsWith("Changed elsewhere") && File.ReadAllText(again.Path).EndsWith("Typed here"));

if (args.Length > 0)
{
    var root = args[0];
    var courses = Json.List<Course>(Path.Combine(root, "catalog.json"));
    var passages = Json.List<Passage>(Path.Combine(root, "search.json"));
    Ok("real courses load", courses.Count > 0 && passages.Count > 100, $"{courses.Count} courses, {passages.Count} passages");
    var docs = courses.SelectMany(c => c.Lessons).SelectMany(l => l.Docs).ToList();
    var missing = docs.Where(d => d.File.Contains('\\') || !File.Exists(Path.Combine(root, "library", d.File))).ToList();
    Ok("every document is where the catalog says, with / between folders", docs.Count > 0 && missing.Count == 0, $"{missing.Count} of {docs.Count}: {missing.FirstOrDefault()?.File}");
    var captioned = courses.SelectMany(c => c.Lessons).Where(l => l.Video?.Captions is not null).ToList();
    var silent = captioned.Count(l => Text.Captions(File.ReadAllText(Path.Combine(root, "library", l.Video!.Captions!)), l.Video.Start, l.Video.End).Count == 0);
    Ok("captions read", captioned.Count > 0 && silent == 0, $"{silent} of {captioned.Count} empty");
    Ok("search finds things", Search.Find(passages, "present value").Count > 0);
    var pdfText = passages.Where(x => x.D is not null).Select(x => x.X.Length).Sum();
    Ok("text was read out of the PDFs", pdfText > 20000, $"{pdfText} characters");
}

Console.WriteLine(failed == 0 ? "checks: no problems" : $"checks: {failed} PROBLEMS");
return failed == 0 ? 0 : 1;
