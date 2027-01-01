import AVFoundation
import PDFKit
import SwiftUI

// Slides and other PDFs beside a lecture.

private struct Loaded: @unchecked Sendable { let pdf: PDFDocument? }

/// Lets the notes ask which page is showing.
final class PDFBox { weak var view: PDFView? }

struct PDFPane: NSViewRepresentable {
    let doc: Doc, page: Int, box: PDFBox
    var mark: Markup?
    let moved: (Int) -> Void
    func makeCoordinator() -> C { C() }
    func makeNSView(context: Context) -> PDFStage {
        let stage = PDFStage(), v = stage.pdf
        v.backgroundColor = ground(context)
        box.view = v
        v.alphaValue = 0
        let c = context.coordinator
        c.moved = moved
        let url = Library.file(doc.file)
        Task { @MainActor [weak v] in
            let d = await Task.detached(priority: .userInitiated) { Loaded(pdf: PDFDocument(url: url)) }.value
            guard let v else { return }
            if let p = d.pdf { mark?.attach(v, p, file: doc.file, name: doc.title) }
            v.document = d.pdf
            v.autoScales = true
            Self.show(v)
            if let p = v.document?.page(at: page) {
                v.go(to: PDFDestination(page: p, at: NSPoint(x: 0, y: p.bounds(for: .cropBox).maxY)))
                if page > 0 { c.moved?(page) }
            }
            c.token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) {
                [weak v, weak c] _ in
                MainActor.assumeIsolated { if let v, let p = v.currentPage, let i = v.document?.index(for: p) { c?.moved?(i) } }
            }
        }
        return stage
    }
    /// The page eases in once it has loaded.
    private static func show(_ v: NSView) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.3
            v.animator().alphaValue = 1
        }
    }
    private func ground(_ c: Context) -> NSColor {
        c.environment.theme.side == nil ? .underPageBackgroundColor : NSColor(c.environment.theme.page)
    }
    func updateNSView(_ s: PDFStage, context: Context) {
        let v = s.pdf
        v.backgroundColor = ground(context)
        context.coordinator.moved = moved
        context.coordinator.mark = mark
    }
    static func dismantleNSView(_ v: PDFStage, coordinator c: C) { c.mark?.close() }
    @MainActor final class C {
        var moved: ((Int) -> Void)?
        weak var mark: Markup?
        nonisolated(unsafe) var token: NSObjectProtocol?
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}
