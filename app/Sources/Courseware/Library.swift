import Foundation
import SwiftUI

// MARK: catalog.json, written by tools/build_catalog.py

struct Course: Decodable, Identifiable { let id, title, term, level, about, home: String; let number, image, site: String?; let instructors: [String]; let sections: [Section]; let pages: [Page]
    var lessons: [Lesson] { sections.flatMap(\.lessons) } }
struct Section: Decodable, Identifiable { let title: String; let lessons: [Lesson]; let when: String?; var id: String { title + (lessons.first?.id ?? "") } }
struct Page: Decodable, Identifiable, Hashable { let title, path: String; var id: String { path } }
struct Doc: Decodable, Identifiable, Hashable { let id, title, file, kind: String }
struct Video: Decodable { let youtube, url: String; let file, captions, transcript: String?; let start: Double; let end: Double?; let bytes: Int }
struct Lesson: Decodable, Identifiable { let id, title, by, summary: String; let video: Video?; let docs: [Doc]; let readings: [Reading]?; let seconds: Double?; let due, when: String? }
struct Reading: Decodable, Hashable { let text: String; let url: String? }
struct Passage: Decodable { let l: String; let d: String?; let p: Int?; let t: Double?; let x: String; let low: String
    enum Key: CodingKey { case l, d, p, t, x }
    init(from c: Decoder) throws { let k = try c.container(keyedBy: Key.self); l = try k.decode(String.self, forKey: .l); d = try k.decodeIfPresent(String.self, forKey: .d); p = try k.decodeIfPresent(Int.self, forKey: .p)
        t = try k.decodeIfPresent(Double.self, forKey: .t); x = try k.decode(String.self, forKey: .x); low = fold(x) } }

/// Lower case, with every kind of dash and slash read as a space, so "put-call" finds "Put‐Call" and "put call".
func fold(_ s: String) -> String {
    var out = String.UnicodeScalarView(), gap = true
    for u in s.lowercased().unicodeScalars {
        switch u.value {
        case 0x20, 0x09, 0x0A, 0x0D, 0xA0, 0xAD, 0x2D, 0x2F, 0x2010...0x2015, 0x2212: if !gap { out.append(" "); gap = true }
        case 0x2018, 0x2019: out.append("'"); gap = false
        case 0x201C, 0x201D: out.append("\""); gap = false
        default: out.append(u); gap = false
        }
    }
    return String(out)
}
struct Cue: Identifiable { let id: Int; let time: Double; let text: String }

enum Route: Hashable { case home, calendar, notes, cards, work, bookmarks, together, store, course(String), lesson(String), page(Page) }

/// Where to land inside a lesson when it's opened from a search result.
struct Target: Equatable { var time: Double?; var doc: String?; var page: Int? }

struct Progress: Codable { var position = 0.0; var done = false; var seen = Date.distantPast; var length: Double? }
struct Saved: Codable { var lessons: [String: Progress] = [:]; var notes: [String: String] = [:]; var pages: [String: Int] = [:]; var days: [String: Double]?; var plan: [PlanItem]?; var recall: [String: Recall]?; var bookmarks: [Bookmark]?; var worked: [String]?; var focus: [String: Int]?; var opened: [String: Date]?; var mine: [String]? }      // days: seconds watched, by date

@MainActor final class Library: ObservableObject {
    nonisolated static let root = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "root") ?? NSHomeDirectory() + "/Courseware")
    nonisolated static func file(_ path: String) -> URL { root.appendingPathComponent("library").appendingPathComponent(path) }

    @Published var courses: [Course] = []
    @Published var problem: String?
    @Published var route: Route = .home { didSet { if !allowed(route) { let to = oldValue; knock = name(route); target = nil; if route != to { route = to }; return }; if route != oldValue, !returning { past.append(oldValue); past = past.suffix(60); ahead = [] }; web = nil; touch(); searching = false; if presenting, case .lesson = route {} else { presenting = false } } }
    @Published var searching = false                         // results lie over the current page, so a lecture keeps playing underneath
    @Published var target: Target?
    @Published var presenting = false                        // only the lecture and its slides, for sharing on a call
    /// What's typed in the search field. Every page has a field and a search of its own, kept while you're away from it.
    var query: String { get { queries[route] ?? "" } set { queries[route] = newValue } }
    @Published private var queries: [Route: String] = [:]
    /// Which lessons a full-text search looks in from here: everything on Home, one course on its page, one lesson in it.
    enum Scope: Equatable { case all, course(String), lesson(String) }
    var scope: Scope? { switch route { case .home: .all; case .course(let c): wantsNotes ? nil : .course(c); case .lesson(let l): .lesson(l); default: nil } }
    @Published var wantsNotes = false                        // a course page is showing its notes
    /// Words to filter a page's own list by.
    var words: [String] { fold(query).split(separator: " ").map(String.init) }
    var saved = Saved()                         // not @Published: playback and typing write here constantly and must not redraw the window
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
            if let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
            else { try? d.write(to: dir.appendingPathComponent("progress-unreadable.json")) }      // never overwrite notes we couldn't read
        }
        if saved.mine == nil { if People.id != People.first { saved.mine = [] } else if People.all().count > 1, let d = try? Data(contentsOf: Self.root.appendingPathComponent("catalog.json")) { saved.mine = ((try? JSONDecoder().decode([Course].self, from: d)) ?? []).map(\.id) } }
        reload()
    }

    /// Reads the catalog again after a course is added or removed.
    func reload() {
        do {
            everyones = try JSONDecoder().decode([Course].self, from: Data(contentsOf: Self.root.appendingPathComponent("catalog.json"))); problem = nil
            if let s = adding, let c = everyones.first(where: { $0.site == s }), saved.mine?.contains(c.id) == false { saved.mine!.append(c.id); adding = nil; save() }
            courses = saved.mine.map { m in everyones.filter { m.contains($0.id) } } ?? everyones
        }
        catch { problem = "The course library wasn't found in \(Self.root.path)." }
        lessons = [:]; courseOf = [:]
        for c in courses { for l in c.lessons { lessons[l.id] = l; courseOf[l.id] = c } }
        switch route { case .lesson(let id) where lessons[id] == nil: route = .home; case .course(let id) where !courses.contains { $0.id == id }: route = .home; default: break }
        Task.detached(priority: .utility) {
            let p = (try? JSONDecoder().decode([Passage].self, from: Data(contentsOf: Library.root.appendingPathComponent("search.json")))) ?? []
            await MainActor.run { self.passages = p; self.searchReady = true }
        }
    }

    // The files of every course on this Mac are shared; which of them are yours is not.
    private(set) var everyones: [Course] = []
    var adding: String?                                      // a course on its way from MIT, to go on your list when it lands
    var others: [Course] { everyones.filter { c in !courses.contains { $0.id == c.id } } }
    func take(_ c: Course) { settleCourses(); if saved.mine?.contains(c.id) == false { saved.mine!.append(c.id) }; saved.opened = (saved.opened ?? [:]).merging([c.id: Date()]) { $1 }; save(); withAnimation(Ease.swap) { reload() } }
    func drop(_ c: Course) { settleCourses(); saved.mine?.removeAll { $0 == c.id }; save(); withAnimation(Ease.swap) { reload() } }
    /// From the moment there's a second person, each list stands on its own.
    func settleCourses() { if saved.mine == nil { saved.mine = courses.map(\.id); save() } }
    func open(_ id: String, _ t: Target? = nil) { target = t; route = .lesson(id) }

    // Links such as courseware://lesson/15.401/equities?t=754, used in notes. The test copy has its own scheme.
    nonisolated static let scheme = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? "courseware-test" : "courseware"
    nonisolated static func link(_ lesson: String, _ t: Double?) -> String { "\(scheme)://lesson/" + (lesson.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? lesson) + (t.map { "?t=\(Int($0))" } ?? "") }
    func follow(_ u: URL) {
        if u.host == "join" { Room.shared?.joining = Room.tidy(u.lastPathComponent); route = .together; return }      // fills in the code; joining is still a click
        let id = String(u.path.dropFirst()); guard u.host == "lesson", lessons[id] != nil else { return }
        open(id, URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "t" }?.value.flatMap(Double.init).map { Target(time: $0) })
    }

    // Time spent watching, for the week on Home.
    nonisolated static func day(_ d: Date) -> String { let c = Calendar.current.dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
    func watched(_ s: Double) { let k = Self.day(Date()); saved.days = (saved.days ?? [:]).merging([k: s]) { $0 + $1 }; save() }
    /// Notes typed before the vault existed move into it, once.
    func moveNotes(to vault: Vault) {
        for (id, text) in saved.notes {
            guard let l = lessons[id], let c = courseOf[id], vault.note(for: id) == nil else { continue }
            let u = Vault.url(Vault.free(Vault.safe(c.title), Vault.safe(l.title), "md"))
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? "---\nlesson: \"\(id)\"\ncourse: \"\(c.title)\"\n---\n\(text)\n".write(to: u, atomically: true, encoding: .utf8)) != nil { saved.notes[id] = nil }
        }
        save()
    }
    func progress(_ id: String) -> Progress { saved.lessons[id] ?? Progress() }
    /// `quiet` changes (the playback position) are kept without redrawing anything.
    func update(_ id: String, quiet: Bool = false, _ f: (inout Progress) -> Void) { if !quiet { objectWillChange.send() }; var p = progress(id); f(&p); saved.lessons[id] = p; save() }
    func setPage(_ doc: String, _ n: Int) { if saved.pages[doc] != n { saved.pages[doc] = n; save() } }
    func share(_ c: Course) -> Double { Double(c.lessons.filter { progress($0.id).done }.count) / Double(max(c.lessons.count, 1)) }
    // Where you've been, for the Back and Forward buttons.
    @Published private(set) var past: [Route] = []
    @Published private(set) var ahead: [Route] = []
    private var returning = false
    var web: ((Int) -> Bool)?                                // MIT's offline pages have steps of their own, taken first
    private func exists(_ r: Route) -> Bool { switch r { case .lesson(let l): lessons[l] != nil; case .course(let c): courses.contains { $0.id == c }; default: true } }
    func back() { if web?(-1) == true { return }; guard let i = past.lastIndex(where: { exists($0) && allowed($0) && $0 != route }) else { return }; let r = past.remove(at: i); if locked == nil { past.removeSubrange(i...) }; ahead.append(route); go(r) }
    func forward() { if web?(1) == true { return }; guard let i = ahead.lastIndex(where: { exists($0) && allowed($0) && $0 != route }) else { return }; let r = ahead.remove(at: i); if locked == nil { ahead.removeSubrange(i...) }; past.append(route); go(r) }
    // While you focus, one course is open and the rest are locked.
    @Published private(set) var locked: String?
    @Published var knock: String?                            // what you tried to open while it was locked
    func course(_ r: Route) -> Course? { switch r { case .course(let c): courses.first { $0.id == c }; case .lesson(let l): courseOf[l]; case .page(let p): courses.first { p.path.hasPrefix($0.id + "/") }; default: nil } }
    func allowed(_ r: Route) -> Bool { guard let id = locked else { return true }; if r == .store { return false }; return course(r).map { $0.id == id } ?? true }
    func shut(_ c: Course) -> Bool { locked != nil && locked != c.id }
    /// The courses you can get at right now.
    var near: [Course] { locked == nil ? courses : courses.filter { $0.id == locked } }
    private func name(_ r: Route) -> String { r == .store ? "Get More Courses" : course(r)?.title ?? "That page" }
    /// The course you're in, or else the last one you used.
    var current: Course? { course(route) ?? past.last { course($0) != nil }.flatMap(course) ?? courses.filter { used($0) > .distantPast }.max { used($0) < used($1) } }
    @Published var addPerson = false
    @Published var sideHidden = false
    @Published var wantNotes = false                         // the next course page opens on its notes
    /// The course a note belongs to, through its lesson or by name.
    func course(of n: Note) -> Course? { n.lesson.flatMap { courseOf[$0] } ?? n.course.flatMap { t in courses.first { $0.title == t } } }
    /// Whether a note can be seen right now: while you focus, only that course's and ones that belong to none.
    func open(_ n: Note) -> Bool { locked == nil || course(of: n).map { $0.id == locked } ?? true }
    func lock(_ c: Course?) { locked = c?.id; knock = nil; if !allowed(route), let c { returning = true; route = .course(c.id); returning = false } }
    private func go(_ r: Route) { returning = true; route = r; returning = false }
    /// When a course was last used: its page opened, or one of its lessons.
    func used(_ c: Course) -> Date { max(saved.opened?[c.id] ?? .distantPast, c.lessons.reduce(.distantPast) { max($0, progress($1.id).seen) }) }
    func completed(_ c: Course) -> Bool { !c.lessons.isEmpty && c.lessons.allSatisfy { progress($0.id).done } }
    /// Unfinished courses used in the last week. They keep their order, so a row never moves as it's clicked.
    var recentCourses: [Course] { let week = Date().addingTimeInterval(-7 * 86400); return courses.filter { !completed($0) && used($0) > week } }
    private func touch() {
        let id: String? = switch route { case .course(let c): c; case .lesson(let l): courseOf[l]?.id; default: nil }
        if let id, Date().timeIntervalSince(saved.opened?[id] ?? .distantPast) > 60 { objectWillChange.send(); saved.opened = (saved.opened ?? [:]).merging([id: Date()]) { $1 }; save() }
    }
    /// Time still to go in a course: what's left of each lesson that isn't done.
    func left(_ c: Course) -> Double { c.lessons.reduce(0) { s, l in let p = progress(l.id); return p.done ? s : s + max((l.seconds ?? 0) - max(p.position - (l.video?.start ?? 0), 0), 0) } }
    var recent: [Lesson] { saved.lessons.filter { !$0.value.done && $0.value.seen > .distantPast }.sorted { $0.value.seen > $1.value.seen }.compactMap { lessons[$0.key] } }
    func neighbour(_ id: String, _ step: Int) -> Lesson? {
        guard let all = courseOf[id]?.lessons, let i = all.firstIndex(where: { $0.id == id }), all.indices.contains(i + step) else { return nil }
        return all[i + step]
    }

    func save() {
        guard pending == nil else { return }                 // at most one write a second, and never put off by more typing
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pending = w; DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }
    func flush() {
        pending?.cancel(); pending = nil
        let e = JSONEncoder(); e.outputFormatting = .prettyPrinted
        if let d = try? e.encode(saved) { try? d.write(to: store, options: .atomic) }
    }

    // MARK: captions

    nonisolated static func cues(_ path: String?, from a: Double = 0, to b: Double? = nil) -> [Cue] {
        guard let path, let s = try? String(contentsOf: file(path), encoding: .utf8) else { return [] }
        var out: [Cue] = []
        for block in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let t = lines[i].components(separatedBy: "-->")[0].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            var raw = lines[(i + 1)...].joined(separator: " ")
            if raw.contains("<") { raw = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) }
            let text = raw.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&lt;", with: "<").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, t >= a - 2, t <= b ?? .infinity { out.append(Cue(id: out.count, time: t, text: text)) }
        }
        return out
    }
}

/// "45 min", "4 h 20 min", "31 h"
func span(_ s: Double) -> String { let m = Int((s / 60).rounded()); return m < 60 ? "\(max(m, 1)) min" : m < 600 && m % 60 >= 5 ? "\(m / 60) h \(m % 60 / 5 * 5) min" : "\(Int((Double(m) / 60).rounded())) h" }
let spanHelp = "An estimate: lecture length, about two minutes a page for reading, and an hour for each problem set, case or exam."
func clock(_ s: Double) -> String { let n = max(0, Int(s)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }

// MARK: video files

@MainActor final class Downloads: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var progress: [String: Double] = [:]          // file -> share done, while downloading
    @Published var failed: [String: String] = [:]
    @Published private(set) var tick = 0                     // bumped when files appear or go
    private var tasks: [String: URLSessionDownloadTask] = [:] { didSet { Self.active = tasks.count } }
    static private(set) var active = 0
    private lazy var session: URLSession = { let c = URLSessionConfiguration.default; c.httpMaximumConnectionsPerHost = 3; return URLSession(configuration: c, delegate: self, delegateQueue: .main) }()

    nonisolated static func has(_ v: Video) -> Bool { v.file.map { FileManager.default.fileExists(atPath: Library.file($0).path) } ?? false }
    func refresh() { tick += 1 }
    func start(_ v: Video) {
        guard let f = v.file, let u = URL(string: v.url), tasks[f] == nil, !Self.has(v) else { return }
        let t = session.downloadTask(with: u); t.taskDescription = f; tasks[f] = t; progress[f] = 0; failed[f] = nil; t.resume()
    }
    func cancel(_ v: Video) { if let f = v.file { tasks[f]?.cancel(); tasks[f] = nil; progress[f] = nil } }
    func remove(_ v: Video) { if let f = v.file { try? FileManager.default.trashItem(at: Library.file(f), resultingItemURL: nil); tick += 1 } }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        let f = t.taskDescription ?? ""; MainActor.assumeIsolated { let p = e > 0 ? (Double(w) / Double(e) * 100).rounded(.down) / 100 : 0; if tasks[f] != nil, progress[f] != p { progress[f] = p } }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        let f = t.taskDescription ?? "", code = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        MainActor.assumeIsolated {
            if code == 200 { do { if FileManager.default.fileExists(atPath: Library.file(f).path) { try FileManager.default.removeItem(at: Library.file(f)) }; try FileManager.default.moveItem(at: tmp, to: Library.file(f)) } catch { failed[f] = error.localizedDescription } } else { failed[f] = "The server answered \(code)." }
            tasks[f] = nil; progress[f] = nil; tick += 1
        }
    }
    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let e, (e as NSError).code != NSURLErrorCancelled else { return }
        let f = t.taskDescription ?? "", m = e.localizedDescription
        MainActor.assumeIsolated { failed[f] = m; tasks[f] = nil; progress[f] = nil }
    }
}
