import PDFKit
import SwiftUI

// Panes you can resize. The divider has a strip of its own between the panes, so nothing underneath fights it for the cursor, and a
// handle that shows itself when you come near. While you drag, PDFs stretch what they've already drawn, and redraw once when you let go.

@MainActor enum PaneDrag {
    static let ended = Notification.Name("PaneDragEnded")
    private(set) static var live = false
    static func begin() { live = true }
    static func end() {
        live = false
        NotificationCenter.default.post(name: ended, object: nil)
    }
}

/// The part you hold. A plain AppKit view, so the cursor and the drag are never in doubt.
final class GripView: NSView {
    var tall = true, moved: (Double) -> Void = { _ in }, began: () -> Void = {}, done: () -> Void = {}, reset: () -> Void = {},
        near: (Bool) -> Void = { _ in }
    private var from: NSPoint?
    private var cursor: NSCursor { tall ? .columnResize : .rowResize }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }
    override func cursorUpdate(with e: NSEvent) { cursor.set() }
    override func mouseMoved(with e: NSEvent) { cursor.set() }
    override func mouseEntered(with e: NSEvent) {
        cursor.set()
        near(true)
    }
    override func mouseExited(with e: NSEvent) { if from == nil { near(false) } }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 {
            reset()
            return
        }
        from = e.locationInWindow
        PaneDrag.begin()
        began()
        near(true)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let f = from else { return }
        cursor.set()
        moved(tall ? e.locationInWindow.x - f.x : f.y - e.locationInWindow.y)
    }
    override func mouseUp(with e: NSEvent) {
        guard from != nil else { return }
        from = nil
        done()
        PaneDrag.end()
        near(bounds.contains(convert(e.locationInWindow, from: nil)))
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .splitter }
}
struct Grip: NSViewRepresentable {
    var tall = true
    var near: (Bool) -> Void = { _ in }
    let began: () -> Void, moved: (Double) -> Void, done: () -> Void, reset: () -> Void
    func makeNSView(context: Context) -> GripView {
        let v = GripView()
        set(v)
        return v
    }
    func updateNSView(_ v: GripView, context: Context) { set(v) }
    private func set(_ v: GripView) {
        v.tall = tall
        v.near = near
        v.began = began
        v.moved = moved
        v.done = done
        v.reset = reset
    }
}
/// A divider with its strip, its line and its handle.
struct Divide: View {
    @Environment(\.theme) private var theme
    var tall = true
    let began: () -> Void, moved: (Double) -> Void, done: () -> Void, reset: () -> Void
    static let width = 11.0
    @State private var near = false
    var body: some View {
        ZStack {
            Color(nsColor: .separatorColor).frame(width: tall ? 1 : nil, height: tall ? nil : 1)
            Capsule().fill(near ? (theme.glow ?? theme.accent) : Color.secondary.opacity(0.45)).frame(
                width: tall ? (near ? 5 : 4) : (near ? 54 : 36), height: tall ? (near ? 54 : 36) : (near ? 5 : 4))
            Grip(
                tall: tall, near: { n in withAnimation(Ease.swap) { near = n } }, began: began, moved: moved, done: done,
                reset: reset)
        }.frame(width: tall ? Self.width : nil, height: tall ? nil : Self.width).help(
            "Drag to resize. Double-click to put it back")
    }
}

struct Split<A: View, B: View>: View {
    @AppStorage private var kept: Double
    @State private var drag: Double?
    @State private var start = 0.0
    private let first, minA, minB: Double, a: A, b: B
    init(_ key: String, at f: Double, _ minA: Double, _ minB: Double, @ViewBuilder a: () -> A, @ViewBuilder b: () -> B) {
        _kept = AppStorage(wrappedValue: f, "split-" + key)
        first = f
        self.minA = minA
        self.minB = minB
        self.a = a()
        self.b = b()
    }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - Divide.width, x = min(max(drag ?? kept * w, minA), max(w - minB, minA)).rounded()
            HStack(spacing: 0) {
                a.frame(width: x).clipped()
                Divide(
                    began: { start = x }, moved: { drag = min(max(start + $0, minA), max(w - minB, minA)) },
                    done: {
                        if let d = drag { kept = d / max(w, 1) }
                        drag = nil
                    }, reset: { withAnimation(Ease.swap) { kept = first } })
                b.frame(maxWidth: .infinity).clipped()
            }
        }
    }
}

/// Makes the sidebar's edge as easy to hold as the other dividers.
struct SidebarGrip: View {
    @State private var box = Box()
    final class Box {
        weak var view: NSView?
        var start = 0.0
    }
    private var split: NSSplitView? {
        var v = box.view
        while let u = v {
            if let s = u as? NSSplitView, s.isVertical { return s }
            v = u.superview
        }
        return nil
    }
    var body: some View {
        Grip(
            began: { box.start = Double(split?.arrangedSubviews.first?.frame.width ?? 290) },
            moved: { split?.setPosition(min(420, max(230, box.start + $0)), ofDividerAt: 0) }, done: {},
            reset: { split?.setPosition(290, ofDividerAt: 0) }
        ).background(Finder(box: box)).frame(width: 9)
    }
    private struct Finder: NSViewRepresentable {
        let box: Box
        func makeNSView(context: Context) -> NSView {
            let v = NSView()
            box.view = v
            return v
        }
        func updateNSView(_ v: NSView, context: Context) { box.view = v }
    }
}

/// Holds a PDF and keeps it smooth while its pane or window is being resized.
final class PDFStage: NSView {
    let pdf = PDFView()
    private var settled = CGSize.zero, token: NSObjectProtocol?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        addSubview(pdf)
        token = NotificationCenter.default.addObserver(forName: PaneDrag.ended, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    override func layout() {
        super.layout()
        let s = bounds.size
        guard s.width > 1, s.height > 1 else { return }
        guard PaneDrag.live || inLiveResize, settled.width > 1, pdf.autoScales, pdf.document != nil else {
            return settle()
        }
        let k = s.width / settled.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = CATransform3DMakeScale(k, k, 1)
        pdf.frame = CGRect(x: 0, y: 0, width: settled.width, height: s.height / k)
        CATransaction.commit()
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        settle()
    }
    private func settle() {
        let s = bounds.size
        guard s.width > 1, s.height > 1 else { return }
        layer?.sublayerTransform = CATransform3DIdentity
        guard pdf.frame != bounds || settled != s else { return }
        // keep the same line at the top
        let at = settled.width > 1 ? pdf.currentDestination : nil, auto = pdf.autoScales
        pdf.frame = bounds
        settled = s
        if auto { pdf.autoScales = true }
        if let at, pdf.document != nil {
            pdf.layoutDocumentView()
            pdf.go(to: at)
        }
    }
}
