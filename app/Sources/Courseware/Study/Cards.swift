import SwiftUI
import WebKit

// Flashcards and formulas are one thing: a card with two sides. Cards marked as formulas also make up the formula sheet.
// They're written by you and live in the vault as Markdown, one file per course: a "## Front" heading, the back below it,
// and an Obsidian comment holding the card's id. Cards typed straight into those files in Obsidian are picked up too.

struct Card: Identifiable, Hashable, Sendable {
    var id: String
    var front, back: String
    var formula = false
    var course = ""
    var lesson: String?
    var time: Double?
}
struct Recall: Codable {
    var due: String
    var days = 0.0
    var ease = 2.5
    var seen = 0
}

enum Grade: Int, CaseIterable {
    case again = 1, hard, good, easy
    var name: String { ["Again", "Hard", "Good", "Easy"][rawValue - 1] }
    /// When to see the card next: further apart each time it's remembered.
    func next(_ r: Recall?) -> Recall {
        var x = r ?? Recall(due: "")
        x.seen += 1
        switch self {
        case .again:
            x.days = 0
            x.ease -= 0.2
        case .hard:
            x.days = max(1, x.days * 1.2)
            x.ease -= 0.15
        case .good: x.days = x.days == 0 ? 1 : x.days < 2 ? 3 : x.days * x.ease
        case .easy:
            x.days = x.days == 0 ? 3 : max(x.days, 1) * x.ease * 1.3
            x.ease += 0.1
        }
        x.ease = min(max(x.ease, 1.3), 3)
        x.days = min(x.days.rounded(), 365)
        x.due = Library.day(Calendar.current.date(byAdding: .day, value: Int(x.days), to: Date())!)
        return x
    }
}

@MainActor final class Deck: ObservableObject {
    @Published private(set) var cards: [Card] = []
    @Published private(set) var ready = false
    @Published var editing: Card?  // the card in the editor sheet
    @Published var problem: String?
    nonisolated static let folder = "Flashcards"
    weak var lib: Library?
    init(_ v: Vault) {
        v.onChange.append { [weak self] in self?.load() }
        load()
    }

    func load() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.read() }.value
            if found != cards { withAnimation(ready ? Ease.swap : nil) { cards = found } }
            ready = true
        }
    }
    nonisolated private static func read() -> [Card] {
        ((try? FileManager.default.contentsOfDirectory(atPath: Vault.url(folder).path)) ?? []).filter { $0.hasSuffix(".md") }
            .sorted().flatMap { f in
                (try? String(contentsOf: Vault.url(folder + "/" + f), encoding: .utf8)).map { parse($0).cards } ?? []
            }
    }
    struct File { var course = "", head = "", cards: [Card] = [] }
    nonisolated static func parse(_ s: String) -> File {
        let (front, body) = Vault.split(s)
        var f = File()
        var fence = false
        f.course =
            front.split(separator: "\n").first { $0.hasPrefix("course:") }.map {
                $0.dropFirst(7).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            } ?? ""
        var name: String?, lines: [String] = []
        func close() {
            guard let n = name else {
                f.head = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return
            }
            var c = Card(id: "", front: n, back: "", course: f.course)
            if let i = lines.lastIndex(where: { $0.hasPrefix("%% card") }) {
                for w in lines[i].split(separator: " ") {
                    let p = w.split(separator: "=", maxSplits: 1).map(String.init)
                    guard p.count == 2 else { continue }
                    switch p[0] {
                    case "id": c.id = p[1]
                    case "kind": c.formula = p[1] == "formula"
                    case "lesson": c.lesson = p[1].removingPercentEncoding
                    case "t": c.time = Double(p[1])
                    default: break
                    }
                }
                lines.remove(at: i)
            }
            c.back = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if c.id.isEmpty {
                var h: UInt64 = 0xcbf29ce484222325
                for b in (f.course + n).utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
                c.id = "x" + String(h, radix: 36)
            }  // typed in Obsidian: a steady id until it's next saved
            f.cards.append(c)
        }
        for l in body.components(separatedBy: "\n") {
            if l.hasPrefix("```") { fence.toggle() }
            if !fence, l.hasPrefix("## ") {
                close()
                name = l.dropFirst(3).trimmingCharacters(in: .whitespaces)
                lines = []
            } else {
                lines.append(l)
            }
        }
        close()
        return f
    }
    nonisolated static func write(_ f: File) -> String {
        var s = "---\ncourse: \"\(f.course)\"\ncourseware: cards\ntags:\n  - courseware\n  - flashcards\n---\n"
        if !f.head.isEmpty { s += f.head + "\n\n" }
        for c in f.cards {
            s +=
                "## \(c.front.split(whereSeparator: \.isNewline).joined(separator: " "))\n\n\(c.back.replacingOccurrences(of: "(?m)^## ", with: "### ", options: .regularExpression))\n\n%% card id=\(c.id) kind=\(c.formula ? "formula" : "card")"
            if let l = c.lesson { s += " lesson=" + (l.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? l) }
            if let t = c.time { s += " t=\(Int(t))" }
            s += " %%\n\n"
        }
        return s
    }
    private func path(_ course: String) -> String {
        Self.folder + "/" + Vault.safe(lib?.courses.first { $0.id == course }?.title ?? (course.isEmpty ? "General" : course))
            + ".md"
    }
    /// Every change starts from what's in the file now, so nothing added in Obsidian is lost.
    private func change(_ course: String, _ f: (inout File) -> Void) {
        let p = path(course), u = Vault.url(p)
        var x = (try? String(contentsOf: u, encoding: .utf8)).map(Self.parse) ?? File(course: course)
        if x.course.isEmpty { x.course = course }
        f(&x)
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.write(x).write(to: u, atomically: true, encoding: .utf8)
            problem = nil
        } catch { problem = "The card couldn't be saved: \(error.localizedDescription)" }
    }
    func save(_ c: Card) {
        if let old = cards.first(where: { $0.id == c.id }), old.course != c.course {
            change(old.course) { $0.cards.removeAll { $0.id == c.id } }
        }
        change(c.course) { f in
            if let i = f.cards.firstIndex(where: { $0.id == c.id }) { f.cards[i] = c } else { f.cards.append(c) }
        }
        load()
    }
    func delete(_ c: Card) {
        change(c.course) { $0.cards.removeAll { $0.id == c.id } }
        load()
    }
    func new(formula: Bool = false, lesson: String? = nil, time: Double? = nil, back: String = "") {
        editing = Card(
            id: String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(10)), front: "", back: back, formula: formula,
            course: lesson.flatMap { lib?.courseOf[$0]?.id } ?? "", lesson: lesson, time: time)
    }
    func due(_ course: String?) -> [Card] {
        let t = Library.day(Date()), r = lib?.saved.recall ?? [:]
        return cards.filter { (course == nil || $0.course == course) && !$0.front.isEmpty && (r[$0.id]?.due ?? "") <= t }
    }
    func grade(_ c: Card, _ g: Grade) {
        guard let lib else { return }
        lib.saved.recall = (lib.saved.recall ?? [:]).merging([c.id: g.next(lib.saved.recall?[c.id])]) { $1 }
        lib.save()
        objectWillChange.send()
    }
}

/// Draws Markdown and maths. Used for a card being studied, the formula sheet and the editor's preview.
struct MathPage: NSViewRepresentable {
    enum What: Equatable {
        case card(front: String, back: String, open: Bool)
        case sheet([Card], [String: [String]])
        case preview(String, String)
    }
    let what: What
    var edit: (String) -> Void = { _ in }
    @Environment(\.theme) private var theme
    func makeCoordinator() -> C { C() }
    func makeNSView(context: Context) -> WKWebView {
        let f = WKWebViewConfiguration()
        f.setURLSchemeHandler(Files(), forURLScheme: "courseware-note")
        f.userContentController.add(context.coordinator, name: "cards")
        let w = WKWebView(frame: .zero, configuration: f)
        w.followZoom()
        w.setValue(false, forKey: "drawsBackground")
        w.navigationDelegate = context.coordinator
        w.load(URLRequest(url: URL(string: "courseware-note://cards/index.html")!))
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) {
        let c = context.coordinator
        c.edit = edit
        var m: [String: Any]
        switch what {
        case .card(let f, let b, let o): m = ["mode": "card", "front": f, "back": b, "open": o]
        case .preview(let f, let b): m = ["mode": "preview", "front": f, "back": b, "open": true]
        case .sheet(let s, let foot):
            m = [
                "mode": "sheet",
                "items": s.map { ["id": $0.id, "front": $0.front, "back": $0.back, "foot": foot[$0.id] ?? []] as [String: Any] },
            ]
        }
        m["css"] = theme.cardCSS
        guard let d = try? JSONSerialization.data(withJSONObject: m, options: .sortedKeys),
            let s = String(data: d, encoding: .utf8), s != c.last
        else { return }
        c.last = s
        if c.ready { w.evaluateJavaScript("cards.show(\(s))") { _, _ in } }
    }
    static func dismantleNSView(_ w: WKWebView, coordinator: C) {
        w.configuration.userContentController.removeAllScriptMessageHandlers()
    }
    final class C: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var last = "", ready = false, edit: (String) -> Void = { _ in }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let b = m.body as? [String: Any] else { return }
            if let i = b["edit"] as? String { edit(i) }
            if let h = b["link"] as? String, let u = URL(string: h) {
                MainActor.assumeIsolated {
                    if u.scheme?.hasPrefix("courseware") == true {
                        Library.shared?.follow(u)
                    } else if ["http", "https", "obsidian"].contains(u.scheme) {
                        NSWorkspace.shared.open(u)
                    }
                }
            }
        }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
            ready = true
            if !last.isEmpty { w.evaluateJavaScript("cards.show(\(last))") { _, _ in } }
        }
        func webView(
            _ w: WKWebView, decidePolicyFor a: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) { decisionHandler(a.request.url?.scheme == "courseware-note" && a.request.url?.host == "cards" ? .allow : .cancel) }
    }
}

struct CardsView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var deck: Deck
    @AppStorage("cardsSheet") private var sheet = false
    @State private var course: String?
    @State private var study: [Card] = []
    private var shown: [Card] {
        let f = fold(lib.query).trimmingCharacters(in: .whitespaces), only = lib.locked
        return deck.cards.filter {
            (only == nil || $0.course == only || $0.course.isEmpty) && (course == nil || $0.course == course)
                && (!sheet || $0.formula) && (f.isEmpty || fold($0.front + " " + $0.back).contains(f))
        }
    }
    var body: some View {
        let due = deck.due(course)
        VStack(spacing: 0) {
            if study.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        views
                        courses.frame(width: 220)
                        Spacer(minLength: 0)
                        buttons(due)
                    }
                    VStack(spacing: 10) {
                        HStack {
                            views
                            Spacer(minLength: 8)
                            buttons(due)
                        }
                        HStack {
                            courses
                            Spacer(minLength: 0)
                        }
                    }
                }.controlSize(.large).padding(.horizontal, 20).padding(.vertical, 12)
                Divider()
                if let p = deck.problem { Label(p, systemImage: "exclamationmark.triangle").padding(10) }
                if shown.isEmpty, deck.ready {
                    ContentUnavailableView {
                        Label(
                            !lib.query.isEmpty ? "Nothing matches" : sheet ? "No formulas yet" : "No cards yet",
                            systemImage: sheet ? "function" : "rectangle.on.rectangle")
                    } description: {
                        Text(
                            !lib.query.isEmpty
                                ? ""
                                : sheet
                                    ? "Add the formulas you want on one page. Each is also a flashcard."
                                    : "Write a question and its answer. You'll be asked again just before you're likely to forget."
                        )
                    } actions: {
                        if lib.query.isEmpty { Button(sheet ? "New Formula" : "New Card") { deck.new(formula: sheet) } }
                    }.gentle()
                } else {
                    MathPage(
                        what: .sheet(
                            shown,
                            sheet
                                ? [:]
                                : Dictionary(
                                    uniqueKeysWithValues: shown.map { c in
                                        (c.id, [lib.courses.first { $0.id == c.course }?.title ?? "General", when(c)])
                                    }))
                    ) { id in deck.editing = deck.cards.first { $0.id == id } }
                }
            } else {
                Study(queue: study) { withAnimation(Ease.swap) { study = [] } }.transition(.opacity)
            }
        }
        .pageBar(
            "Flashcards & Formulas",
            deck.cards.isEmpty ? "" : "\(deck.cards.count) card\(deck.cards.count == 1 ? "" : "s"), \(due.count) to study",
            search: "Search your cards")
    }
    private var views: some View {
        Picker("View", selection: $sheet.animation(Ease.swap)) {
            Text("Flashcards").tag(false)
            Text("Formula Sheet").tag(true)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
    private var courses: some View {
        Picker("Course", selection: $course) {
            Text("All courses").tag(String?.none)
            ForEach(lib.courses) { Text($0.title).tag(Optional($0.id)) }
            Text("General").tag(Optional(""))
        }.labelsHidden()
    }
    private func buttons(_ due: [Card]) -> some View {
        HStack(spacing: 10) {
            if sheet {
                Button("New Formula", systemImage: "plus") { deck.new(formula: true) }
            } else {
                Button("New Card", systemImage: "plus") { deck.new() }
                if !deck.cards.isEmpty {
                    Button(due.isEmpty ? "All Caught Up" : "Study \(due.count)", systemImage: "rectangle.on.rectangle") {
                        withAnimation(Ease.swap) { study = due.shuffled() }
                    }.buttonStyle(.glassProminent).disabled(due.isEmpty)
                }
            }
        }.fixedSize()
    }
    private func when(_ c: Card) -> String {
        guard let r = lib.saved.recall?[c.id], let d = Library.date(r.due) else { return "New" }
        let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: d).day ?? 0
        return n <= 0 ? "Due" : n == 1 ? "Tomorrow" : "In \(n) days"
    }
}

private struct Study: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var deck: Deck
    @State var queue: [Card]
    let done: () -> Void
    @State private var open = false
    @State private var count = 0
    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button("End", systemImage: "xmark") { done() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(queue.isEmpty ? "" : "\(queue.count) left").foregroundStyle(.secondary).monospacedDigit()
            }.controlSize(.large)
            if let c = queue.first {
                MathPage(what: .card(front: c.front, back: c.back, open: open)).frame(maxWidth: 760, maxHeight: .infinity).panel(
                    14)
                Group {
                    if open {
                        HStack(spacing: 12) {
                            ForEach(Grade.allCases, id: \.self) { g in
                                Button {
                                    answer(c, g)
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(g.name).font(.headline)
                                        Text(wait(c, g)).font(.caption).foregroundStyle(.secondary)
                                    }.frame(width: 104, height: 42)
                                }.keyboardShortcut(KeyEquivalent(Character("\(g.rawValue)")), modifiers: []).help(
                                    "Press \(g.rawValue)")
                            }
                        }
                    } else {
                        Button {
                            withAnimation(Ease.swap) { open = true }
                        } label: {
                            Text("Show Answer").font(.headline).frame(width: 200, height: 42)
                        }.buttonStyle(.glassProminent).keyboardShortcut(.space, modifiers: [])
                    }
                }.frame(height: 56)
                if let l = c.lesson, lib.lessons[l] != nil {
                    Button("Go to Lesson") { lib.open(l, c.time.map { Target(time: $0) }) }.buttonStyle(.link)
                }
            } else {
                ContentUnavailableView {
                    Label("All caught up", systemImage: "checkmark.circle")
                } description: {
                    Text("You studied \(count) card\(count == 1 ? "" : "s").")
                } actions: {
                    Button("Done") { done() }.keyboardShortcut(.defaultAction)
                }.gentle()
            }
        }.padding(24)
    }
    private func wait(_ c: Card, _ g: Grade) -> String {
        let d = Int(g.next(lib.saved.recall?[c.id]).days)
        return d == 0 ? "soon" : d == 1 ? "1 day" : "\(d) days"
    }
    private func answer(_ c: Card, _ g: Grade) {
        deck.grade(c, g)
        count += g == .again ? 0 : 1
        withAnimation(Ease.swap) {
            queue.removeFirst()
            if g == .again { queue.insert(c, at: min(queue.count, 4)) }
            open = false
        }
    }
}

struct CardEditor: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var deck: Deck
    @State var card: Card
    @FocusState private var writing: Bool
    var body: some View {
        let new = !deck.cards.contains { $0.id == card.id }
        VStack(alignment: .leading, spacing: 14) {
            Text(new ? (card.formula ? "New formula" : "New card") : "Edit card").font(.title2.bold())
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(card.formula ? "Name" : "Front").foregroundStyle(.secondary)
                    TextField(card.formula ? "Capital asset pricing model" : "What does beta measure?", text: $card.front)
                        .textFieldStyle(.roundedBorder).controlSize(.large).focused($writing)
                    Text(card.formula ? "Formula and notes" : "Back").foregroundStyle(.secondary)
                    TextEditor(text: $card.back).font(.body.monospaced()).frame(height: 170).padding(6).scrollContentBackground(
                        .hidden
                    ).panel(8).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                    Text("Markdown works, and maths goes between dollar signs: $E[r] = r_f + \\beta(E[r_m]-r_f)$").font(.caption)
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }.frame(width: 330)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview").foregroundStyle(.secondary)
                    MathPage(what: .preview(card.front, card.back)).frame(width: 300, height: 270).panel(10)
                }
            }
            HStack {
                Picker("Course", selection: $card.course) {
                    Text("General").tag("")
                    ForEach(lib.courses) { Text($0.title).tag($0.id) }
                }.frame(maxWidth: 320)
                Toggle("On the formula sheet", isOn: $card.formula).toggleStyle(.checkbox)
            }
            HStack {
                if !new {
                    Button("Delete", role: .destructive) {
                        deck.delete(card)
                        deck.editing = nil
                    }
                }
                if !new, let l = card.lesson, lib.lessons[l] != nil {
                    Button("Go to Lesson") {
                        deck.editing = nil
                        lib.open(l, card.time.map { Target(time: $0) })
                    }
                }
                Spacer()
                Button("Cancel") { deck.editing = nil }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    deck.save(card)
                    deck.editing = nil
                }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.glassProminent).disabled(
                    card.front.trimmingCharacters(in: .whitespaces).isEmpty
                ).help("⌘Return")
            }.controlSize(.large)
        }.padding(24).onAppear { writing = true }
    }
}
