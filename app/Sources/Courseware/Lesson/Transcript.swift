import AVFoundation
import PDFKit
import SwiftUI

// The transcript, which follows the lecture and can be clicked to jump.

struct CaptionLine: View {
    @ObservedObject var spoken: Spoken
    var body: some View {  // fixed height, so the page never shifts between one line and two
        Text(spoken.cue?.text ?? "").font(.title3).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).frame(height: 54).padding(.horizontal, 16).background(.black).foregroundStyle(.white)
    }
}

struct Transcript: View {
    let cues: [Cue]
    @ObservedObject var spoken: Spoken
    let lesson: Lesson
    let go: (Double) -> Void
    @EnvironmentObject var editor: Editor
    @EnvironmentObject var deck: Deck
    @EnvironmentObject var lib: Library
    @State private var filter = ""
    @State private var found: [Cue] = []
    @State private var wide = true  // room for the longest line on one row
    @AppStorage("follow") private var follow = true
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Find in this lecture", text: $filter).textFieldStyle(.roundedBorder)
                Toggle("Follow", isOn: $follow).toggleStyle(.checkbox).help("Keep the current line in view")
            }.padding(8)
            ScrollViewReader { s in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filter.isEmpty ? cues : found) { c in
                            CueRow(cue: c, now: c.id == spoken.cue?.id, wide: wide, go: go).equatable().id(c.id).contextMenu {
                                Button("Add to Notes") {
                                    editor.open(lesson: lesson, lib.courseOf[lesson.id])
                                    editor.addQuote(lesson.id, c)
                                }
                                Button("New Flashcard") { deck.new(lesson: lesson.id, time: c.time) }
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(c.text, forType: .string)
                                }
                            }
                        }
                    }
                }
                .onChange(of: spoken.cue?.id) { old, n in
                    guard follow, filter.isEmpty, let n else { return }
                    // glide to the next line; jump straight there after a seek
                    if let old, abs(n - old) < 3, !still {
                        withAnimation(.easeOut(duration: 0.25)) { s.scrollTo(n, anchor: .center) }
                    } else {
                        s.scrollTo(n, anchor: .center)
                    }
                }
                .onGeometryChange(for: Bool.self) {
                    $0.size.width >= 540
                } action: {
                    wide = $0
                    if let n = spoken.cue?.id { DispatchQueue.main.async { s.scrollTo(n, anchor: .center) } }
                }
                .onChange(of: cues.count) {
                    if let n = spoken.cue?.id { DispatchQueue.main.async { s.scrollTo(n, anchor: .center) } }
                }
                .onAppear { if let n = spoken.cue?.id { s.scrollTo(n, anchor: .center) } }
            }
            .overlay {
                if lesson.video?.captions == nil {
                    ContentUnavailableView(
                        "No transcript", systemImage: "text.quote",
                        description: Text("MIT didn't publish one for this recording."))
                } else if !filter.isEmpty, found.isEmpty {
                    ContentUnavailableView.search(text: filter)
                }
            }
        }
        .onChange(of: filter) { _, f in found = cues.filter { $0.text.localizedCaseInsensitiveContains(f) } }
    }
}

/// Every row is the same height: with uneven rows the list can only guess where a distant line is, and jumps land in the wrong place.
struct CueRow: View, Equatable {
    let cue: Cue, now: Bool, wide: Bool, go: (Double) -> Void
    nonisolated static func == (a: CueRow, b: CueRow) -> Bool { a.cue.id == b.cue.id && a.now == b.now && a.wide == b.wide }
    var body: some View {
        Button {
            go(cue.time)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(clock(cue.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(
                    width: 52, alignment: .trailing)
                Text(cue.text).multilineTextAlignment(.leading).lineLimit(wide ? 1 : 2).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .frame(height: wide ? 25 : 41).padding(.horizontal, 10).background(
                now ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear)
            ).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
