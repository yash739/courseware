import SwiftUI

// The window's frame: the sidebar with its courses, and the page beside it.

struct Root: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var room: Room
    @EnvironmentObject var deck: Deck
    @Environment(\.theme) private var theme
    @State private var open: Set<String> = []
    @State private var closing: String?  // the course or topic whose rows are on their way out
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var times: [String: Int] = [:]  // how often each has been opened, so its contents ease in each time
    @State private var columns = NavigationSplitViewVisibility.all
    @AppStorage("unfolded") private var shown = ""  // courses opened up in the sidebar
    private func unfolded(_ c: Course) -> Bool { shown.split(separator: "|").contains(Substring(c.id)) }
    private func unfold(_ c: Course, _ on: Bool) {
        if on, !unfolded(c) { times[c.id, default: 0] += 1 }
        var f = shown.split(separator: "|").map(String.init).filter { $0 != c.id }
        if on { f.append(c.id) }
        shown = f.joined(separator: "|")
    }
    private func place(_ name: String, _ icon: String, _ r: Route, _ count: Int = 0) -> some View {
        Button {
            lib.route = r
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(theme.glow ?? theme.accent).frame(width: 26)
                Text(name)
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).listRowBackground(SideHighlight(on: lib.route == r)).accessibilityAddTraits(
            lib.route == r ? .isSelected : [])
    }
    /// Opening eases the rows in. Closing is the same in reverse: they fade and slip up under their heading, then the gap closes.
    private func fold(_ k: String, _ shut: Bool, _ change: @escaping () -> Void) {
        guard shut, !still else { return withAnimation(Ease.swap) { change() } }
        withAnimation(Ease.leave) {
            closing = k
        } completion: {
            withAnimation(Ease.swap) {
                change()
            } completion: {
                if closing == k { closing = nil }
            }
        }
    }
    /// A course and, when it's opened up, its topics and lessons.
    @ViewBuilder private func rows(_ c: Course) -> some View {
        let on = unfolded(c) && !lib.shut(c)
        Button {
            lib.route = .course(c.id)
        } label: {
            CourseRow(c: c, open: on) { if lib.shut(c) { lib.route = .course(c.id) } else { fold(c.id, on) { unfold(c, !on) } } }
                .modifier(Shut(on: lib.shut(c), corner: false))
        }.buttonStyle(.plain).listRowBackground(SideHighlight(on: lib.route == .course(c.id)))
        if on {
            ForEach(Array(c.sections.enumerated()), id: \.element.id) { i, s in
                let k = c.id + s.id, shown = open.contains(k)
                SectionRow(s: s, open: shown) {
                    fold(k, shown) {
                        if open.remove(k) == nil {
                            times[k, default: 0] += 1
                            open.insert(k)
                        }
                    }
                }.gentle(i, rise: 5, key: "side-\(k)-\(times[c.id] ?? 0)").leaving(closing == c.id)
                if shown {
                    ForEach(Array(s.lessons.enumerated()), id: \.element.id) { n, l in
                        Button {
                            lib.route = .lesson(l.id)
                        } label: {
                            LessonRow(lesson: l).padding(.vertical, 4).padding(.leading, 22).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .listRowBackground(SideHighlight(on: lib.route == .lesson(l.id))).id(l.id).gentle(
                                n, rise: 5, key: "side-\(l.id)-\(times[k] ?? 0)"
                            ).leaving(closing == k || closing == c.id)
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
                    if let id = lib.locked, let c = lib.courses.first(where: { $0.id == id }),
                        !recent.contains(where: { $0.id == id }), !finished.contains(where: { $0.id == id })
                    {
                        SwiftUI.Section {
                            rows(c)
                        } header: {
                            Text("Focusing on").padding(.bottom, 7)
                        }
                    }
                    SwiftUI.Section {
                        ForEach(recent) { rows($0) }
                        if recent.count + finished.count < lib.courses.count || recent.isEmpty {
                            Button {
                                lib.route = .home
                            } label: {
                                Label("All \(lib.courses.count) courses", systemImage: "square.grid.2x2").padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Recent").padding(.bottom, 7)
                    }
                    if !finished.isEmpty {
                        SwiftUI.Section {
                            ForEach(finished) { rows($0) }
                        } header: {
                            Text("Completed").padding(.bottom, 7)
                        }
                    }
                }
                .listStyle(.sidebar).modifier(SideFade())
                .onChange(of: lib.route) { _, r in
                    if case .course(let id) = r, let c = lib.courses.first(where: { $0.id == id }) { unfold(c, true) }
                    guard case .lesson(let id) = r, let c = lib.courseOf[id],
                        let s = c.sections.first(where: { $0.lessons.contains { $0.id == id } })
                    else { return }
                    if !unfolded(c) { unfold(c, true) }
                    if open.insert(c.id + s.id).inserted {
                        times[c.id + s.id, default: 0] += 1
                        DispatchQueue.main.async { list.scrollTo(id) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { FocusBar() }
            .navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 420)
        } detail: {
            ZStack {
                Backdrop()
                if let p = lib.problem {
                    ContentUnavailableView("No courses yet", systemImage: "books.vertical", description: Text(p))
                } else {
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
                        case .course(let id):
                            if let c = lib.courses.first(where: { $0.id == id }) { CourseView(course: c).id(id) }
                        case .page(let p):
                            let c = lib.courses.first { p.path.hasPrefix($0.id + "/") }
                            LocalPage(
                                url: Library.file(p.path), scope: Library.file(String(p.path.prefix { $0 != "/" })), lib: lib
                            ).pageBar(p.title, c.map { "\($0.title), MIT's own pages" } ?? "")
                                .toolbar {
                                    ToolbarItem(placement: .primaryAction) {
                                        if let c {
                                            Button("Back to Course", systemImage: "arrow.uturn.backward") {
                                                lib.route = .course(c.id)
                                            }.labelStyle(.titleAndIcon)
                                        }
                                    }
                                }
                        case .lesson(let id): if let l = lib.lessons[id] { LessonView(lesson: l).id(id) }
                        }
                    }.gentle(rise: 0).id(lib.route)  // each page eases in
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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if room.phase == .live, lib.route != .together {
                    RoomBar().transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Ease.swap, value: room.phase)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .onChange(of: columns, initial: true) { lib.sideHidden = columns == .detailOnly }
        .onChange(of: lib.presenting) { _, on in withAnimation(Ease.swap) { columns = on ? .detailOnly : .all } }
        .onSubmit(of: .search) { if !lib.query.isEmpty, lib.scope != nil { lib.searching = true } }
        .onChange(of: lib.query) { _, q in
            if q.count > 2, lib.scope != nil {
                lib.searching = true
            } else if q.isEmpty || lib.scope == nil {
                lib.searching = false
            }
        }
        .onChange(of: lib.route) { if lib.query.count > 2, lib.route == .home { lib.searching = true } }
    }
}

/// Where you are, in the theme's own colour.
struct SideHighlight: View {
    @Environment(\.theme) private var theme
    let on: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 10).fill(
            (theme.side == nil ? Color.primary.opacity(0.1) : theme.accent.opacity(theme.dark == true ? 0.38 : 0.2))
        )
        .overlay { if let g = theme.glow { RoundedRectangle(cornerRadius: 10).strokeBorder(g.opacity(0.5), lineWidth: 1) } }
        .padding(.horizontal, 10).opacity(on ? 1 : 0).animation(Ease.swap, value: on)
    }
}

/// Rows of a list that are chosen by clicking or with the arrow keys, and highlighted in the theme's colour even while you type elsewhere.
struct PickRow<Content: View>: View {
    let id: String
    @Binding var chosen: String?
    @ViewBuilder let content: Content
    var body: some View {
        Button {
            chosen = id
        } label: {
            content.padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(SideHighlight(on: chosen == id)).accessibilityAddTraits(
            chosen == id ? .isSelected : []
        ).id(id)
    }
}

extension View {
    func arrows(_ ids: [String], _ chosen: Binding<String?>) -> some View {
        focusable().focusEffectDisabled().onMoveCommand { d in
            guard d == .up || d == .down, !ids.isEmpty else { return }
            let i = ids.firstIndex { $0 == chosen.wrappedValue } ?? -1
            chosen.wrappedValue = ids[max(0, min(ids.count - 1, i + (d == .down ? 1 : -1)))]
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
            Group { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }
                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 4) {
                Text(c.title).font(.body.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Meter(lib.share(c))
                Text(done == c.lessons.count ? "Finished" : "\(done) of \(c.lessons.count) done, \(span(left)) left").font(
                    .caption
                ).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            Button(action: toggle) {
                Image(systemName: "chevron.right").font(.body.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0)).frame(
                    width: 30, height: 44
                ).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(open ? "Hide lessons" : "Show lessons")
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
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(
                    .degrees(open ? 90 : 0)
                ).frame(width: 12)
                Text(s.title).lineLimit(1).help([s.when, s.title].compactMap { $0 }.joined(separator: ": "))
                Spacer(minLength: 6)
                Text("\(s.lessons.filter { lib.progress($0.id).done }.count)/\(s.lessons.count)").font(.callout).foregroundStyle(
                    .secondary
                ).monospacedDigit()
            }.padding(.leading, 12).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct LessonRow: View {
    @EnvironmentObject var lib: Library
    let lesson: Lesson
    var body: some View {
        let p = lib.progress(lesson.id)
        Label {
            Text(lesson.title).lineLimit(2).font(.callout)
        } icon: {
            Image(
                systemName: p.done
                    ? "checkmark.circle.fill"
                    : lesson.video != nil ? "play.circle" : lesson.docs.isEmpty ? "person.2" : "doc.text"
            ).foregroundStyle(p.done ? Color.green : .secondary)
        }
        .contextMenu {
            Button(p.done ? "Mark as Not Done" : "Mark as Done") { lib.update(lesson.id) { $0.done.toggle() } }
            Divider()
            Button("Study Today") { lib.schedule(lesson.id, Date()) }
            Button("Study Tomorrow") { lib.schedule(lesson.id, Date().addingTimeInterval(86400)) }
        }
    }
}
