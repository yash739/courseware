import AVFoundation
import SwiftUI

// Home: carry on where you stopped, this week, and your courses.

struct Home: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var vault: Vault
    @State private var themes = false
    private var now: Lesson? {
        lib.recent.first { lib.allowed(.lesson($0.id)) } ?? lib.near.first?.lessons.first { !lib.progress($0.id).done }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                UpdateNotice()
                if let l = now {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            Hero(lesson: l).frame(minWidth: 520)
                            side(l).frame(width: 280)
                        }.fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: 20) {
                            Hero(lesson: l)
                            side(l)
                        }
                    }.gentle(0, key: "home-top")
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Courses").font(.title2.bold()).heading()
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 215, maximum: 420), spacing: 18)], alignment: .leading, spacing: 18
                    ) {
                        ForEach(Array(lib.courses.enumerated()), id: \.element.id) { i, c in
                            CourseCard(c: c).gentle(i + 1, key: "home-" + c.id)
                        }
                        ForEach(lib.courses.isEmpty ? lib.others : []) { c in TakeCard(c: c) }
                        Button {
                            lib.route = .store
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "plus").font(.title)
                                Text("Get more courses").font(.headline)
                                Text("Search 2,500 free MIT courses").font(.callout).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 236).overlay {
                                RoundedRectangle(cornerRadius: 10).strokeBorder(
                                    .tertiary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).modifier(Shut(on: lib.locked != nil, corner: true))
                    }
                    if !lib.others.isEmpty, !lib.courses.isEmpty {
                        Menu("Add a course already on this Mac") { ForEach(lib.others) { c in Button(c.title) { lib.take(c) } } }
                            .fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Recent notes").font(.title2.bold()).heading()
                        Spacer()
                        Button("New Note") {
                            vault.create()
                            lib.route = .notes
                        }
                        if !vault.notes.isEmpty { Button("All Notes") { lib.route = .notes } }
                    }
                    if vault.notes.isEmpty {
                        Text("Notes you take beside a lecture show up here, and in your Obsidian vault.").foregroundStyle(
                            .secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 420), spacing: 18)], spacing: 18) {
                            ForEach(vault.notes.prefix(4)) { n in
                                Button {
                                    vault.selected = n.path
                                    lib.route = .notes
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(n.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(n.preview.isEmpty ? "Empty" : n.preview).font(.callout).foregroundStyle(.secondary)
                                            .lineLimit(3).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Text(n.changed, format: .relative(presentation: .named)).font(.caption).foregroundStyle(
                                            .secondary)
                                    }.padding(14).frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading).panel(10)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text("Course materials are from MIT OpenCourseWare (ocw.mit.edu), licensed CC BY-NC-SA.").font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).frame(maxWidth: 1320, alignment: .leading).frame(
                maxWidth: .infinity)
        }
        .pageBar("Home", Date().formatted(.dateTime.weekday(.wide).day().month(.wide)), search: "Search everything") {
            PeopleMenu()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Theme", systemImage: "paintpalette") { themes = true }.help("Choose a colour theme").popover(
                    isPresented: $themes, arrowEdge: .bottom
                ) { ThemePicker().padding(18).frame(width: 480) }
            }
        }
    }
    private func side(_ l: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Week()
            let today = lib.planned(Library.day(Date())).compactMap { lib.lessons[$0.lesson] },
                next = today.isEmpty ? following(l) : []
            if !today.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Today").font(.headline).heading()
                        Spacer()
                        Button("Calendar") { lib.route = .calendar }.buttonStyle(.link)
                    }
                    ForEach(today.prefix(5)) { n in
                        let d = lib.progress(n.id).done
                        Button {
                            lib.open(n.id)
                        } label: {
                            Label(n.title, systemImage: d ? "checkmark.circle.fill" : n.video != nil ? "play.circle" : "doc.text")
                                .foregroundStyle(d ? .secondary : .primary).lineLimit(1).frame(
                                    maxWidth: .infinity, alignment: .leading
                                ).frame(height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            if !next.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Up next").font(.headline).heading()
                    ForEach(next) { n in
                        Button {
                            lib.open(n.id)
                        } label: {
                            Label(n.title, systemImage: n.video != nil ? "play.circle" : "doc.text").lineLimit(1).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
    private func following(_ l: Lesson) -> [Lesson] {
        let all = lib.courseOf[l.id]?.lessons ?? []
        return Array(all.drop { $0.id != l.id }.dropFirst().filter { !lib.progress($0.id).done }.prefix(4))
    }
}

private struct Hero: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject var lib: Library
    let lesson: Lesson
    var body: some View {
        let p = lib.progress(lesson.id), c = lib.courseOf[lesson.id], v = lesson.video, at = max(p.position - (v?.start ?? 0), 0),
            new = p.seen == .distantPast
        Button {
            lib.open(lesson.id, v != nil ? Target(time: max(p.position, v?.start ?? 0)) : nil)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let v, Downloads.has(v) {
                        Picture("\(v.file ?? "")@\(Int(p.position))", from: .top) { await Art.frame(v, p.position) }
                    } else if let i = c?.image {
                        Picture(i) { await Art.course(i) }
                    } else {
                        Color(nsColor: .quaternaryLabelColor)
                    }
                }.frame(height: 250)
                    .overlay(alignment: .bottom) {
                        if let d = p.length, d > 0, at > 0 {
                            GeometryReader { g in Rectangle().fill(.tint).frame(width: g.size.width * min(at / d, 1)) }.frame(
                                height: 4
                            ).background(.black.opacity(0.4))
                        }
                    }
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c?.title ?? "").foregroundStyle(.secondary)
                        Text(lesson.title).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Label(new ? "Start" : v != nil ? "Resume" : "Open", systemImage: v != nil ? "play.fill" : "doc.text")
                            .font(.headline).padding(.horizontal, 16).padding(.vertical, 8).foregroundStyle(.white).glassEffect(
                                .regular.tint(theme.accent).interactive(), in: .capsule)
                        if v != nil, !new, at > 0 {
                            Text(p.length.map { "\(clock(at)) of \(clock($0))" } ?? "At \(clock(at))").font(
                                .caption.monospacedDigit()
                            ).foregroundStyle(.secondary)
                        }
                    }
                }.padding(18)
            }.panel(0).clipShape(RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// The last seven days of watching, quietly.
private struct Week: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        let days = (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) },
            s = days.map { lib.saved.days?[Library.day($0)] ?? 0 }, top = max(s.max() ?? 0, 1800), all = Int(s.reduce(0, +) / 60)
        VStack(alignment: .leading, spacing: 10) {
            Text("This week").font(.headline).heading()
            Text(all == 0 ? "Nothing watched yet" : all >= 60 ? "\(all / 60) h \(all % 60) min watched" : "\(all) min watched")
                .foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(s[i] > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                            .frame(height: max(4, 64 * s[i] / top)).frame(height: 64, alignment: .bottom)
                        Text(days[i], format: .dateTime.weekday(.narrow)).font(.caption).foregroundStyle(
                            i == 6 ? .primary : .secondary)
                    }.help("\(days[i].formatted(.dateTime.weekday(.wide))): \(Int(s[i] / 60)) min")
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panel(12)
    }
}

private struct CourseCard: View {
    @EnvironmentObject var lib: Library
    let c: Course
    var body: some View {
        let done = c.lessons.filter { lib.progress($0.id).done }.count
        Button {
            lib.route = .course(c.id)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Group { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }
                    .frame(height: 120)
                VStack(alignment: .leading, spacing: 5) {
                    Text(c.title).font(.headline).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    Text("\(c.number ?? c.id), \(c.term)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 2)
                    if done > 0 { Meter(Double(done) / Double(max(c.lessons.count, 1))) }
                    Text(
                        done > 0
                            ? "\(done) of \(c.lessons.count) done, \(span(lib.left(c))) left"
                            : "\(c.lessons.count) lessons, about \(span(lib.left(c)))"
                    ).font(.callout).foregroundStyle(.secondary)
                }.padding(14)
            }.frame(maxWidth: .infinity, minHeight: 236, alignment: .topLeading).panel(0).clipShape(
                RoundedRectangle(cornerRadius: 10)
            ).contentShape(Rectangle()).modifier(Shut(on: lib.shut(c), corner: true))
        }.buttonStyle(.plain)
    }
}

/// A course someone else has already put on this Mac: one click and it's yours too, with nothing to download.
private struct TakeCard: View {
    @EnvironmentObject var lib: Library
    let c: Course
    var body: some View {
        Button {
            lib.take(c)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Group { if let i = c.image { Picture(i) { await Art.course(i) } } else { Color(nsColor: .quaternaryLabelColor) } }
                    .frame(height: 120).saturation(0.3)
                VStack(alignment: .leading, spacing: 5) {
                    Text(c.title).font(.headline).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    Text("\(c.number ?? c.id), \(c.term)").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Label("Add to My Courses", systemImage: "plus.circle.fill").font(.callout.weight(.semibold)).foregroundStyle(
                        .tint)
                }.padding(14)
            }.frame(maxWidth: .infinity, minHeight: 236, alignment: .topLeading).panel(0).clipShape(
                RoundedRectangle(cornerRadius: 10)
            ).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Already on this Mac, so there's nothing to download")
    }
}
