import AppKit
import SwiftUI

// Several people on one Mac, each with courses, progress and notes of their own. The course files themselves are stored once.
// The first person keeps the folders there have always been. Others live in `People/<id>`; if they've set a password, that folder is
// an encrypted disk image, open only while they're using the app, so nobody can read it from Finder either.

struct Person: Codable, Identifiable, Hashable, Sendable {
    var id, name: String
    var tint = 0
    var locked = false
    var initials: String { name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }
}

enum People {
    nonisolated static let dir = Library.root.appendingPathComponent("People"), first = "main"
    nonisolated private static var list: URL { dir.appendingPathComponent("people.json") }
    nonisolated static func all() -> [Person] {
        let a = (try? JSONDecoder().decode([Person].self, from: Data(contentsOf: list))) ?? []
        return a.isEmpty ? [Person(id: first, name: NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me")] : a
    }
    nonisolated static func write(_ p: [Person]) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: list, options: .atomic)
    }
    /// Who this window belongs to. Settled once, when the app starts.
    nonisolated static let id = UserDefaults.standard.string(forKey: "entered") ?? (all().count == 1 ? all()[0].id : first)
    nonisolated static var now: Person { all().first { $0.id == id } ?? all()[0] }
    nonisolated static func home(_ id: String) -> URL { dir.appendingPathComponent(id) }
    nonisolated static func image(_ id: String) -> URL { dir.appendingPathComponent(id + ".sparsebundle") }
    nonisolated static func mounted(_ id: String) -> Bool {
        let u = home(id)
        return (try? u.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
    }
    nonisolated static var vault: URL {
        id == first ? Library.root.appendingPathComponent("Courseware Notes") : home(id).appendingPathComponent("Notes")
    }
    nonisolated static var data: URL {
        id == first
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
                "Courseware") : home(id).appendingPathComponent("Progress")
    }
    /// PDFs made from Markdown notes: a cache, kept with its owner so it's as private as the notes.
    nonisolated static var pdfs: URL {
        id == first
            ? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Courseware PDFs")
            : home(id).appendingPathComponent("PDFs")
    }
    /// Ask who's here when there's a choice, or when someone's space is locked.
    nonisolated static var ask: Bool {
        let d = UserDefaults.standard
        if d.string(forKey: "vault") != nil || d.string(forKey: "data") != nil { return false }
        if let e = d.string(forKey: "entered") { return !(all().contains { $0.id == e && (!$0.locked || mounted(e)) }) }
        return all().count > 1
    }

    struct Failed: Error { let why: String }
    nonisolated private static func disk(_ args: [String], _ password: String? = nil) throws {
        let p = Process(), i = Pipe(), e = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = args
        p.standardInput = i
        p.standardOutput = FileHandle.nullDevice
        p.standardError = e
        try p.run()
        if let password { i.fileHandleForWriting.write(Data(password.utf8)) }
        try? i.fileHandleForWriting.close()
        let said = String(data: e.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw Failed(
                why: said.localizedCaseInsensitiveContains("authentication")
                    ? "That's not the right password."
                    : "The space couldn't be opened. " + said.split(separator: "\n").last.map(String.init).map {
                        $0.replacingOccurrences(of: "hdiutil: ", with: "")
                    }.map { "(\($0))" }!)
        }
    }
    nonisolated static func add(_ name: String, tint: Int, password: String?) throws -> Person {
        var p = all()
        let n = Person(
            id: "p" + UUID().uuidString.prefix(8).lowercased(),
            name: String(name.trimmingCharacters(in: .whitespaces).prefix(40)), tint: tint, locked: password != nil)
        guard !n.name.isEmpty else { throw Failed(why: "Give them a name.") }
        try FileManager.default.createDirectory(
            at: home(n.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let password {
            do {
                try disk(
                    [
                        "create", "-size", "200g", "-type", "SPARSEBUNDLE", "-fs", "APFS", "-encryption", "AES-256", "-stdinpass",
                        "-volname", n.name, image(n.id).path,
                    ], password)
            } catch {
                try? FileManager.default.removeItem(at: home(n.id))
                throw error
            }
        }
        p.append(n)
        try write(p)
        return n
    }
    /// Opens a locked space. If it was left open, by a crash say, it's closed first, so the password is always asked for.
    nonisolated static func unlock(_ p: Person, _ password: String) throws {
        guard p.locked else { return }
        if mounted(p.id) { try disk(["detach", home(p.id).path]) }
        try FileManager.default.createDirectory(at: home(p.id), withIntermediateDirectories: true)
        try disk(
            ["attach", "-stdinpass", "-nobrowse", "-owners", "on", "-mountpoint", home(p.id).path, image(p.id).path], password)
    }
    nonisolated static func close(_ id: String) { try? disk(["detach", home(id).path]) }
    /// Takes someone out. What they had goes to the Trash.
    nonisolated static func remove(_ p: Person) throws {
        guard p.id != first else { return }
        if mounted(p.id) { try disk(["detach", home(p.id).path]) }
        for u in [image(p.id), home(p.id)] where FileManager.default.fileExists(atPath: u.path) {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
        }
        try write(all().filter { $0.id != p.id })
    }

    /// Once this app has closed: shut a locked space, then open the app again for someone, or at the question of who it is.
    @MainActor static func leave(to next: String?) {
        handOver = next ?? "?"
        NSApp.terminate(nil)
    }
    @MainActor static var handOver: String?
    @MainActor static func closing() {
        let d = UserDefaults.standard
        if d.string(forKey: "vault") != nil { return }
        let shut = now.locked && mounted(id) ? home(id).path : ""
        guard !shut.isEmpty || handOver != nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [
            "-c",
            "while kill -0 $1 2>/dev/null; do sleep 0.1; done; [ -n \"$2\" ] && { hdiutil detach \"$2\" >/dev/null 2>&1 || { sleep 1; hdiutil detach -force \"$2\" >/dev/null 2>&1; }; }; if [ \"$4\" = \"?\" ]; then open -n \"$3\"; elif [ -n \"$4\" ]; then open -n \"$3\" --args -entered \"$4\"; fi",
            "courseware", String(ProcessInfo.processInfo.processIdentifier), shut, Bundle.main.bundlePath, handOver ?? "",
        ]
        try? p.run()
    }
    nonisolated static let shared = Library.root.appendingPathComponent("Shared Notes")
}

extension People {
    @MainActor static func hand() {
        let n = handOver ?? "?"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", Bundle.main.bundlePath, "--args", "-entered", n]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { exit(0) }
    }
}
