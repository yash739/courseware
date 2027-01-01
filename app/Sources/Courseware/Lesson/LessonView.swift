import AVFoundation
import PDFKit
import SwiftUI

// A lecture beside its slides, with the transcript, notes and pad below it.

struct LessonView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var dl: Downloads
    let lesson: Lesson
    @EnvironmentObject var player: Player
    @State private var doc: Doc?
    @State private var jump: Int?
    @State private var jumps = 0  // so the same page can be jumped to twice
    @State private var pdf = PDFBox()
    @StateObject private var mark = Markup()
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var paper: Paper
    @State private var cues: [Cue] = []
    @State private var landed = false
    @AppStorage("tab") private var tab = "Transcript"
    @AppStorage("prefersYouTube") private var prefersYouTube = false
    @AppStorage("captions") private var captions = true
    @AppStorage("videoHeight") private var videoHeight = 0.0  // 0: as large as the pane allows
    @State private var tall = 0.0
    @State private var tallFrom = 0.0
    @State private var tallNow: Double?

    var body: some View {
        Group {
            if let v = lesson.video {
                let left = VStack(spacing: 0) {
                    if lib.presenting { Spacer(minLength: 0) }
                    video(v)
                    if lib.presenting {
                        Spacer(minLength: 0)
                    } else {
                        Divide(
                            tall: false, began: { tallFrom = tall }, moved: { tallNow = max(150, tallFrom + $0) },
                            done: {
                                if let t = tallNow { videoHeight = t }
                                tallNow = nil
                            }, reset: { withAnimation(Ease.swap) { videoHeight = 0 } })
                        below(v)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if docs.isEmpty {
                    left
                } else {
                    Split("video", at: 0.5, 400, 320) {
                        left
                    } b: {
                        docPane
                    }
                }
            } else if lesson.docs.isEmpty {
                ContentUnavailableView(
                    lesson.title, systemImage: "person.2",
                    description: Text(
                        [
                            lesson.by,
                            lesson.summary.isEmpty ? "MIT hasn't published any material for this class." : lesson.summary,
                        ].filter { !$0.isEmpty }.joined(separator: "\n\n")))
            } else {
                Split("document", at: 0.62, 380, 340) {
                    docPane
                } b: {
                    LessonNotes(lesson: lesson, slide: shot)
                }
            }
        }
        .pageBar(
            lesson.title,
            [lesson.when, lib.courseOf[lesson.id]?.title, lesson.by].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                separator: ", "), search: "Search this lesson"
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Previous Lesson", systemImage: "backward.end") {
                    if let l = lib.neighbour(lesson.id, -1) { lib.open(l.id) }
                }.disabled(lib.neighbour(lesson.id, -1) == nil)
                Button("Next Lesson", systemImage: "forward.end") { if let l = lib.neighbour(lesson.id, 1) { lib.open(l.id) } }
                    .disabled(lib.neighbour(lesson.id, 1) == nil)
                if lesson.video != nil {
                    Button(
                        lib.presenting ? "Stop Presenting" : "Present",
                        systemImage: lib.presenting ? "xmark.rectangle" : "rectangle.inset.filled.and.person.filled"
                    ) { lib.presenting.toggle() }.help(
                        lib.presenting
                            ? "Bring back the sidebar and your notes" : "Show only the lecture and slides, for sharing on a call")
                }
                let done = lib.progress(lesson.id).done
                Button(done ? "Done" : "Mark as Done", systemImage: done ? "checkmark.circle.fill" : "checkmark.circle") {
                    lib.update(lesson.id) { $0.done.toggle() }
                }
            }
        }
        .onAppear(perform: start)
        .onDisappear { player.close(lesson.id) }
        .onChange(of: dl.tick) {
            if let v = lesson.video, player.owner == lesson.id, player.source == .file, !Downloads.has(v) {
                player.load(v, for: lesson.id, at: player.time, from: .youtube)
            }
        }  // its file was just removed
        .onChange(of: lib.target) { _, t in if t != nil, landed { land() } }
        .task {
            if let v = lesson.video {
                let c = await Task.detached { Library.cues(v.captions, from: v.start, to: v.end) }.value
                if player.owner == lesson.id {
                    cues = c
                    player.cues = c
                }
            }
        }
    }

    /// Slides first, then the transcript PDF.
    private var docs: [Doc] {
        lesson.docs
            + (lesson.video?.transcript.map {
                [Doc(id: lesson.id + "/transcript", title: "Transcript (PDF)", file: $0, kind: "pdf")]
            } ?? [])
    }

    private func start() {
        doc = doc ?? docs.first
        lib.update(lesson.id) { $0.seen = Date() }
        if let v = lesson.video {
            let p = lib.progress(lesson.id), end = v.end ?? .infinity
            var kept = 0.0
            let goal = lib.target?.time
            let from: Player.Source = Downloads.has(v) && !prefersYouTube ? .file : .youtube
            player.load(
                v, for: lesson.id, at: goal ?? (p.position >= end - 5 ? v.start : p.position), from: from, play: goal != nil)
            player.onTime = { [weak lib, weak player] t in
                if abs(t - kept) > 5 {
                    kept = t
                    let d = player?.duration
                    lib?.update(lesson.id, quiet: true) {
                        $0.position = t
                        $0.seen = Date()
                        $0.length = d ?? $0.length
                    }
                }
            }
            player.onEnd = { [weak lib] in
                lib?.update(lesson.id) {
                    $0.done = true
                    $0.position = v.start
                }
            }
            player.onLeave = { [weak lib] t in lib?.update(lesson.id, quiet: true) { $0.position = t } }
        }
        showPage()
        landed = true
        DispatchQueue.main.async { lib.target = nil }
    }
    /// A search result for the lesson that's already open.
    private func land() {
        if let s = lib.target?.time { player.seek(s) }
        showPage()
        DispatchQueue.main.async { lib.target = nil }
    }
    private func showPage() {
        if let t = lib.target, let d = t.doc, let x = docs.first(where: { $0.id == d }) {
            doc = x
            jump = t.page
            jumps += 1
        }
    }
    /// The page on show, as a picture for the notes.
    private func shot() -> (Data, String, String)? {
        guard let d = doc, let p = pdf.view?.currentPage, let n = pdf.view?.document?.index(for: p) else { return nil }
        let b = p.bounds(for: .cropBox), turned = p.rotation % 180 != 0, w = 1400.0,
            size = NSSize(width: w, height: w * (turned ? b.width / b.height : b.height / b.width))
        guard
            let png = p.thumbnail(of: size, for: .cropBox).tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(
                using: .png, properties: [:])
        else { return nil }
        return (png, "\(lesson.title) \(d.title) p\(n + 1).png", "\(d.title), page \(n + 1)")
    }

    // MARK: video side

    private func video(_ v: Video) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if player.source == .file { FileVideo(player: player.av) } else { WebVideo(web: player.web) }
                if player.loading { ProgressView().controlSize(.large).tint(.white) }
            }
            .aspectRatio(16 / 9, contentMode: .fit).onGeometryChange(for: Double.self) {
                $0.size.height
            } action: {
                tall = $0
            }.frame(maxHeight: lib.presenting ? .infinity : (tallNow ?? (videoHeight > 0 ? videoHeight : .infinity))).frame(
                maxWidth: .infinity
            ).background(.black)
            if captions, lesson.video?.captions != nil { CaptionLine(spoken: player.spoken) }
            if !lib.presenting {
                ViewThatFits(in: .horizontal) {
                    controls(v, true)
                    controls(v, false)
                }.padding(10)
            }
            if !lib.presenting, v.start > 0 || v.end != nil {
                Text("This lesson is \(clock(v.start)) to \(v.end.map(clock) ?? "the end") of the recording.").font(.caption)
                    .foregroundStyle(.secondary).padding(.bottom, 8)
            }
            if let n = player.note {
                Label(n, systemImage: "exclamationmark.triangle").font(.callout).padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
    }
    private func controls(_ v: Video, _ roomy: Bool) -> some View {
        HStack(spacing: 10) {
            Picker(
                "Play from",
                selection: Binding(
                    get: { player.source },
                    set: { s in
                        prefersYouTube = s == .youtube
                        player.load(v, for: lesson.id, at: player.time, from: s, play: true)
                    })
            ) {
                Text("This Mac").tag(Player.Source.file).disabled(!Downloads.has(v))
                Text("YouTube").tag(Player.Source.youtube)
            }.pickerStyle(.segmented).fixedSize().labelsHidden().disabled(!Downloads.has(v))
            if roomy || !Downloads.has(v) { VideoStatus(video: v) }
            Spacer(minLength: 4)
            if !cues.isEmpty { Toggle("Captions", isOn: $captions).toggleStyle(.checkbox).fixedSize() }
            BookmarkButton(
                make: {
                    Bookmark(
                        lesson: lesson.id, time: player.time,
                        label: player.spoken.cue.map { String($0.text.prefix(90)) } ?? lesson.title)
                }, lesson: lesson.id, key: true)
            Button("Open on YouTube", systemImage: "arrow.up.forward.square") {
                player.stop()
                NSWorkspace.shared.open(URL(string: "https://www.youtube.com/watch?v=\(v.youtube)&t=\(Int(player.time))s")!)
            }.labelStyle(.iconOnly).help("Open on youtube.com at this point")
        }
    }
    private func below(_ v: Video) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Transcript").tag("Transcript")
                Text("Notes").tag("Notes")
                Text("Write").tag("Write")
                if !lesson.summary.isEmpty || lesson.readings != nil { Text("Summary").tag("Summary") }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.bottom, 8)
            Divider()
            switch tab {
            case "Notes": LessonNotes(lesson: lesson, slide: docs.isEmpty ? nil : shot)
            case "Write": PadPane(doc: paper.ink(lesson: lesson), small: true).id(lesson.id).gentle(rise: 0)
            case "Summary":
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !lesson.summary.isEmpty { Text(lesson.summary).lineSpacing(3) }
                        if let r = lesson.readings {
                            Text("Suggested reading").font(.headline)
                            ForEach(r, id: \.self) { x in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x.text)
                                    if let u = x.url.flatMap(URL.init) { Link(u.absoluteString, destination: u).font(.callout) }
                                }
                            }
                        }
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
            Picker("Document", selection: $doc) { ForEach(docs) { Text($0.title).tag(Optional($0)) } }.labelsHidden().frame(
                minWidth: tight ? 44 : 150)
            if let d = doc {
                if d.kind == "pdf" {
                    BookmarkButton(
                        make: {
                            guard let p = pdf.view?.currentPage, let n = pdf.view?.document?.index(for: p) else { return nil }
                            return Bookmark(lesson: lesson.id, doc: d.id, page: n, label: "\(d.title), page \(n + 1)")
                        }, lesson: lesson.id, key: lesson.video == nil)
                }
                if d.kind == "pdf" { MarkButton(mark: mark) }
                if tight {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Open in \(d.kind == "pdf" ? "Preview" : "Another App")", systemImage: "arrow.up.forward.app") {
                            NSWorkspace.shared.open(Library.file(d.file))
                        }
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)])
                        }
                    }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
                } else {
                    Button("Open in \(d.kind == "pdf" ? "Preview" : "Another App")", systemImage: "arrow.up.forward.app") {
                        NSWorkspace.shared.open(Library.file(d.file))
                    }.labelStyle(.iconOnly).help("Open in its own app")
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)])
                    }.labelStyle(.iconOnly).help("Show in Finder")
                }
            }
        }
    }
    private var docPane: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                docBar(false)
                docBar(true)
            }.padding(8)
            Divider()
            if let d = doc {
                if d.kind == "pdf" { MarkBar(mark: mark, source: Library.file(d.file)).clipped() }
                switch d.kind {
                case "pdf":
                    PDFPane(doc: d, page: jump ?? lib.saved.pages[d.id] ?? 0, box: pdf, mark: mark) { lib.setPage(d.id, $0) }.id(
                        d.id + "\(jump == nil ? 0 : jumps)")
                case "html": LocalPage(url: Library.file(d.file), scope: Library.file(d.file).deletingLastPathComponent())
                default:
                    ContentUnavailableView {
                        Label(d.title, systemImage: d.kind == "zip" ? "doc.zipper" : "doc")
                    } description: {
                        Text(d.kind == "zip" ? "A folder of code and data files." : "This .\(d.kind) file opens in another app.")
                    } actions: {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Library.file(d.file)]) }
                    }
                }
            }
        }
        .onChange(of: doc) { old, _ in if old != nil, lib.target == nil { jump = nil } }
    }
}
