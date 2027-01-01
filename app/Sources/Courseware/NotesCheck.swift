import AppKit
import PDFKit
import SwiftUI
import WebKit

/// `Courseware --check-notes -vault <empty folder> -root <library> -data <folder>`: exercises saving notes and sharing them with
/// Obsidian in a throwaway vault. With `-add <course>` it also adds a course to that library.
@MainActor func notesCheck() {
    Task { @MainActor in
        var bad = 0; let files = FileManager.default
        setlinebuf(stdout)
        func ok(_ n: String, _ v: Bool, _ more: String = "") { print(v ? "  ok   \(n)" : "  FAIL \(n) \(more)"); if !v { bad += 1 } }
        func wait(_ s: Double = 1.2) async { try? await Task.sleep(for: .seconds(s)) }
        guard UserDefaults.standard.string(forKey: "vault") != nil, UserDefaults.standard.string(forKey: "data") != nil else { print("give -vault and -data folders"); exit(2) }
        let lib = Library(), vault = Vault(), ed = Editor(vault); ed.lib = lib
        let c = lib.courses[0], l = c.lessons[1], first = "\(Vault.safe(c.title))/\(Vault.safe(l.title)).md", read = { (p: String) in (try? String(contentsOf: Vault.url(p), encoding: .utf8)) ?? "(no file)" }
        let shown = { (try? await ed.web.evaluateJavaScript("note.text()")) as? String ?? "" }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420), styleMask: [.titled], backing: .buffered, defer: false); win.contentView = ed.web
        for _ in 0..<60 where !vault.ready { await wait(0.05) }
        ed.open(lesson: l, c); await wait(2)
        ok("opening a lesson doesn't make an empty file", !files.fileExists(atPath: Vault.url(first).path))
        ed.addTime(l.id, 754); await wait(); var t = read(first)
        ok("first words make the file, with its properties", t.hasPrefix("---\nlesson: \"\(l.id)\"") && t.contains("[12:34](\(Library.link(l.id, 754)))"), t)
        ok("the vault finds it", vault.note(for: l.id)?.path == first)
        try? (t + "\n\n## From Obsidian\n\nSee [[CAPM]] and $\\beta_i = \\frac{\\sigma_{im}}{\\sigma_m^2}$.\n\n- [ ] redo problem 3\n- [x] read slides\n\n| Year | Cash flow |\n|---|---|\n| 1 | 100 |\n").write(to: Vault.url(first), atomically: true, encoding: .utf8); await wait(1.6)
        t = await shown(); ok("an edit made in Obsidian shows up", t.contains("## From Obsidian") && t.contains("[[CAPM]]"), t)
        if let i = try? await ed.web.takeSnapshot(configuration: nil), let d = i.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:]) { try? d.write(to: Vault.root.deletingLastPathComponent().appendingPathComponent("editor.png")) }
        let moved = "Renamed in Obsidian.md"; try? files.moveItem(at: Vault.url(first), to: Vault.url(moved)); await wait(1.5); ed.addTime(l.id, 60); await wait()
        ok("a renamed note stays connected", read(moved).contains("[1:00](") && !files.fileExists(atPath: Vault.url(first).path), read(moved))
        ed.addPicture(NSImage(systemSymbolName: "book", accessibilityDescription: nil)!.tiffRepresentation!, "Slide (1).tiff", "Slides, page 1"); await wait()
        ok("a slide picture is saved and linked", files.fileExists(atPath: Vault.url("Attachments/Slide (1).tiff").path) && read(moved).contains("](Attachments/Slide%20%281%29.tiff)"), read(moved))
        // both sides change in the same instant
        _ = try? await ed.web.evaluateJavaScript("note.stamp('9:99','\(Library.link(l.id, 1))')"); let mine = await shown(); try? (read(moved) + "\nTheirs\n").write(to: Vault.url(moved), atomically: true, encoding: .utf8)
        ed.collide(mine + "\nMine\n"); await wait()
        let all = vault.notes.map { read($0.path) }.joined(); ok("a clash keeps both versions", all.contains("Theirs") && all.contains("Mine"))
        ed.open(lesson: c.lessons[2], c); ed.addTime(c.lessons[2].id, 5); await wait(); ok("the next lesson gets its own note", vault.note(for: c.lessons[2].id) != nil && vault.note(for: c.lessons[2].id)?.path != vault.note(for: l.id)?.path)
        let u = URL(string: Library.link(l.id, 754))!; lib.follow(u); ok("a lecture link opens its lesson at that time", lib.route == .lesson(l.id) && lib.target?.time == 754)
        let days = Library.spread(c.lessons, from: Library.date("2027-01-01")!, on: [2, 4], perDay: 5400); lib.setPlan(days)
        ok("a planned course lands only on the chosen days, in order", !days.isEmpty && days.map(\.day) == days.map(\.day).sorted() && days.allSatisfy { [2, 4].contains(Calendar.current.component(.weekday, from: Library.date($0.day)!)) } && days.map(\.lesson) == c.lessons.filter { $0.video != nil || !$0.docs.isEmpty }.map(\.id))
        let ics = lib.calendarFile(from: 18).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""; ok("the calendar export has every lesson with its link", ics.components(separatedBy: "BEGIN:VEVENT").count - 1 == days.count && ics.contains("URL:\(Library.link(days[0].lesson, nil))") && ics.contains("T180000"))
        // flashcards: kept as Markdown, shared with Obsidian, spaced out as they're remembered
        let deck = Deck(vault); deck.lib = lib; await wait(0.4)
        let q = Card(id: "abc123", front: "What is $\\beta$?", back: "Sensitivity to the market.\n\n$$\\beta_i = \\frac{\\sigma_{im}}{\\sigma_m^2}$$\n\n- one\n- two", formula: true, course: c.id, lesson: l.id, time: 754)
        deck.save(q); await wait(0.5); let file = "Flashcards/\(Vault.safe(c.title)).md"; ok("a card comes back exactly as written", deck.cards == [q], "\(deck.cards)")
        ok("cards don't clutter the notes list", !vault.notes.contains { $0.path == file })
        try? (read(file) + "## Typed in Obsidian\n\nAn answer\n").write(to: Vault.url(file), atomically: true, encoding: .utf8); await wait(1.5)
        ok("a card typed in Obsidian shows up", deck.cards.count == 2 && deck.cards.last?.front == "Typed in Obsidian" && deck.cards.last?.back == "An answer", "\(deck.cards)")
        deck.save(Card(id: "zzz", front: "Third", back: "Code:\n```\n## not a heading\n```", course: c.id)); await wait(0.5); ok("adding another keeps both, and code stays code", deck.cards.count == 3 && deck.cards.contains(q) && deck.cards.contains { $0.back.contains("## not a heading") }, "\(deck.cards.map(\.front)) \(read(file))")
        ok("new cards are due", deck.due(nil).count == 3); deck.grade(q, .good); ok("a remembered card waits", deck.due(nil).count == 2 && lib.saved.recall?["abc123"]?.days == 1)
        var r = Recall(due: ""); var gaps: [Int] = []; for _ in 0..<6 { r = Grade.good.next(r); gaps.append(Int(r.days)) }; ok("gaps grow each time", gaps == gaps.sorted() && gaps.last! > 60, "\(gaps)"); ok("forgetting brings it back today", Grade.again.next(r).due == Library.day(Date()))
        deck.delete(q); await wait(0.5); ok("deleting removes only that card", deck.cards.count == 2 && !deck.cards.contains { $0.id == "abc123" })
        // problem sets, bookmarks, focus
        let t0 = CFAbsoluteTimeGetCurrent(), w = Library.work(lib.courses), took = (CFAbsoluteTimeGetCurrent() - t0) * 1000; print("       \(w.count) problem sets, exams and cases found in \(Int(took)) ms: " + lib.courses.map { c in "\(c.id) \(w.filter { $0.course == c.id }.count)" }.joined(separator: ", "))
        ok("problem sets are found, each once", !w.isEmpty && Set(w.map(\.id)).count == w.count && took < 200, "\(took) ms"); ok("finishing one is remembered", { let x = w[0], was = lib.finished(x); lib.finish(x); let now = lib.finished(x); lib.finish(x); return now != was && lib.finished(x) == was }())
        lib.mark(Bookmark(lesson: l.id, time: 754, label: "Here")); let m = lib.bookmarks.last!; lib.relabel(m.id, "Discounting"); lib.route = .home; lib.open(lib.bookmarks.last!); ok("a bookmark goes back to its moment", lib.bookmarks.last?.label == "Discounting" && lib.route == .lesson(l.id) && lib.target?.time == 754)
        let fo = Focus(); fo.lib = lib; fo.start(.work); await wait(1.1); fo.pause(); let held = fo.remaining(); await wait(1.1); ok("the focus timer runs and pauses", held < 1499.2 && held > 1497 && fo.remaining() == held, "\(held)"); fo.stop()
        let every = lib.courses; ok("opening a course makes it recent", lib.recentCourses.contains { $0.id == c.id }); let other = every.first { $0.id != c.id }!; ok("an untouched course isn't listed", !lib.recentCourses.contains { $0.id == other.id }); lib.route = .course(other.id); ok("until it's opened", lib.recentCourses.contains { $0.id == other.id })
        for x in other.lessons { lib.update(x.id) { $0.done = true } }; ok("a finished course moves to Completed", lib.completed(other) && !lib.recentCourses.contains { $0.id == other.id })
        lib.route = .home; lib.route = .course(c.id); lib.route = .page(Page(title: "x", path: c.home)); lib.back(); ok("Back returns from the offline site to the course", lib.route == .course(c.id)); lib.back(); ok("and again to Home", lib.route == .home); lib.forward(); ok("Forward goes on again", lib.route == .course(c.id)); lib.route = .notes; ok("a new step clears Forward", lib.ahead.isEmpty)
        ok("session numbers are kept", c.id != "15.401" || (c.sections[1].when == "Sessions 2–4" && c.lessons[1].when == "Session 2"), "\(c.sections[1].when ?? "none")")
        lib.flush(); let again = Library(); ok("all of it survives a restart", again.bookmarks.contains { $0.label == "Discounting" } && again.saved.recall?["abc123"] != nil)
        if UserDefaults.standard.bool(forKey: "web") {
            let s = Store(); s.search(); for _ in 0..<80 where s.loading { await wait(0.1) }; let n = s.found.count, b = s.batch; s.text = "linear algebra"; var emptied = false, t = 0
            for _ in 0..<100 { await wait(0.05); t += 1; if s.found.isEmpty { emptied = true }; if s.batch != b { break } }
            ok("a new course search keeps the old list until the new one is ready", n > 0 && !emptied && s.batch == b + 1 && s.found.first?.title.contains("Linear") == true, "\(n) \(emptied) \(s.found.first?.title ?? "")"); print("       new results after \(t * 50) ms")
            let sheet = NSHostingView(rootView: MathPage(what: .sheet(deck.cards + [q], [:]))); sheet.frame = NSRect(x: 0, y: 0, width: 700, height: 400); win.contentView = sheet; await wait(1.5)
            func web(_ v: NSView) -> WKWebView? { (v as? WKWebView) ?? v.subviews.lazy.compactMap { web($0) }.first }
            if let w = web(sheet) { let n = (try? await w.evaluateJavaScript("document.querySelectorAll('section').length + ' ' + document.querySelectorAll('.katex').length + ' ' + cards.html('<img src=x onerror=alert(1)> $5 and $6').includes('<img')")) as? String ?? ""; ok("cards draw their maths, and raw HTML stays text", n.hasSuffix("false") && n.split(separator: " ").count == 3 && n.split(separator: " ")[1] != "0", n)
                if let i = try? await w.takeSnapshot(configuration: nil), let d = i.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:]) { try? d.write(to: Vault.root.deletingLastPathComponent().appendingPathComponent("cards.png")) } }
        }
        if let f = UserDefaults.standard.string(forKey: "pen") { await padCheck(lib, vault, l, f, { ok($0, $1, $2) }, wait) }
        if Library.root.path != NSHomeDirectory() + "/Courseware" {      // people: never in the real library
            try? FileManager.default.removeItem(at: People.dir); ok("one person at first", People.all().count == 1 && !People.ask)
            do {
                let b = try People.add("Asha Rao", tint: 2, password: nil); ok("someone else gets a folder only this account can open", ((try? FileManager.default.attributesOfItem(atPath: People.home(b.id).path)[.posixPermissions]) as? Int) == 0o700 && b.initials == "AR")
                let c = try People.add("Ravi", tint: 3, password: "correct horse"); ok("a locked space is an encrypted image, and starts shut", FileManager.default.fileExists(atPath: People.image(c.id).path) && !People.mounted(c.id)); var refused = false; do { try People.unlock(c, "wrong horse") } catch { refused = (error as? People.Failed)?.why.contains("right password") == true }; ok("the wrong password doesn't open it", refused && !People.mounted(c.id))
                try People.unlock(c, "correct horse"); let secret = People.home(c.id).appendingPathComponent("diary.md"); try "my secret thoughts".write(to: secret, atomically: true, encoding: .utf8); ok("the right one does", People.mounted(c.id)); var again = false; do { try People.unlock(c, "nope nope") } catch { again = true }; ok("left open, it still asks for the password", again && !People.mounted(c.id)); ok("shut, there's nothing to read", !FileManager.default.fileExists(atPath: secret.path))
                let raw = FileManager.default.enumerator(at: People.image(c.id), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.contains { (try? Data(contentsOf: $0))?.range(of: Data("secret thoughts".utf8)) != nil } ?? true; ok("and the words aren't in the file on disk", !raw); try People.unlock(c, "correct horse"); ok("what was written is still there", (try? String(contentsOf: secret, encoding: .utf8)) == "my secret thoughts"); People.close(c.id); ok("it closes again", !People.mounted(c.id))
                ok("with several people, the app asks who it is", People.all().count == 3); try People.remove(b); try People.remove(c); ok("people can be taken out", People.all().count == 1)
            } catch { ok("people", false, (error as? People.Failed)?.why ?? "\(error)") }
            let n = lib.courses.count, gone = lib.courses[2]; lib.drop(gone); ok("a course leaves your list but stays on the Mac", lib.courses.count == n - 1 && lib.others.map(\.id) == [gone.id] && lib.lessons[gone.lessons[0].id] == nil && lib.course(.course(gone.id)) == nil); lib.take(gone); ok("and comes back without downloading", lib.courses.count == n && lib.courseOf[gone.lessons[0].id]?.id == gone.id); lib.saved.mine = nil; lib.reload(); try? FileManager.default.removeItem(at: People.dir)
            lib.route = .home; lib.query = "hedging"; ok("Home searches everything", lib.scope == .all); lib.route = .course(lib.courses[0].id); ok("a course searches itself, with its own words", lib.scope == .course(lib.courses[0].id) && lib.query.isEmpty); lib.query = "bond"; lib.route = .home; ok("each page keeps its own search", lib.query == "hedging"); lib.route = .notes; ok("other pages only filter their own lists", lib.scope == nil); lib.route = .home; lib.query = ""
        }
        do {       // focusing on one course locks the others, whichever way you try to reach them
            let f = Focus(); f.lib = lib; UserDefaults.standard.set(true, forKey: "focusLock"); let a = lib.courses[0], b = lib.courses[1], la = a.lessons[1], lb = b.lessons[1]; lib.open(lb.id); lib.open(la.id); lib.route = .home
            f.start(.work); ok("focus takes the course you were last in", lib.locked == a.id, lib.locked ?? "none"); lib.route = .course(b.id); ok("another course stays shut, and it says so", lib.route == .home && lib.knock == b.title); lib.open(lb.id, Target(time: 9)); ok("so do its lessons and links", lib.route == .home && lib.target == nil); lib.follow(URL(string: Library.link(lb.id, 5))!); ok("even from a note's link", lib.route == .home)
            if let p = b.pages.first { lib.route = .page(p); ok("and MIT's offline pages for it", lib.route == .home) }; lib.route = .store; ok("and adding more courses", lib.route == .home); lib.back(); ok("Back skips what's locked", lib.allowed(lib.route) && lib.route == .lesson(la.id), "\(lib.route)"); lib.route = .course(a.id); ok("your course is open as usual", lib.route == .course(a.id)); ok("lists keep to it", lib.near.map(\.id) == [a.id] && lib.shut(b) && !lib.shut(a))
            f.pause(); ok("pausing doesn't unlock the rest", lib.locked == a.id); f.resume(); f.stop(); lib.route = .course(b.id); ok("stopping does", lib.locked == nil && lib.route == .course(b.id)); f.start(.work); ok("starting inside a course takes that one", lib.locked == b.id); f.ring(); ok("and so does reaching the end", lib.locked == nil && f.phase == .over); f.start(.rest); ok("a break is free", lib.locked == nil); f.stop()
            lib.route = .store; f.start(.work); ok("starting on a page that locks takes you to your course", lib.route == .course(b.id), "\(lib.route)"); f.stop(); UserDefaults.standard.set(false, forKey: "focusLock"); f.start(.work); ok("the lock can be turned off", lib.locked == nil); f.stop(); UserDefaults.standard.set(true, forKey: "focusLock"); lib.route = .home
            vault.create(a); await wait(0.7); let n = vault.notes.first { $0.path == vault.selected }; ok("a note made on a course's page belongs to it", n.flatMap(lib.course(of:))?.id == a.id, "\(String(describing: n?.course))"); lib.lock(b); ok("and is hidden while you focus on another", n.map(lib.open) == false); lib.lock(nil); if let n { vault.trash(n) }; await wait(0.4)
        }
        if UserDefaults.standard.string(forKey: "merged") != nil { await mergedCheck(lib, vault, l, { ok($0, $1, $2) }, wait) }
        if let slug = UserDefaults.standard.string(forKey: "add") {
            let s = Store(); s.lib = lib; let n = lib.courses.count; s.add(slug); var said = Set<String>()
            for _ in 0..<500 { await wait(0.1); if case .busy(let w, _)? = s.work[slug] { said.insert(w) } else { break } }
            await wait(0.5); ok("adding a course", lib.courses.count == n + 1, "\(String(describing: s.work[slug]))"); print("       steps shown: \(said.sorted())"); print("       now: \(lib.courses.map { "\($0.id) (\($0.lessons.count) lessons)" })")
        }
        print(bad == 0 ? "notes: no problems" : "notes: \(bad) PROBLEMS"); exit(bad == 0 ? 0 : 1)
    }
}

/// `Courseware --shots -vault … -data … -root … -out <folder>`: draws each screen off-screen and saves a picture of it.
@MainActor func shots() {
    NSApp.setActivationPolicy(.accessory); NSApp.windows.forEach { $0.orderOut(nil) }
    Task { @MainActor in
        let lib = Library(), vault = Vault(), ed = Editor(vault), dl = Downloads(), player = Player(), store = Store(), room = Room(), deck = Deck(vault), focus = Focus(), paper = Paper(vault); paper.lib = lib; deck.lib = lib; focus.lib = lib; ed.lib = lib; store.lib = lib; room.lib = lib; room.player = player
        let root = Root().environmentObject(lib).environmentObject(dl).environmentObject(player).environmentObject(vault).environmentObject(ed).environmentObject(store).environmentObject(room).environmentObject(deck).environmentObject(focus).environmentObject(paper)
        let w = NSWindow(contentRect: NSRect(x: -6000, y: 0, width: 1380, height: 860), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.contentViewController = NSHostingController(rootView: root.modifier(Themed()).environmentObject(ed)); w.setContentSize(NSSize(width: 1380, height: 860)); w.setFrameOrigin(NSPoint(x: -6000, y: 0)); w.orderFrontRegardless()
        let out = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "out")!)
        @MainActor func snap(_ n: String, _ s: Double = 1.5) async {
            try? await Task.sleep(for: .seconds(s)); let v = w.contentView!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
            if ed.web.window != nil, let i = try? await ed.web.takeSnapshot(configuration: nil) { paint(i, at: ed.web.convert(ed.web.bounds, to: v), flipped: v.isFlipped ? v.bounds.height : nil, on: r) }
            try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(n + ".png"))
        }
        let l = lib.lessons["15.401/part-i-of-present-value-relations"]!; await snap("home", 2)
        UserDefaults.standard.set("Notes", forKey: "tab"); lib.open(l.id, Target(time: 900)); await snap("lesson", 2.5); player.stop()
        if UserDefaults.standard.bool(forKey: "few") { exit(0) }
        lib.query = "capm"; await snap("search"); lib.query = ""
        lib.route = .course("6.041SC"); await snap("course"); lib.route = .notes; await snap("notes", 2); lib.route = .together; await snap("together"); lib.open(l.id, Target(time: 900)); lib.presenting = true; await snap("present", 2.5); player.stop(); lib.route = .home; print("presenting ends on leaving:", !lib.presenting)
        lib.setPlan(Library.spread(lib.courses[1].lessons, from: Date(), on: [2, 4, 6], perDay: 5400) + Library.spread(lib.courses[2].lessons, from: Date(), on: [1, 3, 5, 6], perDay: 5400)); lib.route = .calendar; await snap("calendar"); lib.route = .home; await snap("home-today")
        func outline(_ v: NSView) -> NSTableView? { (v as? NSOutlineView) ?? v.subviews.lazy.compactMap { outline($0) }.first }
        if let o = outline(w.contentView!) { print("sidebar rows selected on Home:", o.selectedRowIndexes.count, "drawn selected:", (0..<o.numberOfRows).filter { o.rowView(atRow: $0, makeIfNecessary: false)?.isSelected == true }.count) }
        lib.route = .work; await snap("work"); lib.mark(Bookmark(lesson: l.id, time: 860, label: "Why a dollar today is worth more")); lib.mark(Bookmark(lesson: l.id, doc: l.docs.first?.id, page: 11, label: "Annuity formula")); lib.route = .bookmarks; await snap("bookmarks")
        lib.route = .cards; await snap("cards"); focus.start(.work); lib.route = .store; await snap("store", 3)
        lib.open(lib.courses[1].lessons[1].id); await snap("document", 2); w.setContentSize(NSSize(width: 900, height: 600)); lib.route = .home; await snap("home-small")
        exit(0)
    }
}
@MainActor private func paint(_ i: NSImage, at b: NSRect, flipped h: Double?, on r: NSBitmapImageRep) {
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    i.draw(in: h.map { NSRect(x: b.minX, y: $0 - b.maxY, width: b.width, height: b.height) } ?? b); NSGraphicsContext.restoreGraphicsState()
}
/// `Courseware --check-full …`: goes full screen for a moment, so its look there can be photographed.
@MainActor func fullCheck() {
    Task { @MainActor in
        for _ in 0..<60 where !NSApp.windows.contains(where: { $0.canBecomeMain }) { try? await Task.sleep(for: .milliseconds(100)) }
        guard let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { print("no window", NSApp.windows.map(\.className)); exit(1) }; try? await Task.sleep(for: .seconds(0.8))
        NSApp.activate(); w.makeKeyAndOrderFront(nil); w.toggleFullScreen(nil); try? await Task.sleep(for: .seconds(3.2))
        // this app's own windows as they appear on screen, toolbar included
        typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let i = unsafeBitCast(f, to: Grab.self)(CGDisplayBounds(CGMainDisplayID()), 1, 0, 0)?.takeRetainedValue(), let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) { try? d.write(to: URL(fileURLWithPath: UserDefaults.standard.string(forKey: "out")! + "/full.png")); print("pictured", i.width, i.height) } else { print("no picture") }
        for b in NSApp.windows where b.isVisible && b !== w { let v = b.contentView?.superview ?? b.contentView!; if b.frame.width > 300, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); print(b.className, b.frame, "colour over the sidebar:", r.colorAt(x: r.pixelsWide / 8, y: 8) as Any) } }
        func tree(_ v: NSView, _ d: Int) { guard d < 7 else { return }; print(String(repeating: "  ", count: d) + v.className, v.frame.integral, v.isHidden ? "HIDDEN" : "", v.layer?.backgroundColor.map { "bg \($0.components ?? [])" } ?? "", v.isOpaque ? "opaque" : ""); if v.className != "NSToolbarView" { for s in v.subviews { tree(s, d + 1) } } }
        for b in NSApp.windows where FullBar.isBar(b) { if let l = b.contentView?.superview?.subviews.first(where: { $0 is Lights }) { print("lights", l.frame, "on top:", b.contentView!.superview!.hitTest(NSPoint(x: l.frame.minX + 14, y: l.frame.midY)) === l) } else { print("no lights") }; print("bar window", b.frame, "opaque", b.isOpaque, b.backgroundColor as Any); if let t = b.contentView?.superview { tree(t, 1) } }; print("main", w.frame, w.contentView?.safeAreaInsets as Any)
        print("full screen:", w.styleMask.contains(.fullScreen)); w.toggleFullScreen(nil); try? await Task.sleep(for: .seconds(1.2)); exit(0)
    }
}

/// `Courseware -out <folder> … --tour`: walks through every page of the real window and pictures each one, for the demo video.
@MainActor enum Tour { static weak var paper: Paper?; static weak var mark: Markup?; static var parts: (Library, Player, Vault, Editor, Store, Room, Deck, Focus)? }
@MainActor func tour() {
    Task { @MainActor in
        func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        for _ in 0..<80 where Tour.parts == nil || !NSApp.windows.contains(where: { $0.canBecomeMain }) { await rest(0.1) }
        guard let (lib, player, vault, editor, store, room, deck, focus) = Tour.parts, let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { print("no window"); exit(1) }
        typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let grab = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Grab.self), out = UserDefaults.standard.string(forKey: "out")! + "/"
        @MainActor func snap(_ n: String, _ s: Double = 1.1) async { await rest(s)
            for _ in 0..<8 { guard let i = grab(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { break }; let r = NSBitmapImageRep(cgImage: i); if (r.colorAt(x: 6, y: r.pixelsHigh / 2)?.alphaComponent ?? 1) > 0.5, (r.colorAt(x: r.pixelsWide - 6, y: r.pixelsHigh / 2)?.alphaComponent ?? 1) > 0.5 { break }; await rest(0.6) }      // wait out a change of desktop
            if let i = grab(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() {
                let r = NSBitmapImageRep(cgImage: i)
                if editor.web.window != nil, n.hasPrefix("note"), let e = try? await editor.web.takeSnapshot(configuration: nil), let v = w.contentView?.superview { r.size = v.bounds.size; paint(e, at: editor.web.convert(editor.web.bounds, to: v), flipped: v.isFlipped ? v.bounds.height : nil, on: r) }
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + n + ".png")) } else { print("missed", n) } }
        @MainActor func film(_ n: String, _ count: Int, _ gap: Double) async { for i in 0..<count { await snap(String(format: "%@-%02d", n, i), gap) } }
        let set = { (k: String, v: Any) in UserDefaults.standard.set(v, forKey: k) }, t = lib.lessons["15.401/part-i-of-present-value-relations"]!
        w.ignoresMouseEvents = true; w.setContentSize(NSSize(width: 1440, height: 860)); await rest(1.5); await snap("side")
        if let f = UserDefaults.standard.string(forKey: "pen"), let paper = Tour.paper, let ink = try? JSONDecoder().decode([[[Double]]].self, from: Data(contentsOf: URL(fileURLWithPath: f))) {      // the writing pad everywhere it appears
            @MainActor func put(_ d: InkDoc, _ i: Int, _ s: [InkStroke]) { d.change(i, from: d.pages[i], to: d.pages[i] + s); d.sheet?.needsRedraw() }
            func line(_ s: [[Double]], _ c: Int, _ k: Float = 1) -> InkStroke { InkStroke(marker: false, color: c, pts: s.map { SIMD3(Float($0[0]), Float($0[1]), Float(0.9 + 1.5 * $0[2]) * k) }) }
            set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); set("tab", "Write"); lib.route = .lesson(t.id); await snap("pad-lesson-empty", 2); let d = paper.ink(lesson: t); for s in ink { put(d, 0, [line(s, 1)]) }; put(d, 0, [InkStroke(marker: true, color: 0, pts: [SIMD3(85, 143, 13), SIMD3(330, 143, 13)])]); await snap("pad-lesson", 1.3)
            paper.show(d); await snap("pad-page", 1.8); paper.read(d, latex: true); for _ in 0..<40 where paper.job != nil { await rest(0.5) }; await snap("pad-read", 2); for x in [900, 1180] { w.setContentSize(NSSize(width: x, height: 640)); await snap("pad-page-\(x)", 1.2) }; lib.route = .lesson(t.id); await snap("pad-lesson-1180", 1.5); w.setContentSize(NSSize(width: 900, height: 640)); await snap("pad-lesson-900", 1.2); w.setContentSize(NSSize(width: 1440, height: 860))
            set("tab", "Transcript"); Tour.mark?.on = true; await rest(0.8); if let m = Tour.mark?.doc { let sz = m.size(0), at = { (x: Double, y: Double, w: Double) in sz.height > sz.width ? SIMD3(Float(sz.width - y), Float(x), Float(w)) : SIMD3(Float(x), Float(y), Float(w)) }, ring = (0...60).map { k -> SIMD3<Float> in let a = Double(k) / 60 * 6.6; return at(330 + 165 * cos(a), 232 + 32 * sin(a), 1.7 + 0.8 * sin(a * 2)) }; m.change(0, from: [], to: [InkStroke(marker: false, color: 2, pts: ring), InkStroke(marker: true, color: 0, pts: [at(205, 402, 15), at(590, 402, 15)])]); m.redraw?(0) }; await snap("mark", 1.5)
            set("theme", "paper"); await snap("mark-paper", 1); set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); w.setContentSize(NSSize(width: 900, height: 640)); await snap("mark-900", 1.2); paper.write(); lib.route = .notes; w.setContentSize(NSSize(width: 1440, height: 860)); await snap("pad-new", 1.5); print("tour done"); exit(0)
        }
        if UserDefaults.standard.bool(forKey: "found") {
            set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); for _ in 0..<60 where !lib.searchReady { await rest(0.1) }; lib.route = .home; await snap("bar-home", 1.5); lib.query = "arbitrage"; await snap("found-all", 2); w.setContentSize(NSSize(width: 900, height: 640)); await snap("found-900", 1.2); w.setContentSize(NSSize(width: 1440, height: 860)); lib.query = "put call parity binomial"; await snap("found-few", 1.5); lib.query = ""
            lib.route = .course("15.401"); await snap("bar-course", 1.5); lib.query = "hedging"; await snap("found-course", 1.8); lib.query = ""; lib.wantNotes = true; await snap("bar-course-notes", 1.5); lib.route = .course("15.402"); await rest(0.8); lib.wantNotes = true; await snap("notes-empty", 1.5); lib.route = .lesson(t.id); await snap("bar-lesson", 2); lib.query = "interest"; await snap("found-lesson", 1.5); lib.query = ""; lib.route = .notes; lib.query = "exam"; await snap("bar-notes", 1.5); lib.query = ""; lib.route = .work; lib.query = "midterm"; await snap("bar-work", 1.5); lib.query = ""; lib.route = .store; await snap("bar-store", 2.5); print("tour done"); exit(0)
        }
        if UserDefaults.standard.bool(forKey: "looks") {
            set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); lib.route = .course("15.401"); await snap("head-course", 1.8); @MainActor func side(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView, s.convert(s.bounds, to: nil).minX < 30, s.bounds.width < 460, s.bounds.height > 300 { return s }; for u in v.subviews { if let s = side(u) { return s } }; return nil }
            if let s = side(w.contentView!.superview!) { s.contentView.scroll(to: NSPoint(x: 0, y: s.contentView.bounds.minY + 205)); s.reflectScrolledClipView(s.contentView) }; await snap("side-scrolled", 1)
            lib.route = .lesson(t.id); set("tab", "Transcript"); await snap("head-lesson", 2); lib.route = .work; await snap("head-work", 1.2); lib.route = .calendar; await snap("head-calendar", 1.2); lib.route = .store; await snap("head-store", 2)
            lib.route = .course("15.401"); Zoom.set(1.36); await snap("zoom-course", 1.5); lib.route = .lesson(t.id); await snap("zoom-lesson", 1.6); lib.route = .home; await snap("zoom-home", 1.3); w.setContentSize(NSSize(width: 1000, height: 680)); await snap("zoom-home-1000", 1.2); lib.route = .lesson(t.id); await snap("zoom-lesson-1000", 1.4); Zoom.set(0.85); await snap("zoom-small", 1); Zoom.set(1); w.setContentSize(NSSize(width: 1440, height: 860))
            if let paper = Tour.paper, let n = vault.notes.first(where: { $0.title == "Part I of Present Value Relations" }) {
                w.setContentSize(NSSize(width: 1440, height: 860)); vault.selected = n.path; set("noteView", "Source"); lib.route = .notes; for _ in 0..<80 { await rest(0.2); if paper.building == nil, FileManager.default.fileExists(atPath: n.pdf.path) { break } }; await rest(1.5)
                if let m = Tour.mark, let d = m.doc { m.on = true; d.change(0, from: [], to: [InkStroke(marker: false, color: 2, pts: (0...50).map { k in let a = Double(k) / 50 * 6.6; return SIMD3(Float(300 + 150 * cos(a)), Float(165 + 26 * sin(a)), 2) }), InkStroke(marker: true, color: 0, pts: [SIMD3(80, 128, 13), SIMD3(300, 128, 13)])]); m.redraw(0); await snap("ink", 1.5)
                    print("   fresh ink warns:", !m.stale.isEmpty); paper.compile(n); await rest(3); print("   same text recompiled warns:", !m.stale.isEmpty); let s = try! String(contentsOf: n.md, encoding: .utf8); try! s.replacingOccurrences(of: "## Present value", with: "## A completely different opening\n\nSeveral new paragraphs push everything down the page.\n\nAnother one about bonds and duration.\n\nAnd a third about options.\n\n## Present value").write(to: n.md, atomically: true, encoding: .utf8); await rest(0.6); paper.compile(n); await rest(3.2); print("   changed text warns:", m.stale); await snap("ink-stale", 1); w.setContentSize(NSSize(width: 900, height: 640)); await snap("ink-stale-900", 1); w.setContentSize(NSSize(width: 1440, height: 860)); m.accept(); print("   after ticking:", m.stale, "ink kept:", m.doc?.pages[0].count ?? -1); paper.compile(n); await rest(3); print("   recompiled again warns:", !m.stale.isEmpty); await snap("ink-fine", 0.5); let out = FileManager.default.temporaryDirectory.appendingPathComponent("ink.pdf"); print("   saved with ink:", Markup.burn(n.pdf, m.doc?.pages ?? [], out)) } else { print("   no pad on the PDF") }
            }
            lib.route = .home; lib.route = .course("15.401"); await rest(0.6); @MainActor func sc(_ x: Double, _ y: Double, _ ph: CGScrollPhase) -> NSEvent { let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)!; e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(ph.rawValue)); e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.location = .zero; return NSEvent(cgEvent: e)! }
            @MainActor func swipe(_ x: Double, _ y: Double, _ n: Int) async { _ = Swipe.shared.take(sc(0, 0, .began)); for _ in 0..<n { _ = Swipe.shared.take(sc(x, y, .changed)); await rest(0.01) }; if n > 9 { await snap("swipe", 0.05) }; _ = Swipe.shared.take(sc(0, 0, .ended)); await rest(0.5) }
            await swipe(3, 0, 8); print("   a small nudge stays:", lib.route == .course("15.401")); await swipe(2, 14, 12); print("   scrolling down stays:", lib.route == .course("15.401")); await swipe(14, 1, 11); print("   right goes back:", lib.route == .home); await swipe(-14, 1, 11); print("   left goes forward:", lib.route == .course("15.401"))
            print("tour done"); exit(0)
        }
        if UserDefaults.standard.bool(forKey: "lock") {      // a course's own notes, and the lock
            set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); set("noteView", "Edit"); set("noteGroup", "Course"); lib.route = .course("15.401"); await snap("course", 1.8); vault.selected = vault.notes.first { lib.course(of: $0)?.id == "15.401" }?.path; lib.wantNotes = true; await rest(1); print("   editor:", (try? await editor.web.evaluateJavaScript("(() => { const m = document.querySelector('.milkdown'), p = document.querySelector('.ProseMirror'); return [m && getComputedStyle(m).opacity, p && p.innerText.slice(0, 40), p && Math.round(p.getBoundingClientRect().top), innerWidth, innerHeight, document.visibilityState, document.querySelectorAll('.page').length].join(' | ') })()")) ?? "?", editor.web.frame, w.occlusionState.contains(.visible)); await snap("note-course", 2); w.setContentSize(NSSize(width: 900, height: 640)); await snap("note-course-900", 1.2); lib.route = .home; lib.route = .course("15.401"); await snap("course-900", 1.5); w.setContentSize(NSSize(width: 1440, height: 860))
            focus.start(.work); lib.route = .home; await snap("lock-home", 1.5); lib.route = .course("15.402"); await snap("lock-knock", 1); lib.route = .work; await snap("lock-work", 1.5); set("theme", "paper"); lib.route = .home; lib.route = .store; await snap("lock-paper", 1.2); focus.stop(); await snap("unlocked", 1.2); print("tour done"); exit(0)
        }
        if UserDefaults.standard.bool(forKey: "panes") {      // drag every divider with real mouse events, timing each step
            w.ignoresMouseEvents = false; func all(_ v: NSView) -> [GripView] { (v as? GripView).map { [$0] } ?? v.subviews.flatMap(all) }
            @MainActor func pull(_ g: GripView, _ by: Double, _ n: Int, _ name: String) async -> (Double, Double) {
                let from = g.convert(NSPoint(x: g.bounds.midX, y: g.bounds.midY), to: nil); func ev(_ t: NSEvent.EventType, _ d: Double) -> NSEvent { NSEvent.mouseEvent(with: t, location: g.tall ? NSPoint(x: from.x + d, y: from.y) : NSPoint(x: from.x, y: from.y - d), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                let hit = w.contentView!.superview!.hitTest(from); print("   \(name): grip \(Int(g.frame.width))x\(Int(g.frame.height)), on top:", hit === g); g.mouseDown(with: ev(.leftMouseDown, 0)); var T: [Double] = []
                for i in 1...n { let t = CFAbsoluteTimeGetCurrent(); g.mouseDragged(with: ev(.leftMouseDragged, by * Double(i) / Double(n))); await Task.yield(); w.contentView?.layoutSubtreeIfNeeded(); w.displayIfNeeded(); CATransaction.flush(); T.append((CFAbsoluteTimeGetCurrent() - t) * 1000); try? await Task.sleep(for: .milliseconds(6)); if i == n / 2 { await snap("mid-" + name, 0) } }
                g.mouseUp(with: ev(.leftMouseUp, by)); T.sort(); return (T[T.count / 2], T[T.count * 95 / 100])
            }
            set("tab", "Transcript"); set("split-video", 0.5); set("videoHeight", 0.0); lib.route = .lesson(t.id); await rest(2.5)
            for smooth in [false, true] { PaneDrag.smooth = smooth; set("split-video", 0.5); await rest(0.6); if let g = all(w.contentView!.superview!).first(where: { $0.tall && $0.bounds.width > 9.5 }) { let (m, p) = await pull(g, -170, 50, smooth ? "pdf" : "pdf-old"); print(String(format: "   %@: %.1f ms a step, worst %.1f", smooth ? "new" : "old", m, p)) }; await snap(smooth ? "after-pdf" : "after-old", 0.7) }
            if let g = all(w.contentView!.superview!).first(where: { !$0.tall }) { let (m, p) = await pull(g, -170, 40, "video"); print(String(format: "   video: %.1f ms, worst %.1f", m, p)) } else { print("   no video divider") }; await snap("after-video", 0.7)
            if let g = all(w.contentView!.superview!).first(where: { $0.tall && $0.bounds.width < 9.5 }) { let (m, p) = await pull(g, -50, 30, "sidebar"); print(String(format: "   sidebar: %.1f ms, worst %.1f", m, p)) } else { print("   no sidebar grip") }; await snap("after-sidebar", 0.7)
            set("split-video", 0.5); set("videoHeight", 0.0); print("tour done"); exit(0)
        }
        if let f = UserDefaults.standard.string(forKey: "merged"), let paper = Tour.paper {      // the Notes page with every kind of note
            set("noteView", "Edit"); set("noteGroup", "Course"); lib.route = .notes; await snap("empty", 1.6); set("readLatex", false); set("readPictures", true); paper.add([URL(fileURLWithPath: f)]); for i in 0..<70 where paper.job != nil { await rest(1); if i == 3 { await snap("reading", 0) } }; await rest(0.8)
            if let n = vault.notes.first(where: { $0.path == vault.selected }) { vault.classify(n, ["type": "Research Paper", "tags": "courseware,detectors,cdznte", "course": "Finance Theory I"]) }; await snap("note-done", 2); print("   editor holds the new note:", editor.shows(vault.selected ?? ""), ((try? await editor.web.evaluateJavaScript("note.text()")) as? String ?? "").hasPrefix("# Investigation")); set("noteView", "Edit"); await snap("note-edit", 1.5); set("noteView", "Source"); await snap("source", 4); set("noteView", "PDF"); await snap("pdf", 1.5)
            for x in [900, 1180] { w.setContentSize(NSSize(width: x, height: 620)); set("noteView", "Source"); await snap("small-\(x)", 1.5) }; w.setContentSize(NSSize(width: 1440, height: 860)); set("theme", "paper"); await snap("look-paper", 1.2); set("theme", "ember"); await snap("look-ember", 1.2); set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon")
            if let n = vault.notes.first(where: { $0.path == vault.selected }) { paper.convert(n) { set("noteView", "Edit") }; await rest(6); await snap("latex", 1) }; set("noteGroup", "Type"); await snap("by-type", 1); lib.query = "photoelectron"; await snap("found", 1.5); lib.query = ""; set("tab", "Notes"); lib.route = .lesson(t.id); await snap("note-lesson", 2); print("tour done"); exit(0)
        }
        if UserDefaults.standard.bool(forKey: "short") {      // every page at the smallest window size, and whether its contents fit
            set("theme", "neon"); set("tab", "Notes"); lib.route = .store; await rest(2.5)
            func widest(_ v: NSView) -> Double { guard !v.isHidden else { return 0 }; return max(v.convert(v.bounds, to: nil).maxX, v is NSScrollView || v is WKWebView ? 0 : v.subviews.map(widest).max() ?? 0) }
            if UserDefaults.standard.bool(forKey: "blank") {
                for x in [1180, 900, 1440] { w.setContentSize(NSSize(width: x, height: 760)); for k in 0..<3 { lib.route = .home; await rest(0.7); let t0 = Date(); lib.route = .lesson(t.id); for m in [0.35, 0.8, 1.5] { await snap("blank-\(x)-\(k)-\(m)", m); print(x, k, m, "after", String(format: "%.2f", Date().timeIntervalSince(t0)), "visible", w.occlusionState.contains(.visible)) } } }
                print("tour done"); exit(0)
            }
            for (x, y) in [(900, 600), (1180, 760)] {
                w.setContentSize(NSSize(width: x, height: y))
                let stops: [(String, Route)] = [("store", .store), ("home", .home), ("calendar", .calendar), ("notes", .notes), ("cards", .cards), ("work", .work), ("bookmarks", .bookmarks), ("together", .together), ("course", .course("15.401")), ("lesson", .lesson(t.id)), ("document", .lesson("15.402/class-1")), ("offline", .page(lib.courses[0].pages[0]))]
                for (n, r) in stops { lib.route = r; await snap("\(n)-\(x)", 1.1); let over = widest(w.contentView!) - Double(x); print(n, x, over > 1 ? "SPILLS by \(Int(over))" : "fits") }
            }
            print("tour done"); exit(0)
        }
        for th in Theme.all { set("theme", th.id); await snap("theme-" + th.id, 0.9) }
        set("theme", UserDefaults.standard.string(forKey: "look") ?? "neon"); await snap("home")
        lib.route = .store; await snap("store", 3); store.text = "stochastic"; await snap("store2", 3)
        lib.route = .course("15.401"); await snap("course"); lib.route = .course("6.041SC"); await snap("course2"); lib.route = .course("15.402"); await snap("course3"); lib.route = .page(lib.courses[0].pages[0]); await snap("offline", 1.6)
        set("tab", "Transcript"); lib.open(t.id, Target(time: 3380)); await film("lesson", 10, 0.5); player.seek(3436); await film("jump", 4, 0.5)
        lib.query = "black scholes"; await snap("search", 1.5); lib.query = ""
        set("tab", "Notes"); await film("notelesson", 2, 1.2); player.stop(); lib.route = .notes; vault.selected = vault.notes.first { $0.lesson == t.id }?.path; await snap("notes", 1.8)
        set("cardsSheet", false); lib.route = .cards; await snap("cards", 1.6); set("cardsSheet", true); await snap("sheet", 1.2); set("cardsSheet", false)
        deck.editing = deck.cards.first { $0.formula }; await snap("cardedit", 1.6); deck.editing = nil; await rest(0.6)
        lib.route = .work; await snap("work"); lib.route = .bookmarks; await snap("bookmarks"); lib.route = .calendar; await snap("calendar"); set("calendarWeeks", true); await snap("week"); set("calendarWeeks", false)
        lib.route = .together; await snap("together"); lib.open(t.id, Target(time: 3380)); lib.presenting = true; await film("present", 6, 0.5); lib.presenting = false; player.stop()
        let friend = Room(), fl = Library(), fp = Player(); friend.lib = fl; friend.player = fp; room.start("You"); for _ in 0..<100 where room.phase != .live { await rest(0.1) }; friend.join(room.code, "Asha"); for _ in 0..<100 where room.people.isEmpty { await rest(0.1) }
        lib.route = .together; await snap("room", 1.5); friend.leave(); room.leave()
        lib.route = .home; focus.start(.work); await film("focus", 5, 1); focus.stop()
        print("tour done"); exit(0)
    }
}

/// A picture of the "Who's studying?" window, for checking its looks.
@MainActor func whoShot() {
    Task { @MainActor in try? await Task.sleep(for: .seconds(2)); guard let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { exit(1) }; typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let i = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Grab.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: UserDefaults.standard.string(forKey: "whoshot")!)) }; exit(0) }
}
