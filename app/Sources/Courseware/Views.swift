import SwiftUI

struct CoursewareApp: App {
    @StateObject private var lib = Library()
    @StateObject private var dl = Downloads()
    @StateObject private var player = Player()
    @StateObject private var vault: Vault
    @StateObject private var editor: Editor
    @StateObject private var store = Store()
    @StateObject private var room = Room()
    @StateObject private var deck: Deck
    @StateObject private var focus = Focus()
    @StateObject private var paper: Paper
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    init() { let v = Vault(); _vault = StateObject(wrappedValue: v); _editor = StateObject(wrappedValue: Editor(v)); _deck = StateObject(wrappedValue: Deck(v)); _paper = StateObject(wrappedValue: Paper(v)) }
    var body: some Scene {
        Window("Courseware", id: "main") {
            Root().environmentObject(lib).environmentObject(dl).environmentObject(player).environmentObject(vault).environmentObject(editor).environmentObject(store).environmentObject(room).environmentObject(deck).environmentObject(focus).environmentObject(paper).modifier(Zoomed()).modifier(Themed()).environmentObject(editor).frame(minWidth: 900, minHeight: 560)
                .onAppear { editor.lib = lib; store.lib = lib; Tour.parts = (lib, player, vault, editor, store, room, deck, focus); room.lib = lib; room.player = player; deck.lib = lib; focus.lib = lib; paper.lib = lib; Tour.paper = paper; Swipe.shared.listen(lib); Zoom.refresh = { [weak lib, weak vault, weak paper, weak store, weak room, weak deck, weak focus, weak dl, weak player, weak editor] in lib?.objectWillChange.send(); vault?.objectWillChange.send(); paper?.objectWillChange.send(); store?.objectWillChange.send(); room?.objectWillChange.send(); deck?.objectWillChange.send(); focus?.objectWillChange.send(); dl?.objectWillChange.send(); player?.objectWillChange.send(); editor?.objectWillChange.send() }; player.onWatch = { [weak lib] in lib?.watched($0) } }
                .onOpenURL { $0.isFileURL ? paper.take([$0]) : lib.follow($0) }
                .onChange(of: vault.ready) { if !lib.saved.notes.isEmpty { lib.moveNotes(to: vault); vault.reindex() } }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in dl.refresh() }
        }
        .defaultSize(width: 1380, height: 860)
        .commands {
            ImportFromDevicesCommands()
            CommandGroup(after: .toolbar) { Button("Larger Text") { Zoom.step(1) }.keyboardShortcut("+"); Button("Smaller Text") { Zoom.step(-1) }.keyboardShortcut("-"); Button("Actual Size") { Zoom.set(1) }.keyboardShortcut("0"); Divider() }
            CommandMenu("People") { PeopleItems(add: { lib.route = .home; lib.addPerson = true }, remove: { p in let a = NSAlert(); a.messageText = "Remove \(p.name)?"; a.informativeText = "Their notes and progress move to the Trash. Courses stay on this Mac."; a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel"); if a.runModal() == .alertFirstButtonReturn { do { try People.remove(p) } catch { NSAlert(error: error).runModal() } } }) }
            CommandMenu("Theme") { ForEach(Theme.all) { t in Button(t.name) { UserDefaults.standard.set(t.id, forKey: "theme") } } }
            CommandMenu("Lesson") {
                Button("Play or Pause") { player.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("Back 10 Seconds") { player.nudge(-10) }.keyboardShortcut("j", modifiers: .command)
                Button("Forward 10 Seconds") { player.nudge(10) }.keyboardShortcut("l", modifiers: .command)
                Divider()
                Button("Back") { lib.back() }.keyboardShortcut("[", modifiers: .command).disabled(lib.past.isEmpty)
                Button("Forward") { lib.forward() }.keyboardShortcut("]", modifiers: .command).disabled(lib.ahead.isEmpty)
                Button("Next Lesson") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(next(1) == nil)
                Button("Previous Lesson") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(next(-1) == nil)
                Divider()
                Button(lib.presenting ? "Stop Presenting" : "Present Lecture") { lib.presenting.toggle() }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(player.owner.isEmpty)
                Button("Add Time to Notes") { if case .lesson(let id) = lib.route { editor.addTime(id, player.time) } }.keyboardShortcut("t", modifiers: .command).disabled(player.owner.isEmpty)
                Divider()
                Button("Home") { lib.route = .home }.keyboardShortcut("1", modifiers: .command)
                Button("New Flashcard") { if case .lesson(let id) = lib.route { deck.new(lesson: id, time: player.owner == id ? player.time : nil) } else { deck.new() } }.keyboardShortcut("k", modifiers: [.command, .shift])
                Button("New Handwritten Note") { lib.route = .notes; paper.write() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Flashcards & Formulas") { lib.route = .cards }.keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Problem Sets & Exams") { lib.route = .work }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Bookmarks") { lib.route = .bookmarks }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Calendar") { lib.route = .calendar }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Study Together") { lib.route = .together }.keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Notes") { lib.route = .notes }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Get More Courses") { lib.route = .store }.keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        Settings { VStack(alignment: .leading, spacing: 14) { Text("Theme").font(.title3.bold()); ThemePicker() }.padding(24).frame(width: 500).modifier(Themed()).containerBackground(for: .window) { ThemeFill() }.environmentObject(editor) }
    }
    private func next(_ n: Int) -> Lesson? { if case .lesson(let id) = lib.route { return lib.neighbour(id, n) }; return nil }
    private func step(_ n: Int) { if let l = next(n) { lib.open(l.id) } }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { FullBar.start(); Zoom.listen(); if CommandLine.arguments.contains("--check") { selfCheck() } else if CommandLine.arguments.contains("--check-notes") { notesCheck() } else if CommandLine.arguments.contains("--shots") { shots() } else if CommandLine.arguments.contains("--check-room") { roomCheck() } else if CommandLine.arguments.contains("--check-full") { fullCheck() } else if CommandLine.arguments.contains("--tour") { tour() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { Player.shared?.stop(); return true }
    /// Ask before dropping a download, and save the last words typed before going.
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if Downloads.active > 0 || Store.active || Paper.active {
            let q = NSAlert(); q.messageText = Paper.active ? "Your paper notes are still being read" : "Downloads are still running"; q.informativeText = Paper.active ? "If you quit now, you'll need to add them again." : "If you quit now, they'll stop and start again from the beginning next time."
            q.addButton(withTitle: Paper.active ? "Keep Reading" : "Keep Downloading"); q.addButton(withTitle: "Quit Anyway")
            if q.runModal() == .alertFirstButtonReturn { if a.windows.allSatisfy({ !$0.isVisible }) { a.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }; return .terminateCancel }
        }
        guard let e = Editor.shared else { return .terminateNow }
        e.flush { a.reply(toApplicationShouldTerminate: true) }; return .terminateLater
    }
    func applicationWillTerminate(_ n: Notification) { if let p = Player.shared { p.close(p.owner) }; Library.shared?.flush(); Paper.shared?.flush(); People.closing() }
}

struct Root: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var room: Room
    @EnvironmentObject var deck: Deck
    @Environment(\.theme) private var theme
    @State private var open: Set<String> = []
    @State private var closing: String?                      // the course or topic whose rows are on their way out
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var times: [String: Int] = [:]            // how often each has been opened, so its contents ease in each time
    @State private var columns = NavigationSplitViewVisibility.all
    @AppStorage("unfolded") private var shown = ""            // courses opened up in the sidebar
    private func unfolded(_ c: Course) -> Bool { shown.split(separator: "|").contains(Substring(c.id)) }
    private func unfold(_ c: Course, _ on: Bool) { if on, !unfolded(c) { times[c.id, default: 0] += 1 }; var f = shown.split(separator: "|").map(String.init).filter { $0 != c.id }; if on { f.append(c.id) }; shown = f.joined(separator: "|") }
    private func place(_ name: String, _ icon: String, _ r: Route, _ count: Int = 0) -> some View {
        Button { lib.route = r } label: {
            HStack(spacing: 10) { Image(systemName: icon).font(.title3).foregroundStyle(theme.glow ?? theme.accent).frame(width: 26); Text(name); Spacer(minLength: 0); if count > 0 { Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit() } }
                .padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).listRowBackground(SideHighlight(on: lib.route == r)).accessibilityAddTraits(lib.route == r ? .isSelected : [])
    }
    /// Opening eases the rows in. Closing is the same in reverse: they fade and slip up under their heading, then the gap closes.
    private func fold(_ k: String, _ shut: Bool, _ change: @escaping () -> Void) {
        guard shut, !still else { return withAnimation(Ease.swap) { change() } }
        withAnimation(Ease.leave) { closing = k } completion: { withAnimation(Ease.swap) { change() } completion: { if closing == k { closing = nil } } }
    }
    /// A course and, when it's opened up, its topics and lessons.
    @ViewBuilder private func rows(_ c: Course) -> some View {
        let on = unfolded(c) && !lib.shut(c)
        Button { lib.route = .course(c.id) } label: { CourseRow(c: c, open: on) { if lib.shut(c) { lib.route = .course(c.id) } else { fold(c.id, on) { unfold(c, !on) } } }.modifier(Shut(on: lib.shut(c), corner: false)) }.buttonStyle(.plain).listRowBackground(SideHighlight(on: lib.route == .course(c.id)))
        if on {
            ForEach(Array(c.sections.enumerated()), id: \.element.id) { i, s in
                let k = c.id + s.id, shown = open.contains(k)
                SectionRow(s: s, open: shown) { fold(k, shown) { if open.remove(k) == nil { times[k, default: 0] += 1; open.insert(k) } } }.gentle(i, rise: 5, key: "side-\(k)-\(times[c.id] ?? 0)").leaving(closing == c.id)
                if shown {
                    ForEach(Array(s.lessons.enumerated()), id: \.element.id) { n, l in
                        Button { lib.route = .lesson(l.id) } label: { LessonRow(lesson: l).padding(.vertical, 4).padding(.leading, 22).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            .listRowBackground(SideHighlight(on: lib.route == .lesson(l.id))).id(l.id).gentle(n, rise: 5, key: "side-\(l.id)-\(times[k] ?? 0)").leaving(closing == k || closing == c.id)
                    }
                }
            }
        }
    }
    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            ScrollViewReader { list in
                List {
                    place("Home", "house", .home)
                    place("Calendar", "calendar", .calendar)
                    place("Notes", "note.text", .notes)
                    place("Flashcards & Formulas", "rectangle.on.rectangle", .cards, deck.due(lib.locked).count)
                    place("Problem Sets & Exams", "checklist", .work)
                    place("Bookmarks", "bookmark", .bookmarks)
                    place("Study Together", "person.2", .together)
                    place("Get More Courses", "plus.circle", .store)
                    let recent = lib.recentCourses, finished = lib.courses.filter(lib.completed)
                    if let id = lib.locked, let c = lib.courses.first(where: { $0.id == id }), !recent.contains(where: { $0.id == id }), !finished.contains(where: { $0.id == id }) { SwiftUI.Section { rows(c) } header: { Text("Focusing on").padding(.bottom, 7) } }
                    SwiftUI.Section {
                        ForEach(recent) { rows($0) }
                        if recent.count + finished.count < lib.courses.count || recent.isEmpty { Button { lib.route = .home } label: { Label("All \(lib.courses.count) courses", systemImage: "square.grid.2x2").padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary) }
                    } header: { Text("Recent").padding(.bottom, 7) }
                    if !finished.isEmpty { SwiftUI.Section { ForEach(finished) { rows($0) } } header: { Text("Completed").padding(.bottom, 7) } }
                }
                .listStyle(.sidebar).modifier(SideFade())
                .onChange(of: lib.route) { _, r in
                    if case .course(let id) = r, let c = lib.courses.first(where: { $0.id == id }) { unfold(c, true) }
                    guard case .lesson(let id) = r, let c = lib.courseOf[id], let s = c.sections.first(where: { $0.lessons.contains { $0.id == id } }) else { return }
                    if !unfolded(c) { unfold(c, true) }
                    if open.insert(c.id + s.id).inserted { times[c.id + s.id, default: 0] += 1; DispatchQueue.main.async { list.scrollTo(id) } }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { FocusBar() }
            .navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 420)
        } detail: {
            ZStack {
                Backdrop()
                if let p = lib.problem { ContentUnavailableView("No courses yet", systemImage: "books.vertical", description: Text(p)) }
                else {
                    Group {
                    switch lib.route {
                    case .home: Home()
                    case .cards: CardsView()
                    case .work: WorkView()
                    case .bookmarks: BookmarksView()
                    case .calendar: CalendarView()
                    case .notes: NotesView()
                    case .together: TogetherView()
                    case .store: StoreView()
                    case .course(let id): if let c = lib.courses.first(where: { $0.id == id }) { CourseView(course: c).id(id) }
                    case .page(let p):
                        let c = lib.courses.first { p.path.hasPrefix($0.id + "/") }
                        LocalPage(url: Library.file(p.path), scope: Library.file(String(p.path.prefix { $0 != "/" })), lib: lib).pageBar(p.title, c.map { "\($0.title), MIT's own pages" } ?? "")
                            .toolbar { ToolbarItem(placement: .primaryAction) { if let c { Button("Back to Course", systemImage: "arrow.uturn.backward") { lib.route = .course(c.id) }.labelStyle(.titleAndIcon) } } }
                    case .lesson(let id): if let l = lib.lessons[id] { LessonView(lesson: l).id(id) }
                    }
                    }.gentle(rise: 0).id(lib.route)      // each page eases in
                }
                if lib.searching { Results().scrollContentBackground(.hidden).background(Backdrop()).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { BarCover() }.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .overlay(alignment: .bottom) { LockNotice().padding(.bottom, 22) }.overlay { SwipeArrow() }
            .overlay(alignment: .leading) { if columns != .detailOnly { SidebarGrip().padding(.leading, -2) } }
            .animation(Ease.swap, value: lib.searching)
            .sheet(item: $deck.editing) { CardEditor(card: $0).presentationBackground { Backdrop() } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) { if room.phase == .live, lib.route != .together { RoomBar().transition(.move(edge: .bottom).combined(with: .opacity)) } }
            .animation(Ease.swap, value: room.phase)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .onChange(of: columns, initial: true) { lib.sideHidden = columns == .detailOnly }
        .onChange(of: lib.presenting) { _, on in withAnimation(Ease.swap) { columns = on ? .detailOnly : .all } }
        .onSubmit(of: .search) { if !lib.query.isEmpty, lib.scope != nil { lib.searching = true } }
        .onChange(of: lib.query) { _, q in if q.count > 2, lib.scope != nil { lib.searching = true } else if q.isEmpty || lib.scope == nil { lib.searching = false } }
        .onChange(of: lib.route) { if lib.query.count > 2, lib.route == .home { lib.searching = true } }
    }
}

/// Where you are, in the theme's own colour.
struct SideHighlight: View {
    @Environment(\.theme) private var theme
    let on: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 10).fill((theme.side == nil ? Color.primary.opacity(0.1) : theme.accent.opacity(theme.dark == true ? 0.38 : 0.2)))
            .overlay { if let g = theme.glow { RoundedRectangle(cornerRadius: 10).strokeBorder(g.opacity(0.5), lineWidth: 1) } }.padding(.horizontal, 10).opacity(on ? 1 : 0).animation(Ease.swap, value: on)
    }
}
/// Rows of a list that are chosen by clicking or with the arrow keys, and highlighted in the theme's colour even while you type elsewhere.
struct PickRow<Content: View>: View {
    let id: String
    @Binding var chosen: String?
    @ViewBuilder let content: Content
    var body: some View {
        Button { chosen = id } label: { content.padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(SideHighlight(on: chosen == id)).accessibilityAddTraits(chosen == id ? .isSelected : []).id(id)
    }
}
extension View {
    func arrows(_ ids: [String], _ chosen: Binding<String?>) -> some View {
        focusable().focusEffectDisabled().onMoveCommand { d in
            guard d == .up || d == .down, !ids.isEmpty else { return }; let i = ids.firstIndex { $0 == chosen.wrappedValue } ?? -1; chosen.wrappedValue = ids[max(0, min(ids.count - 1, i + (d == .down ? 1 : -1)))]
        }
    }
}
/// A course in the sidebar: the whole row opens it, and the arrow shows or hides its lessons.
struct CourseRow: View {
    @EnvironmentObject var lib: Library
    let c: Course, open: Bool, toggle: () -> Void
    var body: some View {
        let done = c.lessons.filter { lib.progress($0.id).done }.count, left = lib.left(c)
        HStack(alignment: .center, spacing: 10) {
            Group { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }.frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 4) {
                Text(c.title).font(.body.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Meter(lib.share(c))
                Text(done == c.lessons.count ? "Finished" : "\(done) of \(c.lessons.count) done, \(span(left)) left").font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            Button(action: toggle) { Image(systemName: "chevron.right").font(.body.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 30, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(open ? "Hide lessons" : "Show lessons")
        }.padding(.vertical, 7).contentShape(Rectangle()).help("\(c.number ?? c.id), \(c.term). \(spanHelp)")
    }
}

/// A topic or week, set in under its course. The whole row opens and closes it.
struct SectionRow: View {
    @EnvironmentObject var lib: Library
    let s: Section, open: Bool, toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                Text(s.title).lineLimit(1).help([s.when, s.title].compactMap { $0 }.joined(separator: ": ")); Spacer(minLength: 6)
                Text("\(s.lessons.filter { lib.progress($0.id).done }.count)/\(s.lessons.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }.padding(.leading, 12).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct LessonRow: View {
    @EnvironmentObject var lib: Library
    let lesson: Lesson
    var body: some View {
        let p = lib.progress(lesson.id)
        Label { Text(lesson.title).lineLimit(2).font(.callout) } icon: {
            Image(systemName: p.done ? "checkmark.circle.fill" : lesson.video != nil ? "play.circle" : lesson.docs.isEmpty ? "person.2" : "doc.text").foregroundStyle(p.done ? Color.green : .secondary)
        }
        .contextMenu { Button(p.done ? "Mark as Not Done" : "Mark as Done") { lib.update(lesson.id) { $0.done.toggle() } }; Divider(); Button("Study Today") { lib.schedule(lesson.id, Date()) }; Button("Study Tomorrow") { lib.schedule(lesson.id, Date().addingTimeInterval(86400)) } }
    }
}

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
            if tab == "Notes" { NotesPane(course: course).frame(maxWidth: .infinity, maxHeight: .infinity).gentle(rise: 0).transition(.opacity) } else { lessons.transition(.opacity) }
        }.animation(Ease.swap, value: tab)
        .onChange(of: tab, initial: true) { lib.wantsNotes = tab == "Notes" }.onDisappear { lib.wantsNotes = false }
        .onAppear { if lib.wantNotes { tab = "Notes"; lib.wantNotes = false } }.onChange(of: lib.wantNotes) { if lib.wantNotes { tab = "Notes"; lib.wantNotes = false } }
        .pageBar(course.title, [course.number ?? course.id, course.term, course.level, course.instructors.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "  ·  "), search: tab == "Notes" ? "Search this course's notes" : "Search this course") {
            Picker("Show", selection: $tab) { Text("Lessons").tag("Lessons"); Text(notes.isEmpty ? "Notes" : "Notes (\(notes.count))").tag("Notes") }.pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize()
        }
    }
    private var lessons: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) { if let i = course.image { Picture(i) { await Art.course(i) }.frame(width: 250, height: 168).clipShape(RoundedRectangle(cornerRadius: 10)) }; intro.frame(minWidth: 560) }
                    intro
                }
                strip
                CourseDownloads(course: course)
                // two columns when there's room, split so they end at about the same height
                let (a, b) = halves
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) { column(a).frame(minWidth: 430, maxWidth: .infinity); column(b).frame(minWidth: 430, maxWidth: .infinity) }
                    column(course.sections)
                }
            }
            .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    /// The latest notes for this course, a click away from its lessons.
    private var strip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Your Notes").font(.headline).heading(); Spacer(); Button("Type", systemImage: "square.and.pencil") { vault.create(course); tab = "Notes" }; Button("Write by Hand", systemImage: "pencil.and.scribble") { paper.write(course); tab = "Notes" }; Button("Upload", systemImage: "doc.viewfinder") { paper.choose(course: course); tab = "Notes" }; if notes.count > 3 { Button("See All \(notes.count)") { tab = "Notes" } } }.fixedSize(horizontal: false, vertical: true)
            if notes.isEmpty { Text("Nothing yet. Notes you take for this course show up here.").foregroundStyle(.secondary) }
            else { HStack(alignment: .top, spacing: 12) { ForEach(notes.prefix(3)) { n in
                Button { vault.selected = n.path; tab = "Notes" } label: { HStack(alignment: .top, spacing: 9) { Image(systemName: n.icon).foregroundStyle(.tint).frame(width: 18); VStack(alignment: .leading, spacing: 3) { Text(n.title).fontWeight(.medium).lineLimit(1); Text(n.unread ? (n.written ? "Handwriting" : "Pages, not read yet") : n.preview.isEmpty ? "Empty" : n.preview).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true) }; Spacer(minLength: 0) }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle()) }.buttonStyle(.plain)
            } } }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel(10)
    }
    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(course.about).textSelection(.enabled).lineSpacing(3)
            HStack(spacing: 14) {
                let all = course.lessons.reduce(0) { $0 + ($1.seconds ?? 0) }, left = lib.left(course)
                Meter(lib.share(course)).frame(maxWidth: 320)
                Text("\(course.lessons.filter { lib.progress($0.id).done }.count) of \(course.lessons.count) done. " + (left < all ? "\(span(left)) left of about \(span(all))" : "About \(span(all)) in all")).monospacedDigit().foregroundStyle(.secondary)
            }.help(spanHelp)
            HStack {
                if let n = course.lessons.first(where: { !lib.progress($0.id).done }) { Button(lib.share(course) > 0 ? "Continue" : "Start", systemImage: "play.fill") { lib.open(n.id) }.buttonStyle(.glassProminent) }
                Button("Course Site, Offline") { lib.route = .page(Page(title: course.title, path: course.home)) }.fixedSize()
                if !course.pages.isEmpty { Menu("MIT's Pages") { ForEach(course.pages) { p in Button(p.title) { lib.route = .page(p) } } }.fixedSize() }
                Spacer()
                Button("Remove Course…") { asking = true }.fixedSize()
            }
            .confirmationDialog("Remove \(course.title)?", isPresented: $asking) { Button(People.all().count > 1 ? "Remove from My Courses" : "Move to Trash", role: .destructive) { store.remove(course) } } message: { Text(People.all().count > 1 ? "It leaves your list. Its files stay on this Mac for the others, and your notes and progress are kept." : "Its files and downloaded videos move to the Trash. Your notes and progress are kept.") }
        }
    }
    private var halves: ([Section], [Section]) {
        let size = { (s: Section) in s.lessons.count + 2 }, all = course.sections.reduce(0) { $0 + size($1) }; var sum = 0, n = 0
        for s in course.sections { if sum + size(s) / 2 >= all / 2, n > 0 { break }; sum += size(s); n += 1 }
        return (Array(course.sections.prefix(n)), Array(course.sections.dropFirst(n)))
    }
    private func column(_ ss: [Section]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(ss) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) { Text(s.title).font(.headline).heading(); Spacer(); if let w = s.when { Text(w).font(.callout).foregroundStyle(.secondary) } }.padding(.bottom, 4)
                    ForEach(s.lessons) { l in
                        HStack(spacing: 8) {
                            Button { lib.open(l.id) } label: { HStack { LessonRow(lesson: l); Spacer(minLength: 12); if let w = l.when, s.lessons.count > 1 { Text(w).font(.callout).foregroundStyle(.secondary).fixedSize().padding(.trailing, 6) }; Text((l.seconds ?? 0) > 0 ? span(l.seconds!) : "").font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize() }.contentShape(Rectangle()) }.buttonStyle(.plain).padding(.vertical, 6)
                            if let v = l.video, v.file != nil { DownloadDot(video: v) }
                        }
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel(10)
            }
        }
    }
}

/// Search results, grouped by lecture or document, best matches first.
struct Results: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @Environment(\.theme) private var theme
    struct Hit: Identifiable { let id: Int; let passage: Passage; let snippet: AttributedString }
    struct Group: Identifiable { let id: String; let lesson: String; let doc: String?; var hits: [Hit]; var total: Int }
    @State private var groups: [Group] = []
    @State private var notes: [Note] = []
    @State private var total = 0
    @State private var settled = ""
    @State private var open: Set<String> = []                // lectures whose matches are listed
    @State private var all: Set<String> = []                 // groups opened up in full
    private struct Lecture: Identifiable { let lesson: Lesson; let groups: [Group]; var total: Int { groups.reduce(0) { $0 + $1.total } }; var hits: [Hit] { groups.flatMap(\.hits) }; var id: String { lesson.id } }
    /// The lectures with matches, in the order the course teaches them.
    private func lectures(_ c: Course) -> [Lecture] { let g = Dictionary(grouping: groups, by: \.lesson); return c.lessons.compactMap { l in g[l.id].map { Lecture(lesson: l, groups: $0) } } }
    var body: some View {
        let found = lib.near.map { ($0, lectures($0)) }.filter { !$0.1.isEmpty }, few = found.reduce(0) { $0 + $1.1.count } <= 3
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if settled == lib.query, total > 0 || !notes.isEmpty { Text(count(found.count)).foregroundStyle(.secondary) }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) { Image(systemName: "note.text").font(.title).foregroundStyle(theme.glow ?? theme.accent).frame(width: 52); Text("Your Notes").font(.sized(23, .bold)); Spacer(); Text("\(notes.count)").font(.title3).foregroundStyle(.secondary).monospacedDigit() }
                        VStack(spacing: 0) { ForEach(Array(notes.prefix(8).enumerated()), id: \.element.id) { i, n in if i > 0 { Divider().padding(.leading, 48) }
                            Button { vault.selected = n.path; if case .course = lib.route { lib.wantNotes = true; lib.searching = false } else { lib.route = .notes } } label: { line(n.icon, n.title, n.course ?? n.kind ?? "", Self.snippet(n.text, fold(settled).split(separator: " ").map(String.init), nil)) }.buttonStyle(.plain) } }.panel(12)
                    }
                }
                ForEach(found, id: \.0.id) { c, ls in
                    VStack(alignment: .leading, spacing: 12) {
                        if lib.scope == .all { heading(c, ls) }
                        VStack(spacing: 0) { ForEach(Array(ls.enumerated()), id: \.element.id) { i, l in if i > 0 { Divider().padding(.leading, 48) }; lecture(l, few) } }.panel(12)
                    }
                }
            }.padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
        }
        .overlay { if !lib.searchReady { ProgressView("Preparing search") } else if groups.isEmpty, notes.isEmpty, settled == lib.query { ContentUnavailableView.search(text: lib.query) } }
        .task(id: lib.query + "\(lib.searchReady)\(all.count)") { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { await find() } }
        .onChange(of: lib.query) { all = []; open = [] }
        .onExitCommand { lib.searching = false }
    }
    private func count(_ courses: Int) -> String {
        if lib.locked != nil { return "Only your focus course while you focus" }
        return "\(total) match\(total == 1 ? "" : "es")" + (lib.scope == .all && courses > 1 ? " in \(courses) courses" : "") + (notes.isEmpty ? "" : ", and \(notes.count) of your notes")
    }
    /// The course, large enough that you always know whose results you're reading.
    private func heading(_ c: Course, _ ls: [Lecture]) -> some View {
        Button { lib.route = .course(c.id) } label: {
            HStack(spacing: 14) {
                Group_(c)
                VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.sized(23, .bold)).lineLimit(1); Text("\(c.number ?? c.id), \(ls.count) lecture\(ls.count == 1 ? "" : "s")").foregroundStyle(.secondary) }
                Spacer(); Text("\(ls.reduce(0) { $0 + $1.total })").font(.title2.bold()).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 4).background(theme.accent.opacity(0.25), in: Capsule())
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(c.title)")
    }
    private func Group_(_ c: Course) -> some View { ZStack { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }.frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 9)) }
    /// A lecture. With one match it opens it; with more, it unfolds to list them.
    @ViewBuilder private func lecture(_ l: Lecture, _ few: Bool) -> some View {
        let one = l.total == 1, shown = !one && (few || open.contains(l.id)), first = l.hits.first
        VStack(alignment: .leading, spacing: 0) {
            Button { if one, let h = first { go(h) } else if !few { withAnimation(Ease.swap) { if open.remove(l.id) == nil { open.insert(l.id) } } } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: one ? icon(first) : "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 20).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) { Text(l.lesson.title).font(.headline).lineLimit(1); if !shown, let h = first { Text(h.snippet).foregroundStyle(.secondary).lineLimit(one ? 2 : 1) } }
                    Spacer(minLength: 8); Text(one ? place(first) : "\(l.total) matches").font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if shown {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(l.groups) { g in
                        ForEach(g.hits) { h in Button { go(h) } label: { HStack(alignment: .top, spacing: 10) { Image(systemName: icon(h)).foregroundStyle(.tint).frame(width: 18).padding(.top, 1); Text(h.snippet).foregroundStyle(.secondary).lineLimit(2); Spacer(minLength: 8); Text(place(h)).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }.padding(.vertical, 7).contentShape(Rectangle()) }.buttonStyle(.plain) }
                        if g.total > g.hits.count { Button("Show \(g.total - g.hits.count) more in \(name(g) ?? "this lecture")") { all.insert(g.id) }.buttonStyle(.link).padding(.leading, 28).padding(.vertical, 5) }
                    }
                }.padding(.leading, 46).padding(.trailing, 14).padding(.bottom, 9).transition(.opacity.combined(with: .offset(y: -6)))
            }
        }.clipped()
    }
    private func go(_ h: Hit) { lib.open(h.passage.l, Target(time: h.passage.t, doc: h.passage.d, page: h.passage.p)); lib.searching = false }
    private func icon(_ h: Hit?) -> String { h?.passage.t != nil ? "play.circle" : h?.passage.d != nil ? "doc.text" : "book" }
    private func name(_ g: Group) -> String? { lib.lessons[g.lesson]?.docs.first { $0.id == g.doc }?.title }
    private func place(_ h: Hit?) -> String { guard let p = h?.passage else { return "" }; return p.t.map(clock) ?? lib.lessons[p.l]?.docs.first { $0.id == p.d }.map { "\($0.title), page \((p.p ?? 0) + 1)" } ?? "Title" }
    private func line(_ icon: String, _ title: String, _ place: String, _ text: AttributedString) -> some View {
        HStack(alignment: .top, spacing: 12) { Image(systemName: icon).foregroundStyle(.tint).frame(width: 20).padding(.top, 2); VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline).lineLimit(1); Text(text).foregroundStyle(.secondary).lineLimit(2) }; Spacer(minLength: 8); Text(place).font(.callout).foregroundStyle(.secondary).lineLimit(1) }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
    }
    private func find() async {
        let q = lib.query, a = all, scope = lib.scope ?? .all, near = lib.locked, of = lib.courseOf.mapValues(\.id), passages = lib.passages
        let mine = vault.notes.filter { n in guard lib.open(n) else { return false }; switch scope { case .all: return true; case .course(let c): return lib.course(of: n)?.id == c; case .lesson(let l): return n.lesson == l } }
        let (g, n, m) = await Task.detached { () -> ([Group], Int, [Note]) in
            let p = passages.filter { x in switch scope { case .all: of[x.l] != nil && (near == nil || of[x.l] == near); case .course(let c): of[x.l] == c; case .lesson(let l): x.l == l } }
            let (g, n) = Self.match(p, q, a), w = fold(q).split(separator: " ").map(String.init); return (g, n, w.isEmpty ? [] : mine.filter { x in w.allSatisfy { x.low.contains($0) || fold(x.title).contains($0) } }) }.value
        if !Task.isCancelled { withAnimation(Ease.swap) { groups = g; total = n; notes = m; settled = q } }
    }
    nonisolated static func match(_ all: [Passage], _ q: String, _ full: Set<String> = []) -> ([Group], Int) {
        let phrase = fold(q).trimmingCharacters(in: .whitespaces), words = phrase.split(separator: " ").map(String.init); guard !words.isEmpty else { return ([], 0) }
        var exact: [Int] = [], loose: [Int] = [], at: [String: Int] = [:], out: [Group] = []
        for (i, p) in all.enumerated() where words.allSatisfy({ p.low.contains($0) }) { if words.count == 1 || p.low.contains(phrase) { exact.append(i) } else { loose.append(i) } }
        // the exact phrase first, then passages that only contain all the words
        let pattern = try? NSRegularExpression(pattern: words.map(NSRegularExpression.escapedPattern).joined(separator: "[^a-z0-9]{1,3}"), options: .caseInsensitive)
        for i in exact + loose {
            let p = all[i], k = p.l + "|" + (p.d ?? (p.t == nil ? "title" : "video"))
            if at[k] == nil { if out.count == 150 { continue }; at[k] = out.count; out.append(Group(id: k, lesson: p.l, doc: p.d, hits: [], total: 0)) }
            let g = at[k]!; out[g].total += 1
            if out[g].hits.count < 4 || full.contains(k) { out[g].hits.append(Hit(id: i, passage: p, snippet: snippet(p.x, words, pattern))) }
        }
        return (out, exact.count + loose.count)
    }
    nonisolated static func snippet(_ s: String, _ words: [String], _ phrase: NSRegularExpression?) -> AttributedString { guard !words.isEmpty else { return AttributedString(String(s.prefix(160))) }
        let whole = phrase?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range, in: s) }
        guard let r = whole ?? s.range(of: words[0], options: [.caseInsensitive, .diacriticInsensitive]) else { return AttributedString(s) }
        let a = s.index(r.lowerBound, offsetBy: -70, limitedBy: s.startIndex) ?? s.startIndex, b = s.index(r.upperBound, offsetBy: 160, limitedBy: s.endIndex) ?? s.endIndex
        var t = AttributedString((a > s.startIndex ? "…" : "") + s[a..<b] + (b < s.endIndex ? "…" : ""))
        for w in whole.map({ [String(s[$0])] }) ?? words { if let x = t.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) { t[x].font = .body.bold(); t[x].foregroundColor = .primary } }
        return t
    }
}

/// A course's recordings: how many are on this Mac, and one button for the rest.
struct CourseDownloads: View {
    @EnvironmentObject var dl: Downloads
    let course: Course
    @State private var asking = false
    private var all: [Video] { var seen = Set<String>(); return course.lessons.compactMap(\.video).filter { $0.file.map { seen.insert($0).inserted } ?? false } }      // several lessons can share a recording
    private func size(_ v: [Video]) -> String { Int64(v.reduce(0) { $0 + $1.bytes }).formatted(.byteCount(style: .file)) }
    var body: some View {
        let _ = dl.tick, all = all, have = all.filter(Downloads.has), rest = all.filter { !Downloads.has($0) }, busy = rest.filter { dl.progress[$0.file!] != nil }
        if !all.isEmpty {
            HStack(spacing: 16) {
                Image(systemName: rest.isEmpty ? "arrow.down.circle.fill" : "arrow.down.circle").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(rest.isEmpty ? "All \(all.count) recordings are on this Mac" : have.isEmpty ? "\(all.count) recordings, streaming from YouTube" : "\(have.count) of \(all.count) recordings on this Mac").font(.headline)
                    if busy.isEmpty { Text(rest.isEmpty ? "\(size(have)), ready to watch offline" : "Download them to watch offline").font(.callout).foregroundStyle(.secondary) }
                    else { ProgressView(value: (Double(have.count) + busy.reduce(0) { $0 + (dl.progress[$1.file!] ?? 0) }) / Double(all.count)).frame(maxWidth: 320) }
                }
                Spacer()
                if !busy.isEmpty { Button("Stop") { busy.forEach(dl.cancel) } }
                else if !rest.isEmpty { Button("Download \(have.isEmpty ? "All" : "the Rest") (\(size(rest)))") { rest.forEach(dl.start) } }
                if !have.isEmpty, busy.isEmpty { Button("Remove…") { asking = true } }
            }.controlSize(.large).padding(16).panel(10)
            .confirmationDialog("Remove this course's \(have.count) downloaded recordings?", isPresented: $asking) { Button("Move to Trash", role: .destructive) { have.forEach(dl.remove) } } message: { Text("This frees \(size(have)) once the Trash is emptied. You can still stream them, or download them again.") }
            .task(id: have.count) { while !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); if all.filter(Downloads.has).count != have.count { dl.refresh() } } }      // files can also arrive from tools/get_videos.py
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
            if let p = dl.progress[f] { Button { dl.cancel(video) } label: { ZStack { Circle().stroke(.quaternary, lineWidth: 2.5); Circle().trim(from: 0, to: p).stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)); Image(systemName: "stop.fill").font(.system(size: 7)) }.frame(width: 18, height: 18) }.help("Stop downloading") }
            else if Downloads.has(video) { Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint).help("Downloaded, on this Mac").contextMenu { Button("Move Recording to Trash") { dl.remove(video) } } }
            else { Button { dl.start(video) } label: { Image(systemName: dl.failed[f] == nil ? "arrow.down.circle" : "exclamationmark.circle").foregroundStyle(dl.failed[f] == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)) }.help(dl.failed[f] ?? "Download (\(Int64(video.bytes).formatted(.byteCount(style: .file))))") }
        }.buttonStyle(.plain).font(.title3).frame(width: 30, height: 28).contentShape(Rectangle())
    }
}
struct VideoStatus: View {
    @EnvironmentObject var dl: Downloads
    let video: Video
    var body: some View {
        let _ = dl.tick
        if let f = video.file, let p = dl.progress[f] { ProgressView(value: p).frame(width: 90); Button("Cancel") { dl.cancel(video) }.controlSize(.small) }
        else if Downloads.has(video) { Label("On this Mac", systemImage: "checkmark").foregroundStyle(.secondary).font(.caption).lineLimit(1).fixedSize() }
        else {
            if let e = video.file.flatMap({ dl.failed[$0] }) { Label("Download failed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red).help(e) }
            Button("Download \(Int64(video.bytes).formatted(.byteCount(style: .file)))") { dl.start(video) }.controlSize(.small)
        }
    }
}
