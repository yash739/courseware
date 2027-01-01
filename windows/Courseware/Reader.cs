using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Courseware.App;

/// Turning pages into text: pen writing, photos, scans and PDFs become Markdown or LaTeX on this PC, with their pictures, by
/// tools\handwriting\transcribe.py. One note at a time while the rest wait their turn, and it carries on whatever page you're on.
/// Everything here is called on the window's own thread.
public static class Reader
{
    /// What is going on now. `Rel` is the note being read, or empty while setting up.
    public sealed record Job(string Rel, string Title, string Status, double? Progress);

    public const string NeedsSetup = "Reading pages needs a one-time download first.";

    private static string Tools => System.IO.Path.Combine(Places.Root, "tools", "handwriting");
    private static string Python => System.IO.Path.Combine(Tools, "env", "Scripts", "python.exe");

    /// Whether the reader and its models are all here. setup.ps1 writes `ready` last of all.
    public static bool Ready =>
        File.Exists(System.IO.Path.Combine(Tools, "ready")) && File.Exists(Python)
        && File.Exists(System.IO.Path.Combine(Tools, "models", "GLM-OCR", "model.safetensors"))
        && File.Exists(System.IO.Path.Combine(Tools, "models", "PP-DocLayoutV3", "model.safetensors"));

    public static Job? Current { get; private set; }
    public static string? Problem { get; private set; }
    /// What the last reading of a note had to say about it.
    public static readonly Dictionary<string, string> Remarks = [];
    /// The job, its progress or the problem changed.
    public static event Action? Changed;
    /// A note has new text.
    public static event Action<string>? Done;

    // Vault is null for the setup
    private sealed record Wanted(Vault? Vault, Settings? Settings, string Rel, string? Course, bool Written, bool? Latex);
    private static readonly List<Wanted> waiting = [];
    private static Process? running;
    private static TaskCompletionSource? over;
    private static bool pumping, stopped;

    static Reader() => AppDomain.CurrentDomain.ProcessExit += (_, _) => Kill();

    /// Being read, or waiting to be.
    public static bool Busy(string rel) => Current?.Rel == rel || waiting.Any(w => w.Rel == rel);

    /// Reads a note from its pages: the pad's ink, or the photos, scan or PDF. `latex` null goes by the reading settings.
    public static void Read(Vault vault, Settings settings, VaultNote n, bool? latex)
    {
        if (Busy(n.Rel)) return;
        if (!Ready && Current is not { Rel.Length: 0 })
        {
            Problem = NeedsSetup;
            Tell();
            return;
        }
        Problem = null;
        Remarks.Remove(n.Rel);
        waiting.Add(new(vault, settings, n.Rel, n.Course, n.Written, latex));
        Pump();
        Tell();
    }

    /// The one-time download of the reader and its models. The person has already agreed to it.
    public static void SetUp()
    {
        if (Current is { Rel.Length: 0 } || waiting.Any(w => w.Vault is null)) return;
        Problem = null;
        waiting.Insert(0, new(null, null, "", null, false, null));
        Pump();
        Tell();
    }

    public static void Dismiss()
    {
        Problem = null;
        Tell();
    }

    /// Stops what's running, or only if it's for this note, and waits until the program has let go of the files.
    public static async Task Stop(string? rel = null)
    {
        if (rel is not null) waiting.RemoveAll(w => w.Rel == rel);
        if (Current is not { } job || (rel is not null && job.Rel != rel))
        {
            Tell();
            return;
        }
        stopped = true;
        Kill();
        if (over is { } o) await Task.WhenAny(o.Task, Task.Delay(15_000));
    }

    /// For quitting, and before a locked space is sealed: nothing more is started, and what's running is stopped.
    public static Task Shut()
    {
        waiting.Clear();
        return Stop();
    }

    private static void Kill()
    {
        try { running?.Kill(true); }
        catch (Exception e) { Places.Log("Stopping the reader: " + e.Message); }
    }

    private static void Tell() => Changed?.Invoke();

    private static async void Pump()
    {
        if (pumping) return;
        pumping = true;
        while (waiting.Count > 0)
        {
            var next = waiting[0];
            waiting.RemoveAt(0);
            stopped = false;
            var mine = over = new TaskCompletionSource();
            var made = false;
            try
            {
                if (next.Vault is null) await Install();
                else if (Ready) made = await Transcribe(next, next.Vault, next.Settings!);
                else Problem ??= NeedsSetup;   // the setup it was waiting for didn't finish
            }
            catch (Exception e)
            {
                Places.Log("Reading pages: " + e);
                if (!stopped) Problem = (next.Vault is null ? "Setting up didn't work. " : "The pages couldn't be read. ") + e.Message;
            }
            Current = null;
            mine.TrySetResult();
            try
            {
                Tell();
                if (made) Done?.Invoke(next.Rel);
            }
            catch (Exception e) { Places.Log("After reading pages: " + e); }
        }
        pumping = false;
    }

    /// Runs a program, passing on each line it prints as a kind and the rest. Gives its exit code and the end of its error side.
    private static async Task<(int Code, string Errors)> Run(ProcessStartInfo start, Action<string, string> say)
    {
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.RedirectStandardOutput = true;
        start.RedirectStandardError = true;
        start.StandardOutputEncoding = Encoding.UTF8;
        start.StandardErrorEncoding = Encoding.UTF8;
        start.Environment["PYTHONUTF8"] = "1";
        start.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
        using var p = Process.Start(start)!;
        running = p;
        try
        {
            var errors = p.StandardError.ReadToEndAsync();
            while (await p.StandardOutput.ReadLineAsync() is { } line)
            {
                var space = line.IndexOf(' ');
                say(space < 0 ? line : line[..space], space < 0 ? "" : line[(space + 1)..]);
            }
            await p.WaitForExitAsync();
            var said = (await errors).Trim();
            return (p.ExitCode, said.Length > 2000 ? said[^2000..] : said);
        }
        finally { running = null; }
    }

    private static void Step(string kind, string rest)
    {
        if (Current is not { } job) return;
        if (kind == "status") Current = job with { Status = rest };
        else if (kind == "progress" && double.TryParse(rest, NumberStyles.Float, CultureInfo.InvariantCulture, out var p)) Current = job with { Progress = p };
        else return;
        Tell();
    }

    private static async Task Install()
    {
        Current = new("", "Setting up", "Starting", null);
        Tell();
        var shell = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe");
        var start = new ProcessStartInfo(shell);
        foreach (var a in new[] { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File",
                     System.IO.Path.Combine(Places.App, "tools", "handwriting", "setup.ps1"), "-Root", Places.Root, "-Yes" })
            start.ArgumentList.Add(a);
        string? wrong = null;
        var (code, errors) = await Run(start, (kind, rest) =>
        {
            if (kind == "error") wrong = rest;
            else if (kind == "status" && Current is { } job)
            {
                Current = job with { Status = rest, Progress = null };   // each step has its own bar
                Tell();
            }
            else Step(kind, rest);
        });
        if (stopped || Ready) return;
        Places.Log($"Setting up the reader ({code}): {errors}");
        Problem = wrong ?? "The download didn't finish. Check your connection and try again.";
    }

    /// The app may have been updated since setup, so the scripts beside the models are brought up to date.
    private static void Refresh()
    {
        foreach (var name in new[] { "transcribe.py", "backend_torch.py" })
        {
            var from = System.IO.Path.Combine(Places.App, "tools", "handwriting", name);
            var to = System.IO.Path.Combine(Tools, name);
            try
            {
                if (File.Exists(from) && !string.Equals(System.IO.Path.GetFullPath(from), System.IO.Path.GetFullPath(to), StringComparison.OrdinalIgnoreCase))
                    File.Copy(from, to, true);
            }
            catch (IOException e) { Places.Log("Updating the reader: " + e.Message); }
            catch (UnauthorizedAccessException e) { Places.Log("Updating the reader: " + e.Message); }
        }
    }

    /// Reads one note and puts its new text in place. True if there is new text.
    private static async Task<bool> Transcribe(Wanted w, Vault vault, Settings settings)
    {
        var path = vault.Full(w.Rel);
        if (!File.Exists(path)) return false;
        var stem = w.Rel[..^3];
        var title = stem[(stem.LastIndexOf('/') + 1)..];
        var original = vault.Full(stem + " (original).pdf");
        var tex = vault.Full(stem + ".tex");
        var fresh = vault.Full(stem + ".md.new");
        var asTex = w.Latex ?? settings.On("readLatex", false);
        Current = new(w.Rel, title, "Opening the pages", null);
        Tell();
        Refresh();

        // the pictures of someone's handwriting stay among their own things
        var temp = System.IO.Path.Combine(Places.Data, "reading-" + Guid.NewGuid().ToString("N"));
        try
        {
            var o = new JsonObject
            {
                ["dir"] = System.IO.Path.GetDirectoryName(vault.Full(stem)), ["title"] = title, ["sub"] = w.Course ?? "",
                ["format"] = asTex ? "tex" : "md", ["pdf"] = original,
                ["figures"] = settings.On("readPictures", true), ["whole"] = settings.On("readWholePage", false),
                ["look"] = settings.On("readClean", false) ? "clean" : "asis", ["width"] = settings.Number("readWidth", 0.8),
            };
            if (w.Written)
            {
                var pages = await Pictures(InkDoc.Pad(vault.Full(stem + ".ink")).Pages, temp);
                if (pages.Count == 0)
                {
                    Problem = "There's no pen writing on these pages to read.";
                    return false;
                }
                var list = new JsonArray();
                foreach (var p in pages) list.Add((JsonNode?)JsonValue.Create(p));
                o["pages"] = list;
            }
            else if (!File.Exists(original))
            {
                Problem = "The original pages are missing.";
                return false;
            }
            if (stopped) return false;

            File.Delete(fresh);
            DateTime? before = File.Exists(tex) ? File.GetLastWriteTimeUtc(tex) : null;
            var start = new ProcessStartInfo(Python) { WorkingDirectory = Tools };
            foreach (var a in new[] { "-X", "utf8", System.IO.Path.Combine(Tools, "transcribe.py"), "read", o.ToJsonString() })
                start.ArgumentList.Add(a);
            string? wrong = null;
            var finished = false;
            var (code, errors) = await Run(start, (kind, rest) =>
            {
                if (kind == "error") wrong = rest;
                else if (kind == "note") Remarks[w.Rel] = Remarks.TryGetValue(w.Rel, out var had) ? had + " " + rest : rest;
                else if (kind == "done") finished = true;
                else Step(kind, rest);
            });
            if (!stopped && !finished && wrong is null)
            {
                Places.Log($"The reader stopped ({code}): {errors}");
                wrong = "The pages couldn't be read." + (errors.Length > 0 ? " " + errors.Split('\n')[^1].Trim() : "");
            }
            if (!stopped) Problem = wrong;

            var front = Note.Split(Vault.Read(path)).Front;
            if (asTex && File.Exists(tex) && File.GetLastWriteTimeUtc(tex) != before)
                Vault.Write(path, Vault.Edit(front, new() { ["courseware"] = "paper" }) + vault.Cover(stem, true));
            else if (!asTex && File.Exists(fresh))
            {
                var body = Vault.Read(fresh);   // read first: saving the note uses the same spare name
                Vault.Write(path, Vault.Edit(front, new() { ["courseware"] = null }) + body);
                foreach (var end in new[] { ".tex", ".pdf" }) File.Delete(vault.Full(stem + end));
            }
            else return false;
            settings.Set("noteView", "Original");
            return true;
        }
        finally
        {
            try
            {
                File.Delete(fresh);
                if (Directory.Exists(temp)) Directory.Delete(temp, true);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    // MARK: pen writing as pictures

    /// The pen writing on each page as a picture, black on white, cut to where the writing is. Highlighting is left out.
    private static async Task<List<string>> Pictures(List<List<InkStroke>> pages, string folder)
    {
        const double k = 2.8;
        var made = new List<string>();
        Directory.CreateDirectory(folder);
        for (var i = 0; i < pages.Count; i++)
        {
            var pen = pages[i].Where(s => !s.Marker && !s.Empty).ToList();
            if (pen.Count == 0) continue;
            var top = Math.Max(0, pen.Min(s => s.Box.T) - 30);
            var width = (int)(InkDoc.Width * k);
            var height = (int)((Math.Min(InkDoc.Height, pen.Max(s => s.Box.B) + 30) - top) * k);
            if (height < 1) continue;
            var pixels = await Task.Run(() => Drawing(pen, top, k, width, height));

            using var to = new InMemoryRandomAccessStream();
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, to);
            encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)width, (uint)height, 96, 96, pixels);
            await encoder.FlushAsync();
            var size = (uint)to.Size;
            var bytes = new byte[size];
            using var reader = new DataReader(to.GetInputStreamAt(0));
            await reader.LoadAsync(size);
            reader.ReadBytes(bytes);
            var file = System.IO.Path.Combine(folder, i.ToString("0000", CultureInfo.InvariantCulture) + ".png");
            await File.WriteAllBytesAsync(file, bytes);
            made.Add(file);
        }
        return made;
    }

    /// Strokes drawn as round-ended lines with soft edges, in BGRA.
    private static byte[] Drawing(List<InkStroke> pen, double top, double k, int width, int height)
    {
        var pixels = new byte[width * height * 4];
        Array.Fill(pixels, (byte)255);
        foreach (var stroke in pen)
        {
            var line = InkStroke.Curve(stroke.Points);
            for (var i = 0; i < Math.Max(1, line.Count - 1); i++)
            {
                var a = line[i];
                var b = line[Math.Min(i + 1, line.Count - 1)];
                double ax = a.X * k, ay = (a.Y - top) * k, dx = b.X * k - ax, dy = (b.Y - top) * k - ay;
                double ra = a.W * k / 2, rb = b.W * k / 2, reach = Math.Max(ra, rb) + 1, length = dx * dx + dy * dy;
                var right = Math.Min(width - 1, (int)Math.Ceiling(Math.Max(ax, ax + dx) + reach));
                var bottom = Math.Min(height - 1, (int)Math.Ceiling(Math.Max(ay, ay + dy) + reach));
                for (var y = Math.Max(0, (int)(Math.Min(ay, ay + dy) - reach)); y <= bottom; y++)
                    for (var x = Math.Max(0, (int)(Math.Min(ax, ax + dx) - reach)); x <= right; x++)
                    {
                        double px = x + 0.5 - ax, py = y + 0.5 - ay;
                        var t = length > 0 ? Math.Clamp((px * dx + py * dy) / length, 0, 1) : 0;
                        double ox = px - t * dx, oy = py - t * dy;
                        var cover = Math.Clamp(ra + (rb - ra) * t - Math.Sqrt(ox * ox + oy * oy) + 0.5, 0, 1);
                        var grey = (byte)(255 * (1 - cover));
                        var at = (y * width + x) * 4;
                        if (grey < pixels[at]) pixels[at] = pixels[at + 1] = pixels[at + 2] = grey;
                    }
            }
        }
        return pixels;
    }
}
