import Foundation
import SwiftUI

// The courses, your progress, and where you are in the app. All navigation goes through `route`.

@MainActor final class Library: ObservableObject {
    nonisolated static let root = URL(
        fileURLWithPath: UserDefaults.standard.string(forKey: "root") ?? NSHomeDirectory() + "/Courseware")
    nonisolated static func file(_ path: String) -> URL { root.appendingPathComponent("library").appendingPathComponent(path) }

    @Published var courses: [Course] = []
    @Published var problem: String?
    @Published var route: Route = .home {
        didSet {
            if !allowed(route) {
                let to = oldValue
                knock = name(route)
                target = nil
                if route != to { route = to }
                return
            }
            if route != oldValue, !returning {
                past.append(oldValue)
                past = past.suffix(60)
                ahead = []
            }
            web = nil
            touch()
            searching = false
            if presenting, case .lesson = route {} else { presenting = false }
        }
    }
    @Published var searching = false  // results lie over the current page, so a lecture keeps playing underneath
    @Published var target: Target?
    @Published var presenting = false  // only the lecture and its slides, for sharing on a call
    /// What's typed in the search field. Every page has a field and a search of its own, kept while you're away from it.
    var query: String {
        get { queries[route] ?? "" }
        set { queries[route] = newValue }
    }
    @Published private var queries: [Route: String] = [:]
    /// Which lessons a full-text search looks in from here: everything on Home, one course on its page, one lesson in it.
    enum Scope: Equatable { case all, course(String), lesson(String) }
    var scope: Scope? {
        switch route {
        case .home: .all
        case .course(let c): wantsNotes ? nil : .course(c)
        case .lesson(let l): .lesson(l)
        default: nil
        }
    }
    @Published var wantsNotes = false  // a course page is showing its notes
    /// Words to filter a page's own list by.
    var words: [String] { fold(query).split(separator: " ").map(String.init) }
    var saved = Saved()  // not @Published: playback and typing write here constantly and must not redraw the window
    private(set) var lessons: [String: Lesson] = [:], courseOf: [String: Course] = [:], passages: [Passage] = []
    @Published private(set) var searchReady = false
    private let store: URL
    private var pending: DispatchWorkItem?

    static weak var shared: Library?

    init() {
        let dir = UserDefaults.standard.string(forKey: "data").map { URL(fileURLWithPath: $0) } ?? People.data
        defer { Self.shared = self }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = dir.appendingPathComponent("progress.json")
        if let d = try? Data(contentsOf: store) {
            if let s = try? JSONDecoder().decode(Saved.self, from: d) {
                saved = s
            } else {
                try? d.write(to: dir.appendingPathComponent("progress-unreadable.json"))
            }  // never overwrite notes we couldn't read
        }
        if saved.mine == nil {
            if People.id != People.first {
                saved.mine = []
            } else if People.all().count > 1, let d = try? Data(contentsOf: Self.root.appendingPathComponent("catalog.json")) {
                saved.mine = ((try? JSONDecoder().decode([Course].self, from: d)) ?? []).map(\.id)
            }
        }
        reload()
    }

    /// Reads the catalog again after a course is added or removed.
    func reload() {
        do {
            everyones = try JSONDecoder().decode(
                [Course].self, from: Data(contentsOf: Self.root.appendingPathComponent("catalog.json")))
            problem = nil
            if let s = adding, let c = everyones.first(where: { $0.site == s }), saved.mine?.contains(c.id) == false {
                saved.mine!.append(c.id)
                adding = nil
                save()
            }
            courses = saved.mine.map { m in everyones.filter { m.contains($0.id) } } ?? everyones
        } catch { problem = "The course library wasn't found in \(Self.root.path)." }
        lessons = [:]
        courseOf = [:]
        for c in courses {
            for l in c.lessons {
                lessons[l.id] = l
                courseOf[l.id] = c
            }
        }
        switch route {
        case .lesson(let id) where lessons[id] == nil: route = .home
        case .course(let id) where !courses.contains { $0.id == id }: route = .home
        default: break
        }
        Task.detached(priority: .utility) {
            let p =
                (try? JSONDecoder().decode(
                    [Passage].self, from: Data(contentsOf: Library.root.appendingPathComponent("search.json")))) ?? []
            await MainActor.run {
                self.passages = p
                self.searchReady = true
            }
        }
    }

    // The files of every course on this Mac are shared; which of them are yours is not.
    private(set) var everyones: [Course] = []
    var adding: String?  // a course on its way from MIT, to go on your list when it lands
    var others: [Course] { everyones.filter { c in !courses.contains { $0.id == c.id } } }
    func take(_ c: Course) {
        settleCourses()
        if saved.mine?.contains(c.id) == false { saved.mine!.append(c.id) }
        saved.opened = (saved.opened ?? [:]).merging([c.id: Date()]) { $1 }
        save()
        withAnimation(Ease.swap) { reload() }
    }
    func drop(_ c: Course) {
        settleCourses()
        saved.mine?.removeAll { $0 == c.id }
        save()
        withAnimation(Ease.swap) { reload() }
    }
    /// From the moment there's a second person, each list stands on its own.
    func settleCourses() {
        if saved.mine == nil {
            saved.mine = courses.map(\.id)
            save()
        }
    }
    func open(_ id: String, _ t: Target? = nil) {
        target = t
        route = .lesson(id)
    }

    // Links such as courseware://lesson/15.401/equities?t=754, used in notes. The test copy has its own scheme.
    nonisolated static let scheme = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? "courseware-test" : "courseware"
    nonisolated static func link(_ lesson: String, _ t: Double?) -> String {
        "\(scheme)://lesson/"
            + (lesson.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()")))
                ?? lesson) + (t.map { "?t=\(Int($0))" } ?? "")
    }
    func follow(_ u: URL) {
        if u.host == "join" {
            Room.shared?.joining = Room.tidy(u.lastPathComponent)
            route = .together
            return
        }  // fills in the code; joining is still a click
        let id = String(u.path.dropFirst())
        guard u.host == "lesson", lessons[id] != nil else { return }
        open(
            id,
            URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "t" }?.value.flatMap(
                Double.init
            ).map { Target(time: $0) })
    }

    // Time spent watching, for the week on Home.
    nonisolated static func day(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    func watched(_ s: Double) {
        let k = Self.day(Date())
        saved.days = (saved.days ?? [:]).merging([k: s]) { $0 + $1 }
        save()
    }
    func progress(_ id: String) -> Progress { saved.lessons[id] ?? Progress() }
    /// `quiet` changes (the playback position) are kept without redrawing anything.
    func update(_ id: String, quiet: Bool = false, _ f: (inout Progress) -> Void) {
        if !quiet { objectWillChange.send() }
        var p = progress(id)
        f(&p)
        saved.lessons[id] = p
        save()
    }
    func setPage(_ doc: String, _ n: Int) {
        if saved.pages[doc] != n {
            saved.pages[doc] = n
            save()
        }
    }
    func share(_ c: Course) -> Double {
        Double(c.lessons.filter { progress($0.id).done }.count) / Double(max(c.lessons.count, 1))
    }
    // Where you've been, for the Back and Forward buttons.
    @Published private(set) var past: [Route] = []
    @Published private(set) var ahead: [Route] = []
    private var returning = false
    var web: ((Int) -> Bool)?  // MIT's offline pages have steps of their own, taken first
    private func exists(_ r: Route) -> Bool {
        switch r {
        case .lesson(let l): lessons[l] != nil
        case .course(let c): courses.contains { $0.id == c }
        default: true
        }
    }
    func back() {
        if web?(-1) == true { return }
        guard let i = past.lastIndex(where: { exists($0) && allowed($0) && $0 != route }) else { return }
        let r = past.remove(at: i)
        if locked == nil { past.removeSubrange(i...) }
        ahead.append(route)
        go(r)
    }
    func forward() {
        if web?(1) == true { return }
        guard let i = ahead.lastIndex(where: { exists($0) && allowed($0) && $0 != route }) else { return }
        let r = ahead.remove(at: i)
        if locked == nil { ahead.removeSubrange(i...) }
        past.append(route)
        go(r)
    }
    // While you focus, one course is open and the rest are locked.
    @Published private(set) var locked: String?
    @Published var knock: String?  // what you tried to open while it was locked
    func course(_ r: Route) -> Course? {
        switch r {
        case .course(let c): courses.first { $0.id == c }
        case .lesson(let l): courseOf[l]
        case .page(let p): courses.first { p.path.hasPrefix($0.id + "/") }
        default: nil
        }
    }
    func allowed(_ r: Route) -> Bool {
        guard let id = locked else { return true }
        if r == .store { return false }
        return course(r).map { $0.id == id } ?? true
    }
    func shut(_ c: Course) -> Bool { locked != nil && locked != c.id }
    /// The courses you can get at right now.
    var near: [Course] { locked == nil ? courses : courses.filter { $0.id == locked } }
    private func name(_ r: Route) -> String { r == .store ? "Get More Courses" : course(r)?.title ?? "That page" }
    /// The course you're in, or else the last one you used.
    var current: Course? {
        course(route) ?? past.last { course($0) != nil }.flatMap(course)
            ?? courses.filter { used($0) > .distantPast }.max { used($0) < used($1) }
    }
    @Published var addPerson = false
    @Published var sideHidden = false
    @Published var wantNotes = false  // the next course page opens on its notes
    /// The course a note belongs to, through its lesson or by name.
    func course(of n: Note) -> Course? {
        n.lesson.flatMap { courseOf[$0] } ?? n.course.flatMap { t in courses.first { $0.title == t } }
    }
    /// Whether a note can be seen right now: while you focus, only that course's and ones that belong to none.
    func open(_ n: Note) -> Bool { locked == nil || course(of: n).map { $0.id == locked } ?? true }
    func lock(_ c: Course?) {
        locked = c?.id
        knock = nil
        if !allowed(route), let c {
            returning = true
            route = .course(c.id)
            returning = false
        }
    }
    private func go(_ r: Route) {
        returning = true
        route = r
        returning = false
    }
    /// When a course was last used: its page opened, or one of its lessons.
    func used(_ c: Course) -> Date {
        max(saved.opened?[c.id] ?? .distantPast, c.lessons.reduce(.distantPast) { max($0, progress($1.id).seen) })
    }
    func completed(_ c: Course) -> Bool { !c.lessons.isEmpty && c.lessons.allSatisfy { progress($0.id).done } }
    /// Unfinished courses used in the last week. They keep their order, so a row never moves as it's clicked.
    var recentCourses: [Course] {
        let week = Date().addingTimeInterval(-7 * 86400)
        return courses.filter { !completed($0) && used($0) > week }
    }
    private func touch() {
        let id: String? =
            switch route {
            case .course(let c): c
            case .lesson(let l): courseOf[l]?.id
            default: nil
            }
        if let id, Date().timeIntervalSince(saved.opened?[id] ?? .distantPast) > 60 {
            objectWillChange.send()
            saved.opened = (saved.opened ?? [:]).merging([id: Date()]) { $1 }
            save()
        }
    }
    /// Time still to go in a course: what's left of each lesson that isn't done.
    func left(_ c: Course) -> Double {
        c.lessons.reduce(0) { s, l in
            let p = progress(l.id)
            return p.done ? s : s + max((l.seconds ?? 0) - max(p.position - (l.video?.start ?? 0), 0), 0)
        }
    }
    var recent: [Lesson] {
        saved.lessons.filter { !$0.value.done && $0.value.seen > .distantPast }.sorted { $0.value.seen > $1.value.seen }
            .compactMap { lessons[$0.key] }
    }
    func neighbour(_ id: String, _ step: Int) -> Lesson? {
        guard let all = courseOf[id]?.lessons, let i = all.firstIndex(where: { $0.id == id }), all.indices.contains(i + step)
        else { return nil }
        return all[i + step]
    }

    func save() {
        guard pending == nil else { return }  // at most one write a second, and never put off by more typing
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }
    func flush() {
        pending?.cancel()
        pending = nil
        let e = JSONEncoder()
        e.outputFormatting = .prettyPrinted
        if let d = try? e.encode(saved) { try? d.write(to: store, options: .atomic) }
    }

    // MARK: captions

    nonisolated static func cues(_ path: String?, from a: Double = 0, to b: Double? = nil) -> [Cue] {
        guard let path, let s = try? String(contentsOf: file(path), encoding: .utf8) else { return [] }
        var out: [Cue] = []
        for block in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let t = lines[i].components(separatedBy: "-->")[0].trimmingCharacters(in: .whitespaces).replacingOccurrences(
                of: ",", with: "."
            ).split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            var raw = lines[(i + 1)...].joined(separator: " ")
            if raw.contains("<") { raw = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) }
            let text = raw.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&lt;", with: "<").trimmingCharacters(
                    in: .whitespaces)
            if !text.isEmpty, t >= a - 2, t <= b ?? .infinity { out.append(Cue(id: out.count, time: t, text: text)) }
        }
        return out
    }
}
