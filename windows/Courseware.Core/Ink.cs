using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Courseware;

// Handwriting, as the Mac app's Notes/Ink.swift keeps it: the .ink file, the shape of a stroke, undo, saving,
// and PDFs with ink in them. Points are page points from the top left.

/// A point of a stroke: where, and how wide the ink is there.
public readonly record struct InkPoint(float X, float Y, float W);

/// One stroke. It never changes once made, so any thread can draw it.
public sealed class InkStroke
{
    public static readonly uint[] Inks = [0x1B1D22, 0x1F4FD1, 0xD22F2F, 0x15803D];
    public static readonly uint[] Markers = [0xFFD84A, 0x7CC4FF, 0xFF9EC0, 0x93E08A];
    public static readonly double[] Sizes = [1.1, 1.8, 3.0];
    public const double MarkerWidth = 13;

    public bool Marker { get; }
    public int Color { get; }
    public IReadOnlyList<InkPoint> Points { get; }
    /// Left, top, right, bottom of the ink; all zero for a stroke with no points.
    public (double L, double T, double R, double B) Box { get; }
    internal JsonObject? Raw { get; init; }

    public InkStroke(bool marker, int color, IReadOnlyList<InkPoint> points)
    {
        Marker = marker;
        Color = Math.Clamp(color, 0, 3);
        Points = points;
        if (points.Count == 0) return;
        double l = double.MaxValue, t = double.MaxValue, r = double.MinValue, b = double.MinValue;
        foreach (var p in points)
        {
            var h = (marker ? points[0].W : p.W) / 2.0 + 1;
            l = Math.Min(l, p.X - h); t = Math.Min(t, p.Y - h); r = Math.Max(r, p.X + h); b = Math.Max(b, p.Y + h);
        }
        Box = (l, t, r, b);
    }

    public bool Empty => Points.Count == 0;

    private static InkPoint Mid(InkPoint a, InkPoint b) => new((a.X + b.X) / 2, (a.Y + b.Y) / 2, (a.W + b.W) / 2);

    /// A smooth curve through the points.
    public static List<InkPoint> Curve(IReadOnlyList<InkPoint> p)
    {
        var s = new List<InkPoint>();
        if (p.Count == 0) return s;
        s.Add(p[0]);
        void Add(InkPoint v)
        {
            float dx = v.X - s[^1].X, dy = v.Y - s[^1].Y;
            if (dx * dx + dy * dy > 0.0025f) s.Add(v);
        }
        if (p.Count > 2)
        {
            var a = Mid(p[0], p[1]);
            Add(a);
            for (var i = 1; i < p.Count - 1; i++)
            {
                var b = Mid(p[i], p[i + 1]);
                float dx = b.X - a.X, dy = b.Y - a.Y;
                var n = Math.Max(1, Math.Min(10, (int)(MathF.Sqrt(dx * dx + dy * dy) / 1.1f) + 1));
                for (var k = 1; k <= n; k++)
                {
                    float t = (float)k / n, u = 1 - t, x = u * u, y = 2 * u * t, z = t * t;
                    Add(new InkPoint(a.X * x + p[i].X * y + b.X * z, a.Y * x + p[i].Y * y + b.Y * z, a.W * x + p[i].W * y + b.W * z));
                }
                a = b;
            }
        }
        Add(p[^1]);
        return s;
    }

    /// The shape of pen ink: four-cornered pieces and round dots, all going round the same way, so that where they overlap
    /// the ink stays solid. A highlighter is a line of one width instead: draw `Curve` with that width.
    public (List<(double X, double Y)[]> Pieces, List<(double X, double Y, double R)> Dots) Outline()
    {
        var pieces = new List<(double X, double Y)[]>();
        var dots = new List<(double X, double Y, double R)>();
        if (Points.Count == 0) return (pieces, dots);
        var s = Curve(Points);
        void Dot(InkPoint v) => dots.Add((v.X, v.Y, v.W / 2.0));
        Dot(Points[0]);
        if (s.Count < 2) return (pieces, dots);
        Dot(Points[^1]);
        (float X, float Y) Way(int i)
        {
            float dx = s[i + 1].X - s[i].X, dy = s[i + 1].Y - s[i].Y, l = MathF.Sqrt(dx * dx + dy * dy);
            return (dx / l, dy / l);
        }
        ((double X, double Y) Left, (double X, double Y) Right) Side(int i)
        {
            var a = Way(Math.Max(0, i - 1));
            var b = Way(Math.Min(s.Count - 2, i));
            float tx = a.X + b.X, ty = a.Y + b.Y, l = MathF.Sqrt(tx * tx + ty * ty);
            (tx, ty) = l < 0.2f ? b : (tx / l, ty / l);
            var r = s[i].W / 2;
            return ((s[i].X - ty * r, s[i].Y + tx * r), (s[i].X + ty * r, s[i].Y - tx * r));
        }
        var q = Side(0);
        for (var i = 1; i < s.Count; i++)
        {
            var n = Side(i);
            var c = new[] { q.Left, q.Right, n.Right, n.Left };
            double area = 0;
            for (var k = 0; k < 4; k++) area += c[k].X * c[(k + 1) % 4].Y - c[(k + 1) % 4].X * c[k].Y;
            if (area < 0) Array.Reverse(c);
            pieces.Add(c);
            if (i < s.Count - 1)
            {
                var a = Way(i - 1);
                var b = Way(i);
                if (a.X * b.X + a.Y * b.Y < 0.75f) Dot(s[i]);
            }
            q = n;
        }
        return (pieces, dots);
    }

    private static string N(double d) => Math.Round(d, 2).ToString(CultureInfo.InvariantCulture);

    /// The stroke in XAML's path language: filled shapes for a pen, or the line to stroke for a highlighter.
    public string PathData()
    {
        var o = new StringBuilder("F1 ");
        if (Points.Count == 0) return "";
        if (Marker)
        {
            var s = Curve(Points);
            o.Append("M ").Append(N(s[0].X)).Append(',').Append(N(s[0].Y));
            if (s.Count == 1) o.Append(" L ").Append(N(s[0].X + 0.1)).Append(',').Append(N(s[0].Y));
            foreach (var p in s.Skip(1)) o.Append(" L ").Append(N(p.X)).Append(',').Append(N(p.Y));
            return o.ToString();
        }
        var (pieces, dots) = Outline();
        foreach (var c in pieces)
        {
            o.Append("M ").Append(N(c[0].X)).Append(',').Append(N(c[0].Y)).Append(" L");
            for (var k = 1; k < 4; k++) o.Append(' ').Append(N(c[k].X)).Append(',').Append(N(c[k].Y));
            o.Append(" Z ");
        }
        foreach (var (x, y, r) in dots)
            o.Append($"M {N(x + r)},{N(y)} A {N(r)},{N(r)} 0 0 1 {N(x - r)},{N(y)} A {N(r)},{N(r)} 0 0 1 {N(x + r)},{N(y)} Z ");
        return o.ToString();
    }

    /// Whether the eraser, of radius r at (x, y), touches this stroke.
    public bool Touches(double x, double y, double r)
    {
        if (Points.Count == 0 || x < Box.L - r || x > Box.R + r || y < Box.T - r || y > Box.B + r) return false;
        var a = Points[0];
        foreach (var b in Points)
        {
            double dx = b.X - a.X, dy = b.Y - a.Y, l = dx * dx + dy * dy,
                t = l > 0 ? Math.Min(1, Math.Max(0, ((x - a.X) * dx + (y - a.Y) * dy) / l)) : 0,
                u = a.X + dx * t - x, v = a.Y + dy * t - y, k = r + b.W / 2.0;
            if (u * u + v * v < k * k) return true;
            a = b;
        }
        return false;
    }
}

/// A .ink file. Keys it doesn't know are kept.
public sealed class InkFile
{
    public string Paper { get; set; } = "Ruled";
    public List<List<InkStroke>> Pages { get; set; } = [];
    public Dictionary<string, string> Under { get; set; } = [];
    private JsonObject root = [];

    /// Throws InvalidDataException if the file isn't ink.
    public static InkFile Parse(string json)
    {
        static InvalidDataException Bad() => new("This isn't a handwriting file.");
        static int Whole(JsonNode? n) => n is JsonValue v && v.TryGetValue(out int i) ? i : throw Bad();
        try
        {
            var root = JsonNode.Parse(json) as JsonObject ?? throw Bad();
            var f = new InkFile { root = root };
            Whole(root["version"]);
            f.Paper = root["paper"] is JsonValue p && p.TryGetValue(out string? paper) && paper is not null ? paper : throw Bad();
            foreach (var page in root["pages"] as JsonArray ?? throw Bad())
            {
                var strokes = new List<InkStroke>();
                foreach (var node in page as JsonArray ?? throw Bad())
                {
                    var s = node as JsonObject ?? throw Bad();
                    var flat = s["p"] as JsonArray ?? throw Bad();
                    var points = new List<InkPoint>(flat.Count / 3);
                    for (var i = 0; i + 2 < flat.Count; i += 3)
                        points.Add(new InkPoint(Whole(flat[i]) / 20f, Whole(flat[i + 1]) / 20f, Whole(flat[i + 2]) / 20f));
                    var marker = false;
                    if (s["m"] is { } m) marker = m is JsonValue mv && mv.TryGetValue(out bool b) ? b : throw Bad();
                    strokes.Add(new InkStroke(marker, Whole(s["c"]), points) { Raw = s });
                }
                f.Pages.Add(strokes);
            }
            if (root["under"] is JsonObject under)
                foreach (var (k, v) in under)
                    if (v is JsonValue u && u.TryGetValue(out string? words) && words is not null) f.Under[k] = words;
            return f;
        }
        catch (JsonException) { throw Bad(); }
        catch (ArgumentException) { throw Bad(); }   // a key written twice
    }

    private static JsonNode Stroke(InkStroke s)
    {
        if (s.Raw is not null) return s.Raw.DeepClone();
        var p = new JsonArray();
        foreach (var q in s.Points)
        {
            p.Add((int)Math.Round(q.X * 20.0, MidpointRounding.AwayFromZero));
            p.Add((int)Math.Round(q.Y * 20.0, MidpointRounding.AwayFromZero));
            p.Add((int)Math.Round(q.W * 20.0, MidpointRounding.AwayFromZero));
        }
        var o = new JsonObject();
        if (s.Marker) o["m"] = true;
        o["c"] = s.Color;
        o["p"] = p;
        return o;
    }

    public string Write()
    {
        var o = (JsonObject)root.DeepClone();
        o["version"] = 1;
        o["paper"] = Paper;
        o["pages"] = new JsonArray([.. Pages.Select(page => (JsonNode)new JsonArray([.. page.Select(Stroke)]))]);
        if (Under.Count > 0) o["under"] = new JsonObject(Under.Select(u => new KeyValuePair<string, JsonNode?>(u.Key, JsonValue.Create(u.Value))));
        else o.Remove("under");
        return o.ToJsonString();
    }
}

/// The pages of one handwritten note, or the marks on one PDF, with undo and saving.
public sealed class InkDoc
{
    public const double Width = 595, Height = 842;
    public string Path { get; }
    public bool IsPad { get; }
    public string? Problem { get; private set; }
    public bool Dirty { get; private set; }
    private readonly InkFile file = new();
    private readonly Stack<(int Page, List<InkStroke> Old, List<InkStroke> New)> undone = new(), redone = new();
    private readonly object disk = new();
    private int asked, written;

    public List<List<InkStroke>> Pages => file.Pages;
    public Dictionary<string, string> Under => file.Under;
    public string Paper
    {
        get => file.Paper;
        set { if (value != file.Paper && Problem is null) { file.Paper = value; Dirty = true; } }
    }
    public bool Empty => Pages.All(p => p.Count == 0);
    public bool CanUndo => undone.Count > 0;
    public bool CanRedo => redone.Count > 0;
    /// A page's strokes changed, by writing, rubbing out, undo or redo.
    public event Action<int>? Changed;

    private InkDoc(string path, bool pad)
    {
        Path = path;
        IsPad = pad;
    }

    private InkFile? Load(string unreadable)
    {
        if (!File.Exists(Path)) return null;
        try { return InkFile.Parse(File.ReadAllText(Path)); }
        catch (InvalidDataException) { Problem = unreadable; }
        catch (IOException) { Problem = unreadable; }
        return null;
    }

    /// A writing pad kept in an .ink file.
    public static InkDoc Pad(string path, string paper = "Ruled")
    {
        var d = new InkDoc(path, true);
        d.file.Paper = paper;
        if (d.Load("This handwriting couldn't be opened, so the pad is read-only.") is { } f)
        {
            d.file.Paper = f.Paper;
            d.Adopt(f);
        }
        if (d.Pages.Count == 0 || d.Pages[^1].Count > 0) d.Pages.Add([]);
        return d;
    }

    /// Marks on a PDF with this many pages. The PDF itself is never changed.
    public static InkDoc Marks(string path, int pages)
    {
        var d = new InkDoc(path, false);
        if (d.Load("The marks on this PDF couldn't be opened, so you can't add more.") is { } f) d.Adopt(f);
        while (d.Pages.Count < pages) d.Pages.Add([]);   // ink on pages the PDF no longer has is kept, out of sight
        return d;
    }

    private void Adopt(InkFile f)
    {
        file.Pages = f.Pages;
        file.Under = f.Under;
        origin = f;
    }
    private InkFile? origin;

    private void Set(int i, List<InkStroke> strokes)
    {
        Pages[i] = strokes;
        if (IsPad && i == Pages.Count - 1 && strokes.Count > 0) Pages.Add([]);   // a fresh page waits below
        Dirty = true;
        Changed?.Invoke(i);
    }

    /// Replaces a page's strokes; undoing puts the old ones back.
    public void Change(int page, List<InkStroke> old, List<InkStroke> next)
    {
        if (Problem is not null || page < 0 || page >= Pages.Count) return;
        undone.Push((page, old, next));
        redone.Clear();
        Set(page, next);
    }
    public void Add(int page, InkStroke s)
    {
        if (page >= 0 && page < Pages.Count) Change(page, [.. Pages[page]], [.. Pages[page], s]);
    }
    public void Undo()
    {
        if (!undone.TryPop(out var c)) return;
        redone.Push(c);
        Set(c.Page, c.Old);
    }
    public void Redo()
    {
        if (!redone.TryPop(out var c)) return;
        undone.Push(c);
        Set(c.Page, c.New);
    }
    /// The words beneath the ink, or how the file looks, changed without any stroke changing.
    public void Touch() => Dirty = Problem is null;
    /// Puts an empty pad on disk straight away, for a note made on purpose.
    public void Start()
    {
        Dirty = Problem is null;
        Save();
    }
    /// The note was thrown away: don't bring it back.
    public void Drop()
    {
        lock (disk) written = int.MaxValue;
        Dirty = false;
    }

    /// The writing that's waiting to be done, to run on any thread; null if there's none. It returns whether it worked.
    public Func<bool>? Pending()
    {
        if (!Dirty || Problem is not null) return null;
        Dirty = false;
        var pages = Pages.ToList();
        while (pages.Count > 1 && pages[^1].Count == 0) pages.RemoveAt(pages.Count - 1);
        var now = origin ?? new InkFile();
        now.Paper = Paper;
        now.Pages = pages;
        now.Under = new Dictionary<string, string>(Under);
        var json = now.Write();
        var paper = Paper;
        var ticket = ++asked;
        var pdf = IsPad && Path.EndsWith(".ink", StringComparison.OrdinalIgnoreCase) ? Path[..^4] + " (original).pdf" : null;
        return () =>
        {
            lock (disk)
            {
                if (ticket <= written) return true;
                try
                {
                    Vault.Write(Path, json);
                    written = ticket;
                }
                catch (IOException) { Dirty = true; return false; }
                catch (UnauthorizedAccessException) { Dirty = true; return false; }
                if (pdf is null) return true;
                // For Obsidian. If something has it open, the next save writes it.
                try
                {
                    File.WriteAllBytes(pdf + ".new", PdfOut.Pad(pages, paper));
                    File.Move(pdf + ".new", pdf, true);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                return true;
            }
        };
    }

    public bool Save() => Pending()?.Invoke() ?? true;
}

/// Marks on PDFs that aren't notes, kept in the vault's `Marked PDFs` folder.
public static class Marked
{
    public const string Folder = "Marked PDFs";

    /// The same name in two courses is kept apart by a short code made from the file's place, exactly as on the Mac.
    public static string Place(string vault, string file, string name)
    {
        var h = 5381UL;
        foreach (var b in Encoding.UTF8.GetBytes(file)) h = unchecked(h * 33 + b);
        var n = h % 46_656;
        var code = "";
        do { code = "0123456789abcdefghijklmnopqrstuvwxyz"[(int)(n % 36)] + code; n /= 36; } while (n > 0);
        return System.IO.Path.Combine(vault, Folder, $"{Courseware.Vault.Safe(name)} {code}.ink");
    }

    /// Whether most of the words beneath some ink are different now.
    public static bool Differ(string a, string b)
    {
        static Dictionary<string, int> Words(string s) =>
            new string(s.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray())
                .Split(' ', StringSplitOptions.RemoveEmptyEntries).GroupBy(w => w).ToDictionary(g => g.Key, g => g.Count());
        var x = Words(a);
        var y = Words(b);
        var all = Math.Max(x.Values.Sum(), y.Values.Sum());
        return all > 0 && (double)x.Sum(p => Math.Min(p.Value, y.GetValueOrDefault(p.Key))) / all < 0.7;
    }
}

/// Writes PDFs with ink in them: the pad's pages, and pictures as pages.
public static class PdfOut
{
    private static string N(double d) => Math.Round(d, 3).ToString("0.###", CultureInfo.InvariantCulture);
    private static string Rgb(uint c) => $"{N((c >> 16 & 255) / 255.0)} {N((c >> 8 & 255) / 255.0)} {N((c & 255) / 255.0)}";

    private static void Circle(StringBuilder o, double x, double y, double r)
    {
        var k = r * 0.5523;
        o.Append($"{N(x + r)} {N(y)} m {N(x + r)} {N(y + k)} {N(x + k)} {N(y + r)} {N(x)} {N(y + r)} c ")
         .Append($"{N(x - k)} {N(y + r)} {N(x - r)} {N(y + k)} {N(x - r)} {N(y)} c ")
         .Append($"{N(x - r)} {N(y - k)} {N(x - k)} {N(y - r)} {N(x)} {N(y - r)} c ")
         .Append($"{N(x + k)} {N(y - r)} {N(x + r)} {N(y - k)} {N(x + r)} {N(y)} c h\n");
    }

    /// Strokes as PDF drawing, in a space whose y runs down. The highlighter uses the graphics state /CwM.
    public static string Ink(IEnumerable<InkStroke> strokes)
    {
        var all = strokes.Where(s => !s.Empty).ToList();
        var o = new StringBuilder();
        foreach (var s in all.Where(s => s.Marker))
        {
            var c = InkStroke.Curve(s.Points);
            o.Append($"q /CwM gs {Rgb(InkStroke.Markers[s.Color])} RG {N(s.Points[0].W)} w 1 J 1 j {N(c[0].X)} {N(c[0].Y)} m ");
            if (c.Count == 1) o.Append($"{N(c[0].X + 0.1)} {N(c[0].Y)} l ");
            foreach (var p in c.Skip(1)) o.Append($"{N(p.X)} {N(p.Y)} l ");
            o.Append("S Q\n");
        }
        foreach (var s in all.Where(s => !s.Marker))
        {
            var (pieces, dots) = s.Outline();
            o.Append($"{Rgb(InkStroke.Inks[s.Color])} rg\n");
            foreach (var c in pieces) o.Append($"{N(c[0].X)} {N(c[0].Y)} m {N(c[1].X)} {N(c[1].Y)} l {N(c[2].X)} {N(c[2].Y)} l {N(c[3].X)} {N(c[3].Y)} l h\n");
            foreach (var (x, y, r) in dots) Circle(o, x, y, r);
            o.Append("f\n");
        }
        return o.ToString();
    }

    private static string Lines(string paper)
    {
        var o = new StringBuilder();
        if (paper == "Blank") return "";
        var dots = paper == "Dots";
        o.Append($"q /{(dots ? "CwD" : "CwL")} gs 0.45 0.58 0.8 rg\n");
        double gap = paper == "Ruled" ? 26 : 17, top = paper == "Ruled" ? 64 : gap;
        for (var y = top; y < InkDoc.Height - 8; y += gap)
        {
            if (dots)
            {
                for (var x = gap; x < InkDoc.Width - 4; x += gap) Circle(o, x, y, 0.7);
                o.Append("f\n");
            }
            else o.Append($"0 {N(y)} {N(InkDoc.Width)} 0.6 re f\n");
        }
        if (paper == "Grid")
            for (var x = gap; x < InkDoc.Width - 4; x += gap) o.Append($"{N(x)} 0 0.6 {N(InkDoc.Height)} re f\n");
        o.Append("Q\n");
        return o.ToString();
    }

    private const string States = "/ExtGState << /CwM << /ca 0.55 /CA 0.55 /BM /Multiply >> /CwL << /ca 0.3 >> /CwD << /ca 0.55 >> >>";

    public static byte[] Pad(IReadOnlyList<List<InkStroke>> pages, string paper)
    {
        IReadOnlyList<List<InkStroke>> list = pages.Count == 0 ? [[]] : pages;
        return Build([.. list.Select(p => (InkDoc.Width, InkDoc.Height,
            $"1 1 1 rg 0 0 {N(InkDoc.Width)} {N(InkDoc.Height)} re f\n1 0 0 -1 0 {N(InkDoc.Height)} cm\n" + Lines(paper) + Ink(p), (byte[]?)null, 0, 0, 3))]);
    }

    /// One page for each JPEG picture, as wide as a sheet of paper.
    public static byte[] Pictures(IReadOnlyList<(byte[] Jpeg, int Width, int Height, bool Grey)> pictures) =>
        Build([.. pictures.Select(p =>
        {
            var h = InkDoc.Width * p.Height / Math.Max(p.Width, 1);
            return (InkDoc.Width, h, $"q {N(InkDoc.Width)} 0 0 {N(h)} 0 0 cm /Im Do Q\n", (byte[]?)p.Jpeg, p.Width, p.Height, p.Grey ? 1 : 3);
        })]);

    private static byte[] Build(List<(double W, double H, string Content, byte[]? Jpeg, int PxW, int PxH, int Parts)> pages)
    {
        var o = new MemoryStream();
        var offsets = new List<long>();
        void Text(string s) => o.Write(Encoding.Latin1.GetBytes(s));
        void Object(string body)
        {
            offsets.Add(o.Position);
            Text($"{offsets.Count} 0 obj\n{body}\nendobj\n");
        }
        void Stream(string dict, byte[] data)
        {
            offsets.Add(o.Position);
            Text($"{offsets.Count} 0 obj\n<< {dict} /Length {data.Length} >>\nstream\n");
            o.Write(data);
            Text("\nendstream\nendobj\n");
        }
        Text("%PDF-1.6\n%\u00e2\u00e3\u00cf\u00d3\n");
        // 1 catalog, 2 page tree, then three objects a page: the page, its drawing, and its picture (or nothing)
        Object("<< /Type /Catalog /Pages 2 0 R >>");
        Object($"<< /Type /Pages /Count {pages.Count} /Kids [{string.Join(" ", Enumerable.Range(0, pages.Count).Select(i => $"{3 + i * 3} 0 R"))}] >>");
        for (var i = 0; i < pages.Count; i++)
        {
            var p = pages[i];
            var x = p.Jpeg is null ? "" : $" /XObject << /Im {5 + i * 3} 0 R >>";
            Object($"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {N(p.W)} {N(p.H)}] /Resources << {States}{x} >> /Contents {4 + i * 3} 0 R >>");
            Stream("", Encoding.Latin1.GetBytes(p.Content));
            if (p.Jpeg is null) Object("null");
            else Stream($"/Type /XObject /Subtype /Image /Width {p.PxW} /Height {p.PxH} /ColorSpace /{(p.Parts == 1 ? "DeviceGray" : "DeviceRGB")} /BitsPerComponent 8 /Filter /DCTDecode", p.Jpeg);
        }
        var at = o.Position;
        Text($"xref\n0 {offsets.Count + 1}\n0000000000 65535 f \n");
        foreach (var f in offsets) Text($"{f:D10} 00000 n \n");
        Text($"trailer\n<< /Size {offsets.Count + 1} /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n");
        return o.ToArray();
    }
}

/// Enough of a PDF reader to count its pages and to add ink to them without disturbing what's there: the ink goes
/// into new objects appended to the file, so text stays text.
public sealed class PdfStamp
{
    private sealed record Name(string Raw);
    private sealed record Ref(int Number, int Generation);
    private sealed record Raw(string Text);   // a number, string or word, written back exactly
    private sealed record Flow(Dictionary<string, object> Dict, int Start);
    public sealed record PageBox(double Left, double Bottom, double Right, double Top, int Rotation)
    {
        public double Width => Right - Left;
        public double Height => Top - Bottom;
    }

    private readonly string s;
    private readonly Dictionary<int, (int Kind, long At, int Index)> table = [];
    private readonly Dictionary<int, (string Text, Dictionary<int, int> Where)> packs = [];
    private readonly Dictionary<string, object> trailer = [];
    private readonly List<(Ref Self, Dictionary<string, object> Dict, object? Resources, PageBox Box)> pages = [];
    private readonly long lastTable;
    private readonly bool streamed;
    private int depth;

    public bool Encrypted => trailer.ContainsKey("/Encrypt");
    public int Count => pages.Count;
    public PageBox Box(int page) => pages[page].Box;

    private static InvalidDataException Bad(string why = "This PDF couldn't be read.") => new(why);

    public PdfStamp(byte[] data)
    {
        s = Encoding.Latin1.GetString(data);
        try
        {
            if (!s.AsSpan(0, Math.Min(s.Length, 1024)).Contains("%PDF-", StringComparison.Ordinal)) throw Bad();
            var from = s.LastIndexOf("startxref", StringComparison.Ordinal);
            if (from < 0) throw Bad();
            var at = from + 9;
            lastTable = long.Parse(Token(ref at), CultureInfo.InvariantCulture);
            var next = (long?)lastTable;
            var seen = new HashSet<long>();
            var first = true;
            while (next is { } offset && seen.Add(offset))
            {
                var (dict, isStream) = ReadTable((int)offset);
                if (first) streamed = isStream;
                first = false;
                foreach (var (k, v) in dict) trailer.TryAdd(k, v);
                if (dict.TryGetValue("/XRefStm", out var x)) ReadTable((int)Number(x));
                next = dict.TryGetValue("/Prev", out var prev) ? (long)Number(prev) : null;
            }
            var root = Dict(trailer.GetValueOrDefault("/Root"));
            Walk(root.GetValueOrDefault("/Pages"), null, null, null, 0, []);
        }
        catch (InvalidDataException) { throw; }
        catch (Exception e) when (e is FormatException or OverflowException or ArgumentException or IndexOutOfRangeException or KeyNotFoundException or InvalidCastException or NotSupportedException) { throw Bad(); }
    }

    private static bool Space(char c) => c is ' ' or '\t' or '\n' or '\r' or '\f' or '\0';
    private static bool Edge(char c) => Space(c) || c is '(' or ')' or '<' or '>' or '[' or ']' or '{' or '}' or '/' or '%';

    private void Skip(string t, ref int at)
    {
        while (at < t.Length)
        {
            if (Space(t[at])) at++;
            else if (t[at] == '%') while (at < t.Length && t[at] is not ('\n' or '\r')) at++;
            else break;
        }
    }
    private string Token(ref int at) => Token(s, ref at);
    private string Token(string t, ref int at)
    {
        Skip(t, ref at);
        var start = at;
        while (at < t.Length && !Edge(t[at])) at++;
        return t[start..at];
    }

    private object Value(string t, ref int at)
    {
        Skip(t, ref at);
        if (at >= t.Length || ++depth > 100) throw Bad();
        try
        {
            var c = t[at];
            if (c == '<' && at + 1 < t.Length && t[at + 1] == '<')
            {
                at += 2;
                var d = new Dictionary<string, object>();
                while (true)
                {
                    Skip(t, ref at);
                    if (at + 1 < t.Length && t[at] == '>' && t[at + 1] == '>') { at += 2; return d; }
                    var key = Value(t, ref at) as Name ?? throw Bad();
                    d[key.Raw] = Value(t, ref at);
                }
            }
            var start = at;
            if (c == '<')
            {
                at = t.IndexOf('>', at) + 1;
                if (at <= 0) throw Bad();
                return new Raw(t[start..at]);
            }
            if (c == '(')
            {
                var open = 0;
                do
                {
                    if (t[at] == '\\') at++;
                    else if (t[at] == '(') open++;
                    else if (t[at] == ')') open--;
                    at++;
                } while (open > 0 && at < t.Length);
                return new Raw(t[start..at]);
            }
            if (c == '[')
            {
                at++;
                var list = new List<object>();
                while (true)
                {
                    Skip(t, ref at);
                    if (t[at] == ']') { at++; return list; }
                    list.Add(Value(t, ref at));
                }
            }
            if (c == '/')
            {
                at++;
                while (at < t.Length && !Edge(t[at])) at++;
                return new Name(t[start..at]);
            }
            var word = Token(t, ref at);
            if (word.Length == 0) throw Bad();
            if (int.TryParse(word, NumberStyles.None, CultureInfo.InvariantCulture, out var number))
            {
                var look = at;
                if (int.TryParse(Token(t, ref look), NumberStyles.None, CultureInfo.InvariantCulture, out var generation) && Token(t, ref look) == "R")
                {
                    at = look;
                    return new Ref(number, generation);
                }
            }
            return new Raw(word);
        }
        finally { depth--; }
    }

    private static double Number(object? o) => o is Raw r ? double.Parse(r.Text, NumberStyles.Float, CultureInfo.InvariantCulture) : throw Bad();

    /// The object with this number: a value, or a stream.
    private object Get(int number)
    {
        if (!table.TryGetValue(number, out var e) || e.Kind == 0) return new Raw("null");
        if (e.Kind == 2)
        {
            if (!packs.TryGetValue((int)e.At, out var pack))
            {
                var holder = Get((int)e.At) as Flow ?? throw Bad();
                var text = Encoding.Latin1.GetString(Decode(holder));
                var where = new Dictionary<int, int>();
                var p = 0;
                var first = (int)Number(Resolve(holder.Dict["/First"]));
                for (var i = 0; i < (int)Number(Resolve(holder.Dict["/N"])); i++)
                {
                    var n = int.Parse(Token(text, ref p), CultureInfo.InvariantCulture);
                    where[n] = first + int.Parse(Token(text, ref p), CultureInfo.InvariantCulture);
                }
                packs[(int)e.At] = pack = (text, where);
            }
            var at2 = pack.Where[number];
            return Value(pack.Text, ref at2);
        }
        var at = (int)e.At;
        Token(ref at); Token(ref at);
        if (Token(ref at) != "obj") throw Bad();
        var value = Value(s, ref at);
        if (value is not Dictionary<string, object> d) return value;
        var look = at;
        if (Token(ref look) != "stream") return d;
        if (s[look] == '\r') look++;
        if (s[look] == '\n') look++;
        return new Flow(d, look);
    }

    private object? Resolve(object? o)
    {
        for (var i = 0; i < 20 && o is Ref r; i++) o = Get(r.Number);
        return o;
    }
    private Dictionary<string, object> Dict(object? o) => Resolve(o) switch
    {
        Dictionary<string, object> d => d,
        Flow f => f.Dict,
        _ => throw Bad(),
    };

    private byte[] Decode(Flow f)
    {
        var length = (int)Number(Resolve(f.Dict["/Length"]));
        var data = Encoding.Latin1.GetBytes(s.Substring(f.Start, length));
        var filter = Resolve(f.Dict.GetValueOrDefault("/Filter"));
        if (filter is List<object> list) filter = list.Count == 1 ? Resolve(list[0]) : list.Count == 0 ? null : throw Bad();
        if (filter is null) return data;
        if (filter is not Name { Raw: "/FlateDecode" }) throw Bad();
        using var zip = new ZLibStream(new MemoryStream(data), CompressionMode.Decompress);
        var to = new MemoryStream();
        var buffer = new byte[16384];
        int read;
        while ((read = zip.Read(buffer, 0, buffer.Length)) > 0)
        {
            to.Write(buffer, 0, read);
            if (to.Length > 200_000_000) throw Bad();
        }
        data = to.ToArray();
        var parms = Resolve(f.Dict.GetValueOrDefault("/DecodeParms"));
        if (parms is List<object> many) parms = many.Count > 0 ? Resolve(many[0]) : null;
        if (parms is not Dictionary<string, object> p || !p.TryGetValue("/Predictor", out var predictor) || Number(predictor) < 10) return data;
        var columns = p.TryGetValue("/Columns", out var cols) ? (int)Number(cols) : 1;
        var colors = p.TryGetValue("/Colors", out var co) ? (int)Number(co) : 1;
        var bits = p.TryGetValue("/BitsPerComponent", out var bp) ? (int)Number(bp) : 8;
        int row = (columns * colors * bits + 7) / 8, step = Math.Max(1, colors * bits / 8);
        if (row <= 0) throw Bad();
        var rows = data.Length / (row + 1);
        var o = new byte[rows * row];
        for (var y = 0; y < rows; y++)
        {
            var kind = data[y * (row + 1)];
            for (var x = 0; x < row; x++)
            {
                int v = data[y * (row + 1) + 1 + x];
                int a = x >= step ? o[y * row + x - step] : 0;
                int b = y > 0 ? o[(y - 1) * row + x] : 0;
                int c = y > 0 && x >= step ? o[(y - 1) * row + x - step] : 0;
                v += kind switch
                {
                    1 => a,
                    2 => b,
                    3 => (a + b) / 2,
                    4 => Math.Abs(b - c) <= Math.Abs(a - c) && Math.Abs(b - c) <= Math.Abs(a + b - 2 * c) ? a : Math.Abs(a - c) <= Math.Abs(a + b - 2 * c) ? b : c,
                    _ => 0,
                };
                o[y * row + x] = (byte)v;
            }
        }
        return o;
    }

    /// One cross-reference section, as a table or a stream. Newer entries, read first, win.
    private (Dictionary<string, object> Trailer, bool Stream) ReadTable(int offset)
    {
        var at = offset;
        if (Token(ref at) == "xref")
        {
            while (true)
            {
                var word = Token(ref at);
                if (word == "trailer" || word.Length == 0) break;
                var start = int.Parse(word, CultureInfo.InvariantCulture);
                var count = int.Parse(Token(ref at), CultureInfo.InvariantCulture);
                for (var i = 0; i < count; i++)
                {
                    var where = long.Parse(Token(ref at), CultureInfo.InvariantCulture);
                    Token(ref at);
                    var used = Token(ref at) == "n";
                    table.TryAdd(start + i, (used && where > 0 ? 1 : 0, where, 0));
                }
            }
            return (Value(s, ref at) as Dictionary<string, object> ?? throw Bad(), false);
        }
        Token(ref at);
        if (Token(ref at) != "obj") throw Bad();
        var d = Value(s, ref at) as Dictionary<string, object> ?? throw Bad();
        if (Token(ref at) != "stream") throw Bad();
        if (s[at] == '\r') at++;
        if (s[at] == '\n') at++;
        var data = Decode(new Flow(d, at));
        var w = ((List<object>)d["/W"]).Select(x => (int)Number(x)).ToArray();
        List<int> index = d.TryGetValue("/Index", out var ix) ? ((List<object>)ix).Select(x => (int)Number(x)).ToList() : [0, (int)Number(d["/Size"])];
        var p = 0;
        long Field(int width, long missing)
        {
            if (width == 0) return missing;
            long v = 0;
            for (var i = 0; i < width; i++) v = v << 8 | data[p++];
            return v;
        }
        for (var k = 0; k + 1 < index.Count; k += 2)
            for (var i = 0; i < index[k + 1] && p + w.Sum() <= data.Length; i++)
            {
                var kind = (int)Field(w[0], 1);
                var a = Field(w[1], 0);
                var b = (int)Field(w[2], 0);
                table.TryAdd(index[k] + i, (kind, a, kind == 2 ? b : 0));
            }
        return (d, true);
    }

    private void Walk(object? node, object? media, object? crop, object? resources, int rotation, HashSet<int> seen)
    {
        var self = node as Ref ?? throw Bad();
        if (!seen.Add(self.Number) || pages.Count > 20000) throw Bad();
        var d = Dict(self);
        media = d.GetValueOrDefault("/MediaBox") ?? media;
        crop = d.GetValueOrDefault("/CropBox") ?? crop;
        resources = d.GetValueOrDefault("/Resources") ?? resources;
        if (d.TryGetValue("/Rotate", out var turn)) rotation = (int)Number(Resolve(turn));
        if (Resolve(d.GetValueOrDefault("/Kids")) is List<object> kids)
        {
            foreach (var k in kids) Walk(k, media, crop, resources, rotation, seen);
            return;
        }
        (double, double, double, double)? Rect(object? o)
        {
            if (Resolve(o) is not List<object> { Count: 4 } l) return null;
            var n = l.Select(x => Number(Resolve(x))).ToArray();
            return (Math.Min(n[0], n[2]), Math.Min(n[1], n[3]), Math.Max(n[0], n[2]), Math.Max(n[1], n[3]));
        }
        var (x0, y0, x1, y1) = Rect(media) ?? (0d, 0d, 612d, 792d);
        if (Rect(crop) is { } cut) (x0, y0, x1, y1) = (Math.Max(x0, cut.Item1), Math.Max(y0, cut.Item2), Math.Min(x1, cut.Item3), Math.Min(y1, cut.Item4));
        pages.Add((self, d, resources, new PageBox(x0, y0, x1, y1, ((rotation % 360) + 360) % 360)));
    }

    private static string N(double d) => d.ToString("0.####", CultureInfo.InvariantCulture);

    private static void Write(StringBuilder o, object v)
    {
        switch (v)
        {
            case Dictionary<string, object> d:
                o.Append("<<");
                foreach (var (k, x) in d) { o.Append(' ').Append(k).Append(' '); Write(o, x); }
                o.Append(" >>");
                break;
            case List<object> l:
                o.Append('[');
                foreach (var x in l) { o.Append(' '); Write(o, x); }
                o.Append(" ]");
                break;
            case Name n: o.Append(n.Raw); break;
            case Ref r: o.Append(r.Number).Append(' ').Append(r.Generation).Append(" R"); break;
            case Raw w: o.Append(w.Text); break;
        }
    }

    /// A copy of the PDF with more drawn on some pages. `ink` gives a page's drawing (as from PdfOut.Ink, y down from the
    /// top left of the page before any rotation), or nothing.
    public byte[] Add(Func<int, string?> ink)
    {
        if (Encrypted) throw Bad("This PDF is locked against changes.");
        var next = trailer.TryGetValue("/Size", out var size) ? (int)Number(size) : table.Keys.DefaultIfEmpty(0).Max() + 1;
        next = Math.Max(next, table.Keys.DefaultIfEmpty(0).Max() + 1);
        var added = new SortedDictionary<int, (int Generation, string Body)>();
        string Stream(string content) => $"<< /Length {content.Length} >>\nstream\n{content}\nendstream";
        var open = next++;
        added[open] = (0, Stream("q\n"));
        try
        {
            for (var i = 0; i < pages.Count; i++)
            {
                var drawing = ink(i);
                if (string.IsNullOrEmpty(drawing)) continue;
                var (self, dict, resources, box) = pages[i];
                var close = next++;
                added[close] = (0, Stream($"Q\nq\n1 0 0 -1 {N(box.Left)} {N(box.Top)} cm\n{drawing}Q\n"));
                var contents = new List<object> { new Ref(open, 0) };
                var old = dict.GetValueOrDefault("/Contents");
                if (Resolve(old) is List<object> several) contents.AddRange(several);
                else if (old is not null) contents.Add(old);
                contents.Add(new Ref(close, 0));
                var res = Resolve(resources) is Dictionary<string, object> r0 ? new Dictionary<string, object>(r0) : [];
                var states = Resolve(res.GetValueOrDefault("/ExtGState")) is Dictionary<string, object> g0 ? new Dictionary<string, object>(g0) : [];
                states["/CwM"] = new Dictionary<string, object> { ["/ca"] = new Raw("0.42"), ["/CA"] = new Raw("0.42"), ["/BM"] = new Name("/Multiply") };
                res["/ExtGState"] = states;
                var page = new Dictionary<string, object>(dict) { ["/Contents"] = contents, ["/Resources"] = res };
                var body = new StringBuilder();
                Write(body, page);
                added[self.Number] = (self.Generation, body.ToString());
            }
        }
        catch (Exception e) when (e is FormatException or OverflowException or ArgumentException or IndexOutOfRangeException or KeyNotFoundException or InvalidCastException) { throw Bad(); }

        var o = new StringBuilder(s);
        if (o.Length > 0 && o[^1] != '\n') o.Append('\n');
        var offsets = new SortedDictionary<int, (int Generation, int At)>();
        foreach (var (n, (generation, body)) in added)
        {
            offsets[n] = (generation, o.Length);
            o.Append($"{n} {generation} obj\n{body}\nendobj\n");
        }
        var kept = new Dictionary<string, object>();
        foreach (var k in new[] { "/Root", "/Info", "/ID" })
            if (trailer.TryGetValue(k, out var v)) kept[k] = v;
        kept["/Prev"] = new Raw(lastTable.ToString(CultureInfo.InvariantCulture));
        var start = o.Length;
        if (streamed)
        {
            // a file that keeps its table in a stream is added to in the same way
            var self = next++;
            offsets[self] = (0, start);
            var data = new StringBuilder();
            var index = new List<object>();
            foreach (var (n, (generation, at)) in offsets)
            {
                index.Add(new Raw(n.ToString(CultureInfo.InvariantCulture)));
                index.Add(new Raw("1"));
                data.Append('\u0001').Append((char)(at >> 24 & 255)).Append((char)(at >> 16 & 255)).Append((char)(at >> 8 & 255)).Append((char)(at & 255))
                    .Append((char)(generation >> 8 & 255)).Append((char)(generation & 255));
            }
            kept["/Type"] = new Name("/XRef");
            kept["/Size"] = new Raw(next.ToString(CultureInfo.InvariantCulture));
            kept["/W"] = new List<object> { new Raw("1"), new Raw("4"), new Raw("2") };
            kept["/Index"] = index;
            kept["/Length"] = new Raw(data.Length.ToString(CultureInfo.InvariantCulture));
            o.Append($"{self} 0 obj\n");
            Write(o, kept);
            o.Append("\nstream\n").Append(data).Append("\nendstream\nendobj\n");
        }
        else
        {
            o.Append("xref\n");
            foreach (var (n, (generation, at)) in offsets) o.Append($"{n} 1\n{at:D10} {generation:D5} n \n");
            kept["/Size"] = new Raw(next.ToString(CultureInfo.InvariantCulture));
            o.Append("trailer\n");
            Write(o, kept);
            o.Append('\n');
        }
        o.Append($"startxref\n{start}\n%%EOF\n");
        return Encoding.Latin1.GetBytes(o.ToString());
    }
}
