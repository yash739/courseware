import SwiftUI

// Full-text search, and its results: by course, then by lecture.

/// Search results, grouped by lecture or document, best matches first.
struct Results: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @Environment(\.theme) private var theme
    struct Hit: Identifiable {
        let id: Int
        let passage: Passage
        let snippet: AttributedString
    }
    struct Group: Identifiable {
        let id: String
        let lesson: String
        let doc: String?
        var hits: [Hit]
        var total: Int
    }
    @State private var groups: [Group] = []
    @State private var notes: [Note] = []
    @State private var total = 0
    @State private var settled = ""
    @State private var open: Set<String> = []  // lectures whose matches are listed
    @State private var all: Set<String> = []  // groups opened up in full
    private struct Lecture: Identifiable {
        let lesson: Lesson
        let groups: [Group]
        var total: Int { groups.reduce(0) { $0 + $1.total } }
        var hits: [Hit] { groups.flatMap(\.hits) }
        var id: String { lesson.id }
    }
    /// The lectures with matches, in the order the course teaches them.
    private func lectures(_ c: Course) -> [Lecture] {
        let g = Dictionary(grouping: groups, by: \.lesson)
        return c.lessons.compactMap { l in g[l.id].map { Lecture(lesson: l, groups: $0) } }
    }
    var body: some View {
        let found = lib.near.map { ($0, lectures($0)) }.filter { !$0.1.isEmpty }, few = found.reduce(0) { $0 + $1.1.count } <= 3
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if settled == lib.query, total > 0 || !notes.isEmpty { Text(count(found.count)).foregroundStyle(.secondary) }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            Image(systemName: "note.text").font(.title).foregroundStyle(theme.glow ?? theme.accent).frame(
                                width: 52)
                            Text("Your Notes").font(.sized(23, .bold))
                            Spacer()
                            Text("\(notes.count)").font(.title3).foregroundStyle(.secondary).monospacedDigit()
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(notes.prefix(8).enumerated()), id: \.element.id) { i, n in
                                if i > 0 { Divider().padding(.leading, 48) }
                                Button {
                                    vault.selected = n.path
                                    if case .course = lib.route {
                                        lib.wantNotes = true
                                        lib.searching = false
                                    } else {
                                        lib.route = .notes
                                    }
                                } label: {
                                    line(
                                        n.icon, n.title, n.course ?? n.kind ?? "",
                                        Self.snippet(n.text, fold(settled).split(separator: " ").map(String.init), nil))
                                }.buttonStyle(.plain)
                            }
                        }.panel(12)
                    }
                }
                ForEach(found, id: \.0.id) { c, ls in
                    VStack(alignment: .leading, spacing: 12) {
                        if lib.scope == .all { heading(c, ls) }
                        VStack(spacing: 0) {
                            ForEach(Array(ls.enumerated()), id: \.element.id) { i, l in
                                if i > 0 { Divider().padding(.leading, 48) }
                                lecture(l, few)
                            }
                        }.panel(12)
                    }
                }
            }.padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: 1100, alignment: .leading).frame(
                maxWidth: .infinity)
        }
        .overlay {
            if !lib.searchReady {
                ProgressView("Preparing search")
            } else if groups.isEmpty, notes.isEmpty, settled == lib.query {
                ContentUnavailableView.search(text: lib.query)
            }
        }
        .task(id: lib.query + "\(lib.searchReady)\(all.count)") {
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { await find() }
        }
        .onChange(of: lib.query) {
            all = []
            open = []
        }
        .onExitCommand { lib.searching = false }
    }
    private func count(_ courses: Int) -> String {
        if lib.locked != nil { return "Only your focus course while you focus" }
        return "\(total) match\(total == 1 ? "" : "es")" + (lib.scope == .all && courses > 1 ? " in \(courses) courses" : "")
            + (notes.isEmpty ? "" : ", and \(notes.count) of your notes")
    }
    /// The course, large enough that you always know whose results you're reading.
    private func heading(_ c: Course, _ ls: [Lecture]) -> some View {
        Button {
            lib.route = .course(c.id)
        } label: {
            HStack(spacing: 14) {
                Group_(c)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.sized(23, .bold)).lineLimit(1)
                    Text("\(c.number ?? c.id), \(ls.count) lecture\(ls.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(ls.reduce(0) { $0 + $1.total })").font(.title2.bold()).monospacedDigit().padding(.horizontal, 12).padding(
                    .vertical, 4
                ).background(theme.accent.opacity(0.25), in: Capsule())
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(c.title)")
    }
    private func Group_(_ c: Course) -> some View {
        ZStack { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }.frame(
            width: 52, height: 52
        ).clipShape(RoundedRectangle(cornerRadius: 9))
    }
    /// A lecture. With one match it opens it; with more, it unfolds to list them.
    @ViewBuilder private func lecture(_ l: Lecture, _ few: Bool) -> some View {
        let one = l.total == 1, shown = !one && (few || open.contains(l.id)), first = l.hits.first
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if one, let h = first {
                    go(h)
                } else if !few {
                    withAnimation(Ease.swap) { if open.remove(l.id) == nil { open.insert(l.id) } }
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: one ? icon(first) : "chevron.right").font(.body.weight(.semibold)).foregroundStyle(
                        .secondary
                    ).rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 20).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l.lesson.title).font(.headline).lineLimit(1)
                        if !shown, let h = first { Text(h.snippet).foregroundStyle(.secondary).lineLimit(one ? 2 : 1) }
                    }
                    Spacer(minLength: 8)
                    Text(one ? place(first) : "\(l.total) matches").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1)
                }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if shown {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(l.groups) { g in
                        ForEach(g.hits) { h in
                            Button {
                                go(h)
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: icon(h)).foregroundStyle(.tint).frame(width: 18).padding(.top, 1)
                                    Text(h.snippet).foregroundStyle(.secondary).lineLimit(2)
                                    Spacer(minLength: 8)
                                    Text(place(h)).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                }.padding(.vertical, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if g.total > g.hits.count {
                            Button("Show \(g.total - g.hits.count) more in \(name(g) ?? "this lecture")") { all.insert(g.id) }
                                .buttonStyle(.link).padding(.leading, 28).padding(.vertical, 5)
                        }
                    }
                }.padding(.leading, 46).padding(.trailing, 14).padding(.bottom, 9).transition(
                    .opacity.combined(with: .offset(y: -6)))
            }
        }.clipped()
    }
    private func go(_ h: Hit) {
        lib.open(h.passage.l, Target(time: h.passage.t, doc: h.passage.d, page: h.passage.p))
        lib.searching = false
    }
    private func icon(_ h: Hit?) -> String { h?.passage.t != nil ? "play.circle" : h?.passage.d != nil ? "doc.text" : "book" }
    private func name(_ g: Group) -> String? { lib.lessons[g.lesson]?.docs.first { $0.id == g.doc }?.title }
    private func place(_ h: Hit?) -> String {
        guard let p = h?.passage else { return "" }
        return p.t.map(clock) ?? lib.lessons[p.l]?.docs.first { $0.id == p.d }.map { "\($0.title), page \((p.p ?? 0) + 1)" }
            ?? "Title"
    }
    private func line(_ icon: String, _ title: String, _ place: String, _ text: AttributedString) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 20).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(1)
                Text(text).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(place).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
    }
    private func find() async {
        let q = lib.query, a = all, scope = lib.scope ?? .all, near = lib.locked, of = lib.courseOf.mapValues(\.id),
            passages = lib.passages
        let mine = vault.notes.filter { n in
            guard lib.open(n) else { return false }
            switch scope {
            case .all: return true
            case .course(let c): return lib.course(of: n)?.id == c
            case .lesson(let l): return n.lesson == l
            }
        }
        let (g, n, m) = await Task.detached { () -> ([Group], Int, [Note]) in
            let p = passages.filter { x in
                switch scope {
                case .all: of[x.l] != nil && (near == nil || of[x.l] == near)
                case .course(let c): of[x.l] == c
                case .lesson(let l): x.l == l
                }
            }
            let (g, n) = Self.match(p, q, a), w = fold(q).split(separator: " ").map(String.init)
            return (g, n, w.isEmpty ? [] : mine.filter { x in w.allSatisfy { x.low.contains($0) || fold(x.title).contains($0) } })
        }.value
        if !Task.isCancelled {
            withAnimation(Ease.swap) {
                groups = g
                total = n
                notes = m
                settled = q
            }
        }
    }
    nonisolated static func match(_ all: [Passage], _ q: String, _ full: Set<String> = []) -> ([Group], Int) {
        let phrase = fold(q).trimmingCharacters(in: .whitespaces), words = phrase.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return ([], 0) }
        var exact: [Int] = [], loose: [Int] = [], at: [String: Int] = [:], out: [Group] = []
        for (i, p) in all.enumerated() where words.allSatisfy({ p.low.contains($0) }) {
            if words.count == 1 || p.low.contains(phrase) { exact.append(i) } else { loose.append(i) }
        }
        // the exact phrase first, then passages that only contain all the words
        let pattern = try? NSRegularExpression(
            pattern: words.map(NSRegularExpression.escapedPattern).joined(separator: "[^a-z0-9]{1,3}"), options: .caseInsensitive)
        for i in exact + loose {
            let p = all[i], k = p.l + "|" + (p.d ?? (p.t == nil ? "title" : "video"))
            if at[k] == nil {
                if out.count == 150 { continue }
                at[k] = out.count
                out.append(Group(id: k, lesson: p.l, doc: p.d, hits: [], total: 0))
            }
            let g = at[k]!
            out[g].total += 1
            if out[g].hits.count < 4 || full.contains(k) {
                out[g].hits.append(Hit(id: i, passage: p, snippet: snippet(p.x, words, pattern)))
            }
        }
        return (out, exact.count + loose.count)
    }
    nonisolated static func snippet(_ s: String, _ words: [String], _ phrase: NSRegularExpression?) -> AttributedString {
        guard !words.isEmpty else { return AttributedString(String(s.prefix(160))) }
        let whole = phrase?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range, in: s) }
        guard let r = whole ?? s.range(of: words[0], options: [.caseInsensitive, .diacriticInsensitive]) else {
            return AttributedString(s)
        }
        let a = s.index(r.lowerBound, offsetBy: -70, limitedBy: s.startIndex) ?? s.startIndex,
            b = s.index(r.upperBound, offsetBy: 160, limitedBy: s.endIndex) ?? s.endIndex
        var t = AttributedString((a > s.startIndex ? "…" : "") + s[a..<b] + (b < s.endIndex ? "…" : ""))
        for w in whole.map({ [String(s[$0])] }) ?? words {
            if let x = t.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) {
                t[x].font = .body.bold()
                t[x].foregroundColor = .primary
            }
        }
        return t
    }
}
