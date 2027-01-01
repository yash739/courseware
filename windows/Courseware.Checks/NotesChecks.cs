using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Courseware;

// Notes, handwriting, PDFs and sharing. Uses app/checks/fixtures when run from inside the repository.

static class NotesChecks
{
    public static void Run(Action<string, bool, string> ok, string temp)
    {
        var root = System.IO.Path.Combine(temp, "notes-vault");
        var vault = new Vault(root);
        vault.Prepare();
        var fixtures = Fixtures();

        // the list
        var typed = vault.Create(null);
        File.WriteAllText(vault.Full(typed), "---\naliases:\n  - keep me\ntags: [options, courseware]\n---\n# Present value\n\nA **dollar** [today](https://ocw.mit.edu).\n");
        Directory.CreateDirectory(vault.Full("Flashcards"));
        File.WriteAllText(vault.Full("Flashcards/x.md"), "---\ncourseware: cards\n---\n## a\n");
        var all = vault.Scan();
        ok("the list has notes and not flashcards", all.Count == 1 && all[0].Title == "Untitled" && !all[0].Own, string.Join("|", all.Select(n => n.Rel)));
        var one = all[0];
        ok("tags read either way, and the app's own is hidden", one.Tags is ["options"] && Vault.Tags("---\ntags:\n  - a\n  - \"b\"\n---\n") is ["a", "b"], string.Join(",", one.Tags));
        ok("previews and search drop the marks", one.Preview == "Present value A dollar today." && Vault.Matches(one, "dollar options"), one.Preview);

        vault.Classify(one, new() { ["type"] = "Exam Prep", ["tags"] = "courseware,options,hard" });
        vault.Link(vault.Scan()[0], "15.401/x", "Finance Theory I");
        one = vault.Scan()[0];
        var raw = File.ReadAllText(vault.Full(one.Rel));
        ok("a note can be linked, typed and tagged", one.Lesson == "15.401/x" && one.Course == "Finance Theory I" && one.Kind == "Exam Prep" && one.Tags is ["options", "hard"], raw);
        ok("other properties are left alone", raw.Contains("aliases:\n  - keep me") && raw.Contains("# Present value") && raw.Contains("source: \"courseware://lesson/15.401/x\""), raw);
        vault.Link(one, null, null);
        ok("and unlinked", vault.Scan()[0] is { Lesson: null, Kind: "Exam Prep" }, "");

        var renamed = vault.Rename(vault.Scan()[0], "A: new/name");
        ok("renaming makes a safe name", renamed == "My notes/A new name.md" && File.Exists(vault.Full(renamed)), renamed ?? "");

        var doc = new VaultDoc(vault, renamed!);
        File.WriteAllText(vault.Full(renamed!), File.ReadAllText(vault.Full(renamed!)).Replace("dollar", "pound"));
        doc.Save("typed here\n");
        ok("a clash keeps both", doc.Rel == "My notes/A new name (edited in Courseware).md" && File.ReadAllText(vault.Full(renamed!)).Contains("pound")
            && File.ReadAllText(vault.Full(doc.Rel)) == "typed here\n", doc.Rel);

        // pictures
        byte[] png = [0x89, (byte)'P', (byte)'N', (byte)'G', 13, 10, 26, 10, 0, 0, 0, 13, (byte)'I', (byte)'H', (byte)'D', (byte)'R', 0, 0, 0, 1];
        var link = vault.Attach(png, "My picture (1).png");
        ok("a picture is saved beside the notes", link == "Attachments/My%20picture%20%281%29.png" && vault.PictureFile("Course/Attachments/My picture (1).png", "Attachments/My picture (1).png") is not null, link ?? "");
        ok("nothing outside the vault is served", vault.PictureFile("../progress.json", "../../etc/passwd") is null, "");

        // LaTeX notes, and throwing away
        var latex = vault.NewLatex();
        var tex = vault.Scan().First(n => n.Rel == latex);
        ok("a LaTeX note has its own folder", tex is { Latex: true, Own: true, Unread: false } && File.ReadAllText(vault.Full(latex)).Contains("![[My notes/Untitled"), latex);
        var moved = vault.Rename(tex, "Options");
        ok("renaming it moves everything", moved == "My notes/Options/Options.md" && File.Exists(vault.Full("My notes/Options/Options.tex")) && File.ReadAllText(vault.Full(moved)).Contains("![[My notes/Options/Options.pdf]]"), moved ?? "");
        var gone = vault.Trashing(vault.Scan().First(n => n.Rel == moved));
        ok("a note with its own folder goes with it", gone.Count == 1 && gone[0] == vault.Full("My notes/Options"), string.Join("|", gone));
        Vault.Write(vault.Full("Thesis/Thesis.md"), "x");
        File.WriteAllText(vault.Full("Thesis/Chapter.md"), "keep");
        File.WriteAllText(vault.Full("Thesis/Thesis.tex"), "x");
        gone = vault.Trashing(vault.Scan().First(n => n.Title == "Thesis"));
        ok("throwing a note away never takes its neighbours", gone.Count == 2 && !gone.Any(g => g.EndsWith("Chapter.md")) && !gone.Contains(vault.Full("Thesis")), string.Join("|", gone));
        ok("a Markdown note's PDF has the Mac's name", Vault.PdfName("My notes/Typed.md") == "14130933879708469640.pdf", Vault.PdfName("My notes/Typed.md"));

        // ink
        var json = """{"version":1,"paper":"Grid","later":{"a":1},"pages":[[{"c":1,"p":[2000,2000,36,2400,2100,40],"extra":"kept"},{"c":9,"m":true,"p":[100,100,260]}]],"under":{"0":"words"}}""";
        var file = InkFile.Parse(json);
        var back = file.Write();
        ok("ink is read and written back as it was", file.Paper == "Grid" && file.Pages[0].Count == 2 && file.Pages[0][0].Points[1] is { X: 120, Y: 105, W: 2 } && file.Pages[0][1] is { Marker: true, Color: 3 }
            && back.Contains("\"later\"") && back.Contains("\"extra\"") && back.Contains("\"under\"") && back.Contains("[2000,2000,36,2400,2100,40]"), back);
        ok("what isn't ink is refused", Fails(() => InkFile.Parse("{}")) && Fails(() => InkFile.Parse("""{"version":1,"paper":"x","pages":[[{"c":0,"p":[1.5,2,3]}]]}""")) && Fails(() => InkFile.Parse("nope")), "");

        var inkPath = System.IO.Path.Combine(temp, "pad", "Note.ink");
        var pad = InkDoc.Pad(inkPath);
        ok("nothing is kept until there's ink", pad.Save() && !File.Exists(inkPath), "");
        var strokes = Strokes(fixtures);
        foreach (var s in strokes) pad.Add(0, s);
        ok("every stroke lands, with a fresh page below", pad.Pages[0].Count == strokes.Count && pad.Pages.Count == 2 && !pad.Empty, $"{pad.Pages[0].Count} of {strokes.Count}");
        pad.Undo();
        var less = pad.Pages[0].Count;
        pad.Redo();
        ok("undo and redo", less == strokes.Count - 1 && pad.Pages[0].Count == strokes.Count, "");
        var target = pad.Pages[0][0];
        ok("the eraser finds the stroke under it, and only there", target.Touches(target.Points[0].X, target.Points[0].Y, 6) && !target.Touches(590, 838, 6), "");
        var shape = target.Outline();
        ok("a stroke has a solid shape", shape.Dots.Count >= 2 && shape.Pieces.Count > 0 && target.PathData().StartsWith("F1 M ") && !target.PathData().Contains("NaN"), "");
        ok("the pad saves, with a PDF for Obsidian", pad.Save() && File.Exists(inkPath) && File.Exists(inkPath[..^4] + " (original).pdf"), pad.Problem ?? "");
        var again = InkDoc.Pad(inkPath);
        ok("it's all there when reopened", again.Pages[0].Count == strokes.Count && Math.Abs(again.Pages[0][0].Points[0].X - target.Points[0].X) < 0.06, "");
        var pages = File.ReadAllBytes(inkPath[..^4] + " (original).pdf");
        var read = new PdfStamp(pages);
        ok("the pad's PDF has its one written page", read.Count == 1 && Math.Abs(read.Box(0).Width - 595) < 0.01 && Math.Abs(read.Box(0).Height - 842) < 0.01, $"{read.Count}");
        var stamped = read.Add(i => PdfOut.Ink(strokes));
        var twice = new PdfStamp(stamped);
        ok("ink can be added to a PDF", twice.Count == 1 && stamped.Length > pages.Length && new PdfStamp(twice.Add(_ => PdfOut.Ink(strokes))).Count == 1, "");
        File.WriteAllText(System.IO.Path.Combine(temp, "pad", "bad.ink"), "{");
        var bad = InkDoc.Pad(System.IO.Path.Combine(temp, "pad", "bad.ink"));
        bad.Add(0, strokes[0]);
        bad.Save();
        ok("a damaged file is left as it is", bad.Problem is not null && bad.Empty && File.ReadAllText(bad.Path) == "{", "");

        var marks = Marked.Place(root, "15.401/slides/options.pdf", "Slides");
        ok("marks on MIT's PDFs are named as on the Mac", marks == System.IO.Path.Combine(root, "Marked PDFs", "Slides 96s.ink"), marks);
        ok("changed words are noticed", !Marked.Differ("the price of a call option", "The price of a call option.") && Marked.Differ("the price of a call option", "gamma and vega hedging"), "");

        if (fixtures is not null)
        {
            var paper = File.ReadAllBytes(System.IO.Path.Combine(fixtures, "paper.pdf"));
            try
            {
                var p = new PdfStamp(paper);
                var marked = p.Add(i => i == 0 ? PdfOut.Ink(strokes) : null);
                var q = new PdfStamp(marked);
                ok("a PDF from TeX takes ink and keeps its pages", p.Count > 0 && q.Count == p.Count && marked.AsSpan(0, paper.Length).SequenceEqual(paper), $"{p.Count} {q.Count}");
            }
            catch (InvalidDataException e) { ok("a PDF from TeX takes ink and keeps its pages", false, e.Message); }
        }

        // Markdown to LaTeX
        var md = fixtures is null ? "## Present value\n\n- one\n- two\n\n$$\nx = 1\n$$\n" : Note.Split(File.ReadAllText(System.IO.Path.Combine(fixtures, "note.md"))).Body;
        var body = MarkdownTex.Latex(md);
        ok("Markdown becomes LaTeX", body.Contains("\\subsection*{Present value") && body.Contains("\\begin{itemize}") && body.Contains("\\["), body);
        if (fixtures is not null)
            ok("with its tables, lists, quotes and code", body.Contains("\\begin{tabular}{ll}") && body.Contains("\\begin{enumerate}") && body.Contains("\\begin{quote}") && body.Contains("\\begin{verbatim}\ndef f(x)")
                && body.Contains("\\tag{2}") && body.Contains("\\href{https://ocw.mit.edu/a\\_b}{MIT}") && body.Contains("Costs \\$5 to \\$10."), body);
        ok("text is made safe for LaTeX", MarkdownTex.Words("50% of A_1 & $x_1$ **bold**") == "50\\% of A\\_1 \\& $x_1$ \\textbf{bold}", MarkdownTex.Words("50% of A_1 & $x_1$ **bold**"));

        // sharing
        Vault.Write(vault.Full("Shared/Typed.md"), "---\ntags:\n  - courseware\n  - one\ntype: \"Reading\"\n---\nSee ![](../Attachments/My%20picture%20%281%29.png) here.\n");
        var ink = vault.Place(null, "By hand");
        Vault.Write(vault.Full(ink + ".ink"), File.ReadAllText(inkPath));
        File.WriteAllBytes(vault.Full(ink + " (original).pdf"), pages);
        vault.Front(ink, null, null, null, false);
        var other = vault.NewLatex();
        var notes = vault.Scan();
        var give = new[] { "Shared/Typed.md", ink + ".md", other }.Select(r => notes.First(n => n.Rel == r)).ToList();
        var packed = Sharing.Pack(vault, give);
        try
        {
            var got = Sharing.Unpack(packed);
            ok("notes pack into one file and pass the checks", got.Count == 3 && got[0].Pictures?.Count == 1 && got[0].Markdown!.Contains("](pictures/") && got[1].Original is not null && got[1].Ink is not null && got[2].Latex is not null, $"{got.Count}");
        }
        catch (Refused e) { ok("notes pack into one file and pass the checks", false, e.Message); }
        var shared = System.IO.Path.Combine(temp, "shared.coursenote");
        File.WriteAllBytes(shared, packed);
        var friend = new Vault(System.IO.Path.Combine(temp, "friend"));
        var (added, refusals) = Sharing.Bring(friend, [shared], null, null, _ => null);
        var theirs = friend.Scan();
        ok("someone else's notes come in, each in its own folder", added.Count == 3 && refusals.Count == 0 && theirs.Count == 3 && theirs.All(n => n.Own || n.Title == "Typed")
            && theirs.Any(n => n is { Written: true, Original: true, Unread: true }) && theirs.Any(n => n.Latex) && theirs.Any(n => n.Tags is ["one"] && n.Kind == "Reading"),
            string.Join(" ", refusals) + string.Join("|", theirs.Select(n => n.Rel)));
        var shelf = System.IO.Path.Combine(temp, "Shared Notes");
        Sharing.PutOut(vault, give[0], shelf, "A/B");
        ok("a note can be put out for everyone", Sharing.Shelf(shelf) is [var put] && System.IO.Path.GetFileName(put) == "Typed, from A B.coursenote", "");

        void Refuses(string what, Action<JsonObject> change)
        {
            var s = JsonNode.Parse(Encoding.UTF8.GetString(packed))!.AsObject();
            change(s);
            try
            {
                Sharing.Unpack(Encoding.UTF8.GetBytes(s.ToJsonString()));
                ok("refuses " + what, false, "accepted");
            }
            catch (Refused) { ok("refuses " + what, true, ""); }
        }
        JsonObject Item(JsonObject s, int i) => s["notes"]![i]!.AsObject();
        void Tex(JsonObject s, string add) => Item(s, 2)["latex"] = Vault.Blank.Replace("\\end{document}", add + "\\end{document}");
        static string B64(string s) => Convert.ToBase64String(Encoding.UTF8.GetBytes(s));
        Refuses("another kind of file", s => s["format"] = "something");
        Refuses("one from a newer version", s => s["version"] = 99);
        Refuses("LaTeX that reads your files", s => Tex(s, "\\input{/etc/passwd}"));
        Refuses("LaTeX that writes files", s => Tex(s, "\\newwrite\\f\\immediate\\write18{ls}"));
        Refuses("LaTeX that hides a command", s => Tex(s, "\\^^69nput{x}"));
        Refuses("pictures from outside", s => Tex(s, "\\includegraphics{../../secret.png}"));
        Refuses("pictures from elsewhere on a PC", s => Tex(s, "\\includegraphics{C:/secret.png}"));
        Refuses("a picture with a path for a name", s => Item(s, 0)["pictures"] = new JsonObject { ["../../evil.png"] = Convert.ToBase64String(png) });
        Refuses("a picture that isn't one", s => Item(s, 0)["pictures"] = new JsonObject { ["a.png"] = B64("hello") });
        Refuses("damaged pages", s => Item(s, 1)["original"] = B64("nope"));
        Refuses("damaged ink", s => Item(s, 1)["ink"] = B64("{}"));
        Refuses("a note with nothing in it", s => s["notes"] = new JsonArray(new JsonObject()));
        var odd = Sharing.Check(new SharedItem { Title = "../../../etc/x\n", Kind = "a\"\ncourseware: cards", Tags = ["x,y"], Markdown = "---\ncourseware: cards\n---\nhello" });
        ok("names and properties can't escape their place", !odd.Title!.Contains('/') && !odd.Kind!.Contains('\n') && odd.Markdown == "hello", $"{odd.Title} {odd.Kind} {odd.Markdown}");
        var broken = System.IO.Path.Combine(temp, "bad.coursenote");
        File.WriteAllText(broken, """{"format":"courseware-note","version":1,"notes":[{}]}""");
        var before = friend.Scan().Count;
        var (none, why) = Sharing.Bring(friend, [broken], null, null, _ => null);
        ok("a broken file changes nothing, and says so", none.Count == 0 && why.Count == 1 && friend.Scan().Count == before, string.Join(" ", why));

        // a PDF, if Tectonic is on this machine
        if (Typeset.Find("tectonic") is { } tectonic)
        {
            var pdf = System.IO.Path.Combine(temp, "made.pdf");
            var made = Typeset.Pdf(tectonic, vault.Full("Shared/Typed.md"), pdf, root);
            ok("a note is typeset", made.Error is null && File.Exists(pdf), made.Error ?? "");
        }
    }

    private static bool Fails(Action a)
    {
        try { a(); return false; }
        catch (InvalidDataException) { return true; }
    }

    private static string? Fixtures()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
        {
            var f = System.IO.Path.Combine(d.FullName, "app", "checks", "fixtures");
            if (Directory.Exists(f)) return f;
        }
        var here = System.IO.Path.GetFullPath(System.IO.Path.Combine("app", "checks", "fixtures"));
        return Directory.Exists(here) ? here : null;
    }

    /// The fixture's pen strokes (x, y, pressure), or a few made up.
    private static List<InkStroke> Strokes(string? fixtures)
    {
        if (fixtures is null)
            return [.. Enumerable.Range(0, 5).Select(k => new InkStroke(false, 0, [.. Enumerable.Range(0, 20).Select(i => new InkPoint(100 + i * 5, 100 + k * 30 + i % 3, 2))]))];
        var all = JsonSerializer.Deserialize<double[][][]>(File.ReadAllText(System.IO.Path.Combine(fixtures, "pen.json")))!;
        return [.. all.Select(s => new InkStroke(false, 0, [.. s.Select(q => new InkPoint((float)q[0], (float)q[1], (float)(1.8 * (0.4 + 1.15 * Math.Pow(q[2], 0.8)))))]))];
    }
}
