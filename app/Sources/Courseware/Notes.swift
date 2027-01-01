import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Notes are Markdown files in a folder that is also an Obsidian vault. A lesson's note carries the lesson's id in its
// properties, so it stays connected when it's renamed or moved in Obsidian.

//
// Every note is one of these, however it began: typed, written by hand, or read from photos and PDFs. A note with pictures, ink or
// an original keeps them in a folder of its own, named after it. Its text is Markdown in the .md, or LaTeX in a .tex beside it.

struct Note: Identifiable, Hashable, Sendable {
    let path, title, folder: String; let lesson, course, kind: String?; let tags: [String]; let changed: Date; let preview, text, low: String
    var own = false                                          // has its own folder
    var latex = false, written = false, original = false, unread = false      // text is LaTeX; has pad ink; has the pages it came from; not turned into text yet
    var id: String { path }
    private var base: String { (path as NSString).deletingPathExtension }
    var md: URL { Vault.url(path) }
    var tex: URL { Vault.url(base + ".tex") }
    var ink: URL { Vault.url(base + ".ink") }
    var pages: URL { Vault.url(base + " (original).pdf") }
    /// Ink written on top of the typeset PDF.
    var marks: URL { Vault.url(base + " (on the PDF).ink") }
    /// The typeset PDF: beside the LaTeX, or for Markdown kept out of the vault, since it can always be made again.
    var pdf: URL { latex ? Vault.url(base + ".pdf") : (Vault.test ?? People.pdfs).appendingPathComponent("\(path.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }).pdf") }
    var icon: String { written ? "pencil.and.scribble" : original ? "doc.viewfinder" : latex ? "function" : "note.text" }
    static let kinds = ["Lecture", "Reading", "Problem Set", "Exam Prep", "Summary", "Research Paper", "Personal"]
}

@MainActor final class Vault: ObservableObject {
    nonisolated static let root = UserDefaults.standard.string(forKey: "vault").map { URL(fileURLWithPath: $0) } ?? People.vault
    nonisolated static let test = UserDefaults.standard.string(forKey: "vault").map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("pdfs") }
    @Published private(set) var notes: [Note] = []
    @Published private(set) var ready = false
    @Published var selected: String?
    var onChange: [() -> Void] = []
    private var watcher: Watcher?

    init() {
        let fm = FileManager.default, settings = Self.root.appendingPathComponent(".obsidian/app.json")
        try? fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: settings.path) { try? Data("{\n  \"attachmentFolderPath\": \"Attachments\"\n}\n".utf8).write(to: settings) }
        reindex()
        watcher = Watcher(Self.root.path) { [weak self] in self?.reindex() }
    }
    nonisolated static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    /// The note typed beside a lesson. Others linked to it don't take its place.
    func note(for lesson: String) -> Note? { notes.filter { $0.lesson == lesson && !$0.own }.min { $0.path < $1.path } }

    private var busy = false, again = false
    func reindex() {
        if busy { again = true; return }
        busy = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            if found != notes { withAnimation(ready ? Ease.swap : nil) { notes = found } }
            ready = true; busy = false; onChange.forEach { $0() }
            if again { again = false; reindex() }
        }
    }
    nonisolated private static func scan() -> [Note] {
        guard let all = FileManager.default.enumerator(atPath: root.path) else { return [] }
        return all.compactMap { $0 as? String }.filter { $0.lowercased().hasSuffix(".md") && !$0.split(separator: "/").contains { $0.hasPrefix(".") } }.compactMap { path in
            let u = url(path); guard let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
            let (front, body) = split(s), mark = property("courseware", front); if mark == "cards" { return nil }      // flashcards have their own page
            let base = (path as NSString).deletingPathExtension, title = (base as NSString).lastPathComponent, folder = (path as NSString).deletingLastPathComponent, named = (folder as NSString).lastPathComponent == title
            let day = { (e: String) -> Date? in named ? (try? url(base + e).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate : nil }, tex = day(".tex"), ink = day(".ink"), cover = mark == "paper", latex = cover && tex != nil
            let text = latex ? plainTex((try? String(contentsOf: url(base + ".tex"), encoding: .utf8)) ?? "") : cover ? "" : plain(body), course = property("course", front), kind = property("type", front), tags = tags(front)
            let when = [(try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, latex ? tex : nil, ink].compactMap { $0 }.max() ?? .distantPast
            return Note(path: path, title: title, folder: folder, lesson: property("lesson", front), course: course?.isEmpty == false ? course : nil, kind: kind?.isEmpty == false ? kind : nil, tags: tags, changed: when, preview: String(text.prefix(220)), text: text, low: fold(([text, course ?? "", kind ?? ""] + tags).joined(separator: " ")),
                        own: named && (cover || tex != nil || ink != nil || day(" (original).pdf") != nil || FileManager.default.fileExists(atPath: url(folder + "/pictures").path)), latex: latex, written: ink != nil, original: day(" (original).pdf") != nil, unread: cover && tex == nil)
        }.sorted { $0.changed > $1.changed }
    }
    nonisolated private static func plainTex(_ s: String) -> String {
        (s.components(separatedBy: "\\begin{document}").last ?? s).replacingOccurrences(of: "(?m)^%.*$|\\\\(begin|end)\\{[^}]*\\}(\\[[^\\]]*\\])?|\\\\includegraphics\\[[^\\]]*\\]\\{[^}]*\\}|\\\\[a-zA-Z]+\\*?|[{}$\\\\&]", with: " ", options: .regularExpression).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    /// The tags in the properties, written either way Obsidian writes them. The one this app adds to its own notes isn't shown.
    nonisolated static func tags(_ front: String) -> [String] {
        let L = front.components(separatedBy: "\n"); guard let i = L.firstIndex(where: { $0.hasPrefix("tags:") }) else { return [] }
        let same = L[i].dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " []")), all = same.isEmpty ? L[(i + 1)...].prefix { $0.hasPrefix(" ") || $0.hasPrefix("-") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -\"'")) } : same.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        return all.filter { !$0.isEmpty && $0 != "courseware" }
    }
    /// The properties with some changed; nil takes one out. Everything else in them stays as it was.
    nonisolated static func edit(_ front: String, _ set: [String: String?]) -> String {
        var L = front.isEmpty ? ["---", "---"] : front.components(separatedBy: "\n").filter { !$0.isEmpty }
        for (k, v) in set.sorted(by: { $0.key < $1.key }) {
            if let i = L.firstIndex(where: { $0.hasPrefix(k + ":") }) { var j = i + 1; while j < L.count - 1, L[j].hasPrefix(" ") || L[j].hasPrefix("- ") { j += 1 }; L.removeSubrange(i..<j) }
            if let v { L.insert(k == "tags" ? "tags:" + v.split(separator: ",").map { "\n  - " + $0 }.joined() : "\(k): \"\(v.replacingOccurrences(of: "\"", with: "'"))\"", at: L.count - 1) }
        }
        return L.count == 2 ? "" : L.joined(separator: "\n") + "\n"
    }
    func classify(_ n: Note, _ set: [String: String?]) { let (f, b) = Self.split((try? String(contentsOf: n.md, encoding: .utf8)) ?? ""); try? (Self.edit(f, set) + b).write(to: n.md, atomically: true, encoding: .utf8); reindex() }
    func link(_ n: Note, _ l: Lesson?, _ c: Course?) { classify(n, ["lesson": l?.id, "course": c?.title, "source": l.map { Library.link($0.id, nil) }]) }
    /// Where a note with its own folder goes: with its course, or among your own.
    nonisolated static func place(_ course: String?, _ name: String) -> String {
        let f = safe(course ?? "My notes"), t = safe(name); for n in 1... { let u = t + (n == 1 ? "" : " \(n)"), d = f + "/" + u; if !FileManager.default.fileExists(atPath: url(d).path), !FileManager.default.fileExists(atPath: url(d + ".md").path) { return d + "/" + u } }; return f + "/" + t + "/" + t
    }
    /// The properties block (with its fences) and the note itself.
    nonisolated static func split(_ s: String) -> (String, String) {
        let t = s.replacingOccurrences(of: "\r\n", with: "\n")
        guard t.hasPrefix("---\n"), let r = t.range(of: "\n---\n", range: t.index(t.startIndex, offsetBy: 3)..<t.endIndex) else { return ("", t) }
        return (String(t[..<r.upperBound]), String(t[r.upperBound...]))
    }
    nonisolated static func property(_ k: String, _ front: String) -> String? {
        front.split(separator: "\n").first { $0.hasPrefix(k + ":") }.map { $0.dropFirst(k.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
    }
    /// Readable text without the Markdown marks, for previews and search.
    nonisolated private static func plain(_ s: String) -> String {
        var t = s
        for (a, b) in [("!\\[[^\\]]*\\]\\([^)]*\\)|!\\[\\[[^\\]]*\\]\\]", ""), ("\\[([^\\]]*)\\]\\([^)]*\\)", "$1"), ("\\[\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]\\]", "$1"), ("(?m)^\\s{0,3}(#{1,6}|>|[-*+]|\\d+\\.)\\s+(\\[[ xX]\\]\\s)?", ""), ("\\*\\*|__|==|`", ""), ("\\s+", " ")] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    nonisolated static func safe(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\n")).joined(separator: " ").replacingOccurrences(of: " +", with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return t.isEmpty ? "Untitled" : String(t.prefix(120))
    }
    nonisolated static func free(_ folder: String, _ name: String, _ ext: String) -> String {
        for n in 1... { let p = (folder.isEmpty ? "" : folder + "/") + name + (n == 1 ? "" : " \(n)") + "." + ext; if !FileManager.default.fileExists(atPath: url(p).path) { return p } }
        return name
    }
    func create(_ c: Course? = nil) {
        let p = Self.free(c.map { Self.safe($0.title) } ?? "My notes", "Untitled", "md"), u = Self.url(p), front = c.map { Self.edit("", ["course": $0.title, "tags": "courseware"]) } ?? ""; UserDefaults.standard.set("Edit", forKey: "noteView")
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(front.utf8).write(to: u); selected = p; reindex()
    }
    func rename(_ n: Note, _ name: String) {
        let t = Self.safe(name), fm = FileManager.default; guard t != n.title else { return }
        if !n.own { let p = Self.free(n.folder, t, "md"); if (try? fm.moveItem(at: n.md, to: Self.url(p))) != nil { try? fm.moveItem(at: n.marks, to: Self.url((p as NSString).deletingPathExtension + " (on the PDF).ink")); selected = p; reindex() }; return }
        let up = (n.folder as NSString).deletingLastPathComponent, d = (up.isEmpty ? "" : up + "/") + t; guard !fm.fileExists(atPath: Self.url(d).path), (try? fm.moveItem(at: Self.url(n.folder), to: Self.url(d))) != nil else { return }
        for e in [".md", ".tex", ".pdf", ".ink", " (original).pdf", " (on the PDF).ink"] { try? fm.moveItem(at: Self.url("\(d)/\(n.title)\(e)"), to: Self.url("\(d)/\(t)\(e)")) }
        if let s = try? String(contentsOf: Self.url("\(d)/\(t).md"), encoding: .utf8) { let (f, b) = Self.split(s); if Self.property("courseware", f) == "paper" { try? (f + Self.cover("\(d)/\(t)", n.latex)).write(to: Self.url("\(d)/\(t).md"), atomically: true, encoding: .utf8) } else if b.contains(n.folder + "/") { try? (f + b.replacingOccurrences(of: n.folder + "/", with: d + "/")).write(to: Self.url("\(d)/\(t).md"), atomically: true, encoding: .utf8) } }
        selected = "\(d)/\(t).md"; reindex()
    }
    /// What Obsidian shows for a note whose text isn't Markdown: its PDF, with a link to the pages it came from.
    nonisolated static func cover(_ base: String, _ made: Bool) -> String { let o = FileManager.default.fileExists(atPath: url(base + " (original).pdf").path); return (made ? "![[\(base).pdf]]\n" + (o ? "\nFrom these pages: [[\(base) (original).pdf|the original]]\n" : "") : "![[\(base) (original).pdf]]\n") }
    /// A note with its own folder goes with everything in it; if you keep other things in that folder, those stay.
    func trash(_ n: Note) {
        let fm = FileManager.default, mine = { (f: String) in f == "pictures" || f.hasPrefix(".") || f.hasPrefix(n.title + ".") || f == n.title + " (original).pdf" || f == n.title + " (on the PDF).ink" }, all = n.own ? (try? fm.contentsOfDirectory(atPath: Self.url(n.folder).path)) ?? [] : []
        if n.own, all.allSatisfy(mine) { try? fm.trashItem(at: Self.url(n.folder), resultingItemURL: nil) } else if n.own { for f in all where mine(f) && !f.hasPrefix(".") { try? fm.trashItem(at: Self.url(n.folder + "/" + f), resultingItemURL: nil) } } else { try? fm.trashItem(at: n.md, resultingItemURL: nil); try? fm.trashItem(at: n.marks, resultingItemURL: nil) }
        if selected == n.path { selected = nil }; reindex()
    }
    /// Saves a picture beside the notes and returns the path to write in the note.
    nonisolated static func attach(_ d: Data, _ name: String) -> String? {
        let n = name as NSString, p = free("Attachments", safe(n.deletingPathExtension), n.pathExtension.isEmpty ? "png" : n.pathExtension.lowercased()), u = url(p)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? d.write(to: u, options: .atomic)) != nil else { return nil }
        return p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()")))
    }
    static func openInObsidian(_ path: String?) {
        var q = CharacterSet.alphanumerics; q.insert(charactersIn: "-._~/")
        let p = (path.map(url) ?? root).path.addingPercentEncoding(withAllowedCharacters: q) ?? ""
        if let u = URL(string: "obsidian://open?path=\(p)"), NSWorkspace.shared.urlForApplication(toOpen: u) != nil { NSWorkspace.shared.open(u) }
        else { NSWorkspace.shared.activateFileViewerSelecting([path.map(url) ?? root]) }
    }
}

/// Tells us when anything in the vault changes, so edits made in Obsidian show up here.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let call: @MainActor () -> Void
    init(_ path: String, _ f: @escaping @MainActor () -> Void) {
        call = f
        var c = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in let w = Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue(); MainActor.assumeIsolated { w.call() } }, &c, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}

/// The rich text editor: one web view, kept warm and shared by the lesson and Notes screens.
@MainActor final class Editor: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    private struct Open { var path: String; var front: String; var known: String }      // `known` is the text last seen on disk
    @Published private(set) var problem: String?
    @Published private(set) var key: String?
    func shows(_ path: String) -> Bool { key.flatMap { docs[$0]?.path } == path }
    weak var holder: NSView?                                 // the page showing the editor now
    private var docs: [String: Open] = [:], loaded = false, waiting: [String] = []
    private var look = ""
    let vault: Vault
    weak var lib: Library?
    static weak var shared: Editor?
    private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration(); c.setURLSchemeHandler(Files(), forURLScheme: "courseware-note"); c.userContentController.add(self, name: "note")
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 500), configuration: c); w.navigationDelegate = self; w.followZoom(); w.underPageBackgroundColor = .textBackgroundColor; w.setValue(false, forKey: "drawsBackground")
        w.load(URLRequest(url: URL(string: "courseware-note://app/index.html")!)); return w
    }()

    init(_ v: Vault) { vault = v; super.init(); Self.shared = self; v.onChange.append { [weak self] in self?.refresh() } }

    private func js(_ s: String) { if loaded { web.evaluateJavaScript(s) { _, _ in } } else { _ = web; waiting.append(s) } }
    private func q(_ s: String) -> String { String(data: (try? JSONEncoder().encode([s])) ?? Data("[\"\"]".utf8), encoding: .utf8)! + "[0]" }

    /// The note for a lesson; its file is made when something is first written.
    func open(lesson l: Lesson, _ c: Course?) {
        let k = "lesson:" + l.id, path = vault.note(for: l.id)?.path ?? docs[k]?.path ?? Vault.free(Vault.safe(c?.title ?? "Notes"), Vault.safe(l.title), "md")
        var front = "---\nlesson: \"\(l.id)\"\ncourse: \"\((c?.title ?? "").replacingOccurrences(of: "\"", with: "'"))\"\n"
        if !l.by.isEmpty { front += "lecturer: \"\(l.by)\"\n" }
        front += "source: \"\(Library.link(l.id, nil))\"\ntags:\n  - courseware\n---\n"
        show(k, path, front)
    }
    func open(path: String) { let n = vault.notes.first { $0.path == path }; show(n.flatMap { n in n.lesson.flatMap { vault.note(for: $0)?.path == n.path ? "lesson:" + $0 : nil } } ?? "file:" + path, path, "") }
    private func show(_ k: String, _ path: String, _ front: String) {
        if key == k, docs[k]?.path == path { return }
        let (f, b) = Self.read(path) ?? (front, ""); docs[k] = Open(path: path, front: f, known: b); key = k
        js("note.open(\(q(k)),\(q(b)),\(q((path as NSString).deletingLastPathComponent)))")
    }
    private static func read(_ path: String) -> (String, String)? { (try? String(contentsOf: Vault.url(path), encoding: .utf8)).map(Vault.split) }

    private func save(_ k: String, _ text: String) {
        guard var d = docs[k] else { return }
        if text == d.known { return }
        let disk = Self.read(d.path)
        if disk == nil, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        // Changed in Obsidian since we last looked: keep both rather than overwrite either.
        if let disk, disk.1 != d.known { let n = (d.path as NSString).deletingPathExtension as NSString; d.path = Vault.free(n.deletingLastPathComponent, n.lastPathComponent + " (edited in Courseware)", "md"); d.front = "" }
        else if let disk { d.front = disk.0 }
        let u = Vault.url(d.path)
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (d.front + text).write(to: u, atomically: true, encoding: .utf8); d.known = text; docs[k] = d; if problem != nil { problem = nil }
        } catch { problem = "This note couldn't be saved: \(error.localizedDescription)" }
    }
    /// Something changed on disk: reload the open note if it was changed elsewhere, and follow it if it was renamed.
    func refresh() {
        guard let k = key, var d = docs[k] else { return }
        if k.hasPrefix("lesson:"), let p = vault.note(for: String(k.dropFirst(7)))?.path, p != d.path, !FileManager.default.fileExists(atPath: Vault.url(d.path).path) { d.path = p; docs[k] = d }
        let (f, b) = Self.read(d.path) ?? (d.front, "")
        if b != d.known { d.known = b; d.front = f; docs[k] = d; js("note.open(\(q(k)),\(q(b)),\(q((d.path as NSString).deletingLastPathComponent)))") }
    }
    /// Saves what was typed in the last moment, then calls back.
    func flush(_ done: @escaping () -> Void) {
        guard loaded, let k = key else { return done() }
        var once: (() -> Void)? = done; let end = { let f = once; once = nil; f?() }
        web.evaluateJavaScript("note.save()") { [weak self] r, _ in if let s = r as? String { self?.save(k, s) }; end() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: end)
    }

    func addTime(_ lesson: String, _ t: Double) { js("note.stamp(\(q(clock(t))),\(q(Library.link(lesson, t))))") }
    func addQuote(_ lesson: String, _ c: Cue) { js("note.add('\\n',false)"); js("note.stamp(\(q(clock(c.time))),\(q(Library.link(lesson, c.time))),\(q(" " + c.text)))") }
    func addPicture(_ d: Data, _ name: String, _ caption: String) { if let p = Vault.attach(d, name) { js("note.add(\(q("![\(caption)](\(p))\n")),false)") } else { problem = "The slide couldn't be saved to the vault." } }
    /// For the self-check: save over a file that has just changed.
    func collide(_ text: String) { if let k = key { save(k, text) } }
    /// For the self-check: open some text, type into it, and hand back what the editor would save.
    func trial(_ text: String) async -> (Bool, String) {
        for _ in 0..<100 { _ = web; if loaded { break }; try? await Task.sleep(for: .milliseconds(50)) }
        guard loaded else { return (false, (try? await web.evaluateJavaScript("document.readyState + ' ' + location.href + ' ' + typeof note")) as? String ?? "no page") }
        let r = try? await web.callAsyncJavaScript("await note.open('trial', text); const a = note.text(); await note.stamp('1:02', link); return [a, note.text()]", arguments: ["text": text, "link": Library.link("15.401/x", 62)], contentWorld: .page) as? [String]
        return (r?.first == text, r?.last ?? "no answer")
    }
    func style(_ css: String) { look = css; js("note.theme(\(q(css)))") }
    func focus() { js("document.querySelector('.ProseMirror')?.focus()") }

    nonisolated func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let b = m.body as? [String: Any] else { return }
            if b["loaded"] != nil { loaded = true; let w = waiting; waiting = []; w.forEach(js) }
            if let k = b["id"] as? String, let t = b["text"] as? String { save(k, t) }
            if let h = b["link"] as? String, let u = URL(string: h) { if u.scheme?.hasPrefix("courseware") == true { lib?.follow(u) } else if ["http", "https", "mailto", "obsidian"].contains(u.scheme) { NSWorkspace.shared.open(u) } }
            if let k = b["image"] as? Int { let p = (b["data"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap { Vault.attach($0, b["name"] as? String ?? "Image.png") }; js("note.image(\(k),\(p.map(q) ?? "null"))") }
        }
    }
    // The editor page never leaves itself.
    nonisolated func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) { MainActor.assumeIsolated { decisionHandler(a.request.url?.scheme == "courseware-note" && a.request.url?.host == "app" ? .allow : .cancel) } }
    nonisolated func webViewWebContentProcessDidTerminate(_ w: WKWebView) { MainActor.assumeIsolated { loaded = false; if let k = key, let d = docs[k] { waiting = ["note.theme(\(q(look)))", "note.open(\(q(k)),\(q(d.known)),\(q((d.path as NSString).deletingLastPathComponent)))"] }; web.reload() } }

}
/// Serves the app's own pages and the vault's pictures, and nothing outside those folders.
final class Files: NSObject, WKURLSchemeHandler {
        func webView(_ w: WKWebView, start t: WKURLSchemeTask) {
            let u = t.request.url!, base = (u.host == "app" ? Bundle.main.resourceURL!.appendingPathComponent("editor") : u.host == "cards" ? Bundle.main.resourceURL!.appendingPathComponent("cards") : Vault.root).resolvingSymlinksInPath(), f = base.appendingPathComponent(u.path).resolvingSymlinksInPath()
            let alt = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "alt" }?.value.map { base.appendingPathComponent($0).resolvingSymlinksInPath() }
            guard let g = [f, alt].compactMap({ $0 }).first(where: { $0.path.hasPrefix(base.path + "/") && FileManager.default.fileExists(atPath: $0.path) }), let d = try? Data(contentsOf: g) else { return t.didFailWithError(URLError(.fileDoesNotExist)) }
            t.didReceive(URLResponse(url: u, mimeType: UTType(filenameExtension: g.pathExtension)?.preferredMIMEType, expectedContentLength: d.count, textEncodingName: "utf-8")); t.didReceive(d); t.didFinish()
        }
        func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
    }
struct EditorPane: NSViewRepresentable {
    let editor: Editor
    /// A holder, so the one shared web view can move between screens without either screen pulling it from the other.
    func makeNSView(context: Context) -> NSView { let v = NSView(); take(v); return v }
    /// A page on its way out still gets updates, so only the newest holder may take the editor back.
    func updateNSView(_ v: NSView, context: Context) { if editor.holder === v, v.subviews.isEmpty { take(v) } }
    private func take(_ v: NSView) { editor.holder = v; let w = editor.web; w.removeFromSuperview(); w.frame = v.bounds; w.autoresizingMask = [.width, .height]; v.addSubview(w) }
}

/// Notes beside a lecture or a document.
struct LessonNotes: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var player: Player
    @EnvironmentObject var deck: Deck
    @EnvironmentObject var paper: Paper
    let lesson: Lesson
    let slide: (() -> (Data, String, String)?)?
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) { bar.labelStyle(.titleAndIcon).fixedSize(horizontal: false, vertical: true); bar.labelStyle(.iconOnly) }.controlSize(.small).padding(.horizontal, 10).padding(.vertical, 6)
            if let p = editor.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
            Divider()
            EditorPane(editor: editor)
        }
        .onAppear { if vault.ready { editor.open(lesson: lesson, lib.courseOf[lesson.id]) } }
        .onChange(of: vault.ready) { editor.open(lesson: lesson, lib.courseOf[lesson.id]) }
    }
    private var others: [Note] { let main = vault.note(for: lesson.id)?.path; return vault.notes.filter { $0.lesson == lesson.id && $0.path != main } }
    private var bar: some View {
        HStack(spacing: 8) {
                if lesson.video != nil { Button("Add Time", systemImage: "clock") { editor.addTime(lesson.id, player.time) }.help("Add a link to this moment in the lecture (⌘T)") }
                if let slide { Button("Add Page", systemImage: "photo") { if let (d, n, c) = slide() { editor.addPicture(d, n, c) } }.help("Add a picture of the page you're on") }
                Button("Upload", systemImage: "doc.viewfinder") { paper.choose(lesson: lesson.id) }.help("Turn photos, scans or a PDF into notes for this lesson")
                if !others.isEmpty { Menu("Linked (\(others.count))", systemImage: "link") { ForEach(others) { n in Button(n.title, systemImage: n.icon) { vault.selected = n.path; lib.route = .notes } } }.fixedSize().help("Other notes linked to this lesson") }
                Button("New Card", systemImage: "rectangle.on.rectangle") { deck.new(lesson: lesson.id, time: lesson.video == nil ? nil : player.time) }.help("Write a flashcard or formula linked to here")
                Spacer(minLength: 4)
                Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { editor.flush { Vault.openInObsidian(vault.note(for: lesson.id)?.path) } }.help("Open this note in Obsidian")
        }.lineLimit(1)
    }
}

