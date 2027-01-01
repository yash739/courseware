import SwiftUI

// A course's page: its lessons, its notes and its downloads.

struct CourseView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var store: Store
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var paper: Paper
    let course: Course
    @State private var asking = false
    @State private var tab = "Lessons"
    private var notes: [Note] { vault.notes.filter { lib.course(of: $0)?.id == course.id } }
    var body: some View {
        VStack(spacing: 0) {
            if tab == "Notes" {
                NotesPane(course: course).frame(maxWidth: .infinity, maxHeight: .infinity).gentle(rise: 0).transition(.opacity)
            } else {
                lessons.transition(.opacity)
            }
        }.animation(Ease.swap, value: tab)
            .onChange(of: tab, initial: true) { lib.wantsNotes = tab == "Notes" }.onDisappear { lib.wantsNotes = false }
            .onAppear {
                if lib.wantNotes {
                    tab = "Notes"
                    lib.wantNotes = false
                }
            }.onChange(of: lib.wantNotes) {
                if lib.wantNotes {
                    tab = "Notes"
                    lib.wantNotes = false
                }
            }
            .pageBar(
                course.title,
                [course.number ?? course.id, course.term, course.level, course.instructors.joined(separator: ", ")].filter {
                    !$0.isEmpty
                }.joined(separator: "  ·  "), search: tab == "Notes" ? "Search this course's notes" : "Search this course"
            ) {
                Picker("Show", selection: $tab) {
                    Text("Lessons").tag("Lessons")
                    Text(notes.isEmpty ? "Notes" : "Notes (\(notes.count))").tag("Notes")
                }.pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize()
            }
    }
    private var lessons: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        if let i = course.image {
                            Picture(i) { await Art.course(i) }.frame(width: 250, height: 168).clipShape(
                                RoundedRectangle(cornerRadius: 10))
                        }
                        intro.frame(minWidth: 560)
                    }
                    intro
                }
                strip
                CourseDownloads(course: course)
                // two columns when there's room, split so they end at about the same height
                let (a, b) = halves
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        column(a).frame(minWidth: 430, maxWidth: .infinity)
                        column(b).frame(minWidth: 430, maxWidth: .infinity)
                    }
                    column(course.sections)
                }
            }
            .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320, alignment: .leading).frame(
                maxWidth: .infinity)
        }
    }
    /// The latest notes for this course, a click away from its lessons.
    private var strip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your Notes").font(.headline).heading()
                Spacer()
                Button("Type", systemImage: "square.and.pencil") {
                    vault.create(course)
                    tab = "Notes"
                }
                Button("Write by Hand", systemImage: "pencil.and.scribble") {
                    paper.write(course)
                    tab = "Notes"
                }
                Button("Upload", systemImage: "doc.viewfinder") {
                    paper.choose(course: course)
                    tab = "Notes"
                }
                if notes.count > 3 { Button("See All \(notes.count)") { tab = "Notes" } }
            }.fixedSize(horizontal: false, vertical: true)
            if notes.isEmpty {
                Text("Nothing yet. Notes you take for this course show up here.").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(notes.prefix(3)) { n in
                        Button {
                            vault.selected = n.path
                            tab = "Notes"
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: n.icon).foregroundStyle(.tint).frame(width: 18)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(n.title).fontWeight(.medium).lineLimit(1)
                                    Text(
                                        n.unread
                                            ? (n.written ? "Handwriting" : "Pages, not read yet")
                                            : n.preview.isEmpty ? "Empty" : n.preview
                                    ).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                                }
                                Spacer(minLength: 0)
                            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(
                                .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9)
                            ).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel(10)
    }
    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(course.about).textSelection(.enabled).lineSpacing(3)
            HStack(spacing: 14) {
                let all = course.lessons.reduce(0) { $0 + ($1.seconds ?? 0) }, left = lib.left(course)
                Meter(lib.share(course)).frame(maxWidth: 320)
                Text(
                    "\(course.lessons.filter { lib.progress($0.id).done }.count) of \(course.lessons.count) done. "
                        + (left < all ? "\(span(left)) left of about \(span(all))" : "About \(span(all)) in all")
                ).monospacedDigit().foregroundStyle(.secondary)
            }.help(spanHelp)
            HStack {
                if let n = course.lessons.first(where: { !lib.progress($0.id).done }) {
                    Button(lib.share(course) > 0 ? "Continue" : "Start", systemImage: "play.fill") { lib.open(n.id) }.buttonStyle(
                        .glassProminent)
                }
                Button("Course Site, Offline") { lib.route = .page(Page(title: course.title, path: course.home)) }.fixedSize()
                if !course.pages.isEmpty {
                    Menu("MIT's Pages") { ForEach(course.pages) { p in Button(p.title) { lib.route = .page(p) } } }.fixedSize()
                }
                Spacer()
                Button("Remove Course…") { asking = true }.fixedSize()
            }
            .confirmationDialog("Remove \(course.title)?", isPresented: $asking) {
                Button(People.all().count > 1 ? "Remove from My Courses" : "Move to Trash", role: .destructive) {
                    store.remove(course)
                }
            } message: {
                Text(
                    People.all().count > 1
                        ? "It leaves your list. Its files stay on this Mac for the others, and your notes and progress are kept."
                        : "Its files and downloaded videos move to the Trash. Your notes and progress are kept.")
            }
        }
    }
    private var halves: ([Section], [Section]) {
        let size = { (s: Section) in s.lessons.count + 2 }, all = course.sections.reduce(0) { $0 + size($1) }
        var sum = 0, n = 0
        for s in course.sections {
            if sum + size(s) / 2 >= all / 2, n > 0 { break }
            sum += size(s)
            n += 1
        }
        return (Array(course.sections.prefix(n)), Array(course.sections.dropFirst(n)))
    }
    private func column(_ ss: [Section]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(ss) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.title).font(.headline).heading()
                        Spacer()
                        if let w = s.when { Text(w).font(.callout).foregroundStyle(.secondary) }
                    }.padding(.bottom, 4)
                    ForEach(s.lessons) { l in
                        HStack(spacing: 8) {
                            Button {
                                lib.open(l.id)
                            } label: {
                                HStack {
                                    LessonRow(lesson: l)
                                    Spacer(minLength: 12)
                                    if let w = l.when, s.lessons.count > 1 {
                                        Text(w).font(.callout).foregroundStyle(.secondary).fixedSize().padding(.trailing, 6)
                                    }
                                    Text((l.seconds ?? 0) > 0 ? span(l.seconds!) : "").font(.callout).foregroundStyle(.secondary)
                                        .monospacedDigit().fixedSize()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).padding(.vertical, 6)
                            if let v = l.video, v.file != nil { DownloadDot(video: v) }
                        }
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel(10)
            }
        }
    }
}

/// A course's recordings: how many are on this Mac, and one button for the rest.
struct CourseDownloads: View {
    @EnvironmentObject var dl: Downloads
    let course: Course
    @State private var asking = false
    private var all: [Video] {
        var seen = Set<String>()
        return course.lessons.compactMap(\.video).filter { $0.file.map { seen.insert($0).inserted } ?? false }
    }  // several lessons can share a recording
    private func size(_ v: [Video]) -> String { Int64(v.reduce(0) { $0 + $1.bytes }).formatted(.byteCount(style: .file)) }
    var body: some View {
        let _ = dl.tick, all = all, have = all.filter(Downloads.has), rest = all.filter { !Downloads.has($0) },
            busy = rest.filter { dl.progress[$0.file!] != nil }
        if !all.isEmpty {
            HStack(spacing: 16) {
                Image(systemName: rest.isEmpty ? "arrow.down.circle.fill" : "arrow.down.circle").font(.title2).foregroundStyle(
                    .tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        rest.isEmpty
                            ? "All \(all.count) recordings are on this Mac"
                            : have.isEmpty
                                ? "\(all.count) recordings, streaming from YouTube"
                                : "\(have.count) of \(all.count) recordings on this Mac"
                    ).font(.headline)
                    if busy.isEmpty {
                        Text(rest.isEmpty ? "\(size(have)), ready to watch offline" : "Download them to watch offline").font(
                            .callout
                        ).foregroundStyle(.secondary)
                    } else {
                        ProgressView(
                            value: (Double(have.count) + busy.reduce(0) { $0 + (dl.progress[$1.file!] ?? 0) }) / Double(all.count)
                        ).frame(maxWidth: 320)
                    }
                }
                Spacer()
                if !busy.isEmpty {
                    Button("Stop") { busy.forEach(dl.cancel) }
                } else if !rest.isEmpty {
                    Button("Download \(have.isEmpty ? "All" : "the Rest") (\(size(rest)))") { rest.forEach(dl.start) }
                }
                if !have.isEmpty, busy.isEmpty { Button("Remove…") { asking = true } }
            }.controlSize(.large).padding(16).panel(10)
                .confirmationDialog("Remove this course's \(have.count) downloaded recordings?", isPresented: $asking) {
                    Button("Move to Trash", role: .destructive) { have.forEach(dl.remove) }
                } message: {
                    Text("This frees \(size(have)) once the Trash is emptied. You can still stream them, or download them again.")
                }
                .task(id: have.count) {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(3))
                        if all.filter(Downloads.has).count != have.count { dl.refresh() }
                    }
                }  // files can also arrive from tools/get_videos.py
        }
    }
}

/// One lesson's recording, as a small button at the end of its row.
struct DownloadDot: View {
    @EnvironmentObject var dl: Downloads
    let video: Video
    var body: some View {
        let _ = dl.tick, f = video.file ?? ""
        Group {
            if let p = dl.progress[f] {
                Button {
                    dl.cancel(video)
                } label: {
                    ZStack {
                        Circle().stroke(.quaternary, lineWidth: 2.5)
                        Circle().trim(from: 0, to: p).stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.system(size: 7))
                    }.frame(width: 18, height: 18)
                }.help("Stop downloading")
            } else if Downloads.has(video) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint).help("Downloaded, on this Mac").contextMenu {
                    Button("Move Recording to Trash") { dl.remove(video) }
                }
            } else {
                Button {
                    dl.start(video)
                } label: {
                    Image(systemName: dl.failed[f] == nil ? "arrow.down.circle" : "exclamationmark.circle").foregroundStyle(
                        dl.failed[f] == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }.help(dl.failed[f] ?? "Download (\(Int64(video.bytes).formatted(.byteCount(style: .file))))")
            }
        }.buttonStyle(.plain).font(.title3).frame(width: 30, height: 28).contentShape(Rectangle())
    }
}

struct VideoStatus: View {
    @EnvironmentObject var dl: Downloads
    let video: Video
    var body: some View {
        let _ = dl.tick
        if let f = video.file, let p = dl.progress[f] {
            ProgressView(value: p).frame(width: 90)
            Button("Cancel") { dl.cancel(video) }.controlSize(.small)
        } else if Downloads.has(video) {
            Label("On this Mac", systemImage: "checkmark").foregroundStyle(.secondary).font(.caption).lineLimit(1).fixedSize()
        } else {
            if let e = video.file.flatMap({ dl.failed[$0] }) {
                Label("Download failed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red).help(e)
            }
            Button("Download \(Int64(video.bytes).formatted(.byteCount(style: .file)))") { dl.start(video) }.controlSize(.small)
        }
    }
}
