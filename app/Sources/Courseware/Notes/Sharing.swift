import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// Sharing notes between people. A `.coursenote` file holds one or more notes with their text, pictures, ink and original pages.
// Nothing from someone else's file is trusted: everything is checked first, and only then written, into a new folder of its own.

struct SharedNotes: Codable, Sendable {
    static let format = "courseware-note", version = 1
    struct Item: Codable, Sendable {
        var title: String
        var kind, course, lesson: String?
        var tags: [String]?
        var markdown, latex: String?
        var ink, original, marks: Data?
        var pictures: [String: Data]?
    }
    var format, app: String
    var version: Int
    var notes: [Item]
}

enum Sharing {
    struct Refused: Error {
        let why: String
        init(_ w: String) { why = w }
    }
    nonisolated static func pack(_ notes: [Note]) throws -> Data {
        let items = try notes.map { n -> SharedNotes.Item in
            guard let all = try? String(contentsOf: n.md, encoding: .utf8) else {
                throw Refused("“\(n.title)” couldn't be read.")
            }
            var body = Vault.split(all).1, pics: [String: Data] = [:]
            if !n.latex, !n.unread {  // pictures kept elsewhere in the vault come along under their own names
                for m in body.matches(of: #/!\[[^\]\n]*\]\(<?([^)>\n]+?)>?\)|!\[\[([^\]|\n]+)(?:\|[^\]\n]*)?\]\]/#).reversed() {
                    let raw = String(m.1 ?? m.2 ?? ""), u = raw.removingPercentEncoding ?? raw
                    guard !u.contains(":") else { continue }
                    for f in [Vault.url(n.folder + "/" + u), Vault.url(u)]
                    where f.resolvingSymlinksInPath().path.hasPrefix(Vault.root.resolvingSymlinksInPath().path + "/") {
                        if let d = try? Data(contentsOf: f) {
                            var name = clean(f.lastPathComponent)
                            if let was = pics[name], was != d { name = "\(pics.count)-" + name }
                            pics[name] = d
                            body.replaceSubrange(
                                m.range,
                                with:
                                    "![](pictures/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name))")
                            break
                        }
                    }
                }
            } else {
                for f
                    in (try? FileManager.default.contentsOfDirectory(
                        at: Vault.url(n.folder + "/pictures"), includingPropertiesForKeys: nil)) ?? []
                { pics[f.lastPathComponent] = try? Data(contentsOf: f) }
            }
            return .init(
                title: n.title, kind: n.kind, course: n.course, lesson: n.lesson, tags: n.tags,
                markdown: n.latex || n.unread ? nil : body,
                latex: n.latex ? try? String(contentsOf: n.tex, encoding: .utf8) : nil,
                ink: n.written ? try? Data(contentsOf: n.ink) : nil, original: n.original ? try? Data(contentsOf: n.pages) : nil,
                marks: try? Data(contentsOf: n.marks), pictures: pics.isEmpty ? nil : pics)
        }
        return try JSONEncoder().encode(
            SharedNotes(format: SharedNotes.format, app: "Courseware", version: SharedNotes.version, notes: items))
    }
    nonisolated private static func clean(_ n: String) -> String {
        let s = n.replacingOccurrences(of: "[^\\w. -]", with: "-", options: .regularExpression)
        return s.hasPrefix(".") ? "x" + s : s
    }

    /// Opens a shared file and checks all of it. Throws, in words, at the first thing that isn't right.
    nonisolated static func unpack(_ d: Data) throws -> [SharedNotes.Item] {
        guard d.count < 400_000_000 else { throw Refused("This file is too large.") }
        struct Head: Codable {
            var format: String?
            var version: Int?
        }
        guard let h = try? JSONDecoder().decode(Head.self, from: d), h.format == SharedNotes.format else {
            throw Refused("This isn't a Courseware note.")
        }
        guard (h.version ?? 0) <= SharedNotes.version else {
            throw Refused("This was made by a newer Courseware. Update yours to open it.")
        }
        guard let s = try? JSONDecoder().decode(SharedNotes.self, from: d), !s.notes.isEmpty, s.notes.count <= 500 else {
            throw Refused("This Courseware note is damaged.")
        }
        return try s.notes.map(check)
    }
    nonisolated static func check(_ i: SharedNotes.Item) throws -> SharedNotes.Item {
        var n = i
        n.title = Vault.safe(String(i.title.prefix(120)))
        let line = { (s: String?) in
            s.map { String($0.replacingOccurrences(of: "[\\r\\n\"]", with: " ", options: .regularExpression).prefix(200)) }
        }
        n.kind = line(i.kind)
        n.course = line(i.course)
        n.lesson = line(i.lesson)
        n.tags = i.tags.map { $0.prefix(40).map { Vault.safe($0).replacingOccurrences(of: ",", with: " ") } }
        guard i.markdown != nil || i.latex != nil || i.ink != nil || i.original != nil else {
            throw Refused("“\(n.title)” is empty.")
        }
        for t in [i.markdown, i.latex] { if let t, t.utf8.count > 8_000_000 { throw Refused("“\(n.title)” has too much text.") } }
        if let m = i.markdown { n.markdown = Vault.split(m).1 }
        if let t = i.latex { try checkTex(t, n.title) }
        for d in [i.ink, i.marks].compactMap({ $0 }) {
            guard let f = try? JSONDecoder().decode(InkDoc.File.self, from: d), f.pages.count <= 1000,
                f.pages.allSatisfy({
                    $0.allSatisfy {
                        $0.box.isNull
                            || (abs($0.box.midX) < 5000 && abs($0.box.midY) < 5000 && $0.box.width < 5000 && $0.box.height < 5000)
                    }
                })
            else { throw Refused("The handwriting in “\(n.title)” is damaged.") }
        }
        if let d = i.original {
            guard let p = PDFDocument(data: d), p.pageCount > 0, !p.isLocked else {
                throw Refused("The original pages of “\(n.title)” couldn't be opened.")
            }
        }
        var pics: [String: Data] = [:]
        for (name, d) in i.pictures ?? [:] {
            guard name == (name as NSString).lastPathComponent,
                name.wholeMatch(of: #/[\w\- ][\w.\- ]*\.(png|jpe?g|gif|webp|heic|tiff?)/#.ignoresCase()) != nil,
                let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 0,
                CGImageSourceCreateThumbnailAtIndex(
                    s, 0,
                    [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary)
                    != nil
            else { throw Refused("A picture in “\(n.title)” isn't a picture this can use.") }
            pics[name] = d
        }
        n.pictures = pics.isEmpty ? nil : pics
        return n
    }
    /// LaTeX can read and write files. Notes from someone else have no business doing either.
    nonisolated static func checkTex(_ t: String, _ title: String) throws {
        guard t.contains("\\begin{document}"), t.contains("\\end{document}") else {
            throw Refused("The LaTeX of “\(title)” isn't a complete document.")
        }
        let bare = t.replacingOccurrences(of: "(?m)(?<!\\\\)%.*$", with: "", options: .regularExpression)
        // TeX reads ^^69 as the letter i, so a command can be spelled past any list of names. Nothing ordinary needs it.
        if bare.contains("^^") { throw Refused("“\(title)” spells characters in a way that can hide commands, so it wasn't added.") }
        if let m = bare.firstMatch(
            of:
                #/\\(input|include|openin|openout|write|immediate|read|readline|csname|catcode|directlua|special|InputIfFileExists|lstinputlisting|verbatiminput|subfile|import|includepdf|@input|XeTeXpicfile|XeTeXpdffile|usepackage\s*(?:\[[^\]]*\])?\s*\{[^}]*(?:shellesc|minted|pythontex|bashful)[^}]*\})(?![A-Za-z])/#
        ) {
            throw Refused("“\(title)” uses \\\(m.1), which can reach other files on your Mac, so it wasn't added.")
        }
        for m in bare.matches(of: #/\\includegraphics\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}/#)
        where m.1.contains("..") || m.1.hasPrefix("/") || m.1.hasPrefix("~") {
            throw Refused("“\(title)” asks for a picture outside its own folder, so it wasn't added.")
        }
    }
    /// Writes a checked note into a folder of its own, all or nothing. Returns where it is.
    nonisolated static func place(_ n: SharedNotes.Item, lesson: String?, course: String?) throws -> String {
        let fm = FileManager.default, base = Vault.place(course ?? "Shared notes", n.title),
            title = (base as NSString).lastPathComponent,
            temp = fm.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let text = n.latex != nil || n.markdown == nil,
            front = Vault.edit(
                "",
                [
                    "courseware": text ? "paper" : nil, "lesson": lesson, "course": course, "type": n.kind,
                    "tags": (["courseware"] + (n.tags ?? [])).joined(separator: ","),
                    "source": lesson.map { Library.link($0, nil) },
                ])
        if let p = n.pictures {
            try fm.createDirectory(at: temp.appendingPathComponent("pictures"), withIntermediateDirectories: true)
            for (k, d) in p { try d.write(to: temp.appendingPathComponent("pictures/" + k)) }
        }
        try n.latex?.write(to: temp.appendingPathComponent(title + ".tex"), atomically: true, encoding: .utf8)
        try n.ink?.write(to: temp.appendingPathComponent(title + ".ink"))
        try n.original?.write(to: temp.appendingPathComponent(title + " (original).pdf"))
        try n.marks?.write(to: temp.appendingPathComponent(title + " (on the PDF).ink"))
        let b = text ? (n.latex != nil ? "![[\(base).pdf]]\n" : "![[\(base) (original).pdf]]\n") : n.markdown!
        try (front + b).write(to: temp.appendingPathComponent(title + ".md"), atomically: true, encoding: .utf8)
        let to = Vault.url(base).deletingLastPathComponent()
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: temp, to: to)
        return base + ".md"
    }
}

extension Paper {
    /// Brings in notes that are already text: shared Courseware notes, Markdown or LaTeX.
    func bring(_ files: [URL], lesson: String? = nil, course: Course? = nil) {
        Task {
            var added: [String] = [], refused: [String] = []
            let here = lesson.flatMap { lib?.lessons[$0] },
                hereCourse = lesson.flatMap { lib?.courseOf[$0]?.title } ?? course?.title
            for f in files {
                do {
                    let items = try await Task.detached(priority: .userInitiated) { () throws -> [SharedNotes.Item] in
                        guard let d = try? Data(contentsOf: f) else {
                            throw Sharing.Refused("“\(f.lastPathComponent)” couldn't be opened.")
                        }
                        if f.pathExtension.lowercased() == "coursenote" { return try Sharing.unpack(d) }
                        guard let s = String(data: d, encoding: .utf8) else {
                            throw Sharing.Refused("“\(f.lastPathComponent)” isn't text.")
                        }
                        let (front, _) = Vault.split(s), name = f.deletingPathExtension().lastPathComponent
                        return [
                            try Sharing.check(
                                f.pathExtension.lowercased() == "tex"
                                    ? .init(title: name, latex: s)
                                    : .init(
                                        title: name, kind: Vault.property("type", front), tags: Vault.tags(front), markdown: s))
                        ]
                    }.value
                    for i in items {  // a link to a lesson is kept only if you have that lesson
                        let l = here ?? i.lesson.flatMap { lib?.lessons[$0] },
                            c =
                                hereCourse ?? l.flatMap { lib?.courseOf[$0.id]?.title }
                                ?? i.course.flatMap { $0.isEmpty ? nil : $0 }
                        added.append(
                            try await Task.detached(priority: .userInitiated) { try Sharing.place(i, lesson: l?.id, course: c) }
                                .value)
                    }
                } catch let e as Sharing.Refused { refused.append(e.why) } catch {
                    refused.append("“\(f.lastPathComponent)” couldn't be added: \(error.localizedDescription)")
                }
            }
            problem = refused.isEmpty ? nil : refused.joined(separator: " ")
            if let p = added.last {
                vault.selected = p
                UserDefaults.standard.set("Edit", forKey: "noteView")
            }
            if !added.isEmpty || !refused.isEmpty { if case .course = lib?.route {} else { lib?.route = .notes } }
            vault.reindex()
        }
    }
    /// Notes put out for everyone on this Mac. Each person adds their own copy.
    static var shelf: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: People.shared, includingPropertiesForKeys: nil)) ?? []).filter {
            $0.pathExtension == "coursenote"
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func putOut(_ n: Note) {
        let go = { [self] in
            Task {
                do {
                    let d = try await Task.detached(priority: .userInitiated) { try Sharing.pack([n]) }.value
                    try FileManager.default.createDirectory(at: People.shared, withIntermediateDirectories: true)
                    try d.write(
                        to: People.shared.appendingPathComponent("\(n.title), from \(People.now.name).coursenote"),
                        options: .atomic)
                    remarks[n.path] = "Everyone on this Mac can now add a copy of this note."
                } catch {
                    problem = (error as? Sharing.Refused)?.why ?? "The note couldn't be shared: \(error.localizedDescription)"
                }
            }
        }
        if let e = Editor.shared { e.flush { _ = go() } } else { _ = go() }
    }
    func export(_ n: [Note]) {
        guard !n.isEmpty else { return }
        flush()
        let go = { [self] in
            let p = NSSavePanel()
            p.nameFieldStringValue = (n.count == 1 ? n[0].title : "Courseware notes") + ".coursenote"
            p.allowedContentTypes = [UTType(filenameExtension: "coursenote")!]
            p.message = "Anyone with Courseware can open this, and it includes the note's pictures and original pages."
            guard p.runModal() == .OK, let u = p.url else { return }
            Task {
                do {
                    let d = try await Task.detached(priority: .userInitiated) { try Sharing.pack(n) }.value
                    try d.write(to: u, options: .atomic)
                    NSWorkspace.shared.activateFileViewerSelecting([u])
                } catch {
                    problem = (error as? Sharing.Refused)?.why ?? "The note couldn't be saved: \(error.localizedDescription)"
                }
            }
        }
        if let e = Editor.shared { e.flush(go) } else { go() }
    }
}
