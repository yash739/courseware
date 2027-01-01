import SwiftUI
import UniformTypeIdentifiers

// The Notes page, and the notes side of a course's page.

/// Every note, however it began: typed, written by hand, or made from photos and PDFs.
struct NotesView: View {
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var lib: Library
    var body: some View {
        let n = vault.notes.count { lib.open($0) }
        NotesPane().pageBar("Notes", vault.ready ? "\(n) note\(n == 1 ? "" : "s")" : "", search: "Search your notes")
    }
}
/// The notes themselves: all of them, or on a course's page just that course's.
struct NotesPane: View {
    var course: Course?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var paper: Paper
    @State private var over = false
    @State private var settings = false
    @AppStorage("noteGroup") private var group = "Course"
    private var mine: [Note] { vault.notes.filter { n in course.map { lib.course(of: n)?.id == $0.id } ?? lib.open(n) } }
    private var shown: [Note] {
        let w = lib.words
        return w.isEmpty ? mine : mine.filter { n in w.allSatisfy { n.low.contains($0) || fold(n.title).contains($0) } }
    }
    private var current: Note? { mine.first { $0.path == vault.selected } }
    private var groups: [(String, [Note])] {
        switch group {
        case "Newest": return shown.isEmpty ? [] : [("", shown)]
        case "Tag":
            let t = Dictionary(grouping: shown.flatMap { n in (n.tags.isEmpty ? [""] : n.tags).map { ($0, n) } }, by: \.0)
            return t.sorted { ($0.key.isEmpty ? 1 : 0, $0.key) < ($1.key.isEmpty ? 1 : 0, $1.key) }.map {
                ($0.key.isEmpty ? "No tags" : "#" + $0.key, $0.value.map(\.1))
            }
        case "Course" where course != nil:
            let t = Dictionary(grouping: shown) { n in n.lesson.flatMap { lib.lessons[$0]?.title } ?? "The whole course" }
            return t.sorted { ($0.key == "The whole course" ? 0 : 1, $0.key) < ($1.key == "The whole course" ? 0 : 1, $1.key) }
                .map { ($0.key, $0.value) }
        default:
            let other = group == "Type" ? "Not sorted yet" : "Your own"
            return Dictionary(grouping: shown) { (group == "Type" ? $0.kind : $0.course) ?? other }.sorted {
                ($0.key == other ? 1 : 0, $0.key) < ($1.key == other ? 1 : 0, $1.key)
            }.map { ($0.key, $0.value) }
        }
    }
    var body: some View {
        Group {
            if vault.ready, mine.isEmpty, paper.job == nil {
                empty
            } else {
                Split("notes", at: 0.26, 220, 400) {
                    list
                } b: {
                    if let n = current {
                        NoteDetail(note: n).id(n.path).gentle(rise: 0)
                    } else if vault.ready {
                        ContentUnavailableView("Choose a note", systemImage: "note.text").gentle()
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .overlay {
            if over {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [9, 6])).background(
                    .tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14)
                ).padding(10).allowsHitTesting(false).transition(.opacity)
            }
        }
        .dropDestination(for: URL.self) { u, _ in
            paper.take(u, course: course)
            return !u.isEmpty
        } isTargeted: { t in
            withAnimation(Ease.swap) { over = t }
        }
        .importsItemProviders([.image, .pdf]) { scan($0) }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("New Note", systemImage: "square.and.pencil") {
                    Button("Typed Note", systemImage: "note.text") { vault.create(course) }
                    Button("Handwritten Note", systemImage: "pencil.and.scribble") { paper.write(course) }
                    Button("LaTeX Note", systemImage: "function") { paper.newLatex() }
                } primaryAction: {
                    vault.create(course)
                }.help("New note. Hold for handwriting or LaTeX")
                Button("Upload", systemImage: "doc.viewfinder") { paper.choose(course: course) }.help(
                    "Turn photos, scans or PDFs into notes, or open notes someone shared")
                Button("Reading Settings", systemImage: "slider.horizontal.3") { settings = true }.help(
                    "How uploaded pages become notes"
                ).popover(isPresented: $settings, arrowEdge: .bottom) { ReadingSettings().padding(18).frame(width: 340) }
            }
        }
        .onAppear(perform: first).onChange(of: vault.ready, first).onChange(of: lib.locked, first)
    }
    private func first() { if vault.ready, current == nil { vault.selected = groups.first?.1.first?.path } }
    /// A photo or scan sent straight from an iPhone or iPad.
    private func scan(_ p: [NSItemProvider]) -> Bool {
        for i in p {
            let t: UTType = i.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) ? .pdf : .image
            _ = i.loadDataRepresentation(for: t) { d, _ in
                guard let d else { return }
                let u = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "Scan \(UUID().uuidString.prefix(4)).\(t == .pdf ? "pdf" : "jpg")")
                if (try? d.write(to: u)) != nil { Task { @MainActor in paper.add([u], course: course) } }
            }
        }
        return !p.isEmpty
    }
    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("By \((group == "Course" && course != nil ? "Lesson" : group).lowercased())").font(.callout).foregroundStyle(
                    .secondary)
                Spacer()
                Menu {
                    Picker("Group by", selection: $group) {
                        ForEach(["Course", "Type", "Tag", "Newest"], id: \.self) {
                            Text($0 == "Course" && course != nil ? "Lesson" : $0).tag($0)
                        }
                    }.pickerStyle(.inline)
                    Divider()
                    Button("Share All These…") { paper.export(shown) }.disabled(shown.isEmpty)
                    let shelf = Paper.shelf
                    if !shelf.isEmpty {
                        Menu("Shared on This Mac") {
                            ForEach(shelf, id: \.self) { u in
                                Button(u.deletingPathExtension().lastPathComponent) { paper.bring([u], course: course) }
                            }
                        }
                    }
                    Button("Open Vault in Obsidian") { Vault.openInObsidian(nil) }
                } label: {
                    Label("Group", systemImage: "line.3.horizontal.decrease")
                }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help("Group by \(group.lowercased())")
            }.padding(10)
            if let j = paper.job {
                VStack(alignment: .leading, spacing: 8) {
                    Text(j.title).fontWeight(.medium).lineLimit(1)
                    Meter(j.progress ?? 0.02)
                    HStack {
                        Text(j.status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        if !j.path.isEmpty { Button("Stop") { paper.stop() }.controlSize(.small) }
                    }
                }.padding(12).panel(10).padding(.horizontal, 10).padding(.bottom, 8).gentle()
            }
            if let p = paper.problem {
                HStack(alignment: .top) {
                    Label(p, systemImage: "exclamationmark.triangle").font(.callout)
                    Spacer(minLength: 4)
                    Button("Dismiss", systemImage: "xmark") { withAnimation(Ease.swap) { paper.problem = nil } }.labelStyle(
                        .iconOnly
                    ).buttonStyle(.plain)
                }.padding(12).background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 10)
                    .padding(.bottom, 8).gentle()
            }
            Divider()
            List {
                ForEach(groups, id: \.0) { name, notes in
                    SwiftUI.Section(name) {
                        ForEach(notes) { n in
                            PickRow(id: n.path, chosen: $vault.selected) {
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: n.icon).foregroundStyle(.tint).frame(width: 18).padding(.top, 1)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(n.title).fontWeight(.medium).lineLimit(2)
                                        Text(
                                            n.unread
                                                ? (n.written ? "Handwriting" : "Pages, not read yet")
                                                : n.preview.isEmpty ? "Empty" : n.preview
                                        ).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                        HStack(spacing: 5) {
                                            if group != "Type", let k = n.kind {
                                                Text(k).font(.caption).padding(.horizontal, 6).padding(.vertical, 1).background(
                                                    .tint.opacity(0.18), in: Capsule())
                                            }
                                            Text(n.changed, format: .relative(presentation: .named)).font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }.lineLimit(1)
                                    }
                                }
                            }
                            .contextMenu {
                                Classify(note: n)
                                Divider()
                                Button("Share Note…") { paper.export([n]) }
                                Button("Open in Obsidian") { Vault.openInObsidian(n.path) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([n.md]) }
                                Divider()
                                Button("Move to Trash") { paper.trash(n) }
                            }
                        }
                    }
                }
            }.listStyle(.inset).scrollContentBackground(.hidden).arrows(groups.flatMap { $0.1.map(\.path) }, $vault.selected)
                .overlay { if vault.ready, shown.isEmpty, !lib.query.isEmpty { ContentUnavailableView.search(text: lib.query) } }
        }
    }
    private var empty: some View {
        ContentUnavailableView {
            Label(course == nil ? "Notes, however you take them" : "No notes for this course yet", systemImage: "note.text")
        } description: {
            Text(
                "Type them, write them with a pen tablet, or drop in photos, scans or PDFs and get them back as clean, editable text with formulas and pictures. Everything stays on this Mac, in your Obsidian vault."
            )
        } actions: {
            HStack {
                Button("Type") { vault.create(course) }
                Button("Write by Hand") { paper.write(course) }
                if Paper.installed {
                    Button("Upload") { paper.choose(course: course) }
                } else {
                    Button("Get the Reader (2.8 GB)") { paper.setUp() }
                }
            }.buttonStyle(.glassProminent).controlSize(.large)
            if let p = paper.problem { Label(p, systemImage: "exclamationmark.triangle") }
        }.gentle()
    }
}

/// Where a note belongs and what sort it is, as menu items.
struct Classify: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    let note: Note
    var body: some View {
        Menu("Lesson or Course") {
            ForEach(lib.courses) { c in
                Menu(c.title) {
                    Button("The Whole Course") { vault.link(note, nil, c) }
                    Divider()
                    ForEach(c.sections) { s in
                        Menu(s.title) { ForEach(s.lessons) { l in Button(l.title) { vault.link(note, l, c) } } }
                    }
                }
            }
            if note.lesson != nil || note.course != nil {
                Divider()
                Button("Unlink") { vault.link(note, nil, nil) }
            }
        }
        Menu("Type") {
            ForEach(Note.kinds, id: \.self) { k in
                Toggle(k, isOn: Binding(get: { note.kind == k }, set: { vault.classify(note, ["type": $0 ? k : nil]) }))
            }
        }
    }
}

/// How uploaded pages become notes.
struct ReadingSettings: View {
    @AppStorage("readLatex") private var latex = false
    @AppStorage("readPictures") private var pictures = true
    @AppStorage("readWholePage") private var whole = false
    @AppStorage("readClean") private var clean = false
    @AppStorage("readWidth") private var width = 0.8
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reading Settings").font(.headline)
            Picker("Turn pages into", selection: $latex) {
                Text("Markdown").tag(false)
                Text("LaTeX").tag(true)
            }.pickerStyle(.segmented)
            Text(
                latex
                    ? "Best for long, formula-heavy notes. You edit the source beside its PDF."
                    : "Best for everyday notes. You edit them like a document, and can still make a PDF."
            ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle("Bring pictures and drawings across", isOn: $pictures)
            Group {
                Picker("Take", selection: $whole) {
                    Text("Just the picture").tag(false)
                    Text("The whole page").tag(true)
                }
                Picker("Look", selection: $clean) {
                    Text("As it is").tag(false)
                    Text("Clean white paper").tag(true)
                }
                HStack {
                    Text("Size in the PDF")
                    Slider(value: $width, in: 0.3...1, step: 0.1)
                    Text(width, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(
                        width: 42, alignment: .trailing)
                }
            }.disabled(!pictures).opacity(pictures ? 1 : 0.45)
            Text("These apply the next time pages are read. Use Read Again on a note to redo it.").font(.caption).foregroundStyle(
                .secondary
            ).fixedSize(horizontal: false, vertical: true)
        }.animation(Ease.swap, value: pictures).animation(Ease.swap, value: latex)
    }
}

/// One note, with every way of looking at it that it has.
private struct NoteDetail: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var paper: Paper
    @EnvironmentObject var editor: Editor
    @Environment(\.theme) private var theme
    let note: Note
    @AppStorage("noteView") private var view = "Edit"
    @AppStorage("autoCompile") private var auto = true
    @State private var name = ""
    @State private var tag = ""
    @State private var text = ""
    @State private var kept = ""
    @State private var wait: Task<Void, Never>?
    @State private var asking = false
    @FocusState private var naming: Bool
    @StateObject private var mark = Markup()

    private var views: [(String, String)] {
        if note.unread { return note.written ? [("Pad", "Pad")] : [("Original", "Pages")] }
        return [("Edit", note.latex ? "LaTeX" : "Edit")] + (note.latex ? [] : [("Source", "Source")])
            + (note.original ? [("Original", "Compare")] : []) + (note.written ? [("Pad", "Pad")] : []) + [("PDF", "PDF")]
    }
    private var shown: String { views.contains { $0.0 == view } ? view : views[0].0 }
    private var source: Bool { note.latex ? shown == "Edit" : shown == "Source" }
    private var typeset: Bool { source || shown == "PDF" || (note.latex && shown == "Original") }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    title.frame(minWidth: 200)
                    picker
                    recompile
                    more
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        title
                        recompile
                        more
                    }
                    picker
                }
            }.padding(.horizontal, 14).padding(.top, 9)
            ScrollView(.horizontal) { labels.padding(.horizontal, 14) }.scrollIndicators(.never).padding(.vertical, 7)
            if let r = paper.remarks[note.path] {
                Label(r, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(.horizontal, 14).padding(.bottom, 7)
            }
            if let p = editor.problem, !note.latex { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
            if typeset { StaleInk(mark: mark) }
            Divider()
            page.id(shown).transition(.opacity)
        }.animation(Ease.swap, value: shown).animation(Ease.swap, value: mark.stale)
            .confirmationDialog("Read these pages again?", isPresented: $asking) {
                Button("As Markdown") {
                    drop()
                    paper.again(note, latex: false)
                }
                Button("As LaTeX") {
                    drop()
                    paper.again(note, latex: true)
                }
            } message: {
                Text(
                    "The text will be made again from the original pages, using your Reading Settings. Anything you changed in it by hand will be lost."
                )
            }
            .onAppear {
                name = note.title
                write()
                load()
            }.onDisappear { keep() }
            .onChange(of: shown) { was, _ in
                let wasSource = note.latex ? was == "Edit" : was == "Source"
                if wasSource {
                    keep()
                    if !note.latex { editor.refresh() }
                }
                write()
                load()
            }.onChange(of: note.unread) {
                write()
                load()
            }
            .onChange(of: paper.versions[note.path]) { if text == kept { read() } }.onChange(of: note.latex) {
                write()
                load()
                if !note.latex { editor.refresh() }
            }
            .onChange(of: text) {
                wait?.cancel()
                guard text != kept else { return }
                wait = Task {
                    try? await Task.sleep(for: .seconds(auto ? 0.9 : 0.5))
                    if !Task.isCancelled { keep(build: auto) }
                }
            }
    }
    /// The one editor is shared by every page, so make sure it's holding this note before it's shown.
    private func write() { if !note.latex, !note.unread { editor.open(path: note.path) } }
    private var mine: Bool { editor.shows(note.path) }
    // MARK: keeping the source and its PDF in step
    private func disk() -> String {
        note.latex
            ? (try? String(contentsOf: note.tex, encoding: .utf8)) ?? ""
            : Vault.split((try? String(contentsOf: note.md, encoding: .utf8)) ?? "").1
    }
    private func read() {
        let s = disk()
        if s != text { text = s }
        kept = s
    }
    private func load() {
        guard typeset else { return }
        let go = {
            if source { read() }
            if Paper.stale(note), paper.building != note.path { paper.compile(note) }
        }
        if note.latex { go() } else { editor.flush(go) }
    }
    private func drop() {
        wait?.cancel()
        kept = text
    }
    private func keep(build: Bool = false) {
        wait?.cancel()
        guard text != kept else { return }
        kept = text
        if note.latex {
            paper.save(note, text, build: build)
        } else {
            let f = Vault.split((try? String(contentsOf: note.md, encoding: .utf8)) ?? "").0
            if (try? (f + text).write(to: note.md, atomically: true, encoding: .utf8)) == nil {
                paper.problem = "This note couldn't be saved."
            } else if build {
                paper.compile(note)
            }
        }
    }
    private func now() {
        if source {
            keep()
            paper.compile(note)
        } else if note.latex {
            paper.compile(note)
        } else {
            editor.flush { paper.compile(note) }
        }
    }

    // MARK: the bar
    private var title: some View {
        TextField("Title", text: $name).textFieldStyle(.plain).font(.title3.bold()).focused($naming).onSubmit { rename() }
            .onChange(of: naming) { if !naming { rename() } }
    }
    private func rename() {
        mark.doc?.flush()
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty || n == note.title {
            name = note.title
            return
        }
        keep()
        if note.latex || note.unread { paper.rename(note, n) } else { editor.flush { paper.rename(note, n) } }
    }
    @ViewBuilder private var picker: some View {
        if views.count > 1 {
            Picker("View", selection: Binding(get: { shown }, set: { view = $0 })) {
                ForEach(views, id: \.0) { Text($0.1).tag($0.0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
    @ViewBuilder private var recompile: some View {
        if typeset, !note.unread {
            MarkButton(mark: mark)
            Button {
                now()
            } label: {
                HStack(spacing: 6) {
                    ZStack {
                        Image(systemName: "arrow.triangle.2.circlepath").opacity(paper.building == note.path ? 0 : 1)
                        if paper.building == note.path { ProgressView().controlSize(.mini) }
                    }.frame(width: 16)
                    Text("Recompile")
                }
            }
            .keyboardShortcut("r").help("Make the PDF again (⌘R)").contextMenu { Toggle("Recompile as I Type", isOn: $auto) }
            .fixedSize()
        }
    }
    private var more: some View {
        Menu("More", systemImage: "ellipsis") {
            if let l = note.lesson, lib.lessons[l] != nil {
                Button("Go to Lesson") { lib.open(l) }
                Divider()
            }
            Toggle("Recompile as I Type", isOn: $auto)
            if !note.unread {
                Button(note.latex ? "Convert to Markdown" : "Convert to LaTeX") {
                    keep()
                    paper.convert(note) { view = "Edit" }
                }.disabled(paper.building != nil || paper.job != nil)
                if paper.canUndoConversion(note) {
                    Button("Undo Conversion") {
                        drop()
                        paper.undoConversion(note)
                    }
                }
            }
            if note.original || note.written {
                Button(note.unread ? "Turn into Text" : "Read Again…") {
                    if note.unread { paper.again(note, latex: nil) } else { asking = true }
                }.disabled(paper.job != nil)
            }
            Divider()
            if !note.unread {
                let inked = mark.doc?.empty == false
                Button(inked ? "Save PDF with Ink…" : "Save PDF…") { savePDF(ink: true) }
                if inked { Button("Save PDF without Ink…") { savePDF(ink: false) } }
            }
            Button("Share Note…") {
                keep()
                paper.export([note])
            }
            if People.all().count > 1 {
                Button("Share with Everyone on This Mac") {
                    keep()
                    paper.putOut(note)
                }
            }
            Button("Open in Obsidian") {
                keep()
                editor.flush { Vault.openInObsidian(note.path) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([note.md]) }
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }

    private func savePDF(ink: Bool) {
        mark.doc?.flush()
        let go = {
            let p = NSSavePanel()
            p.allowedContentTypes = [.pdf]
            p.nameFieldStringValue = note.title + ".pdf"
            guard p.runModal() == .OK, let u = p.url else { return }
            Task {
                if Paper.stale(note) {
                    paper.compile(note)
                    for _ in 0..<1200 where paper.building != nil { try? await Task.sleep(for: .milliseconds(100)) }
                }
                try? FileManager.default.removeItem(at: u)
                do {
                    if ink, let d = mark.doc, !d.empty {
                        if !Markup.burn(note.pdf, d.pages, u) { throw CocoaError(.fileWriteUnknown) }
                    } else {
                        try FileManager.default.copyItem(at: note.pdf, to: u)
                    }
                } catch { paper.problem = "The PDF couldn't be saved. " + (paper.faults[note.path] ?? "") }
            }
        }
        keep()
        if note.latex { go() } else { editor.flush(go) }
    }
    private var labels: some View {
        HStack(spacing: 7) {
            Menu {
                ForEach(lib.courses) { c in
                    Menu(c.title) {
                        Button("The Whole Course") { vault.link(note, nil, c) }
                        Divider()
                        ForEach(c.sections) { s in
                            Menu(s.title) { ForEach(s.lessons) { l in Button(l.title) { vault.link(note, l, c) } } }
                        }
                    }
                }
                if note.lesson != nil || note.course != nil {
                    Divider()
                    Button("Unlink") { vault.link(note, nil, nil) }
                }
            } label: {
                Label(note.lesson.flatMap { lib.lessons[$0]?.title } ?? note.course ?? "Link to a lesson", systemImage: "link")
            }.fixedSize()
            Menu {
                ForEach(Note.kinds, id: \.self) { k in Button(k) { vault.classify(note, ["type": k]) } }
                if note.kind != nil {
                    Divider()
                    Button("No Type") { vault.classify(note, ["type": nil]) }
                }
            } label: {
                Label(note.kind ?? "Type", systemImage: "square.grid.2x2")
            }.fixedSize()
            ForEach(note.tags, id: \.self) { t in
                HStack(spacing: 4) {
                    Text("#" + t)
                    Button("Remove \(t)", systemImage: "xmark") { tags(note.tags.filter { $0 != t }) }.labelStyle(.iconOnly)
                        .buttonStyle(.plain).imageScale(.small)
                }.font(.callout).padding(.horizontal, 9).padding(.vertical, 3).background(.tint.opacity(0.18), in: Capsule())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            TextField("Add a tag", text: $tag).textFieldStyle(.plain).font(.callout).frame(width: 90).onSubmit {
                let t = Vault.safe(tag.trimmingCharacters(in: CharacterSet(charactersIn: " #"))).replacingOccurrences(
                    of: ",", with: " "
                ).replacingOccurrences(of: " ", with: "-")
                tag = ""
                if t != "Untitled", !note.tags.contains(t) { tags(note.tags + [t]) }
            }
        }.controlSize(.small).animation(Ease.swap, value: note.tags)
    }
    private func tags(_ t: [String]) { vault.classify(note, ["tags": (["courseware"] + t).joined(separator: ",")]) }

    // MARK: the views
    @ViewBuilder private var page: some View {
        switch shown {
        case "Pad": PadPane(doc: paper.ink(note))
        case "PDF": made
        case "Original":
            if note.unread {
                pages.overlay(alignment: .bottom) {
                    if paper.job?.path != note.path {
                        Button("Turn into Text", systemImage: "text.viewfinder") { paper.again(note, latex: nil) }.buttonStyle(
                            .glassProminent
                        ).controlSize(.large).padding(20).disabled(paper.job != nil)
                    }
                }
            } else {
                Split("paperpage", at: 0.5, 180, 180) {
                    pages
                } b: {
                    if note.latex { made } else { words }
                }
            }
        case "Edit" where !note.latex: words
        default:
            Split("paperpage", at: 0.5, 180, 180) {
                code
            } b: {
                made
            }
        }
    }
    @ViewBuilder private var words: some View { if mine { EditorPane(editor: editor) } else { Color.clear.onAppear { write() } } }
    private var pages: some View {
        PaperPDF(url: note.pages, version: note.written ? Int(note.changed.timeIntervalSince1970) : 0)
    }
    private var made: some View {
        VStack(spacing: 0) {
            MarkBar(mark: mark, source: note.pdf).clipped()
            sheet
        }
    }
    private var sheet: some View {
        PaperPDF(url: note.pdf, version: paper.versions[note.path] ?? 0, mark: mark, note: note).overlay {
            if !FileManager.default.fileExists(atPath: note.pdf.path) {
                if let f = paper.faults[note.path] {
                    ContentUnavailableView("No PDF yet", systemImage: "doc", description: Text(f)).gentle()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !source, let f = paper.faults[note.path] {
                Label(f, systemImage: "exclamationmark.triangle").font(.callout).padding(10).glassEffect(.regular, in: .capsule)
                    .padding(14).transition(.opacity)
            }
        }
    }
    private var code: some View {
        VStack(spacing: 0) {
            TexEditor(
                text: $text,
                fault: note.latex
                    ? paper.faults[note.path].flatMap { $0.firstMatch(of: #/^Line (\d+):/#).flatMap { Int($0.1) } } : nil,
                markdown: !note.latex)
            if let f = paper.faults[note.path] {
                Divider()
                Label(f + ". The PDF is from before this change.", systemImage: "exclamationmark.triangle").font(.callout)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.14)).transition(
                        .opacity)
            }
        }.animation(Ease.swap, value: paper.faults[note.path])
    }
}
