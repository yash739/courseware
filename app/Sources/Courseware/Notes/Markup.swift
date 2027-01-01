import PDFKit
import SwiftUI

// Writing on PDFs: the same ink as the writing pad, laid over each page. MIT's files are never touched; the marks are kept in the
// vault's `Marked PDFs` folder, and "Save Marked Copy" makes a PDF with the ink in it.

@MainActor final class Markup: NSObject, ObservableObject, @preconcurrency PDFPageOverlayViewProvider {
    @Published var on = false {
        didSet {
            for p in live.values {
                p.idle = !on
                p.window?.invalidateCursorRects(for: p)
            }
            if !on { doc?.flush() }
        }
    }
    @Published private(set) var doc: InkDoc?
    @Published private(set) var stale: [Int] = []  // pages whose text has changed beneath the ink
    private weak var text: PDFDocument?
    private var watching = false
    private var live: [Int: PadPage] = [:], file = "", name = ""
    nonisolated static let folder = "Marked PDFs"
    /// Gets ready for a PDF that has just opened, bringing back earlier marks. Called before the view is given the document.
    /// A note's own PDF, which can change under the ink each time it's recompiled.
    func attach(_ v: PDFView, _ d: PDFDocument, note n: Note) {
        attach(v, d, file: "", name: n.title, place: n.marks)
        text = d
        watching = true
        stale = (0..<(doc?.pages.count ?? 0)).filter { moved($0) }
    }
    func attach(_ v: PDFView, _ d: PDFDocument, file f: String, name n: String, place at: URL? = nil) {
        watching = false
        stale = []
        Tour.mark = self
        doc?.flush()
        live = [:]
        file = f
        name = n
        doc = InkDoc(
            marks: at ?? Self.place(f, n),
            over: (0..<d.pageCount).map { i in d.page(at: i).map { $0.bounds(for: .cropBox).size } ?? InkDoc.size })  // before any rotation: PDFKit turns the ink along with the page
        doc?.redraw = { [weak self] i in self?.live[i]?.needsDisplay = true }
        doc?.inked = { [weak self] i in self?.remember(i) }
        v.pageOverlayViewProvider = self
    }
    // The words beneath a page's ink, and a little around it. If most of them are different after a recompile, the ink may be out of date.
    private func words(_ i: Int) -> String {
        guard let t = text, let p = t.page(at: i), let d = doc, d.pages.indices.contains(i) else { return "" }
        let b = d.pages[i].reduce(CGRect.null) { $0.union($1.box) }, page = p.bounds(for: .cropBox)
        guard !b.isNull else { return "" }
        return p.selection(for: CGRect(x: 0, y: page.maxY - b.maxY - 14, width: page.width, height: b.height + 28))?.string ?? ""
    }
    private func remember(_ i: Int) {
        guard watching, let d = doc, !stale.contains(i) || d.pages[i].isEmpty else { return }
        d.under["\(i)"] = d.pages[i].isEmpty ? nil : words(i)
        stale.removeAll { $0 == i && d.pages[i].isEmpty }
    }
    private func moved(_ i: Int) -> Bool {
        guard let d = doc, !d.pages[i].isEmpty else { return false }
        if i >= (text?.pageCount ?? 0) { return d.under["\(i)"] != "" }
        guard let was = d.under["\(i)"] else {
            remember(i)
            return false
        }
        return Self.differ(was, words(i))
    }
    nonisolated static func differ(_ a: String, _ b: String) -> Bool {
        let
            w = { (s: String) in
                s.lowercased().split { !$0.isLetter && !$0.isNumber }.reduce(into: [Substring: Int]()) { $0[$1, default: 0] += 1 }
            }, x = w(a), y = w(b), all = max(x.values.reduce(0, +), y.values.reduce(0, +))
        guard all > 0 else { return false }
        return Double(x.reduce(0) { $0 + min($1.value, y[$1.key] ?? 0) }) / Double(all) < 0.7
    }
    /// The warning has been ticked: the ink is fine where it is, as of this version.
    func accept() {
        guard let d = doc else { return }
        for i in stale { d.under["\(i)"] = i < (text?.pageCount ?? 0) ? words(i) : "" }
        withAnimation(Ease.swap) { stale = [] }
        d.keep()
        d.flush()
    }
    func redraw(_ i: Int) { live[i]?.needsDisplay = true }
    func wipe() {
        guard let d = doc else { return }
        for i in stale {
            let old = d.pages[i]
            d.change(i, from: old, to: [])
            live[i]?.needsDisplay = true
        }
        withAnimation(Ease.swap) { stale = [] }
    }
    /// The same name in two courses is kept apart by a short code made from the file's place.
    static func place(_ f: String, _ n: String) -> URL {
        var h: UInt64 = 5381
        for b in f.utf8 { h = h &* 33 &+ UInt64(b) }
        return Vault.url("\(folder)/\(Vault.safe(n)) \(String(h % 46_656, radix: 36)).ink")
    }
    func pdfView(_ v: PDFView, overlayViewFor p: PDFPage) -> NSView? {
        guard let doc, let i = v.document?.index(for: p), i < doc.pages.count else { return nil }
        if let l = live[i] { return l }
        let l = PadPage(doc, i)
        l.idle = !on
        live[i] = l
        return l
    }
    func pdfView(_ v: PDFView, willEndDisplayingOverlayView o: NSView, for p: PDFPage) {
        if let i = v.document?.index(for: p) { live[i] = nil }
    }
    func close() { doc?.flush() }

    /// A copy of the PDF with the ink drawn in.
    func export(_ source: URL) {
        guard let doc else { return }
        doc.flush()
        let s = NSSavePanel()
        s.allowedContentTypes = [.pdf]
        s.nameFieldStringValue = name + " (marked).pdf"
        guard s.runModal() == .OK, let to = s.url else { return }
        let pages = doc.pages
        Task {
            let ok = await Task.detached(priority: .userInitiated) { Self.burn(source, pages, to) }.value
            if ok {
                NSWorkspace.shared.activateFileViewerSelecting([to])
            } else {
                let a = NSAlert()
                a.messageText = "The marked copy couldn't be saved"
                a.runModal()
            }
        }
    }
    nonisolated static func burn(_ source: URL, _ ink: [[InkStroke]], _ to: URL) -> Bool {
        guard let d = PDFDocument(url: source), let c = CGContext(to as CFURL, mediaBox: nil, nil) else { return false }
        for i in 0..<d.pageCount {
            guard let p = d.page(at: i) else { continue }
            let b = p.bounds(for: .cropBox), s = p.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
            var box = CGRect(origin: .zero, size: s)
            c.beginPage(mediaBox: &box)
            c.saveGState()
            p.draw(with: .cropBox, to: c)
            c.restoreGState()
            if ink.indices.contains(i) {
                c.concatenate(p.transform(for: .cropBox))
                c.translateBy(x: b.minX, y: b.maxY)
                c.scaleBy(x: 1, y: -1)
                InkDoc.paint(ink[i], nil, paper: nil, clear: true, in: c, CGRect(origin: .zero, size: b.size))
            }
            c.endPage()
        }
        c.closePDF()
        return true
    }
}

/// The pen button beside a document, and the tools it brings out.
struct MarkButton: View {
    @ObservedObject var mark: Markup
    var body: some View {
        Toggle(isOn: $mark.on.animation(Ease.swap)) { Label("Mark Up", systemImage: "pencil.tip.crop.circle") }.toggleStyle(
            .button
        ).labelStyle(.iconOnly).help("Write on this PDF (⇧⌘M)").keyboardShortcut("m", modifiers: [.command, .shift])
    }
}
struct MarkBar: View {
    @ObservedObject var mark: Markup
    let source: URL
    var body: some View {
        if mark.on, let d = mark.doc {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        PenTools()
                        PenColors()
                        PenSizes()
                        UndoButtons(doc: d)
                        Spacer(minLength: 4)
                        save(d)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            PenTools()
                            UndoButtons(doc: d)
                            Spacer(minLength: 2)
                            save(d)
                        }
                        HStack(spacing: 12) {
                            PenColors()
                            PenSizes()
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            PenTools()
                            UndoButtons(doc: d)
                        }
                        PenColors()
                        HStack(spacing: 6) {
                            PenSizes()
                            save(d)
                        }
                    }
                }.padding(.horizontal, 10).padding(.vertical, 6)
                if let p = d.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
                Divider()
            }.transition(.move(edge: .top).combined(with: .opacity))
        }
    }
    private func save(_ d: InkDoc) -> some View { MarkSave(doc: d) { mark.export(source) } }
}
private struct MarkSave: View {
    @ObservedObject var doc: InkDoc
    let act: () -> Void
    var body: some View {
        Button("Save Marked Copy", systemImage: "square.and.arrow.down", action: act).labelStyle(.iconOnly).disabled(doc.empty)
            .help("Save a PDF with your marks in it")
    }
}

/// Shown over a note's PDF when a recompile has changed what's beneath the ink. Ticking it away means the ink is fine as it is.
struct StaleInk: View {
    @ObservedObject var mark: Markup
    var body: some View {
        if !mark.stale.isEmpty {
            let p = mark.stale.map { String($0 + 1) }, many = p.count > 1
            let say = HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(
                    "The text under your ink on page\(many ? "s" : "") \(p.formatted(.list(type: .and))) changed in the last recompile, so those marks may be out of date."
                ).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            let act = HStack(spacing: 8) {
                Button("Clear \(many ? "Those Pages" : "That Page")") { mark.wipe() }.help(
                    "Removes the ink there. You can undo it")
                Button("Still Fine", systemImage: "checkmark") { mark.accept() }.buttonStyle(.glassProminent).help(
                    "Keep the ink where it is and stop warning about this change")
            }.fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    say.frame(minWidth: 380, alignment: .leading)
                    Spacer(minLength: 4)
                    act
                }
                VStack(alignment: .leading, spacing: 8) {
                    say
                    act
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9).background(
                .orange.opacity(0.15)
            ).transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
