import AppKit
import PDFKit
import SwiftUI

// Tests for uploads, conversion, classifying and sharing notes, with the files in checks/fixtures.

/// Part of `--check-notes` when given `-merged <folder>` with photo.heic, paper.pdf and note.md in it: every kind of note as one kind.
@MainActor func mergedCheck(
    _ lib: Library, _ vault: Vault, _ l: Lesson, _ ok: (String, Bool, String) -> Void, _ wait: (Double) async -> Void
) async {
    let at = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "merged")!), fm = FileManager.default,
        paper = Paper(vault), set = { (k: String, v: Any) in UserDefaults.standard.set(v, forKey: k) }
    paper.lib = lib
    await wait(0.3)
    ok("the reader is installed", Paper.installed, "")
    func done(_ n: Int = 900) async {
        for _ in 0..<n where paper.job != nil || paper.building != nil { await wait(0.1) }
        await wait(0.6)
    }
    func text(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    func now(_ n: Note?) -> Note? { vault.notes.first { $0.path == n?.path } }
    var said = 0
    func timed(_ t: Date) -> String {
        said = Int(Date().timeIntervalSince(t))
        return "\(said) s"
    }

    // uploads
    set("readLatex", true)
    set("readPictures", true)
    set("readClean", false)
    set("readWholePage", false)
    set("readWidth", 0.8)
    var t = Date()
    paper.take([at.appendingPathComponent("photo.heic")], lesson: l.id)
    await done()
    let photo = vault.notes.first { $0.path == vault.selected }, tex = photo.map { text($0.tex) } ?? ""
    ok(
        "a phone photo becomes LaTeX and a PDF",
        photo?.latex == true && photo?.original == true && photo?.lesson == l.id && PDFDocument(url: photo!.pdf) != nil
            && tex.contains("C = S_0 N(d_1) - Ke^{-rT} N(d_2)"), (paper.problem ?? "") + tex)
    print("       in", timed(t))
    set("readLatex", false)
    t = Date()
    paper.take([at.appendingPathComponent("paper.pdf")])
    await done()
    let pdf = vault.notes.first { $0.path == vault.selected }, md = pdf.map { text($0.md) } ?? "",
        pics = (try? fm.contentsOfDirectory(atPath: Vault.url((pdf?.folder ?? "") + "/pictures").path)) ?? []
    ok(
        "a PDF becomes Markdown, with its pictures",
        pdf?.latex == false && pdf?.unread == false && pics.count == 2
            && pics.allSatisfy {
                md.contains("](pictures/\($0))") && NSImage(contentsOf: Vault.url(pdf!.folder + "/pictures/" + $0)) != nil
            }, "\(pics) " + (paper.problem ?? "") + md.prefix(300))
    print("       in", timed(t))
    ok(
        "captions sit under their pictures, and headings are headings",
        md.range(of: "\\]\\(pictures/[^)]*\\)\\s+\\*Fig\\. ?1", options: .regularExpression) != nil
            && md.contains("## 2. Method of images"), String(md.suffix(900)))
    ok("search finds what's in them", pdf?.low.contains("random walk") == true && photo?.low.contains("arbitrage") == true, "")
    guard let photo, let pdf else { return }

    let ed = Editor(vault)
    ed.open(path: pdf.path)
    await wait(2.5)
    let seen = (try? await ed.web.evaluateJavaScript("[...document.images].map(i => i.naturalWidth).join()")) as? String ?? ""
    ok(
        "the editor shows the pictures",
        seen.split(separator: ",").filter { (Int($0) ?? 0) > 100 }.count >= 2 && ed.shows(pdf.path), seen)
    if let old = vault.notes.first(where: { $0.path.hasPrefix("Paper Notes/") }) {
        ok(
            "notes made before the merge carry over",
            old.latex && old.original && old.own && !old.unread && PDFDocument(url: old.pdf) != nil && old.low.contains("charge"),
            "\(old)")
    }

    // typed notes are treated the same
    let typed = Vault.url("My notes/Typed.md")
    try? fm.createDirectory(at: typed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? text(at.appendingPathComponent("note.md")).write(to: typed, atomically: true, encoding: .utf8)
    vault.reindex()
    await wait(0.7)
    guard let n = vault.notes.first(where: { $0.title == "Typed" }) else { return ok("a typed note", false, "") }
    paper.compile(n)
    await done()
    ok(
        "a typed note has a PDF too", PDFDocument(url: n.pdf)?.string?.contains("Present value") == true && !Paper.stale(n),
        paper.faults[n.path] ?? "")
    try? (text(typed) + "\n\nAdded just now.\n").write(to: typed, atomically: true, encoding: .utf8)
    await wait(0.5)
    ok("a change makes the PDF out of date", Paper.stale(n), "")
    t = Date()
    paper.compile(n)
    await done()
    ok("Recompile brings it up to date", PDFDocument(url: n.pdf)?.string?.contains("Added just now") == true, "")
    print("       in", timed(t))

    // classifying
    try? text(typed).replacingOccurrences(of: "---\nlesson", with: "---\naliases:\n  - keep me\nlesson").write(
        to: typed, atomically: true, encoding: .utf8)
    vault.reindex()
    await wait(0.6)
    vault.link(now(n)!, l, lib.courseOf[l.id])
    await wait(0.5)
    vault.classify(now(n)!, ["type": "Exam Prep", "tags": "courseware,options,hard"])
    await wait(0.6)
    let c = now(n)
    ok(
        "a typed note can be linked, typed and tagged",
        c?.lesson == l.id && c?.course == lib.courseOf[l.id]?.title && c?.kind == "Exam Prep" && c?.tags == ["options", "hard"],
        "\(String(describing: c?.tags)) \(c?.kind ?? "")")
    ok(
        "other properties are left alone",
        text(typed).contains("aliases:\n  - keep me") && text(typed).contains("Added just now"), String(text(typed).prefix(300)))
    ok("tags can be searched", c?.low.contains("options") == true && c?.low.contains("exam prep") == true, "")
    vault.link(now(n)!, nil, nil)
    await wait(0.5)
    ok("and unlinked", now(n)?.lesson == nil && now(n)?.kind == "Exam Prep", "")

    // between the two formats, and back
    let before = text(typed)
    var gone: Note?
    paper.convert(now(n)!) { gone = nil }
    await done()
    gone = vault.notes.first { $0.title == "Typed" }
    ok(
        "Markdown converts to LaTeX",
        gone?.latex == true && gone?.own == true && gone?.kind == "Exam Prep" && text(gone!.tex).contains("\\frac{C_t}{(1+r)^t}")
            && PDFDocument(url: gone!.pdf) != nil, paper.problem ?? "")
    paper.undoConversion(gone!)
    await wait(0.9)
    let un = vault.notes.first { $0.title == "Typed" }
    ok("which can be undone exactly", un?.latex == false && text(un!.md) == before, "")
    paper.convert(now(photo)!)
    await done()
    let back = now(photo), bt = text(photo.md)
    ok(
        "LaTeX converts to Markdown",
        back?.latex == false && back?.lesson == l.id && bt.contains("N(d_1)") && bt.contains("$$")
            && !fm.fileExists(atPath: photo.tex.path), (paper.problem ?? "") + bt)
    paper.undoConversion(back!)
    await wait(0.8)
    await done()
    ok("and back again", now(photo)?.latex == true && text(photo.tex) == tex, "")

    // editing LaTeX
    let n2 = now(photo)!
    paper.save(n2, tex.replacingOccurrences(of: "Black-Scholes:", with: "Black-Scholes, edited:"))
    await done()
    ok(
        "an edit remakes the PDF", paper.faults[n2.path] == nil && PDFDocument(url: n2.pdf)?.string?.contains("edited") == true,
        paper.faults[n2.path] ?? "")
    paper.save(n2, tex.replacingOccurrences(of: "\\sqrt", with: "\\sqrrt"))
    await done()
    ok(
        "a mistake is reported with its line, and the PDF is kept",
        paper.faults[n2.path]?.hasPrefix("Line ") == true && PDFDocument(url: n2.pdf)?.string?.contains("edited") == true,
        paper.faults[n2.path] ?? "")
    paper.save(n2, tex)
    await done()
    paper.rename(now(pdf)!, "Random walks")
    await wait(0.8)
    let moved = vault.notes.first { $0.title == "Random walks" }
    ok(
        "renaming moves everything, pictures too",
        moved?.original == true && moved?.own == true
            && fm.fileExists(atPath: Vault.url(moved!.folder + "/pictures/" + pics[0]).path)
            && text(moved!.md).contains("pictures/"), "")

    // sharing
    do {
        let d = try Sharing.pack([moved!, now(n2)!, vault.notes.first { $0.title == "Typed" }!]), got = try Sharing.unpack(d)
        ok(
            "notes pack into one file and pass the checks",
            got.count == 3 && got[0].pictures?.count == 2 && got[1].latex != nil && got[1].original != nil, "\(got.count)")
        let f = fm.temporaryDirectory.appendingPathComponent("shared.coursenote")
        try d.write(to: f)
        let count = vault.notes.count
        paper.take([f])
        await wait(2.2)
        let twin = vault.notes.filter { $0.title.hasPrefix("Random walks") }
        ok(
            "someone else's notes come in beside yours",
            vault.notes.count == count + 3 && twin.count == 2
                && twin.allSatisfy { fm.fileExists(atPath: Vault.url($0.folder + "/pictures").path) },
            "\(count) \(vault.notes.count) \(paper.problem ?? "")")
        if let x = vault.notes.first(where: { $0.latex && $0.path != n2.path }) {
            ok("their LaTeX keeps its place and builds here", x.lesson == l.id, "")
            paper.compile(x)
            await done()
            ok("with their pictures and pages", PDFDocument(url: x.pdf) != nil && x.original, paper.faults[x.path] ?? "")
        } else {
            ok("their LaTeX arrives", false, "")
        }
        func refused(_ what: String, _ change: (inout SharedNotes) -> Void) {
            var s = try! JSONDecoder().decode(SharedNotes.self, from: d)
            change(&s)
            do {
                _ = try Sharing.unpack(try JSONEncoder().encode(s))
                ok("refuses " + what, false, "accepted")
            } catch { ok("refuses " + what, error is Sharing.Refused, "\(error)") }
        }
        refused("another kind of file") { $0.format = "something" }
        refused("one from a newer version") { $0.version = 99 }
        refused("LaTeX that reads your files") {
            $0.notes[1].latex = tex.replacingOccurrences(of: "\\end{document}", with: "\\input{/etc/passwd}\\end{document}")
        }
        refused("LaTeX that writes files") {
            $0.notes[1].latex = tex.replacingOccurrences(
                of: "\\end{document}", with: "\\newwrite\\f\\immediate\\write18{ls}\\end{document}")
        }
        refused("a command spelled out to slip past") {
            $0.notes[1].latex = tex.replacingOccurrences(of: "\\end{document}", with: "\\^^69nput{/etc/hosts}\\end{document}")
        }
        refused("pictures from outside") {
            $0.notes[1].latex = tex.replacingOccurrences(
                of: "\\end{document}", with: "\\includegraphics{../../secret.png}\\end{document}")
        }
        refused("a picture with a path for a name") { $0.notes[0].pictures = ["../../evil.png": Data([1])] }
        refused("a picture that isn't one") { $0.notes[0].pictures = ["a.png": Data("hello".utf8)] }
        refused("damaged pages") { $0.notes[1].original = Data("nope".utf8) }
        refused("damaged ink") { $0.notes[1].ink = Data("{}".utf8) }
        let odd = try Sharing.check(
            .init(
                title: "../../../etc/x\n", kind: "a\"\ncourseware: cards", tags: ["x,y"],
                markdown: "---\ncourseware: cards\n---\nhello"))
        ok(
            "names and properties can't escape their place",
            !odd.title.contains("/") && !(odd.kind ?? "").contains("\n") && odd.markdown == "hello", "\(odd)")
        let all = vault.notes.count, bad = fm.temporaryDirectory.appendingPathComponent("bad.coursenote")
        try Data("{\"format\":\"courseware-note\",\"version\":1,\"notes\":[{}]}".utf8).write(to: bad)
        paper.take([bad])
        await wait(1.2)
        ok(
            "a broken file changes nothing, and says so", vault.notes.count == all && paper.problem != nil,
            paper.problem ?? "silent")
        let plain = fm.temporaryDirectory.appendingPathComponent("From Obsidian.md")
        try "---\ntags: [a, b]\n---\n# Hi\n".write(to: plain, atomically: true, encoding: .utf8)
        paper.take([plain])
        await wait(1.3)
        ok("plain Markdown comes in too", vault.notes.first { $0.title == "From Obsidian" }?.tags == ["a", "b"], "")
    } catch { ok("sharing", false, "\(error)") }
    // a folder of someone's own that happens to share a note's name isn't thrown away with it
    let mine = Vault.url("Thesis/Thesis.md")
    try? fm.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? "x".write(to: mine, atomically: true, encoding: .utf8)
    try? "keep".write(to: Vault.url("Thesis/Chapter.md"), atomically: true, encoding: .utf8)
    vault.reindex()
    await wait(0.7)
    if let z = vault.notes.first(where: { $0.title == "Thesis" }) { vault.trash(z) }
    await wait(0.5)
    ok(
        "throwing a note away never takes its neighbours",
        fm.fileExists(atPath: Vault.url("Thesis/Chapter.md").path) && !fm.fileExists(atPath: mine.path), "")
}
