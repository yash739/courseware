import SwiftUI

// Moments in lectures and pages in documents that you've marked.

struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var lesson: String
    var time: Double?
    var doc: String?
    var page: Int?
    var label: String
    var made = Date()
}

extension Library {
    var bookmarks: [Bookmark] { (saved.bookmarks ?? []).filter { lessons[$0.lesson] != nil } }
    func mark(_ b: Bookmark) {
        objectWillChange.send()
        saved.bookmarks = (saved.bookmarks ?? []) + [b]
        save()
    }
    func relabel(_ id: String, _ s: String) {
        objectWillChange.send()
        saved.bookmarks = saved.bookmarks?.map {
            var b = $0
            if b.id == id { b.label = s }
            return b
        }
        save()
    }
    func unmark(_ id: String) {
        objectWillChange.send()
        saved.bookmarks?.removeAll { $0.id == id }
        save()
    }
    func open(_ b: Bookmark) { open(b.lesson, Target(time: b.time, doc: b.doc, page: b.page)) }
    func place(_ b: Bookmark) -> String {
        b.time.map(clock) ?? "\(lessons[b.lesson]?.docs.first { $0.id == b.doc }?.title ?? "Page"), page \((b.page ?? 0) + 1)"
    }
}

/// Adds a bookmark here and now, then offers to name it.
struct BookmarkButton: View {
    @EnvironmentObject var lib: Library
    let make: () -> Bookmark?
    var lesson = ""
    var key = false  // whether ⌘B belongs to this button
    @State private var new: Bookmark?
    @State private var label = ""
    var body: some View {
        let mine = lib.bookmarks.filter { $0.lesson == lesson }
        HStack(spacing: 4) {
            Button("Bookmark", systemImage: new == nil ? "bookmark" : "bookmark.fill") {
                if let b = make() {
                    lib.mark(b)
                    label = b.label
                    new = b
                }
            }.labelStyle(.iconOnly).keyboardShortcut(key ? KeyboardShortcut("b", modifiers: .command) : nil).help(
                "Bookmark this " + (key ? "moment (⌘B)" : "page")
            )
            .popover(item: $new, arrowEdge: .bottom) { b in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Bookmarked at \(lib.place(b))").font(.headline)
                    TextField("Name", text: $label).textFieldStyle(.roundedBorder).frame(width: 280).onSubmit { new = nil }
                    HStack {
                        Button("Remove") {
                            lib.unmark(b.id)
                            label = b.label
                            new = nil
                        }
                        Spacer()
                        Button("Done") { new = nil }.keyboardShortcut(.defaultAction)
                    }
                }.padding(16).onDisappear {
                    let t = label.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty, t != b.label { lib.relabel(b.id, t) }
                }
            }
            if key, !mine.isEmpty {
                Menu("\(mine.count)") {
                    ForEach(mine.sorted { ($0.time ?? 0) < ($1.time ?? 0) }) { b in
                        Button("\(lib.place(b))  \(b.label)") { lib.open(b) }
                    }
                }.fixedSize().help("This lesson's bookmarks")
            }
        }
    }
}

struct BookmarksView: View {
    @EnvironmentObject var lib: Library
    @State private var naming: String?
    @State private var label = ""
    @FocusState private var typing: Bool
    var body: some View {
        let all = lib.bookmarks.filter { b in
            let t = fold(b.label + " " + (lib.lessons[b.lesson]?.title ?? ""))
            return lib.words.allSatisfy { t.contains($0) }
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(
                    Array(lib.near.filter { c in all.contains { lib.courseOf[$0.lesson]?.id == c.id } }.enumerated()),
                    id: \.element.id
                ) { n, c in
                    let mine = all.filter { lib.courseOf[$0.lesson]?.id == c.id }.sorted { $0.made > $1.made }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(c.title).font(.title3.bold()).lineLimit(1).heading()
                        VStack(spacing: 0) {
                            ForEach(Array(mine.enumerated()), id: \.element.id) { i, b in
                                if i > 0 { Divider().padding(.leading, 46) }
                                row(b)
                            }
                        }.panel(10)
                    }.gentle(n, key: "marks-" + c.id)
                }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320).frame(maxWidth: .infinity)
        }
        .overlay {
            if all.isEmpty {
                ContentUnavailableView(
                    "No bookmarks yet", systemImage: "bookmark",
                    description: Text(
                        "Press ⌘B during a lecture to keep a moment, or use the bookmark button above any slides to keep a page.")
                ).gentle()
            }
        }
        .pageBar("Bookmarks", all.isEmpty ? "" : "\(all.count) saved", search: "Search your bookmarks")
    }
    private func row(_ b: Bookmark) -> some View {
        HStack(spacing: 12) {
            Image(systemName: b.time != nil ? "play.circle" : "doc.text").font(.title3).foregroundStyle(.tint).frame(width: 24)
            if naming == b.id {
                TextField("Name", text: $label).textFieldStyle(.roundedBorder).focused($typing).onSubmit { end(b) }.onChange(
                    of: typing
                ) { if !typing { end(b) } }.onExitCommand { naming = nil }
            } else {
                Button {
                    lib.open(b)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.label).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                        Text(lib.lessons[b.lesson]?.title ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text(lib.place(b)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            Menu("More", systemImage: "ellipsis") {
                Button("Rename") { rename(b) }
                Button("Delete") { withAnimation(Ease.swap) { lib.unmark(b.id) } }
            }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
        }.padding(.horizontal, 12).padding(.vertical, 9).contextMenu {
            Button("Rename") { rename(b) }
            Button("Delete") { withAnimation(Ease.swap) { lib.unmark(b.id) } }
        }
    }
    private func rename(_ b: Bookmark) {
        label = b.label
        naming = b.id
        DispatchQueue.main.async { typing = true }
    }
    private func end(_ b: Bookmark) {
        guard naming == b.id else { return }
        let t = label.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { lib.relabel(b.id, t) }
        naming = nil
    }
}

// MARK: focus timer
