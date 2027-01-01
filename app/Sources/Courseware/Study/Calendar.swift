import SwiftUI

// Planning: spreading a course over the days you can study.

/// One lesson on one day.
struct PlanItem: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var lesson: String
    var day: String
}

extension Library {
    var plan: [PlanItem] { saved.plan ?? [] }
    func planned(_ day: String) -> [PlanItem] { plan.filter { $0.day == day && lessons[$0.lesson] != nil } }
    /// Lessons from earlier days that weren't finished.
    var late: [PlanItem] {
        let t = Self.day(Date())
        return plan.filter { $0.day < t && lessons[$0.lesson] != nil && !progress($0.lesson).done }
    }
    func setPlan(_ p: [PlanItem]) {
        objectWillChange.send()
        saved.plan = p
        save()
    }
    func schedule(_ lesson: String, _ day: Date) {
        let d = Self.day(day)
        if !plan.contains(where: { $0.lesson == lesson && $0.day == d }) { setPlan(plan + [PlanItem(lesson: lesson, day: d)]) }
    }
    func move(_ id: String, to day: String) {
        setPlan(
            plan.map {
                var x = $0
                if x.id == id { x.day = day }
                return x
            })
    }
    func unplan(_ ids: Set<String>) { setPlan(plan.filter { !ids.contains($0.id) }) }
    func time(_ items: [PlanItem]) -> Double { items.reduce(0) { $0 + (lessons[$1.lesson]?.seconds ?? 0) } }
    func section(of lesson: String) -> Section? { courseOf[lesson]?.sections.first { $0.lessons.contains { $0.id == lesson } } }

    /// Spreads a course's unfinished lessons, in order, over the chosen weekdays: as many a day as fit in the time, and at least one.
    nonisolated static func spread(_ lessons: [Lesson], from start: Date, on weekdays: Set<Int>, perDay: Double) -> [PlanItem] {
        guard !weekdays.isEmpty else { return [] }
        let cal = Calendar.current
        var day = cal.startOfDay(for: start), used = 0.0, out: [PlanItem] = []
        func next() {
            used = 0
            repeat {
                day = cal.date(byAdding: .day, value: 1, to: day)!
            } while !weekdays.contains(cal.component(.weekday, from: day))
        }
        while !weekdays.contains(cal.component(.weekday, from: day)) { day = cal.date(byAdding: .day, value: 1, to: day)! }
        for l in lessons where l.video != nil || !l.docs.isEmpty {
            let s = l.seconds ?? 0
            if used > 0, used + s > perDay * 1.1 { next() }  // a little over is fine; splitting a lecture isn't
            out.append(PlanItem(lesson: l.id, day: Self.day(day)))
            used += max(s, 60)
        }
        return out
    }
    /// The plan as a calendar file, each lesson linking back to this app.
    func calendarFile(from hour: Double) -> URL? {
        let today = Self.day(Date()), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        let esc = { (s: String) in
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(
                of: ",", with: "\\,"
            ).replacingOccurrences(of: "\n", with: "\\n")
        }
        var out = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Courseware//Study plan//EN"]
        for (day, items) in Dictionary(grouping: plan.filter { $0.day >= today && lessons[$0.lesson] != nil }, by: \.day).sorted(
            by: { $0.key < $1.key })
        {
            guard var t = Self.date(day)?.addingTimeInterval(hour * 3600) else { continue }
            for i in items {
                let l = lessons[i.lesson]!, end = t.addingTimeInterval(max(l.seconds ?? 0, 600)), link = Self.link(l.id, nil)
                out += [
                    "BEGIN:VEVENT", "UID:\(i.id)@courseware", "DTSTAMP:\(f.string(from: Date()))", "DTSTART:\(f.string(from: t))",
                    "DTEND:\(f.string(from: end))", "SUMMARY:\(esc(l.title))",
                    "DESCRIPTION:\(esc((courseOf[l.id]?.title ?? "") + "\nOpen in Courseware: " + link))", "URL:\(link)",
                    "END:VEVENT",
                ]
                t = end
            }
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Study plan.ics")
        return (try? (out + ["END:VCALENDAR", ""]).joined(separator: "\r\n").write(to: u, atomically: true, encoding: .utf8))
            == nil ? nil : u
    }
    nonisolated static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
    }
}

private let tints: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .indigo, .brown]
struct CalendarView: View {
    @EnvironmentObject var lib: Library
    @AppStorage("calendarWeeks") private var byWeek = false
    @AppStorage("studyHour") private var hour = 18.0
    @State private var focus = Date()
    @State private var day = Library.day(Date())
    @State private var planning = false
    private let cal = Calendar.current
    private func tint(_ lesson: String) -> Color {
        tints[(lib.courses.firstIndex { $0.id == lib.courseOf[lesson]?.id } ?? 0) % tints.count]
    }
    private var days: [Date] {
        if byWeek {
            let s = cal.dateInterval(of: .weekOfYear, for: focus)!.start
            return (0..<7).map { cal.date(byAdding: .day, value: $0, to: s)! }
        }
        let m = cal.dateInterval(of: .month, for: focus)!, s = cal.dateInterval(of: .weekOfYear, for: m.start)!.start,
            n = cal.dateComponents([.day], from: s, to: m.end).day!
        return (0..<Int((Double(n) / 7).rounded(.up)) * 7).map { cal.date(byAdding: .day, value: $0, to: s)! }
    }
    private func step(_ n: Int) { focus = cal.date(byAdding: byWeek ? .weekOfYear : .month, value: n, to: focus)! }
    var body: some View {
        let items = Dictionary(
            grouping: lib.plan.filter { p in
                guard let l = lib.lessons[p.lesson] else { return false }
                let t = fold(l.title + " " + (lib.courseOf[l.id]?.title ?? ""))
                return lib.words.allSatisfy { t.contains($0) }
            }, by: \.day)
        GeometryReader { g in
            let tight = g.size.width < 820
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: tight ? 6 : 10) {
                        Text(focus, format: .dateTime.month(tight ? .abbreviated : .wide).year()).font(
                            tight ? .title3.bold() : .title2.bold()
                        ).lineLimit(1).fixedSize().heading()
                        Spacer()
                        Button("Earlier", systemImage: "chevron.left") { step(-1) }.labelStyle(.iconOnly)
                        Button("Today") {
                            focus = Date()
                            day = Library.day(Date())
                        }.fixedSize()
                        Button("Later", systemImage: "chevron.right") { step(1) }.labelStyle(.iconOnly)
                        Picker("View", selection: $byWeek) {
                            Text("Month").tag(false)
                            Text("Week").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }.controlSize(tight ? .regular : .large).padding(tight ? 10 : 16)
                    HStack(spacing: 0) {
                        ForEach(days.prefix(7), id: \.self) {
                            Text($0, format: .dateTime.weekday(.abbreviated)).font(.callout).foregroundStyle(.secondary).frame(
                                maxWidth: .infinity)
                        }
                    }.padding(.bottom, 6)
                    Divider()
                    let all = days
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        ForEach(0..<all.count / 7, id: \.self) { w in
                            GridRow { ForEach(all[w * 7..<w * 7 + 7], id: \.self) { d in cell(d, items[Library.day(d)] ?? []) } }
                        }
                    }
                }
                Divider()
                side(items[day] ?? []).frame(width: tight ? 216 : 300)
            }
        }
        .pageBar(
            "Calendar", lib.late.isEmpty ? "" : "\(lib.late.count) lesson\(lib.late.count == 1 ? "" : "s") left from earlier",
            search: "Search your plan"
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add to Calendar App", systemImage: "square.and.arrow.up") {
                    if let u = lib.calendarFile(from: hour) { NSWorkspace.shared.open(u) }
                }.disabled(lib.plan.isEmpty).help("Send your plan to the Mac's Calendar app")
                Button("Plan a Course", systemImage: "calendar.badge.plus") { planning = true }.help(
                    "Spread a course over the days you can study")
            }
        }
        .sheet(isPresented: $planning) { Planner().presentationBackground { Backdrop() } }
    }
    private func cell(_ d: Date, _ items: [PlanItem]) -> some View {
        let k = Library.day(d), out = !byWeek && !cal.isDate(d, equalTo: focus, toGranularity: .month),
            today = cal.isDateInToday(d)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(cal.component(.day, from: d))").font(.callout.weight(today ? .bold : .regular)).foregroundStyle(
                    today ? .white : out ? .secondary : .primary
                ).frame(minWidth: 24, minHeight: 24).background { if today { Circle().fill(.red) } }
                Spacer()
                if !items.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(span(lib.time(items))).font(.caption).foregroundStyle(.secondary).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            GeometryReader { g in
                let fit = max(Int(g.size.height / 23), 1), show = items.count <= fit ? items.count : max(fit - 1, 0)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(items.prefix(show)) { chip($0) }
                    if items.count > show {
                        Text("\(items.count - show) more").font(.caption).foregroundStyle(.secondary).padding(.leading, 5)
                    }
                }
            }
        }
        .padding(5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(k == day ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear)).opacity(out ? 0.55 : 1).contentShape(
            Rectangle()
        ).onTapGesture { day = k }
        .overlay { Rectangle().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5) }
        .dropDestination(for: String.self) { ids, _ in
            ids.forEach { lib.move($0, to: k) }
            day = k
            return true
        }
    }
    private func chip(_ i: PlanItem) -> some View {
        let l = lib.lessons[i.lesson]!, done = lib.progress(l.id).done
        return Button {
            lib.open(l.id)
        } label: {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 1.5).fill(tint(l.id)).frame(width: 3, height: 14)
                Text(l.title).font(.caption).strikethrough(done).foregroundStyle(done ? .secondary : .primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3).frame(height: 21).background(tint(l.id).opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(l.title). Click to open, or drag to another day.").draggable(i.id)
    }
    private func side(_ items: [PlanItem]) -> some View {
        let d = Library.date(day) ?? Date(), late = lib.late
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(d, format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline)
                Text(
                    items.isEmpty
                        ? "Nothing planned"
                        : "\(items.count) lesson\(items.count == 1 ? "" : "s"), about \(span(lib.time(items)))"
                ).foregroundStyle(.secondary)
            }.padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if day == Library.day(Date()), !late.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(late.count) lesson\(late.count == 1 ? " is" : "s are") left from earlier days.")
                            Button("Move to Today") {
                                lib.setPlan(
                                    lib.plan.map {
                                        var x = $0
                                        if late.contains($0) { x.day = day }
                                        return x
                                    })
                            }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
                            .orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                    }
                    // grouped under the course week or topic they come from, which is a link too
                    let groups = Dictionary(grouping: items) { lib.section(of: $0.lesson)?.id ?? "" }.values.sorted {
                        lib.plan.firstIndex(of: $0[0])! < lib.plan.firstIndex(of: $1[0])!
                    }
                    ForEach(groups, id: \.first!.id) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                lib.open(g[0].lesson)
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(lib.section(of: g[0].lesson)?.title ?? "").font(.body.weight(.semibold))
                                    Text(lib.courseOf[g[0].lesson]?.title ?? "").font(.caption).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            ForEach(g) { i in
                                let l = lib.lessons[i.lesson]!, done = lib.progress(l.id).done
                                HStack(spacing: 8) {
                                    Button {
                                        lib.update(l.id) { $0.done.toggle() }
                                    } label: {
                                        Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3)
                                            .foregroundStyle(done ? .green : .secondary).frame(width: 26, height: 30)
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).help(done ? "Mark as not done" : "Mark as done")
                                    Button {
                                        lib.open(l.id)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(l.title).lineLimit(2).multilineTextAlignment(.leading)
                                            if let s = l.seconds, s > 0 {
                                                Text(span(s)).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }.contextMenu {
                                    Button("Move to Tomorrow") {
                                        lib.move(i.id, to: Library.day(cal.date(byAdding: .day, value: 1, to: d)!))
                                    }
                                    Button("Remove from Calendar") { lib.unplan([i.id]) }
                                }
                            }
                        }
                    }
                    Menu("Add Lesson") {
                        ForEach(lib.courses) { c in
                            Menu(c.title) {
                                ForEach(c.sections) { s in
                                    Menu(s.title) {
                                        if s.lessons.count > 1 {
                                            Button("All \(s.lessons.count) lessons") {
                                                s.lessons.forEach { lib.schedule($0.id, d) }
                                            }
                                            Divider()
                                        }
                                        ForEach(s.lessons) { l in Button(l.title) { lib.schedule(l.id, d) } }
                                    }
                                }
                            }
                        }
                    }.fixedSize()
                    if lib.plan.isEmpty { Button("Plan a Course") { planning = true }.buttonStyle(.glassProminent) }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct Planner: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    @State private var course = ""
    @State private var start = Date()
    @State private var minutes = 90
    @AppStorage("studyDays") private var days = "2345 6"  // weekday numbers; Sunday is 1
    @AppStorage("studyHour") private var hour = 18.0
    private var on: Set<Int> { Set(days.compactMap { $0.wholeNumberValue }) }
    private var made: [PlanItem] {
        lib.courses.first { $0.id == course }.map {
            Library.spread($0.lessons.filter { !lib.progress($0.id).done }, from: start, on: on, perDay: Double(minutes) * 60)
        } ?? []
    }
    var body: some View {
        let cal = Calendar.current, p = made
        VStack(alignment: .leading, spacing: 18) {
            Text("Plan a course").font(.title2.bold())
            Form {
                Picker("Course", selection: $course) { ForEach(lib.courses) { Text($0.title).tag($0.id) } }
                DatePicker("Start on", selection: $start, displayedComponents: .date)
                LabeledContent("Study on") {
                    HStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { i in
                            let n = (cal.firstWeekday - 1 + i) % 7 + 1
                            Toggle(
                                cal.shortWeekdaySymbols[n - 1],
                                isOn: Binding(
                                    get: { on.contains(n) },
                                    set: { v in
                                        var s = on
                                        if v { s.insert(n) } else { s.remove(n) }
                                        days = s.sorted().map(String.init).joined()
                                    })
                            ).toggleStyle(.button)
                        }
                    }
                }
                Picker("Time each day", selection: $minutes) {
                    ForEach([30, 45, 60, 90, 120, 180, 240], id: \.self) { Text(span(Double($0) * 60)).tag($0) }
                }
                Picker("Starting at", selection: $hour) {
                    ForEach(Array(stride(from: 6.0, through: 23.0, by: 0.5)), id: \.self) { h in
                        Text(cal.startOfDay(for: Date()).addingTimeInterval(h * 3600), format: .dateTime.hour().minute()).tag(h)
                    }
                }
            }
            Text(
                on.isEmpty
                    ? "Choose at least one day."
                    : p.isEmpty
                        ? "Every lesson in this course is done."
                        : "\(p.count) lessons over \(Set(p.map(\.day)).count) days, finishing \((Library.date(p.last!.day) ?? Date()).formatted(.dateTime.weekday(.wide).day().month(.wide).year()))."
            ).foregroundStyle(.secondary)
            HStack {
                if lib.plan.contains(where: { lib.courseOf[$0.lesson]?.id == course }) {
                    Text("This replaces the course's current plan.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Calendar") {
                    lib.setPlan(lib.plan.filter { lib.courseOf[$0.lesson]?.id != course || lib.progress($0.lesson).done } + p)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(p.isEmpty)
            }
        }.padding(24).frame(width: 540)
            .onAppear {
                if course.isEmpty { course = lib.recent.first.flatMap { lib.courseOf[$0.id]?.id } ?? lib.courses.first?.id ?? "" }
            }
    }
}
