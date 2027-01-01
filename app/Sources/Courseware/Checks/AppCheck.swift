import AppKit
import PDFKit
import SwiftUI
import WebKit

// The main tests: notes, cards, people, focus and navigation. Run by checks/run.sh.

/// `Courseware --check-notes -vault <empty folder> -root <library> -data <folder>`: exercises saving notes and sharing them with
/// Obsidian in a throwaway vault. With `-add <course>` it also adds a course to that library.
@MainActor func notesCheck() {
    Task { @MainActor in
        var bad = 0
        let files = FileManager.default
        setlinebuf(stdout)
        func ok(_ n: String, _ v: Bool, _ more: String = "") {
            print(v ? "  ok   \(n)" : "  FAIL \(n) \(more)")
            if !v { bad += 1 }
        }
        func wait(_ s: Double = 1.2) async { try? await Task.sleep(for: .seconds(s)) }
        guard UserDefaults.standard.string(forKey: "vault") != nil, UserDefaults.standard.string(forKey: "data") != nil else {
            print("give -vault and -data folders")
            exit(2)
        }
        let lib = Library(), vault = Vault(), ed = Editor(vault)
        ed.lib = lib
        let c = lib.courses[0], l = c.lessons[1], first = "\(Vault.safe(c.title))/\(Vault.safe(l.title)).md",
            read = { (p: String) in (try? String(contentsOf: Vault.url(p), encoding: .utf8)) ?? "(no file)" }
        let shown = { (try? await ed.web.evaluateJavaScript("note.text()")) as? String ?? "" }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = ed.web
        for _ in 0..<60 where !vault.ready { await wait(0.05) }
        ed.open(lesson: l, c)
        await wait(2)
        ok("opening a lesson doesn't make an empty file", !files.fileExists(atPath: Vault.url(first).path))
        ed.addTime(l.id, 754)
        await wait()
        var t = read(first)
        ok(
            "first words make the file, with its properties",
            t.hasPrefix("---\nlesson: \"\(l.id)\"") && t.contains("[12:34](\(Library.link(l.id, 754)))"), t)
        ok("the vault finds it", vault.note(for: l.id)?.path == first)
        try?
            (t
            + "\n\n## From Obsidian\n\nSee [[CAPM]] and $\\beta_i = \\frac{\\sigma_{im}}{\\sigma_m^2}$.\n\n- [ ] redo problem 3\n- [x] read slides\n\n| Year | Cash flow |\n|---|---|\n| 1 | 100 |\n")
            .write(to: Vault.url(first), atomically: true, encoding: .utf8)
        await wait(1.6)
        t = await shown()
        ok("an edit made in Obsidian shows up", t.contains("## From Obsidian") && t.contains("[[CAPM]]"), t)
        if let i = try? await ed.web.takeSnapshot(configuration: nil),
            let d = i.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])
        {
            try? d.write(to: Vault.root.deletingLastPathComponent().appendingPathComponent("editor.png"))
        }
        let moved = "Renamed in Obsidian.md"
        try? files.moveItem(at: Vault.url(first), to: Vault.url(moved))
        await wait(1.5)
        ed.addTime(l.id, 60)
        await wait()
        ok(
            "a renamed note stays connected", read(moved).contains("[1:00](") && !files.fileExists(atPath: Vault.url(first).path),
            read(moved))
        ed.addPicture(
            NSImage(systemSymbolName: "book", accessibilityDescription: nil)!.tiffRepresentation!, "Slide (1).tiff",
            "Slides, page 1")
        await wait()
        ok(
            "a slide picture is saved and linked",
            files.fileExists(atPath: Vault.url("Attachments/Slide (1).tiff").path)
                && read(moved).contains("](Attachments/Slide%20%281%29.tiff)"), read(moved))
        // both sides change in the same instant
        _ = try? await ed.web.evaluateJavaScript("note.stamp('9:99','\(Library.link(l.id, 1))')")
        let mine = await shown()
        try? (read(moved) + "\nTheirs\n").write(to: Vault.url(moved), atomically: true, encoding: .utf8)
        ed.collide(mine + "\nMine\n")
        await wait()
        let all = vault.notes.map { read($0.path) }.joined()
        ok("a clash keeps both versions", all.contains("Theirs") && all.contains("Mine"))
        ed.open(lesson: c.lessons[2], c)
        ed.addTime(c.lessons[2].id, 5)
        await wait()
        ok(
            "the next lesson gets its own note",
            vault.note(for: c.lessons[2].id) != nil && vault.note(for: c.lessons[2].id)?.path != vault.note(for: l.id)?.path)
        let u = URL(string: Library.link(l.id, 754))!
        lib.follow(u)
        ok("a lecture link opens its lesson at that time", lib.route == .lesson(l.id) && lib.target?.time == 754)
        let days = Library.spread(c.lessons, from: Library.date("2027-01-01")!, on: [2, 4], perDay: 5400)
        lib.setPlan(days)
        ok(
            "a planned course lands only on the chosen days, in order",
            !days.isEmpty && days.map(\.day) == days.map(\.day).sorted()
                && days.allSatisfy { [2, 4].contains(Calendar.current.component(.weekday, from: Library.date($0.day)!)) }
                && days.map(\.lesson) == c.lessons.filter { $0.video != nil || !$0.docs.isEmpty }.map(\.id))
        let ics = lib.calendarFile(from: 18).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        ok(
            "the calendar export has every lesson with its link",
            ics.components(separatedBy: "BEGIN:VEVENT").count - 1 == days.count
                && ics.contains("URL:\(Library.link(days[0].lesson, nil))") && ics.contains("T180000"))
        // flashcards: kept as Markdown, shared with Obsidian, spaced out as they're remembered
        let deck = Deck(vault)
        deck.lib = lib
        await wait(0.4)
        let q = Card(
            id: "abc123", front: "What is $\\beta$?",
            back: "Sensitivity to the market.\n\n$$\\beta_i = \\frac{\\sigma_{im}}{\\sigma_m^2}$$\n\n- one\n- two", formula: true,
            course: c.id, lesson: l.id, time: 754)
        deck.save(q)
        await wait(0.5)
        let file = "Flashcards/\(Vault.safe(c.title)).md"
        ok("a card comes back exactly as written", deck.cards == [q], "\(deck.cards)")
        ok("cards don't clutter the notes list", !vault.notes.contains { $0.path == file })
        try? (read(file) + "## Typed in Obsidian\n\nAn answer\n").write(to: Vault.url(file), atomically: true, encoding: .utf8)
        await wait(1.5)
        ok(
            "a card typed in Obsidian shows up",
            deck.cards.count == 2 && deck.cards.last?.front == "Typed in Obsidian" && deck.cards.last?.back == "An answer",
            "\(deck.cards)")
        deck.save(Card(id: "zzz", front: "Third", back: "Code:\n```\n## not a heading\n```", course: c.id))
        await wait(0.5)
        ok(
            "adding another keeps both, and code stays code",
            deck.cards.count == 3 && deck.cards.contains(q) && deck.cards.contains { $0.back.contains("## not a heading") },
            "\(deck.cards.map(\.front)) \(read(file))")
        ok("new cards are due", deck.due(nil).count == 3)
        deck.grade(q, .good)
        ok("a remembered card waits", deck.due(nil).count == 2 && lib.saved.recall?["abc123"]?.days == 1)
        var r = Recall(due: "")
        var gaps: [Int] = []
        for _ in 0..<6 {
            r = Grade.good.next(r)
            gaps.append(Int(r.days))
        }
        ok("gaps grow each time", gaps == gaps.sorted() && gaps.last! > 60, "\(gaps)")
        ok("forgetting brings it back today", Grade.again.next(r).due == Library.day(Date()))
        deck.delete(q)
        await wait(0.5)
        ok("deleting removes only that card", deck.cards.count == 2 && !deck.cards.contains { $0.id == "abc123" })
        // problem sets, bookmarks, focus
        let t0 = CFAbsoluteTimeGetCurrent(), w = Library.work(lib.courses), took = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        print(
            "       \(w.count) problem sets, exams and cases found in \(Int(took)) ms: "
                + lib.courses.map { c in "\(c.id) \(w.filter { $0.course == c.id }.count)" }.joined(separator: ", "))
        ok("problem sets are found, each once", !w.isEmpty && Set(w.map(\.id)).count == w.count && took < 200, "\(took) ms")
        ok(
            "finishing one is remembered",
            {
                let x = w[0], was = lib.finished(x)
                lib.finish(x)
                let now = lib.finished(x)
                lib.finish(x)
                return now != was && lib.finished(x) == was
            }())
        lib.mark(Bookmark(lesson: l.id, time: 754, label: "Here"))
        let m = lib.bookmarks.last!
        lib.relabel(m.id, "Discounting")
        lib.route = .home
        lib.open(lib.bookmarks.last!)
        ok(
            "a bookmark goes back to its moment",
            lib.bookmarks.last?.label == "Discounting" && lib.route == .lesson(l.id) && lib.target?.time == 754)
        let fo = Focus()
        fo.lib = lib
        fo.start(.work)
        await wait(1.1)
        fo.pause()
        let held = fo.remaining()
        await wait(1.1)
        ok("the focus timer runs and pauses", held < 1499.2 && held > 1497 && fo.remaining() == held, "\(held)")
        fo.stop()
        let every = lib.courses
        ok("opening a course makes it recent", lib.recentCourses.contains { $0.id == c.id })
        let other = every.first { $0.id != c.id }!
        ok("an untouched course isn't listed", !lib.recentCourses.contains { $0.id == other.id })
        lib.route = .course(other.id)
        ok("until it's opened", lib.recentCourses.contains { $0.id == other.id })
        for x in other.lessons { lib.update(x.id) { $0.done = true } }
        ok("a finished course moves to Completed", lib.completed(other) && !lib.recentCourses.contains { $0.id == other.id })
        lib.route = .home
        lib.route = .course(c.id)
        lib.route = .page(Page(title: "x", path: c.home))
        lib.back()
        ok("Back returns from the offline site to the course", lib.route == .course(c.id))
        lib.back()
        ok("and again to Home", lib.route == .home)
        lib.forward()
        ok("Forward goes on again", lib.route == .course(c.id))
        lib.route = .notes
        ok("a new step clears Forward", lib.ahead.isEmpty)
        ok(
            "session numbers are kept",
            c.id != "15.401" || (c.sections[1].when == "Sessions 2–4" && c.lessons[1].when == "Session 2"),
            "\(c.sections[1].when ?? "none")")
        lib.flush()
        let again = Library()
        ok(
            "all of it survives a restart",
            again.bookmarks.contains { $0.label == "Discounting" } && again.saved.recall?["abc123"] != nil)
        if UserDefaults.standard.bool(forKey: "web") {
            let s = Store()
            s.search()
            for _ in 0..<80 where s.loading { await wait(0.1) }
            let n = s.found.count, b = s.batch
            s.text = "linear algebra"
            var emptied = false, t = 0
            for _ in 0..<100 {
                await wait(0.05)
                t += 1
                if s.found.isEmpty { emptied = true }
                if s.batch != b { break }
            }
            ok(
                "a new course search keeps the old list until the new one is ready",
                n > 0 && !emptied && s.batch == b + 1 && s.found.first?.title.contains("Linear") == true,
                "\(n) \(emptied) \(s.found.first?.title ?? "")")
            print("       new results after \(t * 50) ms")
            let sheet = NSHostingView(rootView: MathPage(what: .sheet(deck.cards + [q], [:])))
            sheet.frame = NSRect(x: 0, y: 0, width: 700, height: 400)
            win.contentView = sheet
            await wait(1.5)
            func web(_ v: NSView) -> WKWebView? { (v as? WKWebView) ?? v.subviews.lazy.compactMap { web($0) }.first }
            if let w = web(sheet) {
                let n =
                    (try? await w.evaluateJavaScript(
                        "document.querySelectorAll('section').length + ' ' + document.querySelectorAll('.katex').length + ' ' + cards.html('<img src=x onerror=alert(1)> $5 and $6').includes('<img')"
                    )) as? String ?? ""
                ok(
                    "cards draw their maths, and raw HTML stays text",
                    n.hasSuffix("false") && n.split(separator: " ").count == 3 && n.split(separator: " ")[1] != "0", n)
                if let i = try? await w.takeSnapshot(configuration: nil),
                    let d = i.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])
                {
                    try? d.write(to: Vault.root.deletingLastPathComponent().appendingPathComponent("cards.png"))
                }
            }
        }
        if let f = UserDefaults.standard.string(forKey: "pen") { await padCheck(lib, vault, l, f, { ok($0, $1, $2) }, wait) }
        if Library.root.path != NSHomeDirectory() + "/Courseware" {  // people: never in the real library
            try? FileManager.default.removeItem(at: People.dir)
            ok("one person at first", People.all().count == 1 && !People.ask)
            do {
                let b = try People.add("Asha Rao", tint: 2, password: nil)
                ok(
                    "someone else gets a folder only this account can open",
                    ((try? FileManager.default.attributesOfItem(atPath: People.home(b.id).path)[.posixPermissions]) as? Int)
                        == 0o700 && b.initials == "AR")
                let c = try People.add("Ravi", tint: 3, password: "correct horse")
                ok(
                    "a locked space is an encrypted image, and starts shut",
                    FileManager.default.fileExists(atPath: People.image(c.id).path) && !People.mounted(c.id))
                var refused = false
                do { try People.unlock(c, "wrong horse") } catch {
                    refused = (error as? People.Failed)?.why.contains("right password") == true
                }
                ok("the wrong password doesn't open it", refused && !People.mounted(c.id))
                try People.unlock(c, "correct horse")
                let secret = People.home(c.id).appendingPathComponent("diary.md")
                try "my secret thoughts".write(to: secret, atomically: true, encoding: .utf8)
                ok("the right one does", People.mounted(c.id))
                var again = false
                do { try People.unlock(c, "nope nope") } catch { again = true }
                ok("left open, it still asks for the password", again && !People.mounted(c.id))
                ok("shut, there's nothing to read", !FileManager.default.fileExists(atPath: secret.path))
                let raw =
                    FileManager.default.enumerator(at: People.image(c.id), includingPropertiesForKeys: nil)?.compactMap {
                        $0 as? URL
                    }.contains { (try? Data(contentsOf: $0))?.range(of: Data("secret thoughts".utf8)) != nil } ?? true
                ok("and the words aren't in the file on disk", !raw)
                try People.unlock(c, "correct horse")
                ok("what was written is still there", (try? String(contentsOf: secret, encoding: .utf8)) == "my secret thoughts")
                People.close(c.id)
                ok("it closes again", !People.mounted(c.id))
                ok("with several people, the app asks who it is", People.all().count == 3)
                try People.remove(b)
                try People.remove(c)
                ok("people can be taken out", People.all().count == 1)
            } catch { ok("people", false, (error as? People.Failed)?.why ?? "\(error)") }
            let n = lib.courses.count, gone = lib.courses[2]
            lib.drop(gone)
            ok(
                "a course leaves your list but stays on the Mac",
                lib.courses.count == n - 1 && lib.others.map(\.id) == [gone.id] && lib.lessons[gone.lessons[0].id] == nil
                    && lib.course(.course(gone.id)) == nil)
            lib.take(gone)
            ok("and comes back without downloading", lib.courses.count == n && lib.courseOf[gone.lessons[0].id]?.id == gone.id)
            lib.saved.mine = nil
            lib.reload()
            try? FileManager.default.removeItem(at: People.dir)
            lib.route = .home
            lib.query = "hedging"
            ok("Home searches everything", lib.scope == .all)
            lib.route = .course(lib.courses[0].id)
            ok("a course searches itself, with its own words", lib.scope == .course(lib.courses[0].id) && lib.query.isEmpty)
            lib.query = "bond"
            lib.route = .home
            ok("each page keeps its own search", lib.query == "hedging")
            lib.route = .notes
            ok("other pages only filter their own lists", lib.scope == nil)
            lib.route = .home
            lib.query = ""
        }
        do {  // focusing on one course locks the others, whichever way you try to reach them
            let f = Focus()
            f.lib = lib
            UserDefaults.standard.set(true, forKey: "focusLock")
            let a = lib.courses[0], b = lib.courses[1], la = a.lessons[1], lb = b.lessons[1]
            lib.open(lb.id)
            lib.open(la.id)
            lib.route = .home
            f.start(.work)
            ok("focus takes the course you were last in", lib.locked == a.id, lib.locked ?? "none")
            lib.route = .course(b.id)
            ok("another course stays shut, and it says so", lib.route == .home && lib.knock == b.title)
            lib.open(lb.id, Target(time: 9))
            ok("so do its lessons and links", lib.route == .home && lib.target == nil)
            lib.follow(URL(string: Library.link(lb.id, 5))!)
            ok("even from a note's link", lib.route == .home)
            if let p = b.pages.first {
                lib.route = .page(p)
                ok("and MIT's offline pages for it", lib.route == .home)
            }
            lib.route = .store
            ok("and adding more courses", lib.route == .home)
            lib.back()
            ok("Back skips what's locked", lib.allowed(lib.route) && lib.route == .lesson(la.id), "\(lib.route)")
            lib.route = .course(a.id)
            ok("your course is open as usual", lib.route == .course(a.id))
            ok("lists keep to it", lib.near.map(\.id) == [a.id] && lib.shut(b) && !lib.shut(a))
            f.pause()
            ok("pausing doesn't unlock the rest", lib.locked == a.id)
            f.resume()
            f.stop()
            lib.route = .course(b.id)
            ok("stopping does", lib.locked == nil && lib.route == .course(b.id))
            f.start(.work)
            ok("starting inside a course takes that one", lib.locked == b.id)
            f.ring()
            ok("and so does reaching the end", lib.locked == nil && f.phase == .over)
            f.start(.rest)
            ok("a break is free", lib.locked == nil)
            f.stop()
            lib.route = .store
            f.start(.work)
            ok("starting on a page that locks takes you to your course", lib.route == .course(b.id), "\(lib.route)")
            f.stop()
            UserDefaults.standard.set(false, forKey: "focusLock")
            f.start(.work)
            ok("the lock can be turned off", lib.locked == nil)
            f.stop()
            UserDefaults.standard.set(true, forKey: "focusLock")
            lib.route = .home
            vault.create(a)
            await wait(0.7)
            let n = vault.notes.first { $0.path == vault.selected }
            ok(
                "a note made on a course's page belongs to it", n.flatMap(lib.course(of:))?.id == a.id,
                "\(String(describing: n?.course))")
            lib.lock(b)
            ok("and is hidden while you focus on another", n.map(lib.open) == false)
            lib.lock(nil)
            if let n { vault.trash(n) }
            await wait(0.4)
        }
        if UserDefaults.standard.string(forKey: "merged") != nil { await mergedCheck(lib, vault, l, { ok($0, $1, $2) }, wait) }
        if let slug = UserDefaults.standard.string(forKey: "add") {
            let s = Store()
            s.lib = lib
            let n = lib.courses.count
            s.add(slug)
            var said = Set<String>()
            for _ in 0..<500 {
                await wait(0.1)
                if case .busy(let w, _)? = s.work[slug] { said.insert(w) } else { break }
            }
            await wait(0.5)
            ok("adding a course", lib.courses.count == n + 1, "\(String(describing: s.work[slug]))")
            print("       steps shown: \(said.sorted())")
            print("       now: \(lib.courses.map { "\($0.id) (\($0.lessons.count) lessons)" })")
        }
        print(bad == 0 ? "notes: no problems" : "notes: \(bad) PROBLEMS")
        exit(bad == 0 ? 0 : 1)
    }
}
