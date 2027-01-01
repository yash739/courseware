import SwiftUI

// "Get more courses": MIT's own course search, and tools/add_course.py to fetch and unpack what's chosen.

struct Listing: Decodable, Identifiable {
    struct Image: Decodable { let url: String? }
    struct Person: Decodable { let full_name: String? }
    struct Level: Decodable { let name: String? }
    struct Run: Decodable {
        let semester: String?
        let year: Int?
        let instructors: [Person]?
        let level: [Level]?
    }
    let title: String
    let readable_id, url, description: String?
    let image: Image?
    let runs: [Run]?
    let course_feature: [String]?
    var id: String { slug }
    var slug: String { (url ?? "").split(separator: "/").last.map(String.init) ?? "" }
    var line: String {
        let r = runs?.first
        return [
            readable_id?.split(separator: "+").first.map(String.init),
            [r?.semester, r?.year.map(String.init)].compactMap { $0 }.joined(separator: " "),
            (r?.instructors ?? []).compactMap(\.full_name).prefix(3).joined(separator: ", "),
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
    var has: [String] {
        let f = Set(course_feature ?? [])
        return [
            ("Lecture Videos", "Videos"), ("Lecture Notes", "Notes"), ("Problem Sets", "Problem sets"),
            ("Problem Set Solutions", "Solutions"), ("Exams", "Exams"), ("Exam Solutions", "Exam solutions"),
        ].filter { f.contains($0.0) }.map(\.1)
    }
}

@MainActor final class Store: ObservableObject {
    private struct Page: Decodable {
        let count: Int
        let results: [Listing]
    }
    enum Work: Equatable { case waiting, busy(String, Double?), failed(String) }
    static let subjects = [
        ("Finance", ""), ("Business", "Business & Management"), ("Economics", "Economics"), ("Mathematics", "Mathematics"),
        ("Data and AI", "Data Science, Analytics & Computer Technology"), ("Computer science", "Computer Science"),
        ("Physics", "Physics"), ("Everything", "*"),
    ]
    @Published var text = "" { didSet { if text != oldValue { search() } } }
    @Published var subject = "Finance" { didSet { search() } }
    @Published var videos = false { didSet { search() } }
    @Published private(set) var found: [Listing] = []
    @Published private(set) var count = 0
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var work: [String: Work] = [:]
    static private(set) var active = false
    weak var lib: Library?
    private(set) var batch = 0  // one for each search, so its rows make their own entrance
    private var job: Task<Void, Never>?, queue: [String] = []

    /// A pasted ocw.mit.edu address, which can be added directly.
    var pasted: String? { text.firstMatch(of: #/ocw\.mit\.edu/courses/([a-z0-9-]+)/#).map { String($0.1) } }

    func search(more: Bool = false) {
        job?.cancel()  // what's already listed stays, dimmed, until the new results are in
        loading = true
        problem = nil
        job = Task {
            if !more, !text.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if Task.isCancelled { return }
            var c = URLComponents(string: "https://api.learn.mit.edu/api/v1/learning_resources_search/")!,
                topic = Self.subjects.first { $0.0 == subject }?.1 ?? ""
            var words = text.trimmingCharacters(in: .whitespaces)
            if topic.isEmpty {
                words = words.isEmpty ? "finance" : words
                topic = text.isEmpty ? "" : "*"
            }
            c.queryItems =
                [
                    .init(name: "platform", value: "ocw"), .init(name: "resource_type", value: "course"),
                    .init(name: "limit", value: "24"), .init(name: "offset", value: "\(more ? found.count : 0)"),
                ]
                + (words.isEmpty ? [] : [.init(name: "q", value: words)])
                + (topic.isEmpty || topic == "*" ? [] : [.init(name: "topic", value: topic)])
                + (videos ? [.init(name: "course_feature", value: "Lecture Videos")] : [])
            do {
                let (d, r) = try await URLSession.shared.data(from: c.url!)
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let p = try JSONDecoder().decode(Page.self, from: d)
                if Task.isCancelled { return }
                let known = more ? Set(found.map(\.slug)) : [],
                    fresh = p.results.filter { !known.contains($0.slug) && !$0.slug.isEmpty }
                if !more {
                    batch += 1
                    Ease.seen = Ease.seen.filter { !$0.hasPrefix("find-") }
                }
                found = more ? found + fresh : fresh
                count = p.count
            } catch {
                if Task.isCancelled { return }
                if !more { found = [] }
                problem = "MIT's course list couldn't be reached. Check your connection and try again."
            }
            loading = false
        }
    }

    func add(_ slug: String) {
        guard work[slug] == nil || { if case .failed = work[slug]! { true } else { false } }() else { return }
        work[slug] = .waiting
        queue.append(slug)
        next()
    }
    private func next() {
        guard !Self.active, let s = queue.first else { return }
        queue.removeFirst()
        Self.active = true
        work[s] = .busy("Starting", nil)
        lib?.adding = s
        run([s]) { [weak self] line in
            let p = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard let self, p.count == 2 else { return }
            switch p[0] {
            case "status": self.work[s] = .busy(p[1], nil)
            case "progress": self.work[s] = .busy("Downloading", Double(p[1]))
            case "added":
                self.work[s] = nil
                self.lib?.saved.opened = (self.lib?.saved.opened ?? [:]).merging([p[1]: Date()]) { $1 }
                withAnimation(Ease.swap) { self.lib?.reload() }  // a new course starts out as recent
            case "error": self.work[s] = .failed(p[1])
            default: break
            }
        } done: { [weak self] in
            if case .busy? = self?.work[s] {
                self?.work[s] = .failed("Something went wrong while adding this course. Try again.")
            }
            Self.active = false
            self?.next()
        }
    }
    /// With several people here, a course only leaves your own list; someone else may be using its files.
    func remove(_ c: Course) {
        if People.all().count > 1 {
            lib?.drop(c)
            return
        }
        Self.active = true
        run(["--remove", c.id]) { _ in
        } done: { [weak self] in
            Self.active = false
            self?.lib?.reload()
            self?.next()
        }
    }

    private func run(_ args: [String], _ line: @escaping @MainActor (String) -> Void, done: @escaping @MainActor () -> Void) {
        guard FirstRun.hasPython else {
            FirstRun.offerPython()
            line(
                "error Adding courses needs Apple's free command line tools. Install them from the window that just opened, then try again."
            )
            return done()
        }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [Library.root.appendingPathComponent("tools/add_course.py").path] + args
        p.environment = ProcessInfo.processInfo.environment.merging([
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1",
            "COURSEWARE_ROOT": Library.root.path, "COURSEWARE_APP": Bundle.main.executablePath ?? "",
        ]) { $1 }
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            line("error The course importer couldn't start: \(error.localizedDescription)")
            return done()
        }
        Task.detached {
            do { for try await l in out.fileHandleForReading.bytes.lines { await line(l) } } catch {}
            p.waitUntilExit()
            await done()
        }
    }
}
