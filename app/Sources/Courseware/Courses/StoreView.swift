import SwiftUI

// The Get More Courses page.

struct StoreView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                // the row of subjects when it fits, a menu when it doesn't: it must never push the window's contents wider
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        subjects.pickerStyle(.segmented).fixedSize()
                        Spacer(minLength: 0)
                        videos
                    }
                    HStack(spacing: 16) {
                        subjects.pickerStyle(.menu).fixedSize()
                        Spacer(minLength: 0)
                        videos
                    }
                }.controlSize(.large)
            }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let s = store.pasted {
                        HStack {
                            Text(s).lineLimit(1)
                            Spacer()
                            AddButton(slug: s)
                        }.padding(16)
                        Divider()
                    }
                    ForEach(Array(store.found.enumerated()), id: \.element.id) { i, c in
                        VStack(spacing: 0) {
                            ListingRow(c: c)
                            Divider().padding(.leading, 16)
                        }.gentle(i % 24, key: "find-\(store.batch)-\(c.slug)").id("\(store.batch)-\(c.slug)")
                    }
                    if store.found.count < store.count, !store.loading {
                        Button("Show More") { store.search(more: true) }.padding(16).frame(maxWidth: .infinity)
                    }
                    if store.loading, store.found.isEmpty {
                        ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity).gentle(6, rise: 0)
                    }
                }.frame(maxWidth: 1320).frame(maxWidth: .infinity).opacity(store.loading && !store.found.isEmpty ? 0.45 : 1)
                    .animation(Ease.swap, value: store.loading)
            }
            .overlay {
                if let p = store.problem {
                    ContentUnavailableView {
                        Label("Can't search right now", systemImage: "wifi.slash")
                    } description: {
                        Text(p)
                    } actions: {
                        Button("Try Again") { store.search() }
                    }
                } else if !store.loading, store.found.isEmpty, store.pasted == nil {
                    ContentUnavailableView.search(text: store.text)
                }
            }
        }
        .pageBar(
            "Get More Courses", store.count > 0 && !store.loading ? "\(store.count.formatted()) courses" : "MIT OpenCourseWare",
            search: "Search MIT's courses, or paste an address"
        )
        .onChange(of: lib.query, initial: true) { if store.text != lib.query { store.text = lib.query } }
        .onAppear { if store.found.isEmpty, !store.loading { store.search() } }
    }
    private var subjects: some View {
        Picker("Subject", selection: $store.subject) { ForEach(Store.subjects, id: \.0) { Text($0.0).tag($0.0) } }.labelsHidden()
    }
    private var videos: some View { Toggle("With lecture videos", isOn: $store.videos).toggleStyle(.checkbox).fixedSize() }
}

private struct ListingRow: View {
    let c: Listing
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            WebPicture(url: c.image?.url.flatMap(URL.init)).frame(width: 128, height: 80).clipShape(
                RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(c.title).font(.headline).lineLimit(2)
                Text(c.line).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(
                    (c.description ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                        .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                ).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Text(c.has.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            AddButton(slug: c.slug)
        }.padding(.horizontal, 20).padding(.vertical, 14)
    }
}

private struct AddButton: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var store: Store
    let slug: String
    /// Progress and errors need room for words; a plain button doesn't.
    private var wide: Bool {
        switch store.work[slug] {
        case .busy, .failed: !lib.courses.contains { $0.site == slug }
        default: false
        }
    }
    var body: some View {
        Group {
            if let c = lib.courses.first(where: { $0.site == slug }) {
                Button("Open") { lib.route = .course(c.id) }
            } else {
                switch store.work[slug] {
                case nil:
                    Button("Add") {
                        if let c = lib.everyones.first(where: { $0.site == slug }) { lib.take(c) } else { store.add(slug) }
                    }.buttonStyle(.glassProminent)
                case .waiting: Text("Waiting").foregroundStyle(.secondary)
                case .busy(let t, let p):
                    VStack(alignment: .trailing, spacing: 4) {
                        if let p { ProgressView(value: p) } else { ProgressView().controlSize(.small) }
                        Text(t).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                case .failed(let e):
                    VStack(alignment: .trailing, spacing: 4) {
                        Button("Try Again") { store.add(slug) }
                        Text(e).font(.caption).foregroundStyle(.red).multilineTextAlignment(.trailing)
                    }
                }
            }
        }.frame(minWidth: 64, maxWidth: 150, alignment: .trailing).fixedSize(horizontal: !wide, vertical: false)
    }
}
