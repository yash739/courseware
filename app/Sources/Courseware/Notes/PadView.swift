import AppKit
import SwiftUI

// The writing pad: pages you can write on with a tablet, trackpad or mouse.

/// One page you can write on.
final class PadPage: NSView {
    let doc: InkDoc, index: Int
    private var live: [SIMD3<Float>] = [], wet: InkStroke?, before: [InkStroke]?, erasing = false, last = CGPoint.zero
    init(_ d: InkDoc, _ i: Int) {
        doc = d
        index = i
        super.init(frame: CGRect(origin: .zero, size: d.size(i)))
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Handwriting, page \(i + 1)")
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { doc.over == nil }
    var idle = false  // markup is off: clicks go to the PDF underneath
    override func hitTest(_ p: NSPoint) -> NSView? { idle ? nil : super.hitTest(p) }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var undoManager: UndoManager? { doc.undo }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext, doc.pages.indices.contains(index) else { return }
        InkDoc.paint(
            doc.pages[index], wet, paper: doc.over == nil ? doc.paper : nil, clear: doc.over != nil, in: c, r.intersection(bounds)
        )
    }
    private var zoom: Double { abs(convert(NSSize(width: 1, height: 1), to: nil).width) }
    override func resetCursorRects() {
        guard !idle else { return }
        let pen = Pen.shared, k = zoom,
            d = pen.tool == .eraser ? 14 * k : max(4, (pen.tool == .marker ? 13 : Pen.sizes[pen.size]) * k),
            s = NSSize(width: d + 4, height: d + 4)
        let ink = pen.tool == .marker ? InkStroke.markers[pen.color] : InkStroke.inks[pen.color]
        let i = NSImage(size: s, flipped: false) { r in
            let o = NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2))
            if pen.tool == .eraser {
                NSColor.white.withAlphaComponent(0.6).setFill()
                o.fill()
                NSColor.darkGray.setStroke()
            } else {
                ink.withAlphaComponent(0.85).setFill()
                o.fill()
                NSColor.white.withAlphaComponent(0.8).setStroke()
            }
            o.lineWidth = 1
            o.stroke()
            return true
        }
        addCursorRect(visibleRect, cursor: NSCursor(image: i, hotSpot: NSPoint(x: s.width / 2, y: s.height / 2)))
    }
    private func spot(_ e: NSEvent) -> CGPoint {
        convert(e.window == nil ? window?.convertPoint(fromScreen: e.locationInWindow) ?? .zero : e.locationInWindow, from: nil)
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        NSEvent.isMouseCoalescingEnabled = false
        start(spot(e), Pen.shared.pressure(e), erase: Pen.shared.tool == .eraser || Pen.shared.flipped)
    }
    override func mouseDragged(with e: NSEvent) { move(spot(e), Pen.shared.pressure(e)) }
    override func mouseUp(with e: NSEvent) {
        NSEvent.isMouseCoalescingEnabled = true
        end()
    }
    // the pen's side button, or the right mouse button, rubs out
    override func rightMouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        start(spot(e), nil, erase: true)
    }
    override func rightMouseDragged(with e: NSEvent) { move(spot(e), nil) }
    override func rightMouseUp(with e: NSEvent) { end() }
    // the other button moves the page
    override func otherMouseDragged(with e: NSEvent) {
        guard let c = enclosingScrollView?.contentView else { return }
        let k = c.convert(NSSize(width: 1, height: 1), to: nil).width
        c.scroll(
            to: c.constrainBoundsRect(
                NSRect(
                    origin: NSPoint(x: c.bounds.minX - e.deltaX / k, y: c.bounds.minY - (c.isFlipped ? 1 : -1) * e.deltaY / k),
                    size: c.bounds.size)
            ).origin)
        enclosingScrollView?.reflectScrolledClipView(c)
    }
    override func keyDown(with e: NSEvent) {
        let pen = Pen.shared
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "p", "b": pen.tool = .pen
        case "h": pen.tool = .marker
        case "e": pen.tool = .eraser
        case "[": pen.size = max(0, pen.size - 1)
        case "]": pen.size = min(2, pen.size + 1)
        default: super.keyDown(with: e)
        }
    }

    func start(_ p: CGPoint, _ pressure: Double?, erase: Bool) {
        guard before == nil, doc.problem == nil, doc.pages.indices.contains(index) else { return }
        before = doc.pages[index]
        erasing = erase
        last = p
        live = []
        erase ? rub(p) : add(p, pressure)
    }
    func move(_ p: CGPoint, _ pressure: Double?) {
        guard before != nil else { return }
        erasing ? rub(p) : add(p, pressure)
    }
    func end() {
        guard let old = before else { return }
        before = nil
        if erasing {
            let new = kept ?? old
            kept = nil
            if new.count != old.count { doc.change(index, from: old, to: new) }
        } else if let w = wet {
            wet = nil
            live = []
            doc.change(index, from: old, to: old + [w])
            setNeedsDisplay(w.box)
        }
    }
    private func add(_ p: CGPoint, _ pressure: Double?) {
        if let q = pressure, q <= 0.002, !live.isEmpty { return }  // the pen is lifting off
        let pen = Pen.shared, b = bounds, x = Float(min(max(p.x, 1), b.width - 1)), y = Float(min(max(p.y, 1), b.height - 1))
        var w = pen.tool == .marker ? 13 : Float(Pen.sizes[pen.size] * (pressure.map { 0.4 + 1.15 * pow($0, 0.8) } ?? 1)),
            n = SIMD3(x, y, w)
        if let l = live.last {
            let k: Float = pressure == nil ? 0.55 : 0.72
            w = l.z + (w - l.z) * 0.35
            n = SIMD3(l.x + (x - l.x) * k, l.y + (y - l.y) * k, w)
            let d = n - l
            if d.x * d.x + d.y * d.y < 0.09 { return }
        }  // takes out the shake
        live.append(n)
        let s = InkStroke(marker: pen.tool == .marker, color: pen.color, pts: live)
        wet = s
        // only the newest piece of the line needs drawing
        let tail = live.suffix(5), r = CGFloat(tail.map(\.z).max() ?? 2) + 3, xs = tail.map(\.x), ys = tail.map(\.y)
        setNeedsDisplay(
            CGRect(
                x: CGFloat(xs.min()!) - r, y: CGFloat(ys.min()!) - r, width: CGFloat(xs.max()! - xs.min()!) + 2 * r,
                height: CGFloat(ys.max()! - ys.min()!) + 2 * r))
    }
    private var kept: [InkStroke]?
    private func rub(_ p: CGPoint) {
        var now = kept ?? doc.pages[index]
        let d = hypot(p.x - last.x, p.y - last.y), n = max(1, Int(d / 5))
        var gone = CGRect.null
        for i in 1...n {
            let t = Double(i) / Double(n), q = CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t)
            now.removeAll {
                if $0.touches(q, 6) {
                    gone = gone.union($0.box)
                    return true
                }
                return false
            }
        }
        last = p
        if !gone.isNull {
            kept = now
            doc.show(index, now)
            setNeedsDisplay(gone)
        }
    }
}

/// The stack of pages, one below the other.
final class PadSheet: NSView {
    let doc: InkDoc
    private(set) var sheets: [PadPage] = []
    static let edge = 14.0
    init(_ d: InkDoc) {
        doc = d
        super.init(frame: .zero)
        wantsLayer = true
        d.sheet = self
        arrange()
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    func arrange() {
        let w = InkDoc.size.width, h = InkDoc.size.height, e = Self.edge
        while sheets.count > doc.pages.count { sheets.removeLast().removeFromSuperview() }
        while sheets.count < doc.pages.count {
            let p = PadPage(doc, sheets.count)
            p.frame.origin = NSPoint(x: e, y: e + Double(sheets.count) * (h + e))
            addSubview(p)
            if !sheets.isEmpty, window != nil {
                p.alphaValue = 0
                NSAnimationContext.runAnimationGroup {
                    $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35
                    p.animator().alphaValue = 1
                }
            }
            sheets.append(p)
        }
        let s = NSSize(width: w + 2 * e, height: e + Double(sheets.count) * (h + e))
        if frame.size != s { setFrameSize(s) }
    }
    func needsRedraw() {
        arrange()
        for p in sheets { p.needsDisplay = true }
    }
}

/// Scrolls and zooms the pages, and fits them to the width until you zoom.
final class PadScroll: NSScrollView {
    var fitted = true
    override func layout() {
        super.layout()
        if fitted { fit() }
    }
    func fit() {
        fitted = true
        guard let d = documentView, d.frame.width > 0, contentSize.width > 50 else { return }
        let k = min(1.9, contentSize.width / d.frame.width)
        if abs(magnification - k) > 0.002 {
            let c = contentView.bounds.origin
            magnification = k
            contentView.scroll(to: NSPoint(x: 0, y: c.y))
            reflectScrolledClipView(contentView)
        }
    }
    override func magnify(with e: NSEvent) {
        fitted = false
        super.magnify(with: e)
    }
}

private final class Middle: NSClipView {
    override func constrainBoundsRect(_ r: NSRect) -> NSRect {
        var b = super.constrainBoundsRect(r)
        if let d = documentView, d.frame.width < b.width { b.origin.x = (d.frame.width - b.width) / 2 }
        return b
    }
}

struct PadCanvas: NSViewRepresentable {
    let doc: InkDoc
    @ObservedObject var pen = Pen.shared
    func makeNSView(context: Context) -> PadScroll {
        let s = PadScroll(), c = Middle()
        c.drawsBackground = false
        s.contentView = c
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.hasHorizontalScroller = true
        s.autohidesScrollers = true
        s.scrollerStyle = .overlay
        s.allowsMagnification = true
        s.minMagnification = 0.4
        s.maxMagnification = 6
        s.documentView = PadSheet(doc)
        return s
    }
    func updateNSView(_ s: PadScroll, context: Context) {
        for p in (s.documentView as? PadSheet)?.sheets ?? [] { s.window?.invalidateCursorRects(for: p) }
    }
    static func dismantleNSView(_ s: PadScroll, coordinator: ()) { (s.documentView as? PadSheet)?.doc.flush() }
}

/// The pad with its tools. In a lecture it's small; on the Paper Notes page it has the whole width.
struct PadPane: View {
    @EnvironmentObject var paper: Paper
    @ObservedObject var doc: InkDoc
    @ObservedObject private var pen = Pen.shared
    var small = false
    @State private var asking = false
    @EnvironmentObject var vault: Vault
    private var note: Note? { vault.notes.first { $0.path == doc.base + ".md" } }
    private var read: Bool { note.map { !$0.unread } ?? false }
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    tools
                    colors
                    sizes
                    undo
                    Spacer(minLength: 8)
                    more
                    turn(true)
                }
                HStack(spacing: 10) {
                    tools
                    colors
                    sizes
                    undo
                    Spacer(minLength: 2)
                    more
                    turn(false)
                }
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        tools
                        undo
                        Spacer(minLength: 2)
                        more
                        turn(false)
                    }
                    HStack(spacing: 14) {
                        colors
                        sizes
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if let p = doc.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
            Divider()
            PadCanvas(doc: doc).id(ObjectIdentifier(doc))
                .overlay(alignment: .center) {
                    if doc.empty {
                        Text("Write here with a pen tablet, trackpad or mouse").font(.callout).foregroundStyle(
                            .black.opacity(0.4)
                        ).allowsHitTesting(false).transition(.opacity)
                    }
                }.animation(Ease.swap, value: doc.empty)
        }
        .confirmationDialog("Turn this handwriting into text again?", isPresented: $asking) {
            Button("As Markdown") { paper.read(doc, latex: false) }
            Button("As LaTeX") { paper.read(doc, latex: true) }
        } message: {
            Text("The text will be made again from your pages. Anything you changed in it by hand will be lost.")
        }
    }
    private var tools: some View { PenTools() }
    private var colors: some View { PenColors() }
    private var sizes: some View { PenSizes() }
    private var undo: some View { UndoButtons(doc: doc) }
    private var more: some View {
        Menu("Paper", systemImage: "ellipsis") {
            Picker("Paper", selection: $doc.paper) { ForEach(["Ruled", "Grid", "Dots", "Blank"], id: \.self) { Text($0) } }
                .pickerStyle(.inline)
            Button("Fit to Width") { (doc.sheet?.enclosingScrollView as? PadScroll)?.fit() }
            if small { Button("Open in Notes") { paper.show(doc) } }
            Divider()
            Text(pen.seen ? "Pen pressure is working" : "No pen tablet seen yet")
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }
    @ViewBuilder private func turn(_ words: Bool) -> some View {
        let busy = paper.job != nil
        if read {
            Button("Read Again", systemImage: "text.viewfinder") { asking = true }.labelStyle(words: words).disabled(
                doc.empty || busy
            ).help("Make the text again from these pages")
        } else {
            Button("Turn into Text", systemImage: "text.viewfinder") {
                if Paper.installed {
                    paper.read(doc)
                } else {
                    paper.show(doc)
                    paper.setUp()
                }
            }.labelStyle(words: words).buttonStyle(.glassProminent).disabled(doc.empty || busy).help(
                Paper.installed
                    ? "Typeset these pages as \(UserDefaults.standard.bool(forKey: "readLatex") ? "LaTeX" : "Markdown"). You can change which in Reading Settings."
                    : "Needs a one-time download of about 2.8 GB")
        }
    }
}

private extension View {
    @ViewBuilder func labelStyle(words: Bool) -> some View {
        if words { labelStyle(.titleAndIcon) } else { labelStyle(.iconOnly) }
    }
}

/// The tools, shared by the writing pad and marking up PDFs.
struct PickButton: View {
    @Environment(\.theme) private var theme
    let icon, name: String, on: Bool, act: () -> Void
    init(_ i: String, _ n: String, _ on: Bool, _ act: @escaping () -> Void) {
        icon = i
        name = n
        self.on = on
        self.act = act
    }
    var body: some View {
        Button(name, systemImage: icon, action: act).labelStyle(.iconOnly).buttonStyle(.plain).frame(width: 30, height: 26)
            .contentShape(Rectangle()).background(theme.accent.opacity(on ? 0.3 : 0), in: RoundedRectangle(cornerRadius: 7))
            .animation(Ease.swap, value: on).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PenTools: View {
    @ObservedObject private var pen = Pen.shared
    var body: some View {
        HStack(spacing: 2) {
            PickButton("pencil.tip", "Pen", pen.tool == .pen) { pen.tool = .pen }.help("Pen (P)")
            PickButton("highlighter", "Highlighter", pen.tool == .marker) { pen.tool = .marker }.help("Highlighter (H)")
            PickButton("eraser", "Eraser", pen.tool == .eraser) { pen.tool = .eraser }.help(
                "Eraser (E), or hold the pen's side button")
        }
    }
}

struct PenColors: View {
    @ObservedObject private var pen = Pen.shared
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<4) { i in
                let c = Color(nsColor: pen.tool == .marker ? InkStroke.markers[i] : InkStroke.inks[i]),
                    name = pen.tool == .marker ? ["Yellow", "Blue", "Pink", "Green"][i] : ["Black", "Blue", "Red", "Green"][i]
                Button {
                    pen.color = i
                    if pen.tool == .eraser { pen.tool = .pen }
                } label: {
                    Circle().fill(c).overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1) }.frame(
                        width: 16, height: 16
                    ).padding(3).overlay {
                        Circle().strokeBorder(theme.glow ?? theme.accent, lineWidth: 2).opacity(pen.color == i ? 1 : 0)
                    }.frame(width: 26, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(
                    pen.color == i ? .isSelected : [])
            }
        }.animation(Ease.swap, value: pen.color)
    }
}

struct PenSizes: View {
    @ObservedObject private var pen = Pen.shared
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3) { i in
                Button {
                    pen.size = i
                } label: {
                    Circle().fill(.primary).frame(width: [4.0, 7, 11][i], height: [4.0, 7, 11][i]).frame(width: 26, height: 26)
                        .contentShape(Rectangle()).background(
                            theme.accent.opacity(pen.size == i ? 0.3 : 0), in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help(["Fine", "Medium", "Thick"][i]).accessibilityLabel(["Fine", "Medium", "Thick"][i])
            }
        }.disabled(pen.tool != .pen).opacity(pen.tool == .pen ? 1 : 0.35).animation(Ease.swap, value: pen.size)
    }
}

struct UndoButtons: View {
    @ObservedObject var doc: InkDoc
    var body: some View {
        HStack(spacing: 2) {
            PickButton("arrow.uturn.backward", "Undo", false) { doc.undo.undo() }.disabled(!doc.undo.canUndo).help("Undo (⌘Z)")
            PickButton("arrow.uturn.forward", "Redo", false) { doc.undo.redo() }.disabled(!doc.undo.canRedo).help("Redo (⇧⌘Z)")
        }
    }
}
