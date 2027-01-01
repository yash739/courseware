import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// The note beside a lecture or document.

/// Notes beside a lecture or a document.
struct LessonNotes: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var player: Player
    @EnvironmentObject var deck: Deck
    @EnvironmentObject var paper: Paper
    let lesson: Lesson
    let slide: (() -> (Data, String, String)?)?
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                bar.labelStyle(.titleAndIcon).fixedSize(horizontal: false, vertical: true)
                bar.labelStyle(.iconOnly)
            }.controlSize(.small).padding(.horizontal, 10).padding(.vertical, 6)
            if let p = editor.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
            Divider()
            EditorPane(editor: editor)
        }
        .onAppear { if vault.ready { editor.open(lesson: lesson, lib.courseOf[lesson.id]) } }
        .onChange(of: vault.ready) { editor.open(lesson: lesson, lib.courseOf[lesson.id]) }
    }
    private var others: [Note] {
        let main = vault.note(for: lesson.id)?.path
        return vault.notes.filter { $0.lesson == lesson.id && $0.path != main }
    }
    private var bar: some View {
        HStack(spacing: 8) {
            if lesson.video != nil {
                Button("Add Time", systemImage: "clock") { editor.addTime(lesson.id, player.time) }.help(
                    "Add a link to this moment in the lecture (⌘T)")
            }
            if let slide {
                Button("Add Page", systemImage: "photo") { if let (d, n, c) = slide() { editor.addPicture(d, n, c) } }.help(
                    "Add a picture of the page you're on")
            }
            Button("Upload", systemImage: "doc.viewfinder") { paper.choose(lesson: lesson.id) }.help(
                "Turn photos, scans or a PDF into notes for this lesson")
            if !others.isEmpty {
                Menu("Linked (\(others.count))", systemImage: "link") {
                    ForEach(others) { n in
                        Button(n.title, systemImage: n.icon) {
                            vault.selected = n.path
                            lib.route = .notes
                        }
                    }
                }.fixedSize().help("Other notes linked to this lesson")
            }
            Button("New Card", systemImage: "rectangle.on.rectangle") {
                deck.new(lesson: lesson.id, time: lesson.video == nil ? nil : player.time)
            }.help("Write a flashcard or formula linked to here")
            Spacer(minLength: 4)
            Button("Open in Obsidian", systemImage: "arrow.up.forward.app") {
                editor.flush { Vault.openInObsidian(vault.note(for: lesson.id)?.path) }
            }.help("Open this note in Obsidian")
        }.lineLimit(1)
    }
}
