import SwiftUI

// MARK: problem sets and exams, from every course

struct Work: Identifiable, Hashable { let id, title, lesson, course: String; let kind: Kind; let tasks, answers: [Doc]; let seconds: Double; let own: Bool
    enum Kind: String, CaseIterable { case sets = "Problem sets", exams = "Exams", cases = "Cases" } }

extension Library {
    /// Lessons that are problem sets, exams or cases, plus any tucked inside a lecture's files.
    nonisolated static func work(_ courses: [Course]) -> [Work] {
        func kind(_ s: String) -> Work.Kind? { let t = s.lowercased(); return t.contains(#/\b(exams?|midterm|quiz|practice final)\b|^(practice )?final\b/#) ? .exams : t.contains(#/\b(problem sets?|assignments?|homework|practice problems)\b/#) ? .sets : t.contains(#/\bcase:/#) ? .cases : nil }
        func solved(_ d: Doc) -> Bool { d.title.lowercased().contains(#/solution|answer/#) && !d.title.lowercased().contains("with solution") }
        var out: [Work] = [], used = Set<String>()
        for c in courses { for l in c.lessons {
            if l.video == nil, let k = kind(l.title), !l.docs.isEmpty { l.docs.forEach { used.insert($0.file) }; out.append(Work(id: l.id, title: l.title, lesson: l.id, course: c.id, kind: k, tasks: l.docs.filter { !solved($0) }, answers: l.docs.filter(solved), seconds: l.seconds ?? 3600, own: true)); continue }
            var groups: [(String, [Doc])] = []
            for d in l.docs where !used.contains(d.file) { guard let k = kind(d.title), k != .cases else { continue }; used.insert(d.file)
                let base = d.title.replacingOccurrences(of: "(?i)[\\s,:(-]*\\b(with )?(solutions?|answers?)\\b\\)?", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                if let i = groups.firstIndex(where: { $0.0 == base }) { groups[i].1.append(d) } else { groups.append((base, [d])) } }
            for (t, ds) in groups { out.append(Work(id: l.id + "#" + t, title: t, lesson: l.id, course: c.id, kind: kind(t) ?? .sets, tasks: ds.filter { !solved($0) }, answers: ds.filter(solved), seconds: 3600, own: false)) }
        } }
        return out
    }
    func finished(_ w: Work) -> Bool { w.own ? progress(w.lesson).done : saved.worked?.contains(w.id) == true }
    func finish(_ w: Work) { if w.own { update(w.lesson) { $0.done.toggle() } } else { objectWillChange.send(); var s = Set(saved.worked ?? []); if s.remove(w.id) == nil { s.insert(w.id) }; saved.worked = s.sorted(); save() } }
}

struct WorkView: View {
    @EnvironmentObject var lib: Library
    @State private var all: [Work] = []
    @State private var kind: Work.Kind?
    @AppStorage("workHideDone") private var hide = false
    var body: some View {
        let some = all.filter { (kind == nil || $0.kind == kind) && !(hide && lib.finished($0)) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 14) {
                    Picker("Show", selection: $kind.animation(Ease.swap)) { Text("All").tag(Work.Kind?.none); ForEach(Work.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Toggle("Hide finished", isOn: $hide.animation(Ease.swap)).toggleStyle(.checkbox)
                }.controlSize(.large)
                ForEach(Array(lib.near.filter { c in some.contains { $0.course == c.id } }.enumerated()), id: \.element.id) { n, c in
                    let mine = some.filter { $0.course == c.id }, every = all.filter { $0.course == c.id && (kind == nil || $0.kind == kind) }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) { Text(c.title).font(.title3.bold()).lineLimit(1).heading(); Spacer(); Text("\(every.filter(lib.finished).count) of \(every.count) done").foregroundStyle(.secondary).monospacedDigit() }
                        VStack(spacing: 0) { ForEach(Array(mine.enumerated()), id: \.element.id) { i, w in if i > 0 { Divider().padding(.leading, 50) }; WorkRow(w: w) } }.panel(10)
                    }.gentle(n, key: "work-" + c.id)
                }
                if some.isEmpty, !all.isEmpty { ContentUnavailableView("Nothing left here", systemImage: "checkmark.circle").gentle() }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320).frame(maxWidth: .infinity)
        }
        .pageBar("Problem Sets & Exams", all.isEmpty ? "" : "\(all.filter { !lib.finished($0) }.count) to do", search: "Search problem sets and exams")
        .task(id: lib.courses.map(\.id)) { let c = lib.courses; all = await Task.detached(priority: .userInitiated) { Library.work(c) }.value }
    }
}
private struct WorkRow: View {
    @EnvironmentObject var lib: Library
    let w: Work
    var body: some View {
        let done = lib.finished(w)
        HStack(spacing: 12) {
            Button { withAnimation(Ease.swap) { lib.finish(w) } } label: { Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(done ? .green : .secondary).frame(width: 32, height: 40).contentShape(Rectangle()) }.buttonStyle(.plain).help(done ? "Mark as not done" : "Mark as done")
            Button { go(w.tasks.first ?? w.answers.first) } label: {
                VStack(alignment: .leading, spacing: 2) { Text(w.title).fontWeight(.medium).foregroundStyle(done ? .secondary : .primary).lineLimit(2).multilineTextAlignment(.leading); Text([w.kind == .sets ? "" : String(w.kind.rawValue.dropLast()), "about \(span(w.seconds))", lib.lessons[w.lesson]?.due ?? "", w.title.lowercased().contains("with solution") ? "" : w.answers.isEmpty ? "no solutions from MIT" : ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if w.tasks.count > 1 { Menu("Files") { ForEach(w.tasks) { d in Button(d.title) { go(d) } } }.fixedSize() }
            if w.answers.count == 1 { Button("Solutions") { go(w.answers[0]) } } else if w.answers.count > 1 { Menu("Solutions") { ForEach(w.answers) { d in Button(d.title) { go(d) } } }.fixedSize() }
        }.padding(.horizontal, 12).padding(.vertical, 8).contextMenu { Button("Study Today") { lib.schedule(w.lesson, Date()) }; Button("Study Tomorrow") { lib.schedule(w.lesson, Date().addingTimeInterval(86400)) } }
    }
    private func go(_ d: Doc?) { lib.open(w.lesson, d.map { Target(doc: $0.id) }) }
}

// MARK: bookmarks

struct Bookmark: Codable, Identifiable, Hashable { var id = UUID().uuidString; var lesson: String; var time: Double?; var doc: String?; var page: Int?; var label: String; var made = Date() }
extension Library {
    var bookmarks: [Bookmark] { (saved.bookmarks ?? []).filter { lessons[$0.lesson] != nil } }
    func mark(_ b: Bookmark) { objectWillChange.send(); saved.bookmarks = (saved.bookmarks ?? []) + [b]; save() }
    func relabel(_ id: String, _ s: String) { objectWillChange.send(); saved.bookmarks = saved.bookmarks?.map { var b = $0; if b.id == id { b.label = s }; return b }; save() }
    func unmark(_ id: String) { objectWillChange.send(); saved.bookmarks?.removeAll { $0.id == id }; save() }
    func open(_ b: Bookmark) { open(b.lesson, Target(time: b.time, doc: b.doc, page: b.page)) }
    func place(_ b: Bookmark) -> String { b.time.map(clock) ?? "\(lessons[b.lesson]?.docs.first { $0.id == b.doc }?.title ?? "Page"), page \((b.page ?? 0) + 1)" }
}
/// Adds a bookmark here and now, then offers to name it.
struct BookmarkButton: View {
    @EnvironmentObject var lib: Library
    let make: () -> Bookmark?
    var lesson = ""
    var key = false                                          // whether ⌘B belongs to this button
    @State private var new: Bookmark?
    @State private var label = ""
    var body: some View {
        let mine = lib.bookmarks.filter { $0.lesson == lesson }
        HStack(spacing: 4) {
            Button("Bookmark", systemImage: new == nil ? "bookmark" : "bookmark.fill") { if let b = make() { lib.mark(b); label = b.label; new = b } }.labelStyle(.iconOnly).keyboardShortcut(key ? KeyboardShortcut("b", modifiers: .command) : nil).help("Bookmark this " + (key ? "moment (⌘B)" : "page"))
                .popover(item: $new, arrowEdge: .bottom) { b in
                    VStack(alignment: .leading, spacing: 10) { Text("Bookmarked at \(lib.place(b))").font(.headline); TextField("Name", text: $label).textFieldStyle(.roundedBorder).frame(width: 280).onSubmit { new = nil }
                        HStack { Button("Remove") { lib.unmark(b.id); label = b.label; new = nil }; Spacer(); Button("Done") { new = nil }.keyboardShortcut(.defaultAction) } }.padding(16).onDisappear { let t = label.trimmingCharacters(in: .whitespaces); if !t.isEmpty, t != b.label { lib.relabel(b.id, t) } }
                }
            if key, !mine.isEmpty { Menu("\(mine.count)") { ForEach(mine.sorted { ($0.time ?? 0) < ($1.time ?? 0) }) { b in Button("\(lib.place(b))  \(b.label)") { lib.open(b) } } }.fixedSize().help("This lesson's bookmarks") }
        }
    }
}
struct BookmarksView: View {
    @EnvironmentObject var lib: Library
    @State private var naming: String?
    @State private var label = ""
    @FocusState private var typing: Bool
    var body: some View {
        let all = lib.bookmarks.filter { b in let t = fold(b.label + " " + (lib.lessons[b.lesson]?.title ?? "")); return lib.words.allSatisfy { t.contains($0) } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(Array(lib.near.filter { c in all.contains { lib.courseOf[$0.lesson]?.id == c.id } }.enumerated()), id: \.element.id) { n, c in
                    let mine = all.filter { lib.courseOf[$0.lesson]?.id == c.id }.sorted { $0.made > $1.made }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(c.title).font(.title3.bold()).lineLimit(1).heading()
                        VStack(spacing: 0) { ForEach(Array(mine.enumerated()), id: \.element.id) { i, b in if i > 0 { Divider().padding(.leading, 46) }; row(b) } }.panel(10)
                    }.gentle(n, key: "marks-" + c.id)
                }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320).frame(maxWidth: .infinity)
        }
        .overlay { if all.isEmpty { ContentUnavailableView("No bookmarks yet", systemImage: "bookmark", description: Text("Press ⌘B during a lecture to keep a moment, or use the bookmark button above any slides to keep a page.")).gentle() } }
        .pageBar("Bookmarks", all.isEmpty ? "" : "\(all.count) saved", search: "Search your bookmarks")
    }
    private func row(_ b: Bookmark) -> some View {
        HStack(spacing: 12) {
            Image(systemName: b.time != nil ? "play.circle" : "doc.text").font(.title3).foregroundStyle(.tint).frame(width: 24)
            if naming == b.id { TextField("Name", text: $label).textFieldStyle(.roundedBorder).focused($typing).onSubmit { end(b) }.onChange(of: typing) { if !typing { end(b) } }.onExitCommand { naming = nil } }
            else { Button { lib.open(b) } label: { VStack(alignment: .leading, spacing: 2) { Text(b.label).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading); Text(lib.lessons[b.lesson]?.title ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain) }
            Text(lib.place(b)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            Menu("More", systemImage: "ellipsis") { Button("Rename") { rename(b) }; Button("Delete") { withAnimation(Ease.swap) { lib.unmark(b.id) } } }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
        }.padding(.horizontal, 12).padding(.vertical, 9).contextMenu { Button("Rename") { rename(b) }; Button("Delete") { withAnimation(Ease.swap) { lib.unmark(b.id) } } }
    }
    private func rename(_ b: Bookmark) { label = b.label; naming = b.id; DispatchQueue.main.async { typing = true } }
    private func end(_ b: Bookmark) { guard naming == b.id else { return }; let t = label.trimmingCharacters(in: .whitespaces); if !t.isEmpty { lib.relabel(b.id, t) }; naming = nil }
}

// MARK: focus timer

@MainActor final class Focus: ObservableObject {
    enum Phase: String { case idle, work, rest, over }       // over: work has finished and the break hasn't started
    @Published private(set) var phase = Phase.idle
    @Published private(set) var ends: Date?                  // nil while paused
    @Published private(set) var left = 0.0
    private(set) var total = 1.0
    private var timer: Timer?
    weak var lib: Library?
    private func minutes(_ k: String, _ d: Int) -> Double { let m = UserDefaults.standard.integer(forKey: k); return Double(m > 0 ? m : d) * 60 }
    func remaining(_ now: Date = Date()) -> Double { max(ends?.timeIntervalSince(now) ?? left, 0) }
    /// Focusing locks every other course until the time is up or you stop. Pausing doesn't unlock them; a break does.
    func start(_ p: Phase, on c: Course? = nil) {
        if p == .work, UserDefaults.standard.object(forKey: "focusLock") as? Bool ?? true { lib?.lock(c ?? lib?.current) } else { lib?.lock(nil) }
        total = p == .rest ? minutes("restMinutes", 5) : minutes("focusMinutes", 25); phase = p; left = total; go()
    }
    private func go() { ends = Date().addingTimeInterval(left); timer?.invalidate(); let t = Timer(fire: ends!, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.ring() } }; RunLoop.main.add(t, forMode: .common); timer = t }
    func pause() { left = remaining(); ends = nil; timer?.invalidate() }
    func resume() { go() }
    func stop() { timer?.invalidate(); phase = .idle; ends = nil; left = 0; lib?.lock(nil) }
    func ring() {
        if phase == .work { lib?.focused(); lib?.lock(nil); phase = .over } else { phase = .idle }; ends = nil; left = 0
        if UserDefaults.standard.object(forKey: "focusSound") as? Bool ?? true, !UserDefaults.standard.bool(forKey: "mute") { NSSound(named: "Glass")?.play() }
        NSApp.requestUserAttention(.informationalRequest)
    }
}
extension Library { func focused() { objectWillChange.send(); let k = Self.day(Date()); saved.focus = (saved.focus ?? [:]).merging([k: 1]) { $0 + $1 }; save() } }

/// At the foot of the sidebar, on every page.
struct FocusBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var focus: Focus
    @AppStorage("focusMinutes") private var work = 25
    @AppStorage("restMinutes") private var rest = 5
    @AppStorage("focusSound") private var sound = true
    @AppStorage("focusLock") private var lock = true
    @State private var options = false
    private var course: Course? { lib.locked.flatMap { id in lib.courses.first { $0.id == id } } }
    var body: some View {
        let today = lib.saved.focus?[Library.day(Date())] ?? 0
        HStack(spacing: 10) {
            // only this small part redraws each second
            TimelineView(.periodic(from: .now, by: focus.ends == nil ? 3600 : 1)) { t in
                let s = focus.remaining(t.date), on = focus.phase == .work || focus.phase == .rest
                HStack(spacing: 10) {
                    ZStack { Circle().stroke(.quaternary, lineWidth: 4); Circle().trim(from: 0, to: on ? s / focus.total : focus.phase == .over ? 1 : 0).stroke(focus.phase == .work ? AnyShapeStyle(.tint) : AnyShapeStyle(.green), style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)); Image(systemName: focus.phase == .rest || focus.phase == .over ? "cup.and.saucer.fill" : "timer").font(.callout).foregroundStyle(.secondary) }.frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(on ? clock(s.rounded(.up)) : focus.phase == .over ? "Time for a break" : "Focus").font(.body.weight(.semibold)).monospacedDigit()
                        Text(on ? (focus.ends == nil ? "Paused" : focus.phase == .work ? course?.title ?? "Focusing" : "On a break") : focus.phase == .over ? "You did \(work) min" : today > 0 ? "\(today) done today" : "\(work) min").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            switch focus.phase {
            case .idle: round("play.fill", lock ? lib.current.map { "Focus on \($0.title)" } ?? "Start focusing" : "Start focusing") { focus.start(.work) }
            case .over: round("cup.and.saucer.fill", "Start a \(rest) minute break") { focus.start(.rest) }; round("xmark", "Skip the break") { focus.stop() }
            default: if focus.ends == nil { round("play.fill", "Carry on") { focus.resume() } } else { round("pause.fill", "Pause") { focus.pause() } }; round("xmark", "Stop") { focus.stop() }
            }
        }
        .padding(.leading, 9).padding(.trailing, 12).frame(height: 54).frame(maxWidth: .infinity).contentShape(Rectangle()).onTapGesture { options = true }
        .popover(isPresented: $options, arrowEdge: .trailing) {
            Form { Picker("Focus for", selection: $work) { ForEach([15, 20, 25, 30, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) } }; Picker("Break for", selection: $rest) { ForEach([5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) } }; Toggle("Play a sound at the end", isOn: $sound); Toggle("Lock my other courses", isOn: $lock); if lock, focus.phase == .idle || focus.phase == .over { Menu("Focus on…") { ForEach(lib.courses) { c in Button(c.title) { options = false; focus.start(.work, on: c); lib.route = .course(c.id) } } } } }.padding(18).frame(width: 270)
        }
        .glassEffect(.regular, in: .capsule).padding(10).animation(Ease.swap, value: focus.phase)
    }
    private func round(_ i: String, _ h: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: i).font(.callout.weight(.semibold)).frame(width: 30, height: 30).background(.quaternary, in: Circle()).contentShape(Circle()) }.buttonStyle(.plain).help(h).accessibilityLabel(h) }
}
