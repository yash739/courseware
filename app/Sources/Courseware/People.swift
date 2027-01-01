import AppKit
import SwiftUI

// Several people on one Mac, each with courses, progress and notes of their own. The course files themselves are stored once.
// The first person keeps the folders there have always been. Others live in `People/<id>`; if they've set a password, that folder is
// an encrypted disk image, open only while they're using the app, so nobody can read it from Finder either.

struct Person: Codable, Identifiable, Hashable, Sendable { var id, name: String; var tint = 0; var locked = false; var initials: String { name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased() } }

enum People {
    nonisolated static let dir = Library.root.appendingPathComponent("People"), first = "main"
    nonisolated private static var list: URL { dir.appendingPathComponent("people.json") }
    nonisolated static func all() -> [Person] { let a = (try? JSONDecoder().decode([Person].self, from: Data(contentsOf: list))) ?? []; return a.isEmpty ? [Person(id: first, name: NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me")] : a }
    nonisolated static func write(_ p: [Person]) throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try JSONEncoder().encode(p).write(to: list, options: .atomic) }
    /// Who this window belongs to. Settled once, when the app starts.
    nonisolated static let id = UserDefaults.standard.string(forKey: "entered") ?? (all().count == 1 ? all()[0].id : first)
    nonisolated static var now: Person { all().first { $0.id == id } ?? all()[0] }
    nonisolated static func home(_ id: String) -> URL { dir.appendingPathComponent(id) }
    nonisolated static func image(_ id: String) -> URL { dir.appendingPathComponent(id + ".sparsebundle") }
    nonisolated static func mounted(_ id: String) -> Bool { let u = home(id); return (try? u.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true }
    nonisolated static var vault: URL { id == first ? Library.root.appendingPathComponent("Courseware Notes") : home(id).appendingPathComponent("Notes") }
    nonisolated static var data: URL { id == first ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Courseware") : home(id).appendingPathComponent("Progress") }
    /// PDFs made from Markdown notes: a cache, kept with its owner so it's as private as the notes.
    nonisolated static var pdfs: URL { id == first ? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Courseware PDFs") : home(id).appendingPathComponent("PDFs") }
    /// Ask who's here when there's a choice, or when someone's space is locked.
    nonisolated static var ask: Bool { let d = UserDefaults.standard; if d.string(forKey: "vault") != nil || d.string(forKey: "data") != nil { return false }; if let e = d.string(forKey: "entered") { return !(all().contains { $0.id == e && (!$0.locked || mounted(e)) }) }; return all().count > 1 }

    struct Failed: Error { let why: String }
    nonisolated private static func disk(_ args: [String], _ password: String? = nil) throws {
        let p = Process(), i = Pipe(), e = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = args; p.standardInput = i; p.standardOutput = FileHandle.nullDevice; p.standardError = e; try p.run()
        if let password { i.fileHandleForWriting.write(Data(password.utf8)) }; try? i.fileHandleForWriting.close(); let said = String(data: e.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""; p.waitUntilExit()
        if p.terminationStatus != 0 { throw Failed(why: said.localizedCaseInsensitiveContains("authentication") ? "That's not the right password." : "The space couldn't be opened. " + said.split(separator: "\n").last.map(String.init).map { $0.replacingOccurrences(of: "hdiutil: ", with: "") }.map { "(\($0))" }!) }
    }
    nonisolated static func add(_ name: String, tint: Int, password: String?) throws -> Person {
        var p = all(); let n = Person(id: "p" + UUID().uuidString.prefix(8).lowercased(), name: String(name.trimmingCharacters(in: .whitespaces).prefix(40)), tint: tint, locked: password != nil); guard !n.name.isEmpty else { throw Failed(why: "Give them a name.") }
        try FileManager.default.createDirectory(at: home(n.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let password { do { try disk(["create", "-size", "200g", "-type", "SPARSEBUNDLE", "-fs", "APFS", "-encryption", "AES-256", "-stdinpass", "-volname", n.name, image(n.id).path], password) } catch { try? FileManager.default.removeItem(at: home(n.id)); throw error } }
        p.append(n); try write(p); return n
    }
    /// Opens a locked space. If it was left open, by a crash say, it's closed first, so the password is always asked for.
    nonisolated static func unlock(_ p: Person, _ password: String) throws { guard p.locked else { return }; if mounted(p.id) { try disk(["detach", home(p.id).path]) }; try FileManager.default.createDirectory(at: home(p.id), withIntermediateDirectories: true); try disk(["attach", "-stdinpass", "-nobrowse", "-owners", "on", "-mountpoint", home(p.id).path, image(p.id).path], password) }
    nonisolated static func close(_ id: String) { try? disk(["detach", home(id).path]) }
    /// Takes someone out. What they had goes to the Trash.
    nonisolated static func remove(_ p: Person) throws { guard p.id != first else { return }; if mounted(p.id) { try disk(["detach", home(p.id).path]) }; for u in [image(p.id), home(p.id)] where FileManager.default.fileExists(atPath: u.path) { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }; try write(all().filter { $0.id != p.id }) }

    /// Once this app has closed: shut a locked space, then open the app again for someone, or at the question of who it is.
    @MainActor static func leave(to next: String?) { handOver = next ?? "?"; NSApp.terminate(nil) }
    @MainActor static var handOver: String?
    @MainActor static func closing() {
        let d = UserDefaults.standard; if d.string(forKey: "vault") != nil { return }; let shut = now.locked && mounted(id) ? home(id).path : ""; guard !shut.isEmpty || handOver != nil else { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; [ -n \"$2\" ] && { hdiutil detach \"$2\" >/dev/null 2>&1 || { sleep 1; hdiutil detach -force \"$2\" >/dev/null 2>&1; }; }; if [ \"$4\" = \"?\" ]; then open -n \"$3\"; elif [ -n \"$4\" ]; then open -n \"$3\" --args -entered \"$4\"; fi", "courseware", String(ProcessInfo.processInfo.processIdentifier), shut, Bundle.main.bundlePath, handOver ?? ""]; try? p.run()
    }
    nonisolated static let shared = Library.root.appendingPathComponent("Shared Notes")
}

/// Starts either the app itself, or first the question of who it's for.
@main enum Start { static func main() { if People.ask { WhoApp.main() } else { CoursewareApp.main() } } }

struct Avatar: View {
    let person: Person; var size = 34.0
    static let tints: [Color] = [.orange, .blue, .pink, .green, .purple, .teal, .red, .indigo]
    var body: some View { Text(person.initials).font(.system(size: size * 0.4, weight: .bold, design: .rounded)).foregroundStyle(.white).frame(width: size, height: size).background(Self.tints[person.tint % Self.tints.count].gradient, in: Circle()).overlay(alignment: .bottomTrailing) { if person.locked { Image(systemName: "lock.fill").font(.system(size: size * 0.2, weight: .bold)).padding(size * 0.07).background(.regularMaterial, in: Circle()) } }.accessibilityLabel(person.name) }
}

/// Name, colour and, if they want one, a password.
struct NewPerson: View {
    let done: (Person?) -> Void
    @State private var name = ""
    @State private var tint = Int.random(in: 1..<8)
    @State private var lock = false
    @State private var word = ""
    @State private var again = ""
    @State private var wrong: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) { Avatar(person: Person(id: "", name: name.isEmpty ? "?" : name, tint: tint, locked: lock), size: 62); TextField("Name", text: $name).textFieldStyle(.roundedBorder).controlSize(.large) }
            HStack(spacing: 8) { ForEach(Avatar.tints.indices, id: \.self) { i in Button { tint = i } label: { Circle().fill(Avatar.tints[i].gradient).frame(width: 24, height: 24).overlay { Circle().strokeBorder(.primary, lineWidth: tint == i ? 2.5 : 0) }.padding(3).contentShape(Circle()) }.buttonStyle(.plain).accessibilityLabel("Colour \(i + 1)") } }
            Toggle("Lock with a password", isOn: $lock.animation(Ease.swap))
            if lock {
                SecureField("Password", text: $word).textFieldStyle(.roundedBorder); SecureField("The same password again", text: $again).textFieldStyle(.roundedBorder)
                Label("Notes and progress are encrypted with this password. It isn't stored anywhere, so if it's forgotten, nobody can get them back.", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else { Text("Without a password, others using this Mac account could open their notes in Finder.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let wrong { Label(wrong, systemImage: "xmark.octagon").foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction); Button("Add Person") { make() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || lock && word.isEmpty) }
        }.padding(26).frame(width: 440)
    }
    private func make() {
        if lock { if word.count < 6 { wrong = "Use at least six characters."; return }; if word != again { wrong = "The two passwords aren't the same."; return } }
        busy = true; wrong = nil; let n = name, t = tint, w = lock ? word : nil
        Task { do { let p = try await Task.detached { try People.add(n, tint: t, password: w) }.value; done(p) } catch { wrong = (error as? People.Failed)?.why ?? error.localizedDescription }; busy = false }
    }
}

/// "Who's studying?", before anyone's space is opened.
struct WhoApp: App {
    var body: some Scene { Window("Courseware", id: "who") { Who().frame(minWidth: 900, minHeight: 560).modifier(WhoTheme()).onAppear { if UserDefaults.standard.string(forKey: "whoshot") != nil { whoShot() } }.onDisappear { if People.handOver == nil { exit(0) } } }.defaultSize(width: 1100, height: 700).windowStyle(.hiddenTitleBar) }
}
private struct WhoTheme: ViewModifier { @AppStorage("theme") private var id = "system"; func body(content: Content) -> some View { let t = Theme.named(id); content.environment(\.theme, t).tint(t.accent).preferredColorScheme(t.scheme) } }
struct Who: View {
    @State private var people = People.all()
    @State private var chosen: Person?
    @State private var word = ""
    @State private var wrong: String?
    @State private var busy = false
    @State private var adding = false
    @FocusState private var typing: Bool
    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 44) {
                Text("Who's studying?").font(.system(size: 40, weight: .bold)).gentle(0)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 30)], spacing: 34) {
                    ForEach(Array(people.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p) } label: { VStack(spacing: 14) { Avatar(person: p, size: 104); Text(p.name).font(.title2.weight(.semibold)).lineLimit(1) }.padding(14).contentShape(Rectangle()).opacity(chosen == nil || chosen == p ? 1 : 0.35) }.buttonStyle(.plain).gentle(i + 1)
                    }
                    Button { adding = true } label: { VStack(spacing: 14) { Image(systemName: "plus").font(.system(size: 34, weight: .medium)).frame(width: 104, height: 104).background(.quaternary, in: Circle()); Text("Add Person").font(.title2.weight(.semibold)) }.padding(14).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).gentle(people.count + 1)
                }.frame(maxWidth: 860)
                if let c = chosen, c.locked {
                    VStack(spacing: 10) {
                        HStack { SecureField("\(c.name)'s password", text: $word).textFieldStyle(.roundedBorder).controlSize(.large).frame(width: 260).focused($typing).onSubmit(enter); Button("Open") { enter() }.buttonStyle(.glassProminent).controlSize(.large).disabled(word.isEmpty || busy) }
                        if busy { ProgressView().controlSize(.small) } else if let wrong { Text(wrong).foregroundStyle(.red) }
                    }.transition(.opacity.combined(with: .offset(y: 8)))
                }
            }.padding(40)
        }.animation(Ease.swap, value: chosen).sheet(isPresented: $adding) { NewPerson { _ in adding = false; withAnimation(Ease.swap) { people = People.all() } } }
    }
    private func pick(_ p: Person) { wrong = nil; word = ""; chosen = p; if p.locked { typing = true } else { People.handOver = p.id; People.hand() } }
    private func enter() { guard let c = chosen, !busy else { return }; busy = true; wrong = nil; let w = word; word = ""; Task { do { try await Task.detached { try People.unlock(c, w) }.value; People.handOver = c.id; People.hand() } catch { wrong = (error as? People.Failed)?.why ?? error.localizedDescription; typing = true }; busy = false } }
}
extension People { @MainActor static func hand() { let n = handOver ?? "?"; let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-n", Bundle.main.bundlePath, "--args", "-entered", n]; try? p.run(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { exit(0) } } }

/// Whose space this is, on Home and in the menu bar, and the way to someone else's.
struct PeopleMenu: View {
    @State private var adding = false
    @State private var removing: Person?
    @EnvironmentObject var lib: Library
    var body: some View {
        let me = People.now
        Menu { Text(me.name + (me.locked ? ", locked" : "")); Divider(); PeopleItems(add: { adding = true }, remove: { removing = $0 }) } label: { Avatar(person: me, size: 30) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("\(me.name). Switch to someone else, or add a person")
            .onChange(of: lib.addPerson) { if lib.addPerson { lib.addPerson = false; adding = true } }
            .sheet(isPresented: $adding) { NewPerson { p in adding = false; if p != nil { lib.settleCourses() } } }
            .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) { Button("Move to Trash", role: .destructive) { if let r = removing { do { try People.remove(r) } catch { NSAlert(error: error).runModal() } } } } message: { Text("Their notes and progress move to the Trash. Courses stay on this Mac.") }
    }
}
struct PeopleItems: View {
    let add: () -> Void, remove: (Person) -> Void
    var body: some View {
        let all = People.all(), me = People.id
        ForEach(all.filter { $0.id != me }) { p in Button("Switch to \(p.name)", systemImage: p.locked ? "lock" : "person") { People.leave(to: p.locked ? nil : p.id) } }
        Button("Add Person…", systemImage: "person.badge.plus", action: add)
        if all.count > 1 { Divider(); Button(People.now.locked ? "Lock and Close My Space" : "Who's Studying?") { People.leave(to: nil) }; Menu("Remove Person") { ForEach(all.filter { $0.id != me && $0.id != People.first }) { p in Button(p.name) { remove(p) } } } }
    }
}
