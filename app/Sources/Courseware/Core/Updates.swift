import AppKit
import SwiftUI

// Updates come from the code's own git repository: fetch it, build it on this Mac, and swap the new app in when this one closes.
// There's no update server. An app that was sent to someone, rather than built here, has no code to update from.

@MainActor final class Updates: ObservableObject {
    enum Stage: Equatable { case none, checking, latest, noSource, ready([String]), building, built, failed(String) }
    static let shared = Updates()
    @Published var stage = Stage.none

    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    /// The commit this app was built from.
    static var commit: String { info["CoursewareCommit"] as? String ?? "" }
    /// The project's page, when it has one.
    static var web: URL? { (info["CoursewareWeb"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) } }
    private static var test: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".test") == true }
    /// The code on this Mac. build.sh notes where it is.
    private static var source: URL? {
        guard let p = UserDefaults.standard.string(forKey: "source") else { return nil }
        let u = URL(fileURLWithPath: p)
        return FileManager.default.fileExists(atPath: u.appendingPathComponent(".git").path) ? u : nil
    }
    private static func staged(_ s: URL) -> URL {
        s.appendingPathComponent("app/build/" + (test ? "Courseware Test.app" : "Courseware.app"))
    }

    /// Looks once a day, and says nothing unless there's something new.
    func daily() {
        let d = UserDefaults.standard, last = d.double(forKey: "updatesLooked"), now = Date().timeIntervalSince1970
        guard !Self.test, Self.source != nil, now - last > 72000 else { return }
        d.set(now, forKey: "updatesLooked")
        check(asked: false)
    }
    func check(asked: Bool) {
        guard stage != .checking, stage != .building, stage != .built else { return }
        guard let s = Self.source else {
            if asked { stage = .noSource }
            return
        }
        if asked { stage = .checking }
        Task {
            let got = await Self.git(s, ["fetch", "--quiet"])
            // With no built-in commit to compare, or one that's since been rewritten, go by what's checked out.
            // Only changes to what this app is made of count: the repository also holds the Windows app.
            let parts = ["--", "app", "tools", "install.sh"]
            var new = await Self.git(s, ["log", "--format=%s", "\(Self.commit)..@{upstream}"] + parts)
            if new.code != 0 { new = await Self.git(s, ["log", "--format=%s", "HEAD..@{upstream}"] + parts) }
            let lines = new.text.split(separator: "\n").map(String.init)
            withAnimation(Ease.swap) {
                if got.code != 0 || new.code != 0 {
                    stage = asked ? .failed("Couldn't reach the project's page. Check your connection, then try again.") : .none
                } else if lines.isEmpty {
                    stage = asked ? .latest : .none
                } else {
                    stage = .ready(lines)
                }
            }
        }
    }
    /// Brings in the new code and builds it. The app that's running isn't touched until it closes.
    func update() {
        guard let s = Self.source else { return }
        withAnimation(Ease.swap) { stage = .building }
        Task {
            let pull = await Self.git(s, ["merge", "--ff-only", "@{upstream}"])
            var wrong: String?
            if pull.code != 0 {
                wrong =
                    "You've changed the code on this Mac, so it can't be updated by itself. Merge the changes in \(s.path), then run install.sh."
            } else {
                let b = await Self.run(
                    "/bin/bash", [s.appendingPathComponent("app/build.sh").path, Self.test ? "test" : "stage"], s)
                if b.code != 0 {
                    wrong = "The new version didn't build, so you still have the old one. Run install.sh in \(s.path) to see why."
                }
            }
            withAnimation(Ease.swap) { stage = wrong.map { .failed($0) } ?? .built }
        }
    }
    func restart() {
        People.handOver = People.now.locked ? "?" : People.id
        NSApp.terminate(nil)
    }
    func dismiss() { withAnimation(Ease.swap) { stage = .none } }

    /// As the app closes: put the new one in its place. If that fails, the old one is still there.
    func swap() {
        guard stage == .built, let s = Self.source else { return }
        let fm = FileManager.default, app = Bundle.main.bundleURL, new = Self.staged(s)
        let beside = app.deletingLastPathComponent().appendingPathComponent(".Courseware-new.app")
        guard new.standardizedFileURL != app.standardizedFileURL else { return }
        do {
            try? fm.removeItem(at: beside)
            try fm.copyItem(at: new, to: beside)
            _ = try fm.replaceItemAt(app, withItemAt: beside)
        } catch { try? fm.removeItem(at: beside) }
    }

    private nonisolated static func git(_ s: URL, _ args: [String]) async -> (code: Int32, text: String) {
        await run("/usr/bin/git", ["-C", s.path] + args, s)
    }
    private nonisolated static func run(_ tool: String, _ args: [String], _ dir: URL) async -> (code: Int32, text: String) {
        await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.currentDirectoryURL = dir
            p.environment = ProcessInfo.processInfo.environment.merging([
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin", "GIT_TERMINAL_PROMPT": "0",
            ]) { $1 }
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return (-1, "") }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: d, as: UTF8.self))
        }.value
    }
}

/// The line at the top of Home. It's only there when there's something to say.
struct UpdateNotice: View {
    @ObservedObject private var up = Updates.shared
    var body: some View {
        if up.stage != .none {
            HStack(alignment: .top, spacing: 14) {
                if up.stage == .checking || up.stage == .building {
                    ProgressView().controlSize(.small).padding(.top, 2)
                } else {
                    Image(systemName: icon).font(.title3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    if let more {
                        Text(more).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                switch up.stage {
                case .ready: Button("Update") { up.update() }.buttonStyle(.glassProminent)
                case .built: Button("Restart Now") { up.restart() }.buttonStyle(.glassProminent)
                case .noSource: if let w = Updates.web { Link("Open Its Page", destination: w) }
                case .failed:
                    Button("Try Again") {
                        up.dismiss()
                        up.check(asked: true)
                    }
                default: EmptyView()
                }
                if up.stage != .checking, up.stage != .building {
                    Button("Dismiss", systemImage: "xmark") { up.dismiss() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        .frame(width: 28, height: 28).contentShape(Rectangle()).help(up.stage == .built ? "Later" : "Dismiss")
                }
            }.padding(16).panel(12).transition(.opacity)
        }
    }
    private var icon: String {
        switch up.stage {
        case .latest: "checkmark.circle"
        case .failed, .noSource: "exclamationmark.triangle"
        default: "arrow.down.circle"
        }
    }
    private var title: String {
        switch up.stage {
        case .none: ""
        case .checking: "Checking for updates\u{2026}"
        case .latest: "You have the latest version"
        case .noSource: "This copy can't update itself"
        case .ready: "An update is ready"
        case .building: "Building the update\u{2026}"
        case .built: "The update is ready to use"
        case .failed: "The update didn't work"
        }
    }
    private var more: String? {
        switch up.stage {
        case .ready(let n): n.prefix(4).joined(separator: "\n") + (n.count > 4 ? "\nand \(n.count - 4) more" : "")
        case .building: "This takes a minute or two. You can keep studying."
        case .built: "Restart now, or it'll be there next time you open Courseware."
        case .noSource: "It was sent to you ready-made. To get updates, install Courseware from its project page."
        case .failed(let w): w
        default: nil
        }
    }
}
