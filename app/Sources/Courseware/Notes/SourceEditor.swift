import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// A plain editor for LaTeX and Markdown source.

/// A plain code editor for LaTeX or Markdown: no smart quotes or autocorrect, with commands and maths picked out in colour.
struct TexEditor: NSViewRepresentable {
    @Binding var text: String
    let fault: Int?
    var markdown = false
    func makeCoordinator() -> C { C(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), t = s.documentView as! NSTextView
        s.drawsBackground = false
        t.drawsBackground = false
        t.delegate = context.coordinator
        t.isRichText = false
        t.allowsUndo = true
        t.usesFindBar = true
        t.textContainerInset = NSSize(width: 10, height: 12)
        t.isAutomaticQuoteSubstitutionEnabled = false
        t.isAutomaticDashSubstitutionEnabled = false
        t.isAutomaticTextReplacementEnabled = false
        t.isAutomaticSpellingCorrectionEnabled = false
        t.isContinuousSpellCheckingEnabled = false
        t.font = C.font
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let t = s.documentView as! NSTextView, c = context.coordinator
        c.parent = self
        c.tint = NSColor(context.environment.theme.glow ?? context.environment.theme.accent)
        if c.size != Zoom.k {
            c.size = Zoom.k
            t.font = C.font
            c.paint(t)
        }
        if t.string != text {
            let first = t.string.isEmpty
            t.string = text
            c.paint(t)
            if first { Task { @MainActor in c.start(t) } }
        } else if c.shown != fault {
            c.paint(t)
        }
    }
    @MainActor final class C: NSObject, NSTextViewDelegate {
        static var font: NSFont { NSFont.monospacedSystemFont(ofSize: 12.5 * Zoom.k, weight: .regular) }
        var size = Zoom.k
        var parent: TexEditor, tint = NSColor.controlAccentColor, shown: Int?
        init(_ p: TexEditor) { parent = p }
        /// Opens on the notes themselves, past the lines that only set up the page.
        func start(_ t: NSTextView) {
            let r = (t.string as NSString).range(of: "% ---- page 1")
            guard r.location != NSNotFound, let l = t.layoutManager, let c = t.textContainer else { return }
            l.ensureLayout(for: c)
            let y = l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: c).minY
            t.scroll(NSPoint(x: 0, y: y))
            t.setSelectedRange(NSRange(location: NSMaxRange(r), length: 0))
        }
        func textDidChange(_ n: Notification) {
            guard let t = n.object as? NSTextView else { return }
            parent.text = t.string
            paint(t)
        }
        private static let marks: [(NSRegularExpression, Int)] = [
            ("(?m)^#{1,6} .*$", 2), ("(?<!\\\\)\\$[^$\\n]+\\$", 1), ("(?s)\\$\\$.*?\\$\\$", 1),
            ("!?\\[[^\\]\\n]*\\]\\([^)\\n]*\\)", 3), ("(?m)^\\s*([-*+]|\\d+[.)]|>)(?= )", 2),
            ("\\*\\*[^*\\n]+\\*\\*|`[^`\\n]+`", 2),
        ].map { (try! NSRegularExpression(pattern: $0), $1) }
        private static let rules: [(NSRegularExpression, Int)] = [
            ("(?<!\\\\)\\$[^$\\n]*(?<!\\\\)\\$", 1), ("(?s)(?<!\\\\)\\\\\\[.*?\\\\\\]", 1), ("\\\\[a-zA-Z]+\\*?|\\\\.", 2),
            ("(?m)(?<!\\\\)%.*$", 3),
        ].map { (try! NSRegularExpression(pattern: $0), $1) }
        func paint(_ t: NSTextView) {
            guard let s = t.textStorage else { return }
            let all = NSRange(location: 0, length: s.length), str = s.string
            shown = parent.fault
            s.beginEditing()
            s.setAttributes([.font: Self.font, .foregroundColor: NSColor.labelColor], range: all)
            for (r, k) in parent.markdown ? Self.marks : Self.rules {
                r.enumerateMatches(in: str, range: all) { m, _, _ in
                    if let m {
                        s.addAttribute(
                            .foregroundColor,
                            value: k == 1
                                ? NSColor.labelColor.blended(withFraction: 0.45, of: self.tint) ?? self.tint
                                : k == 2 ? self.tint : NSColor.tertiaryLabelColor, range: m.range)
                    }
                }
            }
            if let f = parent.fault {
                var n = 1, at = 0
                let ns = str as NSString
                while n < f, at < ns.length {
                    at = NSMaxRange(ns.lineRange(for: NSRange(location: at, length: 0)))
                    n += 1
                }
                if at < ns.length {
                    s.addAttribute(
                        .backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.28),
                        range: ns.lineRange(for: NSRange(location: at, length: 0)))
                }
            }
            s.endEditing()
            t.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor]
        }
    }
}
