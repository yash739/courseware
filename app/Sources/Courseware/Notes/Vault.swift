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
    let path, title, folder: String
    let lesson, course, kind: String?
    let tags: [String]
    let changed: Date
    let preview, text, low: String
    var own = false  // has its own folder
    var latex = false, written = false, original = false, unread = false  // text is LaTeX; has pad ink; has the pages it came from; not turned into text yet
    var id: String { path }
    private var base: String { (path as NSString).deletingPathExtension }
    var md: URL { Vault.url(path) }
    var tex: URL { Vault.url(base + ".tex") }
    var ink: URL { Vault.url(base + ".ink") }
    var pages: URL { Vault.url(base + " (original).pdf") }
    /// Ink written on top of the typeset PDF.
    var marks: URL { Vault.url(base + " (on the PDF).ink") }
    /// The typeset PDF: beside the LaTeX, or for Markdown kept out of the vault, since it can always be made again.
    var pdf: URL {
        latex
            ? Vault.url(base + ".pdf")
            : (Vault.test ?? People.pdfs).appendingPathComponent(
                "\(path.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }).pdf")
    }
    var icon: String { written ? "pencil.and.scribble" : original ? "doc.viewfinder" : latex ? "function" : "note.text" }
    static let kinds = ["Lecture", "Reading", "Problem Set", "Exam Prep", "Summary", "Research Paper", "Personal"]
}

@MainActor final class Vault: ObservableObject {
    nonisolated static let root = UserDefaults.standard.string(forKey: "vault").map { URL(fileURLWithPath: $0) } ?? People.vault
    nonisolated static let test = UserDefaults.standard.string(forKey: "vault").map {
        URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("pdfs")
    }
    @Published private(set) var notes: [Note] = []
    @Published private(set) var ready = false
    @Published var selected: String?
    var onChange: [() -> Void] = []
    private var watcher: Watcher?

    init() {
        let fm = FileManager.default, settings = Self.root.appendingPathComponent(".obsidian/app.json")
        try? fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: settings.path) {
            try? Data("{\n  \"attachmentFolderPath\": \"Attachments\"\n}\n".utf8).write(to: settings)
        }
        reindex()
        watcher = Watcher(Self.root.path) { [weak self] in self?.reindex() }
    }
    nonisolated static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    /// The note typed beside a lesson. Others linked to it don't take its place.
    func note(for lesson: String) -> Note? { notes.filter { $0.lesson == lesson && !$0.own }.min { $0.path < $1.path } }

    private var busy = false, again = false
    func reindex() {
        if busy {
            again = true
            return
        }
        busy = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            if found != notes { withAnimation(ready ? Ease.swap : nil) { notes = found } }
            ready = true
            busy = false
            onChange.forEach { $0() }
            if again {
                again = false
                reindex()
            }
        }
    }
    nonisolated private static func scan() -> [Note] {
        guard let all = FileManager.default.enumerator(atPath: root.path) else { return [] }
        return all.compactMap { $0 as? String }.filter {
            $0.lowercased().hasSuffix(".md") && !$0.split(separator: "/").contains { $0.hasPrefix(".") }
        }.compactMap { path in
            let u = url(path)
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
            let (front, body) = split(s), mark = property("courseware", front)
            if mark == "cards" { return nil }  // flashcards have their own page
            let base = (path as NSString).deletingPathExtension, title = (base as NSString).lastPathComponent,
                folder = (path as NSString).deletingLastPathComponent, named = (folder as NSString).lastPathComponent == title
            let
                day = { (e: String) -> Date? in
                    named
                        ? (try? url(base + e).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        : nil
                }, tex = day(".tex"), ink = day(".ink"), cover = mark == "paper", latex = cover && tex != nil
            let
                text =
                    latex
                    ? plainTex((try? String(contentsOf: url(base + ".tex"), encoding: .utf8)) ?? "") : cover ? "" : plain(body),
                course = property("course", front), kind = property("type", front), tags = tags(front)
            let when =
                [
                    (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, latex ? tex : nil,
                    ink,
                ].compactMap { $0 }.max() ?? .distantPast
            return Note(
                path: path, title: title, folder: folder, lesson: property("lesson", front),
                course: course?.isEmpty == false ? course : nil, kind: kind?.isEmpty == false ? kind : nil, tags: tags,
                changed: when, preview: String(text.prefix(220)), text: text,
                low: fold(([text, course ?? "", kind ?? ""] + tags).joined(separator: " ")),
                own: named
                    && (cover || tex != nil || ink != nil || day(" (original).pdf") != nil
                        || FileManager.default.fileExists(atPath: url(folder + "/pictures").path)),
                latex: latex, written: ink != nil, original: day(" (original).pdf") != nil, unread: cover && tex == nil)
        }.sorted { $0.changed > $1.changed }
    }
    nonisolated private static func plainTex(_ s: String) -> String {
        (s.components(separatedBy: "\\begin{document}").last ?? s).replacingOccurrences(
            of:
                "(?m)^%.*$|\\\\(begin|end)\\{[^}]*\\}(\\[[^\\]]*\\])?|\\\\includegraphics\\[[^\\]]*\\]\\{[^}]*\\}|\\\\[a-zA-Z]+\\*?|[{}$\\\\&]",
            with: " ", options: .regularExpression
        ).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    /// The tags in the properties, written either way Obsidian writes them. The one this app adds to its own notes isn't shown.
    nonisolated static func tags(_ front: String) -> [String] {
        let L = front.components(separatedBy: "\n")
        guard let i = L.firstIndex(where: { $0.hasPrefix("tags:") }) else { return [] }
        let same = L[i].dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " []")),
            all =
                same.isEmpty
                ? L[(i + 1)...].prefix { $0.hasPrefix(" ") || $0.hasPrefix("-") }.map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: " -\"'"))
                } : same.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        return all.filter { !$0.isEmpty && $0 != "courseware" }
    }
    /// The properties with some changed; nil takes one out. Everything else in them stays as it was.
    nonisolated static func edit(_ front: String, _ set: [String: String?]) -> String {
        var L = front.isEmpty ? ["---", "---"] : front.components(separatedBy: "\n").filter { !$0.isEmpty }
        for (k, v) in set.sorted(by: { $0.key < $1.key }) {
            if let i = L.firstIndex(where: { $0.hasPrefix(k + ":") }) {
                var j = i + 1
                while j < L.count - 1, L[j].hasPrefix(" ") || L[j].hasPrefix("- ") { j += 1 }
                L.removeSubrange(i..<j)
            }
            if let v {
                L.insert(
                    k == "tags"
                        ? "tags:" + v.split(separator: ",").map { "\n  - " + $0 }.joined()
                        : "\(k): \"\(v.replacingOccurrences(of: "\"", with: "'"))\"", at: L.count - 1)
            }
        }
        return L.count == 2 ? "" : L.joined(separator: "\n") + "\n"
    }
    func classify(_ n: Note, _ set: [String: String?]) {
        let (f, b) = Self.split((try? String(contentsOf: n.md, encoding: .utf8)) ?? "")
        try? (Self.edit(f, set) + b).write(to: n.md, atomically: true, encoding: .utf8)
        reindex()
    }
    func link(_ n: Note, _ l: Lesson?, _ c: Course?) {
        classify(n, ["lesson": l?.id, "course": c?.title, "source": l.map { Library.link($0.id, nil) }])
    }
    /// Where a note with its own folder goes: with its course, or among your own.
    nonisolated static func place(_ course: String?, _ name: String) -> String {
        let f = safe(course ?? "My notes"), t = safe(name)
        for n in 1... {
            let u = t + (n == 1 ? "" : " \(n)"), d = f + "/" + u
            if !FileManager.default.fileExists(atPath: url(d).path), !FileManager.default.fileExists(atPath: url(d + ".md").path)
            {
                return d + "/" + u
            }
        }
        return f + "/" + t + "/" + t
    }
    /// The properties block (with its fences) and the note itself.
    nonisolated static func split(_ s: String) -> (String, String) {
        let t = s.replacingOccurrences(of: "\r\n", with: "\n")
        guard t.hasPrefix("---\n"), let r = t.range(of: "\n---\n", range: t.index(t.startIndex, offsetBy: 3)..<t.endIndex) else {
            return ("", t)
        }
        return (String(t[..<r.upperBound]), String(t[r.upperBound...]))
    }
    nonisolated static func property(_ k: String, _ front: String) -> String? {
        front.split(separator: "\n").first { $0.hasPrefix(k + ":") }.map {
            $0.dropFirst(k.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
    }
    /// Readable text without the Markdown marks, for previews and search.
    nonisolated private static func plain(_ s: String) -> String {
        var t = s
        for (a, b) in [
            ("!\\[[^\\]]*\\]\\([^)]*\\)|!\\[\\[[^\\]]*\\]\\]", ""), ("\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
            ("\\[\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]\\]", "$1"), ("(?m)^\\s{0,3}(#{1,6}|>|[-*+]|\\d+\\.)\\s+(\\[[ xX]\\]\\s)?", ""),
            ("\\*\\*|__|==|`", ""), ("\\s+", " "),
        ] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    nonisolated static func safe(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\n")).joined(separator: " ")
            .replacingOccurrences(of: " +", with: " ", options: .regularExpression).trimmingCharacters(
                in: CharacterSet(charactersIn: " ."))
        return t.isEmpty ? "Untitled" : String(t.prefix(120))
    }
    nonisolated static func free(_ folder: String, _ name: String, _ ext: String) -> String {
        for n in 1... {
            let p = (folder.isEmpty ? "" : folder + "/") + name + (n == 1 ? "" : " \(n)") + "." + ext
            if !FileManager.default.fileExists(atPath: url(p).path) { return p }
        }
        return name
    }
    func create(_ c: Course? = nil) {
        let p = Self.free(c.map { Self.safe($0.title) } ?? "My notes", "Untitled", "md"), u = Self.url(p),
            front = c.map { Self.edit("", ["course": $0.title, "tags": "courseware"]) } ?? ""
        UserDefaults.standard.set("Edit", forKey: "noteView")
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(front.utf8).write(to: u)
        selected = p
        reindex()
    }
    func rename(_ n: Note, _ name: String) {
        let t = Self.safe(name), fm = FileManager.default
        guard t != n.title else { return }
        if !n.own {
            let p = Self.free(n.folder, t, "md")
            if (try? fm.moveItem(at: n.md, to: Self.url(p))) != nil {
                try? fm.moveItem(at: n.marks, to: Self.url((p as NSString).deletingPathExtension + " (on the PDF).ink"))
                selected = p
                reindex()
            }
            return
        }
        let up = (n.folder as NSString).deletingLastPathComponent, d = (up.isEmpty ? "" : up + "/") + t
        guard !fm.fileExists(atPath: Self.url(d).path), (try? fm.moveItem(at: Self.url(n.folder), to: Self.url(d))) != nil else {
            return
        }
        for e in [".md", ".tex", ".pdf", ".ink", " (original).pdf", " (on the PDF).ink"] {
            try? fm.moveItem(at: Self.url("\(d)/\(n.title)\(e)"), to: Self.url("\(d)/\(t)\(e)"))
        }
        if let s = try? String(contentsOf: Self.url("\(d)/\(t).md"), encoding: .utf8) {
            let (f, b) = Self.split(s)
            if Self.property("courseware", f) == "paper" {
                try? (f + Self.cover("\(d)/\(t)", n.latex)).write(to: Self.url("\(d)/\(t).md"), atomically: true, encoding: .utf8)
            } else if b.contains(n.folder + "/") {
                try? (f + b.replacingOccurrences(of: n.folder + "/", with: d + "/")).write(
                    to: Self.url("\(d)/\(t).md"), atomically: true, encoding: .utf8)
            }
        }
        selected = "\(d)/\(t).md"
        reindex()
    }
    /// What Obsidian shows for a note whose text isn't Markdown: its PDF, with a link to the pages it came from.
    nonisolated static func cover(_ base: String, _ made: Bool) -> String {
        let o = FileManager.default.fileExists(atPath: url(base + " (original).pdf").path)
        return
            (made
            ? "![[\(base).pdf]]\n" + (o ? "\nFrom these pages: [[\(base) (original).pdf|the original]]\n" : "")
            : "![[\(base) (original).pdf]]\n")
    }
    /// A note with its own folder goes with everything in it; if you keep other things in that folder, those stay.
    func trash(_ n: Note) {
        let fm = FileManager.default,
            mine = { (f: String) in
                f == "pictures" || f.hasPrefix(".") || f.hasPrefix(n.title + ".") || f == n.title + " (original).pdf"
                    || f == n.title + " (on the PDF).ink"
            }, all = n.own ? (try? fm.contentsOfDirectory(atPath: Self.url(n.folder).path)) ?? [] : []
        if n.own, all.allSatisfy(mine) {
            try? fm.trashItem(at: Self.url(n.folder), resultingItemURL: nil)
        } else if n.own {
            for f in all where mine(f) && !f.hasPrefix(".") {
                try? fm.trashItem(at: Self.url(n.folder + "/" + f), resultingItemURL: nil)
            }
        } else {
            try? fm.trashItem(at: n.md, resultingItemURL: nil)
            try? fm.trashItem(at: n.marks, resultingItemURL: nil)
        }
        if selected == n.path { selected = nil }
        reindex()
    }
    /// Saves a picture beside the notes and returns the path to write in the note.
    nonisolated static func attach(_ d: Data, _ name: String) -> String? {
        let n = name as NSString,
            p = free(
                "Attachments", safe(n.deletingPathExtension), n.pathExtension.isEmpty ? "png" : n.pathExtension.lowercased()),
            u = url(p)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? d.write(to: u, options: .atomic)) != nil else { return nil }
        return p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()")))
    }
    static func openInObsidian(_ path: String?) {
        var q = CharacterSet.alphanumerics
        q.insert(charactersIn: "-._~/")
        let p = (path.map(url) ?? root).path.addingPercentEncoding(withAllowedCharacters: q) ?? ""
        if let u = URL(string: "obsidian://open?path=\(p)"), NSWorkspace.shared.urlForApplication(toOpen: u) != nil {
            NSWorkspace.shared.open(u)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([path.map(url) ?? root])
        }
    }
}

/// Tells us when anything in the vault changes, so edits made in Obsidian show up here.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let call: @MainActor () -> Void
    init(_ path: String, _ f: @escaping @MainActor () -> Void) {
        call = f
        var c = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(
            nil,
            { _, info, _, _, _, _ in
                let w = Unmanaged<Watcher>.fromOpaque(info!).takeUnretainedValue()
                MainActor.assumeIsolated { w.call() }
            }, &c, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }
    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
