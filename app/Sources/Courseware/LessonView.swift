import AVFoundation
import PDFKit
import SwiftUI

struct LessonView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var dl: Downloads
    let lesson: Lesson
    @EnvironmentObject var player: Player
    @State private var doc: Doc?
    @State private var jump: Int?
    @State private var jumps = 0                             // so the same page can be jumped to twice
    @State private var pdf = PDFBox()
    @StateObject private var mark = Markup()
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var paper: Paper
    @State private var cues: [Cue] = []
    @State private var landed = false
    @AppStorage("tab") private var tab = "Transcript"
    @AppStorage("prefersYouTube") private var prefersYouTube = false
    @AppStorage("captions") private var captions = true
    @AppStorage("videoHeight") private var videoHeight = 0.0        // 0: as large as the pane allows
    @State private var tall = 0.0
    @State private var tallFrom = 0.0
    @State private var tallNow: Double?

    var body: some View {
        Group {
            if let v = lesson.video {
                let left = VStack(spacing: 0) { if lib.presenting { Spacer(minLength: 0) }; video(v); if lib.presenting { Spacer(minLength: 0) } else { Divide(tall: false, began: { tallFrom = tall }, moved: { tallNow = max(150, tallFrom + $0) }, done: { if let t = tallNow { videoHeight = t }; tallNow = nil }, reset: { withAnimation(Ease.swap) { videoHeight = 0 } }); below(v) } }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if docs.isEmpty { left } else { Split("video", at: 0.5, 400, 320) { left } b: { docPane } }
            } else if lesson.docs.isEmpty {
                ContentUnavailableView(lesson.title, systemImage: "person.2", description: Text([lesson.by, lesson.summary.isEmpty ? "MIT hasn't published any material for this class." : lesson.summary].filter { !$0.isEmpty }.joined(separator: "\n\n")))
            } else {
                Split("document", at: 0.62, 380, 340) { docPane } b: { LessonNotes(lesson: lesson, slide: shot) }
            }
        }
        .pageBar(lesson.title, [lesson.when, lib.courseOf[lesson.id]?.title, lesson.by].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "), search: "Search this lesson")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Previous Lesson", systemImage: "backward.end") { if let l = lib.neighbour(lesson.id, -1) { lib.open(l.id) } }.disabled(lib.neighbour(lesson.id, -1) == nil)
                Button("Next Lesson", systemImage: "forward.end") { if let l = lib.neighbour(lesson.id, 1) { lib.open(l.id) } }.disabled(lib.neighbour(lesson.id, 1) == nil)
                if lesson.video != nil { Button(lib.presenting ? "Stop Presenting" : "Present", systemImage: lib.presenting ? "xmark.rectangle" : "rectangle.inset.filled.and.person.filled") { lib.presenting.toggle() }.help(lib.presenting ? "Bring back the sidebar and your notes" : "Show only the lecture and slides, for sharing on a call") }
                let done = lib.progress(lesson.id).done
                Button(done ? "Done" : "Mark as Done", systemImage: done ? "checkmark.circle.fill" : "checkmark.circle") { lib.update(lesson.id) { $0.done.toggle() } }
            }
        }
        .onAppear(perform: start)
        .onDisappear { player.close(lesson.id) }
        .onChange(of: dl.tick) { if let v = lesson.video, player.owner == lesson.id, player.source == .file, !Downloads.has(v) { player.load(v, for: lesson.id, at: player.time, from: .youtube) } }      // its file was just removed
        .onChange(of: lib.target) { _, t in if t != nil, landed { land() } }
        .task { if let v = lesson.video { let c = await Task.detached { Library.cues(v.captions, from: v.start, to: v.end) }.value; if player.owner == lesson.id { cues = c; player.cues = c } } }
    }

    /// Slides first, then the transcript PDF.
    private var docs: [Doc] { lesson.docs + (lesson.video?.transcript.map { [Doc(id: lesson.id + "/transcript", title: "Transcript (PDF)", file: $0, kind: "pdf")] } ?? []) }

    private func start() {
        doc = doc ?? docs.first
        lib.update(lesson.id) { $0.seen = Date() }
        if let v = lesson.video {
            let p = lib.progress(lesson.id), end = v.end ?? .infinity
            var kept = 0.0
            let goal = lib.target?.time
            let from: Player.Source = Downloads.has(v) && !prefersYouTube ? .file : .youtube
            player.load(v, for: lesson.id, at: goal ?? (p.position >= end - 5 ? v.start : p.position), from: from, play: goal != nil)
            player.onTime = { [weak lib, weak player] t in if abs(t - kept) > 5 { kept = t; let d = player?.duration; lib?.update(lesson.id, quiet: true) { $0.position = t; $0.seen = Date(); $0.length = d ?? $0.length } } }
            player.onEnd = { [weak lib] in lib?.update(lesson.id) { $0.done = true; $0.position = v.start } }
            player.onLeave = { [weak lib] t in lib?.update(lesson.id, quiet: true) { $0.position = t } }
        }
        showPage(); landed = true
        DispatchQueue.main.async { lib.target = nil }
    }
    /// A search result for the lesson that's already open.
    private func land() {
        if let s = lib.target?.time { player.seek(s) }
        showPage(); DispatchQueue.main.async { lib.target = nil }
    }
    private func showPage() { if let t = lib.target, let d = t.doc, let x = docs.first(where: { $0.id == d }) { doc = x; jump = t.page; jumps += 1 } }
    /// The page on show, as a picture for the notes.
    private func shot() -> (Data, String, String)? {
        guard let d = doc, let p = pdf.view?.currentPage, let n = pdf.view?.document?.index(for: p) else { return nil }
        let b = p.bounds(for: .cropBox), turned = p.rotation % 180 != 0, w = 1400.0, size = NSSize(width: w, height: w * (turned ? b.width / b.height : b.height / b.width))
        guard let png = p.thumbnail(of: size, for: .cropBox).tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:]) else { return nil }
        return (png, "\(lesson.title) \(d.title) p\(n + 1).png", "\(d.title), page \(n + 1)")
    }

    // MARK: video side

    private func video(_ v: Video) -> some View {
        VStack(spacing: 0) {
            ZStack { Color.black; if player.source == .file { FileVideo(player: player.av) } else { WebVideo(web: player.web) }; if player.loading { ProgressView().controlSize(.large).tint(.white) } }
                .aspectRatio(16 / 9, contentMode: .fit).onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }.frame(maxHeight: lib.presenting ? .infinity : (tallNow ?? (videoHeight > 0 ? videoHeight : .infinity))).frame(maxWidth: .infinity).background(.black)
            if captions, lesson.video?.captions != nil { CaptionLine(spoken: player.spoken) }
            if !lib.presenting { ViewThatFits(in: .horizontal) { controls(v, true); controls(v, false) }.padding(10) }
            if !lib.presenting, v.start > 0 || v.end != nil { Text("This lesson is \(clock(v.start)) to \(v.end.map(clock) ?? "the end") of the recording.").font(.caption).foregroundStyle(.secondary).padding(.bottom, 8) }
            if let n = player.note { Label(n, systemImage: "exclamationmark.triangle").font(.callout).padding(.horizontal, 10).padding(.bottom, 8) }
        }
    }
    private func controls(_ v: Video, _ roomy: Bool) -> some View {
        HStack(spacing: 10) {
                Picker("Play from", selection: Binding(get: { player.source }, set: { s in prefersYouTube = s == .youtube; player.load(v, for: lesson.id, at: player.time, from: s, play: true) })) {
                    Text("This Mac").tag(Player.Source.file).disabled(!Downloads.has(v)); Text("YouTube").tag(Player.Source.youtube)
                }.pickerStyle(.segmented).fixedSize().labelsHidden().disabled(!Downloads.has(v))
                if roomy || !Downloads.has(v) { VideoStatus(video: v) }
                Spacer(minLength: 4)
                if !cues.isEmpty { Toggle("Captions", isOn: $captions).toggleStyle(.checkbox).fixedSize() }
                BookmarkButton(make: { Bookmark(lesson: lesson.id, time: player.time, label: player.spoken.cue.map { String($0.text.prefix(90)) } ?? lesson.title) }, lesson: lesson.id, key: true)
                Button("Open on YouTube", systemImage: "arrow.up.forward.square") { player.stop(); NSWorkspace.shared.open(URL(string: "https://www.youtube.com/watch?v=\(v.youtube)&t=\(Int(player.time))s")!) }.labelStyle(.iconOnly).help("Open on youtube.com at this point")
        }
    }
    private func below(_ v: Video) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("Transcript").tag("Transcript"); Text("Notes").tag("Notes"); Text("Write").tag("Write"); if !lesson.summary.isEmpty || lesson.readings != nil { Text("Summary").tag("Summary") } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.bottom, 8)
            Divider()
            switch tab {
            case "Notes": LessonNotes(lesson: lesson, slide: docs.isEmpty ? nil : shot)
            case "Write": PadPane(doc: paper.ink(lesson: lesson), small: true).id(lesson.id).gentle(rise: 0)
            case "Summary":
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !lesson.summary.isEmpty { Text(lesson.summary).lineSpacing(3) }
                        if let r = lesson.readings { Text("Suggested reading").font(.headline); ForEach(r, id: \.self) { x in VStack(alignment: .leading, spacing: 2) { Text(x.text); if let u = x.url.flatMap(URL.init) { Link(u.absoluteString, destination: u).font(.callout) } } } }
                    }.textSelection(.enabled).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            default: Transcript(cues: cues, spoken: player.spoken, lesson: lesson) { player.seek($0) }
            }
        }
    }

    // MARK: documents side

    /// Which document, and what to do with it; the lesser buttons fold into a menu when it's narrow.
    private func docBar(_ tight: Bool) -> some View {
        HStack(spacing: tight ? 5 : 8) {
            Picker("Document", selection: $doc) { ForEach(docs) { Text($0.title).tag(Optional($0)) } }.labelsHidden().frame(minWidth: tight ? 44 : 150)
            if let d = doc {
                if d.kind == "pdf" { BookmarkButton(make: { guard let p = pdf.view?.currentPage, let n = pdf.view?.document?.index(for: p) else { return nil }; return Bookmark(lesson: lesson.id, doc: d.id, page: n, label: "\(d.title), page \(n + 1)") }, lesson: lesson.id, key: lesson.video == nil) }
                if d.kind == "pdf" { MarkButton(mark: mark) }
                if tight { Menu("More", systemImage: "ellipsis") { Button("Open in \(d.kind == "pdf" ? "Preview" : "Another App")", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(Library.file(d.file)) }; Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)]) } }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize() }
                else { Button("Open in \(d.kind == "pdf" ? "Preview" : "Another App")", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(Library.file(d.file)) }.labelStyle(.iconOnly).help("Open in its own app"); Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)]) }.labelStyle(.iconOnly).help("Show in Finder") }
            }
        }
    }
    private var docPane: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) { docBar(false); docBar(true) }.padding(8)
            Divider()
            if let d = doc {
                if d.kind == "pdf" { MarkBar(mark: mark, source: Library.file(d.file)).clipped() }
                switch d.kind {
                case "pdf": PDFPane(doc: d, page: jump ?? lib.saved.pages[d.id] ?? 0, box: pdf, mark: mark) { lib.setPage(d.id, $0) }.id(d.id + "\(jump == nil ? 0 : jumps)")
                case "html": LocalPage(url: Library.file(d.file), scope: Library.file(d.file).deletingLastPathComponent())
                default: ContentUnavailableView { Label(d.title, systemImage: d.kind == "zip" ? "doc.zipper" : "doc") } description: { Text(d.kind == "zip" ? "A folder of code and data files." : "This .\(d.kind) file opens in another app.") } actions: { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)]) } }
                }
            }
        }
        .onChange(of: doc) { old, _ in if old != nil, lib.target == nil { jump = nil } }
    }
}

struct CaptionLine: View {
    @ObservedObject var spoken: Spoken
    var body: some View {       // fixed height, so the page never shifts between one line and two
        Text(spoken.cue?.text ?? "").font(.title3).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).frame(height: 54).padding(.horizontal, 16).background(.black).foregroundStyle(.white)
    }
}

struct Transcript: View {
    let cues: [Cue]
    @ObservedObject var spoken: Spoken
    let lesson: Lesson
    let go: (Double) -> Void
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var deck: Deck
    @EnvironmentObject var lib: Library
    @State private var filter = ""
    @State private var found: [Cue] = []
    @State private var wide = true                           // room for the longest line on one row
    @AppStorage("follow") private var follow = true
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 0) {
            HStack { TextField("Find in this lecture", text: $filter).textFieldStyle(.roundedBorder); Toggle("Follow", isOn: $follow).toggleStyle(.checkbox).help("Keep the current line in view") }.padding(8)
            ScrollViewReader { s in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filter.isEmpty ? cues : found) { c in CueRow(cue: c, now: c.id == spoken.cue?.id, wide: wide, go: go).equatable().id(c.id).contextMenu { Button("Add to Notes") { editor.open(lesson: lesson, lib.courseOf[lesson.id]); editor.addQuote(lesson.id, c) }; Button("New Flashcard") { deck.new(lesson: lesson.id, time: c.time) }; Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.text, forType: .string) } } }
                    }
                }
                .onChange(of: spoken.cue?.id) { old, n in
                    guard follow, filter.isEmpty, let n else { return }
                    // glide to the next line; jump straight there after a seek
                    if let old, abs(n - old) < 3, !still { withAnimation(.easeOut(duration: 0.25)) { s.scrollTo(n, anchor: .center) } } else { s.scrollTo(n, anchor: .center) }
                }
                .onGeometryChange(for: Bool.self) { $0.size.width >= 540 } action: { wide = $0; if let n = spoken.cue?.id { DispatchQueue.main.async { s.scrollTo(n, anchor: .center) } } }
                .onChange(of: cues.count) { if let n = spoken.cue?.id { DispatchQueue.main.async { s.scrollTo(n, anchor: .center) } } }
                .onAppear { if let n = spoken.cue?.id { s.scrollTo(n, anchor: .center) } }
            }
            .overlay { if lesson.video?.captions == nil { ContentUnavailableView("No transcript", systemImage: "text.quote", description: Text("MIT didn't publish one for this recording.")) } else if !filter.isEmpty, found.isEmpty { ContentUnavailableView.search(text: filter) } }
        }
        .onChange(of: filter) { _, f in found = cues.filter { $0.text.localizedCaseInsensitiveContains(f) } }
    }
}
/// Every row is the same height: with uneven rows the list can only guess where a distant line is, and jumps land in the wrong place.
struct CueRow: View, Equatable {
    let cue: Cue, now: Bool, wide: Bool, go: (Double) -> Void
    nonisolated static func == (a: CueRow, b: CueRow) -> Bool { a.cue.id == b.cue.id && a.now == b.now && a.wide == b.wide }
    var body: some View {
        Button { go(cue.time) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) { Text(clock(cue.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing); Text(cue.text).multilineTextAlignment(.leading).lineLimit(wide ? 1 : 2).minimumScaleFactor(0.8); Spacer(minLength: 0) }
                .frame(height: wide ? 25 : 41).padding(.horizontal, 10).background(now ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct Loaded: @unchecked Sendable { let pdf: PDFDocument? }

/// Lets the notes ask which page is showing.
final class PDFBox { weak var view: PDFView? }

struct PDFPane: NSViewRepresentable {
    let doc: Doc, page: Int, box: PDFBox; var mark: Markup?; let moved: (Int) -> Void
    func makeCoordinator() -> C { C() }
    func makeNSView(context: Context) -> PDFStage {
        let stage = PDFStage(), v = stage.pdf; v.backgroundColor = ground(context); box.view = v; v.alphaValue = 0
        let c = context.coordinator; c.moved = moved
        let url = Library.file(doc.file)
        Task { @MainActor [weak v] in
            let d = await Task.detached(priority: .userInitiated) { Loaded(pdf: PDFDocument(url: url)) }.value
            guard let v else { return }
            if let p = d.pdf { mark?.attach(v, p, file: doc.file, name: doc.title) }
            v.document = d.pdf; v.autoScales = true
            Self.show(v)
            if let p = v.document?.page(at: page) { v.go(to: PDFDestination(page: p, at: NSPoint(x: 0, y: p.bounds(for: .cropBox).maxY))); if page > 0 { c.moved?(page) } }
            c.token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { [weak v, weak c] _ in
                MainActor.assumeIsolated { if let v, let p = v.currentPage, let i = v.document?.index(for: p) { c?.moved?(i) } }
            }
        }
        return stage
    }
    /// The page eases in once it has loaded.
    private static func show(_ v: NSView) { NSAnimationContext.runAnimationGroup { $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.3; v.animator().alphaValue = 1 } }
    private func ground(_ c: Context) -> NSColor { c.environment.theme.side == nil ? .underPageBackgroundColor : NSColor(c.environment.theme.page) }
    func updateNSView(_ s: PDFStage, context: Context) { let v = s.pdf; v.backgroundColor = ground(context); context.coordinator.moved = moved; context.coordinator.mark = mark }
    static func dismantleNSView(_ v: PDFStage, coordinator c: C) { c.mark?.close() }
    @MainActor final class C { var moved: ((Int) -> Void)?; weak var mark: Markup?; nonisolated(unsafe) var token: NSObjectProtocol?; deinit { if let token { NotificationCenter.default.removeObserver(token) } } }
}

/// `Courseware --check`: open every document and video the catalog lists and report anything broken.
@MainActor func selfCheck() {
    Task { @MainActor in
        let lib = Library(); var bad: [String] = [], pdfs = 0, others = 0, videos = Set<String>(), missing = Set<String>(), cues = 0
        for l in lib.courses.flatMap(\.lessons) {
            for d in l.docs { let u = Library.file(d.file)
                if d.kind == "pdf" { if (PDFDocument(url: u)?.pageCount ?? 0) > 0 { pdfs += 1 } else { bad.append("pdf: \(d.file)") } }
                else if FileManager.default.fileExists(atPath: u.path) { others += 1 } else { bad.append("missing: \(d.file)") } }
            guard let v = l.video else { continue }
            let c = Library.cues(v.captions, from: v.start, to: v.end); cues += c.count; if c.isEmpty, v.captions != nil { bad.append("no captions: \(l.title)") }
            if let t = v.transcript, PDFDocument(url: Library.file(t)) == nil { bad.append("transcript: \(t)") }
            guard Downloads.has(v), let f = v.file else { missing.insert(v.file ?? l.title); continue }
            let a = AVURLAsset(url: Library.file(f)), s = (try? await a.load(.duration).seconds) ?? 0, ok = (try? await a.load(.isPlayable)) ?? false
            videos.insert(f); if !ok || s < 60 { bad.append("video: \(f)") }
            if let e = v.end, e > s + 5 { bad.append("clip ends at \(Int(e)) but \(f) is \(Int(s)) s") }
            if let last = c.last?.time, last > s + 5 { bad.append("captions run past \(f): \(Int(last)) vs \(Int(s))") }
        }
        func ms(_ n: String, _ limit: Double, _ f: () -> Void) { let t = CFAbsoluteTimeGetCurrent(); f(); let d = (CFAbsoluteTimeGetCurrent() - t) * 1000; print(String(format: "  %6.1f ms  %@", d, n)); if d > limit { bad.append("slow: \(n) took \(Int(d)) ms") } }
        print("timings:")
        ms("load catalog and progress", 150) { _ = Library() }
        let index = (try? Data(contentsOf: Library.root.appendingPathComponent("search.json"))) ?? Data(); var ps: [Passage] = []
        ms("read search index (in background)", 1500) { ps = (try? JSONDecoder().decode([Passage].self, from: index)) ?? [] }
        for q in ["a", "capital asset pricing", "black-scholes", "zzzz nothing"] { ms("search \"\(q)\"", 250) { _ = Results.match(ps, q) } }
        let long = lib.courses.flatMap(\.lessons).compactMap(\.video).max { Library.cues($0.captions, from: $0.start, to: $0.end).count < Library.cues($1.captions, from: $1.start, to: $1.end).count }!
        ms("read longest transcript", 200) { _ = Library.cues(long.captions, from: long.start, to: long.end) }
        let slow = lib.courses.flatMap(\.lessons).flatMap(\.docs).filter { $0.kind == "pdf" }.map { d -> (Double, String) in let t = CFAbsoluteTimeGetCurrent(); if let p = PDFDocument(url: Library.file(d.file))?.page(at: 0) { _ = p.thumbnail(of: NSSize(width: 800, height: 800), for: .cropBox) }; return ((CFAbsoluteTimeGetCurrent() - t) * 1000, d.title) }.max { $0.0 < $1.0 }!
        print(String(format: "  %6.1f ms  slowest first page: %@", slow.0, slow.1))
        let sample = "See [[CAPM]] and ![[slide.png]], tag #finance.\n\n> [!note] Idea\n> $\\beta = 1$\n\n- [ ] redo", ed = Editor(Vault()), (same, out) = await ed.trial(sample)
        if !same || !out.contains("[1:02](\(Library.link("15.401/x", 62)))") || !out.contains("[[CAPM]]") { bad.append("notes editor changed the text: \(out)") }
        for c in lib.courses { for p in c.pages where !FileManager.default.fileExists(atPath: Library.file(p.path).path) { bad.append("page: \(p.path)") } }
        print("courses \(lib.courses.count), lessons \(lib.lessons.count), PDFs \(pdfs), other files \(others), caption lines \(cues), videos on disk \(videos.count), not downloaded \(missing.count)")
        print(bad.isEmpty ? "no problems" : "PROBLEMS:\n" + bad.joined(separator: "\n")); exit(bad.isEmpty ? 0 : 1)
    }
}
