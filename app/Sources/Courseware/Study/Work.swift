import SwiftUI

// MARK: problem sets and exams, from every course

struct Work: Identifiable, Hashable {
    let id, title, lesson, course: String
    let kind: Kind
    let tasks, answers: [Doc]
    let seconds: Double
    let own: Bool
    enum Kind: String, CaseIterable { case sets = "Problem sets", exams = "Exams", cases = "Cases" }
}

extension Library {
    /// Lessons that are problem sets, exams or cases, plus any tucked inside a lecture's files.
    nonisolated static func work(_ courses: [Course]) -> [Work] {
        func kind(_ s: String) -> Work.Kind? {
            let t = s.lowercased()
            return t.contains(#/\b(exams?|midterm|quiz|practice final)\b|^(practice )?final\b/#)
                ? .exams
                : t.contains(#/\b(problem sets?|assignments?|homework|practice problems)\b/#)
                    ? .sets : t.contains(#/\bcase:/#) ? .cases : nil
        }
        func solved(_ d: Doc) -> Bool {
            d.title.lowercased().contains(#/solution|answer/#) && !d.title.lowercased().contains("with solution")
        }
        var out: [Work] = [], used = Set<String>()
        for c in courses {
            for l in c.lessons {
                if l.video == nil, let k = kind(l.title), !l.docs.isEmpty {
                    l.docs.forEach { used.insert($0.file) }
                    out.append(
                        Work(
                            id: l.id, title: l.title, lesson: l.id, course: c.id, kind: k, tasks: l.docs.filter { !solved($0) },
                            answers: l.docs.filter(solved), seconds: l.seconds ?? 3600, own: true))
                    continue
                }
                var groups: [(String, [Doc])] = []
                for d in l.docs where !used.contains(d.file) {
                    guard let k = kind(d.title), k != .cases else { continue }
                    used.insert(d.file)
                    let base = d.title.replacingOccurrences(
                        of: "(?i)[\\s,:(-]*\\b(with )?(solutions?|answers?)\\b\\)?", with: "", options: .regularExpression
                    ).trimmingCharacters(in: .whitespaces)
                    if let i = groups.firstIndex(where: { $0.0 == base }) {
                        groups[i].1.append(d)
                    } else {
                        groups.append((base, [d]))
                    }
                }
                for (t, ds) in groups {
                    out.append(
                        Work(
                            id: l.id + "#" + t, title: t, lesson: l.id, course: c.id, kind: kind(t) ?? .sets,
                            tasks: ds.filter { !solved($0) }, answers: ds.filter(solved), seconds: 3600, own: false))
                }
            }
        }
        return out
    }
    func finished(_ w: Work) -> Bool { w.own ? progress(w.lesson).done : saved.worked?.contains(w.id) == true }
    func finish(_ w: Work) {
        if w.own {
            update(w.lesson) { $0.done.toggle() }
        } else {
            objectWillChange.send()
            var s = Set(saved.worked ?? [])
            if s.remove(w.id) == nil { s.insert(w.id) }
            saved.worked = s.sorted()
            save()
        }
    }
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
                    Picker("Show", selection: $kind.animation(Ease.swap)) {
                        Text("All").tag(Work.Kind?.none)
                        ForEach(Work.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Toggle("Hide finished", isOn: $hide.animation(Ease.swap)).toggleStyle(.checkbox)
                }.controlSize(.large)
                ForEach(Array(lib.near.filter { c in some.contains { $0.course == c.id } }.enumerated()), id: \.element.id) {
                    n, c in
                    let mine = some.filter { $0.course == c.id },
                        every = all.filter { $0.course == c.id && (kind == nil || $0.kind == kind) }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.title).font(.title3.bold()).lineLimit(1).heading()
                            Spacer()
                            Text("\(every.filter(lib.finished).count) of \(every.count) done").foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(mine.enumerated()), id: \.element.id) { i, w in
                                if i > 0 { Divider().padding(.leading, 50) }
                                WorkRow(w: w)
                            }
                        }.panel(10)
                    }.gentle(n, key: "work-" + c.id)
                }
                if some.isEmpty, !all.isEmpty {
                    ContentUnavailableView("Nothing left here", systemImage: "checkmark.circle").gentle()
                }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320).frame(maxWidth: .infinity)
        }
        .pageBar(
            "Problem Sets & Exams", all.isEmpty ? "" : "\(all.filter { !lib.finished($0) }.count) to do",
            search: "Search problem sets and exams"
        )
        .task(id: lib.courses.map(\.id)) {
            let c = lib.courses
            all = await Task.detached(priority: .userInitiated) { Library.work(c) }.value
        }
    }
}

private struct WorkRow: View {
    @EnvironmentObject var lib: Library
    let w: Work
    var body: some View {
        let done = lib.finished(w)
        HStack(spacing: 12) {
            Button {
                withAnimation(Ease.swap) { lib.finish(w) }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(
                    done ? .green : .secondary
                ).frame(width: 32, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).help(done ? "Mark as not done" : "Mark as done")
            Button {
                go(w.tasks.first ?? w.answers.first)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.title).fontWeight(.medium).foregroundStyle(done ? .secondary : .primary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(
                        [
                            w.kind == .sets ? "" : String(w.kind.rawValue.dropLast()), "about \(span(w.seconds))",
                            lib.lessons[w.lesson]?.due ?? "",
                            w.title.lowercased().contains("with solution")
                                ? "" : w.answers.isEmpty ? "no solutions from MIT" : "",
                        ].filter { !$0.isEmpty }.joined(separator: ", ")
                    ).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if w.tasks.count > 1 { Menu("Files") { ForEach(w.tasks) { d in Button(d.title) { go(d) } } }.fixedSize() }
            if w.answers.count == 1 {
                Button("Solutions") { go(w.answers[0]) }
            } else if w.answers.count > 1 {
                Menu("Solutions") { ForEach(w.answers) { d in Button(d.title) { go(d) } } }.fixedSize()
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).contextMenu {
            Button("Study Today") { lib.schedule(w.lesson, Date()) }
            Button("Study Tomorrow") { lib.schedule(w.lesson, Date().addingTimeInterval(86400)) }
        }
    }
    private func go(_ d: Doc?) { lib.open(w.lesson, d.map { Target(doc: $0.id) }) }
}

// MARK: bookmarks
