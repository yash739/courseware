import SwiftUI

// The app itself: the objects that live as long as the window, the menus, and what happens on opening and quitting.

struct CoursewareApp: App {
    @StateObject private var lib = Library()
    @StateObject private var dl = Downloads()
    @StateObject private var player = Player()
    @StateObject private var vault: Vault
    @StateObject private var editor: Editor
    @StateObject private var store = Store()
    @StateObject private var room = Room()
    @StateObject private var deck: Deck
    @StateObject private var focus = Focus()
    @StateObject private var paper: Paper
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    init() {
        let v = Vault()
        _vault = StateObject(wrappedValue: v)
        _editor = StateObject(wrappedValue: Editor(v))
        _deck = StateObject(wrappedValue: Deck(v))
        _paper = StateObject(wrappedValue: Paper(v))
    }
    var body: some Scene {
        Window("Courseware", id: "main") {
            Root().environmentObject(lib).environmentObject(dl).environmentObject(player).environmentObject(vault)
                .environmentObject(editor).environmentObject(store).environmentObject(room).environmentObject(deck)
                .environmentObject(focus).environmentObject(paper).modifier(Zoomed()).modifier(Themed()).environmentObject(editor)
                .frame(minWidth: 900, minHeight: 560)
                .onAppear {
                    editor.lib = lib
                    store.lib = lib
                    Tour.parts = (lib, player, vault, editor, store, room, deck, focus)
                    room.lib = lib
                    room.player = player
                    deck.lib = lib
                    focus.lib = lib
                    paper.lib = lib
                    Tour.paper = paper
                    Swipe.shared.listen(lib)
                    Zoom.refresh = {
                        [
                            weak lib, weak vault, weak paper, weak store, weak room, weak deck, weak focus, weak dl, weak player,
                            weak editor
                        ] in
                        lib?.objectWillChange.send()
                        vault?.objectWillChange.send()
                        paper?.objectWillChange.send()
                        store?.objectWillChange.send()
                        room?.objectWillChange.send()
                        deck?.objectWillChange.send()
                        focus?.objectWillChange.send()
                        dl?.objectWillChange.send()
                        player?.objectWillChange.send()
                        editor?.objectWillChange.send()
                    }
                    player.onWatch = { [weak lib] in lib?.watched($0) }
                }
                .onOpenURL { $0.isFileURL ? paper.take([$0]) : lib.follow($0) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    dl.refresh()
                }
        }
        .defaultSize(width: 1380, height: 860)
        .commands {
            ImportFromDevicesCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates\u{2026}") {
                    lib.route = .home
                    Updates.shared.check(asked: true)
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Larger Text") { Zoom.step(1) }.keyboardShortcut("+")
                Button("Smaller Text") { Zoom.step(-1) }.keyboardShortcut("-")
                Button("Actual Size") { Zoom.set(1) }.keyboardShortcut("0")
                Divider()
            }
            CommandMenu("People") {
                PeopleItems(
                    add: {
                        lib.route = .home
                        lib.addPerson = true
                    },
                    remove: { p in
                        let a = NSAlert()
                        a.messageText = "Remove \(p.name)?"
                        a.informativeText = "Their notes and progress move to the Trash. Courses stay on this Mac."
                        a.addButton(withTitle: "Move to Trash")
                        a.addButton(withTitle: "Cancel")
                        if a.runModal() == .alertFirstButtonReturn {
                            do { try People.remove(p) } catch { NSAlert(error: error).runModal() }
                        }
                    })
            }
            CommandMenu("Theme") {
                ForEach(Theme.all) { t in Button(t.name) { UserDefaults.standard.set(t.id, forKey: "theme") } }
            }
            CommandMenu("Lesson") {
                Button("Play or Pause") { player.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("Back 10 Seconds") { player.nudge(-10) }.keyboardShortcut("j", modifiers: .command)
                Button("Forward 10 Seconds") { player.nudge(10) }.keyboardShortcut("l", modifiers: .command)
                Divider()
                Button("Back") { lib.back() }.keyboardShortcut("[", modifiers: .command).disabled(lib.past.isEmpty)
                Button("Forward") { lib.forward() }.keyboardShortcut("]", modifiers: .command).disabled(lib.ahead.isEmpty)
                Button("Next Lesson") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(
                    next(1) == nil)
                Button("Previous Lesson") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(
                    next(-1) == nil)
                Divider()
                Button(lib.presenting ? "Stop Presenting" : "Present Lecture") { lib.presenting.toggle() }.keyboardShortcut(
                    "p", modifiers: [.command, .option]
                ).disabled(player.owner.isEmpty)
                Button("Add Time to Notes") { if case .lesson(let id) = lib.route { editor.addTime(id, player.time) } }
                    .keyboardShortcut("t", modifiers: .command).disabled(player.owner.isEmpty)
                Divider()
                Button("Home") { lib.route = .home }.keyboardShortcut("1", modifiers: .command)
                Button("New Flashcard") {
                    if case .lesson(let id) = lib.route {
                        deck.new(lesson: id, time: player.owner == id ? player.time : nil)
                    } else {
                        deck.new()
                    }
                }.keyboardShortcut("k", modifiers: [.command, .shift])
                Button("New Handwritten Note") {
                    lib.route = .notes
                    paper.write()
                }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Flashcards & Formulas") { lib.route = .cards }.keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Problem Sets & Exams") { lib.route = .work }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Bookmarks") { lib.route = .bookmarks }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Calendar") { lib.route = .calendar }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Study Together") { lib.route = .together }.keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Notes") { lib.route = .notes }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Get More Courses") { lib.route = .store }.keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        Settings {
            VStack(alignment: .leading, spacing: 14) {
                Text("Theme").font(.title3.bold())
                ThemePicker()
            }.padding(24).frame(width: 500).modifier(Themed()).containerBackground(for: .window) { ThemeFill() }
                .environmentObject(editor)
        }
    }
    private func next(_ n: Int) -> Lesson? {
        if case .lesson(let id) = lib.route { return lib.neighbour(id, n) }
        return nil
    }
    private func step(_ n: Int) { if let l = next(n) { lib.open(l.id) } }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        FullBar.start()
        Zoom.listen()
        if CommandLine.arguments.contains("--check") {
            selfCheck()
        } else if CommandLine.arguments.contains("--check-notes") {
            notesCheck()
        } else if CommandLine.arguments.contains("--shots") {
            shots()
        } else if CommandLine.arguments.contains("--check-room") {
            roomCheck()
        } else if CommandLine.arguments.contains("--check-full") {
            fullCheck()
        } else if CommandLine.arguments.contains("--tour") {
            tour()
        } else if CommandLine.arguments.contains("--check-update") {
            updateCheck()
        } else {
            Updates.shared.daily()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool {
        Player.shared?.stop()
        return true
    }
    /// Ask before dropping a download, and save the last words typed before going.
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if Downloads.active > 0 || Store.active || Paper.active {
            let q = NSAlert()
            q.messageText = Paper.active ? "Your paper notes are still being read" : "Downloads are still running"
            q.informativeText =
                Paper.active
                ? "If you quit now, you'll need to add them again."
                : "If you quit now, they'll stop and start again from the beginning next time."
            q.addButton(withTitle: Paper.active ? "Keep Reading" : "Keep Downloading")
            q.addButton(withTitle: "Quit Anyway")
            if q.runModal() == .alertFirstButtonReturn {
                if a.windows.allSatisfy({ !$0.isVisible }) { a.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }
                return .terminateCancel
            }
        }
        guard let e = Editor.shared else { return .terminateNow }
        e.flush { a.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ n: Notification) {
        if let p = Player.shared { p.close(p.owner) }
        Library.shared?.flush()
        Paper.shared?.flush()
        Updates.shared.swap()
        People.closing()
    }
}
