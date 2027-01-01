import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// A note's typeset PDF, which keeps your place when it's made again.

/// A PDF that stays where you were reading when a new version of it arrives.
struct PaperPDF: NSViewRepresentable {
    let url: URL, version: Int
    var mark: Markup?, note: Note?  // lets you write on it
    func makeCoordinator() -> C { C() }
    final class C {
        var seen = -1
        var url: URL?
        weak var mark: Markup?
    }
    private func ground(_ c: Context) -> NSColor {
        c.environment.theme.side == nil ? .underPageBackgroundColor : NSColor(c.environment.theme.page)
    }
    func makeNSView(context: Context) -> PDFStage {
        let s = PDFStage()
        s.pdf.alphaValue = 0
        return s
    }
    func updateNSView(_ s: PDFStage, context: Context) {
        let v = s.pdf
        v.backgroundColor = ground(context)
        let c = context.coordinator
        guard c.seen != version || c.url != url else { return }
        let fresh = c.url != url
        c.seen = version
        c.url = url
        c.mark = mark
        let u = url
        Task { @MainActor [weak v] in
            let d = await Task.detached(priority: .userInitiated) {
                Opened(pdf: (try? Data(contentsOf: u)).flatMap(PDFDocument.init))
            }.value
            guard let v, let d = d.pdf else { return }
            let at = fresh ? nil : v.currentDestination, n = at?.page.flatMap { v.document?.index(for: $0) }, spot = at?.point
            if let mark, let note { mark.attach(v, d, note: note) }
            v.document = d
            v.autoScales = true
            if let n, let spot, let p = d.page(at: min(n, d.pageCount - 1)) { v.go(to: PDFDestination(page: p, at: spot)) }
            if v.alphaValue == 0 {
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.3
                v.animator().alphaValue = 1
                NSAnimationContext.endGrouping()
            }
        }
    }
    static func dismantleNSView(_ s: PDFStage, coordinator: C) { coordinator.mark?.close() }
    private struct Opened: @unchecked Sendable { let pdf: PDFDocument? }
}
