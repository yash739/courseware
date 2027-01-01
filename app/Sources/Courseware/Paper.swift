import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// Turning pages into text: pad ink, photos, scans and PDFs become Markdown or LaTeX on this Mac, with their pictures. Also makes the
// typeset PDF of any note, and converts between the two. The work is done by tools/handwriting/transcribe.py.

@MainActor final class Paper: ObservableObject {
    struct Job: Equatable { var path, title, status: String; var progress: Double? }
    @Published private(set) var job: Job?                    // pages being read now
    @Published private(set) var building: String?            // a PDF being made again after an edit
    @Published private(set) var faults: [String: String] = [:]
    @Published var remarks: [String: String] = [:]
    @Published var problem: String?
    @Published private(set) var versions: [String: Int] = [:]                 // goes up with each new PDF, so the page reloads it
    weak var lib: Library?
    let vault: Vault
    private var reader: Process?, next: (() -> Void)?, waiting: [([URL], String?, Course?)] = []
    nonisolated static let tools = Library.root.appendingPathComponent("tools/handwriting")
    nonisolated static var installed: Bool { ["env/bin/python", "pandoc", "models/hub/models--mlx-community--GLM-OCR-8bit", "models/hub/models--HashNuke--pp-doclayout-v3-mlx"].allSatisfy { FileManager.default.fileExists(atPath: tools.appendingPathComponent($0).path) } }
    static private(set) var active = false
    static weak var shared: Paper?
    init(_ v: Vault) { vault = v; Self.shared = self }

    // MARK: uploads

    static let kinds: [UTType] = [.image, .pdf], texts: [UTType] = [UTType(filenameExtension: "md")!, UTType(filenameExtension: "tex")!, .plainText, UTType(filenameExtension: "coursenote")!]
    /// Choose photos, scans or PDFs to turn into one note, or notes that are already text.
    func choose(lesson: String? = nil, course: Course? = nil) {
        let p = NSOpenPanel(); p.allowedContentTypes = Self.kinds + Self.texts; p.allowsMultipleSelection = true; p.message = "Choose photos, scans or a PDF to turn into notes. Markdown, LaTeX and shared Courseware notes come in as they are."; p.prompt = "Add"
        if p.runModal() == .OK { take(p.urls, lesson: lesson, course: course) }
    }
    func take(_ u: [URL], lesson: String? = nil, course: Course? = nil) {
        let text = u.filter { ["md", "markdown", "tex", "txt", "coursenote"].contains($0.pathExtension.lowercased()) }; if !text.isEmpty { bring(text, lesson: lesson, course: course) }
        add(u.filter { f in UTType(filenameExtension: f.pathExtension).map { $0.conforms(to: .image) || $0.conforms(to: .pdf) } ?? false }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }, lesson: lesson, course: course)
    }
    func add(_ files: [URL], lesson: String? = nil, course: Course? = nil) {
        guard !files.isEmpty else { return }; if job != nil { waiting.append((files, lesson, course)); return }; guard Self.installed else { problem = "Reading pages needs a one-time download first."; if case .course = lib?.route {} else { lib?.route = .notes }; return }
        let l = lesson.flatMap { lib?.lessons[$0] }, c = lesson.flatMap { lib?.courseOf[$0] } ?? course, first = files[0].deletingPathExtension().lastPathComponent
        let camera = first.range(of: "^(IMG|DSC|Scan|Photo|image|Screenshot|PXL|signal)[-_ ]?\\d*", options: [.regularExpression, .caseInsensitive]) != nil
        let base = Vault.place(c?.title, l.map { $0.title + " (pages)" } ?? (camera ? "Notes from \(Date().formatted(.dateTime.day().month(.wide)))" : first)); begin(base)
        Task {
            guard await Task.detached(priority: .userInitiated, operation: { Self.merge(files, Vault.url(base + " (original).pdf")) }).value else { finish("Those files couldn't be opened as pages."); return }
            front(base, l, c, kind: files.contains { $0.pathExtension.lowercased() == "pdf" } && l == nil ? "Reading" : nil); transcribe(base, sub: c?.title ?? "", pages: nil, temp: nil, latex: nil)
        }
    }
    /// The note's page in the vault, made before its text so the original is safe whatever happens next.
    private func front(_ base: String, _ l: Lesson?, _ c: Course?, kind: String? = nil) {
        let f = Vault.edit("", ["courseware": "paper", "lesson": l?.id, "course": c?.title, "source": l.map { Library.link($0.id, nil) }, "type": kind, "tags": "courseware"]); try? FileManager.default.createDirectory(at: Vault.url(base).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (f + Vault.cover(base, false)).write(to: Vault.url(base + ".md"), atomically: true, encoding: .utf8); vault.selected = base + ".md"; vault.reindex()
    }
    private func begin(_ base: String) { problem = nil; Self.active = true; withAnimation(Ease.swap) { job = Job(path: base + ".md", title: (base as NSString).lastPathComponent, status: "Opening the pages") } }
    /// Reads a note again from its pages: the pad's ink, or the photos, scan or PDF.
    func again(_ n: Note, latex: Bool?) {
        guard job == nil else { return }; if n.written { return read(ink(n), latex: latex) }
        let base = (n.path as NSString).deletingPathExtension; begin(base); transcribe(base, sub: n.course ?? "", pages: nil, temp: nil, latex: latex)
    }
    private func transcribe(_ base: String, sub: String, pages: [String]?, temp: URL?, latex: Bool?) {
        let d = UserDefaults.standard, path = base + ".md", title = (base as NSString).lastPathComponent, tex = latex ?? d.bool(forKey: "readLatex"), dir = Vault.url(base).deletingLastPathComponent(), fm = FileManager.default; remarks[path] = nil
        var o: [String: Any] = ["dir": dir.path, "title": title, "sub": sub, "format": tex ? "tex" : "md", "figures": d.object(forKey: "readPictures") as? Bool ?? true, "whole": d.bool(forKey: "readWholePage"), "look": d.bool(forKey: "readClean") ? "clean" : "asis", "width": d.object(forKey: "readWidth") as? Double ?? 0.8]
        o["pdf"] = Vault.url(base + " (original).pdf").path; if let pages { o["pages"] = pages }
        let json = String(data: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), encoding: .utf8) ?? "{}", before = try? fm.attributesOfItem(atPath: Vault.url(base + ".tex").path)[.modificationDate] as? Date; var wrong: String?
        run(["read", json]) { [weak self] kind, what in
            guard let self else { return }
            switch kind { case "status": self.job?.status = what; case "progress": self.job?.progress = Double(what); case "note": self.remarks[path] = (self.remarks[path].map { $0 + " " } ?? "") + what; case "error": wrong = what; default: break }
        } done: { [weak self] stopped in
            if let temp { try? fm.removeItem(at: temp) }; guard let self else { return }
            let fresh = Vault.url(base + ".md.new"), f = Vault.split((try? String(contentsOf: Vault.url(path), encoding: .utf8)) ?? "").0
            if tex, let now = try? fm.attributesOfItem(atPath: Vault.url(base + ".tex").path)[.modificationDate] as? Date, now != before { try? (Vault.edit(f, ["courseware": "paper"]) + Vault.cover(base, true)).write(to: Vault.url(path), atomically: true, encoding: .utf8); self.settle(path) }
            else if !tex, let body = try? String(contentsOf: fresh, encoding: .utf8) { try? (Vault.edit(f, ["courseware": nil]) + body).write(to: Vault.url(path), atomically: true, encoding: .utf8); for e in [".tex", ".pdf"] { try? fm.removeItem(at: Vault.url(base + e)) }; self.settle(path) }
            try? fm.removeItem(at: fresh); self.finish(stopped ? nil : wrong)
        }
    }
    private func settle(_ path: String) { versions[path, default: 0] += 1; faults[path] = nil; vault.selected = path; UserDefaults.standard.set("Original", forKey: "noteView") }
    private func finish(_ p: String?) { problem = p; Self.active = false; reader = nil; withAnimation(Ease.swap) { job = nil }; vault.reindex(); if !waiting.isEmpty { let (f, l, c) = waiting.removeFirst(); add(f, lesson: l, course: c) } }
    func stop() { reader?.terminate() }
    /// Puts every page into one PDF, which is kept as the original.
    nonisolated private static func merge(_ files: [URL], _ to: URL) -> Bool {
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); let all = PDFDocument()
        for f in files {
            if let d = PDFDocument(url: f) { for i in 0..<d.pageCount { if let p = d.page(at: i) { all.insert(p.copy() as? PDFPage ?? p, at: all.pageCount) } } }
            else if let s = CGImageSourceCreateWithURL(f as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2800, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {      // turned the right way up
                let w = 595.0, h = w * Double(i.height) / Double(i.width); if let p = PDFPage(image: NSImage(cgImage: i, size: NSSize(width: w, height: h))) { all.insert(p, at: all.pageCount) }
            }
        }
        return all.pageCount > 0 && all.write(to: to)
    }

    // MARK: the writing pad

    private var open: InkDoc?
    /// The ink of a note. Only one is open at a time; opening another saves the last.
    func ink(_ n: Note) -> InkDoc { pad((n.path as NSString).deletingPathExtension, n.lesson) }
    private func pad(_ base: String, _ lesson: String?) -> InkDoc {
        if let d = open, d.base == base { return d }; open?.flush(); let d = InkDoc(base, lesson: lesson)
        d.saved = { [weak self, weak d] in guard let self, let d else { return }; if !FileManager.default.fileExists(atPath: Vault.url(d.base + ".md").path) { let was = self.vault.selected; self.front(d.base, d.lesson.flatMap { self.lib?.lessons[$0] }, d.lesson.flatMap { self.lib?.courseOf[$0] }); if self.lib?.route != .notes { self.vault.selected = was } } else { self.vault.reindex() } }; open = d; return d
    }
    /// The pad beside a lecture: what you last wrote for it, or a new one that's kept once there's ink on it.
    func ink(lesson l: Lesson) -> InkDoc { if let d = open, d.lesson == l.id { return d }; return vault.notes.first { $0.written && $0.lesson == l.id }.map(ink) ?? pad(Vault.place(lib?.courseOf[l.id]?.title, l.title + " (handwritten)"), l.id) }
    func write(_ c: Course? = nil) { let base = Vault.place(c?.title, "Handwriting, \(Date().formatted(.dateTime.day().month(.wide)))"), d = pad(base, nil); front(base, nil, c); d.start(); UserDefaults.standard.set("Pad", forKey: "noteView") }
    func show(_ d: InkDoc) { d.flush(); UserDefaults.standard.set("Pad", forKey: "noteView"); vault.selected = d.base + ".md"; lib?.route = .notes; vault.reindex() }
    func read(_ d: InkDoc, latex: Bool? = nil) {
        guard job == nil else { return }; d.flush(); let pages = d.pages, temp = FileManager.default.temporaryDirectory.appendingPathComponent("paper-" + UUID().uuidString), sub = d.lesson.flatMap { lib?.courseOf[$0]?.title } ?? ""
        begin(d.base); vault.selected = d.base + ".md"; if case .course = lib?.route {} else { lib?.route = .notes }
        Task { let p = await Task.detached(priority: .userInitiated) { InkDoc.pictures(pages, temp) }.value; if p.isEmpty { finish("There's no pen writing on these pages to read.") } else { transcribe(d.base, sub: sub, pages: p, temp: temp, latex: latex) } }
    }
    func flush() { open?.flush() }
    /// Lets go of a note's ink before it's moved or thrown away.
    func release(_ n: Note, keep: Bool) { if let d = open, d.base + ".md" == n.path { keep ? d.flush() : d.drop(); open = nil } }
    func rename(_ n: Note, _ name: String) { guard job?.path != n.path, building != n.path else { return }; release(n, keep: true); vault.rename(n, name) }
    func trash(_ n: Note) { if job?.path == n.path { stop() }; release(n, keep: false); vault.trash(n) }

    // MARK: text and PDFs

    /// Saves LaTeX and makes its PDF again. A mistake leaves the last good PDF in place.
    func save(_ n: Note, _ tex: String, build: Bool = true) { guard (try? tex.write(to: n.tex, atomically: true, encoding: .utf8)) != nil else { faults[n.path] = "The LaTeX couldn't be saved."; return }; if build { compile(n) } }
    /// Makes a note's PDF. If one is being made, it's done again afterwards with the latest text.
    func compile(_ n: Note) {
        guard Self.installed else { faults[n.path] = "Making PDFs needs a one-time download first"; return }; if building != nil { next = { [weak self] in self?.compile(n) }; return }
        building = n.path; var fault: String?, said: String?
        run(n.latex ? ["build", n.tex.path] : ["pdf", n.md.path, n.pdf.path, Vault.root.path]) { k, w in if k == "error" { fault = w } else if k == "note" { said = w } } done: { [weak self] _ in
            guard let self else { return }; self.building = nil; self.faults[n.path] = fault; if fault == nil { self.remarks[n.path] = said; self.versions[n.path, default: 0] += 1 }; let f = self.next; self.next = nil; f?()
        }
    }
    /// Whether a Markdown note's PDF is older than its text.
    nonisolated static func stale(_ n: Note) -> Bool { let d = { (u: URL) in (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? nil }; guard let p = d(n.pdf) else { return true }; return d(n.latex ? n.tex : n.md).map { $0 > p } ?? false }
    /// Markdown to LaTeX, or back. The text it had is kept beside it, so the change can be undone.
    func convert(_ n: Note, done: @escaping () -> Void = {}) {
        guard job == nil, building == nil else { return }; release(n, keep: true); let fm = FileManager.default; var base = (n.path as NSString).deletingPathExtension
        if !n.own { let here = (n.folder.isEmpty ? "" : n.folder + "/") + n.title, to = fm.fileExists(atPath: Vault.url(here).path) ? Vault.place(n.course, n.title) : here + "/" + n.title; guard (try? fm.createDirectory(at: Vault.url(to).deletingLastPathComponent(), withIntermediateDirectories: true)) != nil, (try? fm.moveItem(at: n.md, to: Vault.url(to + ".md"))) != nil, fm.fileExists(atPath: n.marks.path) == false || (try? fm.moveItem(at: n.marks, to: Vault.url(to + " (on the PDF).ink"))) != nil else { problem = "The note couldn't be moved into its own folder."; return }; base = to }
        let md = Vault.url(base + ".md"), tex = Vault.url(base + ".tex"), dir = md.deletingLastPathComponent(), path = base + ".md", out = n.latex ? dir.appendingPathComponent(".converted.md") : tex; building = path; var fault: String?
        try? fm.removeItem(at: dir.appendingPathComponent(".before.md")); try? fm.removeItem(at: dir.appendingPathComponent(".before.tex")); try? fm.copyItem(at: md, to: dir.appendingPathComponent(".before.md")); if n.latex { try? fm.copyItem(at: tex, to: dir.appendingPathComponent(".before.tex")) }
        run(["convert", (n.latex ? tex : md).path, out.path, Vault.root.path]) { k, w in if k == "error" { fault = w } } done: { [weak self] _ in
            guard let self else { return }; self.building = nil; let f = Vault.split((try? String(contentsOf: md, encoding: .utf8)) ?? "").0
            if n.latex { if fault == nil, let b = try? String(contentsOf: out, encoding: .utf8) { try? (Vault.edit(f, ["courseware": nil]) + b).write(to: md, atomically: true, encoding: .utf8); for e in [".tex", ".pdf"] { try? fm.removeItem(at: Vault.url(base + e)) } }; try? fm.removeItem(at: out) }
            else if fault == nil { try? (Vault.edit(f, ["courseware": "paper"]) + Vault.cover(base, true)).write(to: md, atomically: true, encoding: .utf8) } else { try? fm.removeItem(at: tex) }
            self.problem = fault.map { "The note couldn't be converted: " + $0 }; self.faults[path] = nil; self.versions[path, default: 0] += 1; self.vault.selected = path; self.vault.reindex(); Editor.shared?.refresh(); done()
        }
    }
    func canUndoConversion(_ n: Note) -> Bool { n.own && FileManager.default.fileExists(atPath: Vault.url(n.folder + "/.before.md").path) }
    func undoConversion(_ n: Note) {
        let fm = FileManager.default, dir = Vault.url(n.folder), a = dir.appendingPathComponent(".before.md"), b = dir.appendingPathComponent(".before.tex"); guard let old = try? Data(contentsOf: a) else { return }; let was = try? Data(contentsOf: b)
        for u in [n.tex, Vault.url((n.path as NSString).deletingPathExtension + ".pdf")] { try? fm.removeItem(at: u) }; try? old.write(to: n.md, options: .atomic); if let was { try? was.write(to: n.tex, options: .atomic) }; try? fm.removeItem(at: a); try? fm.removeItem(at: b); versions[n.path, default: 0] += 1; vault.reindex(); Editor.shared?.refresh()
        if was != nil { Task { try? await Task.sleep(for: .milliseconds(400)); if let m = vault.notes.first(where: { $0.path == n.path }) { compile(m) } } }
    }
    func newLatex() {
        let base = Vault.place(nil, "Untitled"); front(base, nil, nil); let t = "\\documentclass[11pt]{article}\n\\usepackage[a4paper, margin=24mm]{geometry}\n\\usepackage{amsmath, amssymb, graphicx}\n\\usepackage[skip=7pt, indent=0pt]{parskip}\n\\begin{document}\n\\section*{Untitled}\n\nWrite here: $e^{i\\pi} + 1 = 0$.\n\n\\end{document}\n"
        try? t.write(to: Vault.url(base + ".tex"), atomically: true, encoding: .utf8); let f = Vault.split((try? String(contentsOf: Vault.url(base + ".md"), encoding: .utf8)) ?? "").0; try? (f + Vault.cover(base, true)).write(to: Vault.url(base + ".md"), atomically: true, encoding: .utf8); UserDefaults.standard.set("Edit", forKey: "noteView"); vault.reindex()
    }
    private func run(_ args: [String], _ line: @escaping @MainActor (String, String) -> Void, done: @escaping @MainActor (Bool) -> Void) {
        let p = Process(), out = Pipe(); p.executableURL = Self.tools.appendingPathComponent("env/bin/python"); p.arguments = [Self.tools.appendingPathComponent("transcribe2.py").path] + args; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { line("error", "The reader couldn't start: \(error.localizedDescription)"); return done(false) }
        if args.first == "read" { reader = p }
        Task.detached { do { for try await l in out.fileHandleForReading.bytes.lines { let w = l.split(separator: " ", maxSplits: 1).map(String.init); if let k = w.first { await line(k, w.count > 1 ? w[1] : "") } } } catch {}; p.waitUntilExit(); let cut = p.terminationReason == .uncaughtSignal; await done(cut) }
    }
    /// The one-time download of the reader and its models.
    func setUp() {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [Self.tools.appendingPathComponent("setup.sh").path]; p.standardOutput = out; p.standardError = FileHandle.nullDevice; problem = nil; job = Job(path: "", title: "Setting up", status: "Starting")
        do { try p.run() } catch { job = nil; problem = error.localizedDescription; return }; Self.active = true
        Task { do { for try await l in out.fileHandleForReading.bytes.lines { if l.hasPrefix("status ") { job?.status = String(l.dropFirst(7)) } else if l.hasPrefix("error ") { problem = String(l.dropFirst(6)) } } } catch {}; job = nil; Self.active = false; if !Self.installed, problem == nil { problem = "The download didn't finish. Check your connection and try again." }; objectWillChange.send() }
    }
}

/// A PDF that stays where you were reading when a new version of it arrives.
struct PaperPDF: NSViewRepresentable {
    let url: URL, version: Int
    var mark: Markup?, note: Note?                           // lets you write on it
    func makeCoordinator() -> C { C() }
    final class C { var seen = -1; var url: URL?; weak var mark: Markup? }
    private func ground(_ c: Context) -> NSColor { c.environment.theme.side == nil ? .underPageBackgroundColor : NSColor(c.environment.theme.page) }
    func makeNSView(context: Context) -> PDFStage { let s = PDFStage(); s.pdf.alphaValue = 0; return s }
    func updateNSView(_ s: PDFStage, context: Context) {
        let v = s.pdf
        v.backgroundColor = ground(context); let c = context.coordinator; guard c.seen != version || c.url != url else { return }; let fresh = c.url != url; c.seen = version; c.url = url; c.mark = mark; let u = url
        Task { @MainActor [weak v] in
            let d = await Task.detached(priority: .userInitiated) { Opened(pdf: (try? Data(contentsOf: u)).flatMap(PDFDocument.init)) }.value; guard let v, let d = d.pdf else { return }
            let at = fresh ? nil : v.currentDestination, n = at?.page.flatMap { v.document?.index(for: $0) }, spot = at?.point
            if let mark, let note { mark.attach(v, d, note: note) }
            v.document = d; v.autoScales = true; if let n, let spot, let p = d.page(at: min(n, d.pageCount - 1)) { v.go(to: PDFDestination(page: p, at: spot)) }
            if v.alphaValue == 0 { NSAnimationContext.beginGrouping(); NSAnimationContext.current.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.3; v.animator().alphaValue = 1; NSAnimationContext.endGrouping() }
        }
    }
    static func dismantleNSView(_ s: PDFStage, coordinator: C) { coordinator.mark?.close() }
    private struct Opened: @unchecked Sendable { let pdf: PDFDocument? }
}

/// A plain code editor for LaTeX or Markdown: no smart quotes or autocorrect, with commands and maths picked out in colour.
struct TexEditor: NSViewRepresentable {
    @Binding var text: String
    let fault: Int?
    var markdown = false
    func makeCoordinator() -> C { C(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), t = s.documentView as! NSTextView; s.drawsBackground = false; t.drawsBackground = false; t.delegate = context.coordinator; t.isRichText = false; t.allowsUndo = true; t.usesFindBar = true; t.textContainerInset = NSSize(width: 10, height: 12)
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false; t.isAutomaticSpellingCorrectionEnabled = false; t.isContinuousSpellCheckingEnabled = false; t.font = C.font; return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let t = s.documentView as! NSTextView, c = context.coordinator; c.parent = self; c.tint = NSColor(context.environment.theme.glow ?? context.environment.theme.accent)
        if c.size != Zoom.k { c.size = Zoom.k; t.font = C.font; c.paint(t) }; if t.string != text { let first = t.string.isEmpty; t.string = text; c.paint(t); if first { Task { @MainActor in c.start(t) } } } else if c.shown != fault { c.paint(t) }
    }
    @MainActor final class C: NSObject, NSTextViewDelegate {
        static var font: NSFont { NSFont.monospacedSystemFont(ofSize: 12.5 * Zoom.k, weight: .regular) }; var size = Zoom.k
        var parent: TexEditor, tint = NSColor.controlAccentColor, shown: Int?
        init(_ p: TexEditor) { parent = p }
        /// Opens on the notes themselves, past the lines that only set up the page.
        func start(_ t: NSTextView) {
            let r = (t.string as NSString).range(of: "% ---- page 1"); guard r.location != NSNotFound, let l = t.layoutManager, let c = t.textContainer else { return }
            l.ensureLayout(for: c); let y = l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: c).minY; t.scroll(NSPoint(x: 0, y: y)); t.setSelectedRange(NSRange(location: NSMaxRange(r), length: 0))
        }
        func textDidChange(_ n: Notification) { guard let t = n.object as? NSTextView else { return }; parent.text = t.string; paint(t) }
        private static let marks: [(NSRegularExpression, Int)] = [("(?m)^#{1,6} .*$", 2), ("(?<!\\\\)\\$[^$\\n]+\\$", 1), ("(?s)\\$\\$.*?\\$\\$", 1), ("!?\\[[^\\]\\n]*\\]\\([^)\\n]*\\)", 3), ("(?m)^\\s*([-*+]|\\d+[.)]|>)(?= )", 2), ("\\*\\*[^*\\n]+\\*\\*|`[^`\\n]+`", 2)].map { (try! NSRegularExpression(pattern: $0), $1) }
        private static let rules: [(NSRegularExpression, Int)] = [("(?<!\\\\)\\$[^$\\n]*(?<!\\\\)\\$", 1), ("(?s)(?<!\\\\)\\\\\\[.*?\\\\\\]", 1), ("\\\\[a-zA-Z]+\\*?|\\\\.", 2), ("(?m)(?<!\\\\)%.*$", 3)].map { (try! NSRegularExpression(pattern: $0), $1) }
        func paint(_ t: NSTextView) {
            guard let s = t.textStorage else { return }; let all = NSRange(location: 0, length: s.length), str = s.string; shown = parent.fault
            s.beginEditing(); s.setAttributes([.font: Self.font, .foregroundColor: NSColor.labelColor], range: all)
            for (r, k) in parent.markdown ? Self.marks : Self.rules { r.enumerateMatches(in: str, range: all) { m, _, _ in if let m { s.addAttribute(.foregroundColor, value: k == 1 ? NSColor.labelColor.blended(withFraction: 0.45, of: self.tint) ?? self.tint : k == 2 ? self.tint : NSColor.tertiaryLabelColor, range: m.range) } } }
            if let f = parent.fault { var n = 1, at = 0; let ns = str as NSString; while n < f, at < ns.length { at = NSMaxRange(ns.lineRange(for: NSRange(location: at, length: 0))); n += 1 }; if at < ns.length { s.addAttribute(.backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.28), range: ns.lineRange(for: NSRange(location: at, length: 0))) } }
            s.endEditing(); t.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor]
        }
    }
}
