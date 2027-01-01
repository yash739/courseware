import AppKit
import SwiftUI

// The writing pad: ink from a drawing tablet (Huion, Wacom and so on, through the tablet's own driver), a trackpad or a mouse.
// Strokes are kept as lines, not pixels, so they stay sharp at any size. They live beside the note as `<Title>.ink`,
// with a PDF of the pages for Obsidian and for the reader that turns them into LaTeX.

/// One stroke. Each point is x, y and the width of the ink there, in page points. It never changes once made, so any thread can draw it.
final class InkStroke: Codable, @unchecked Sendable {
    let marker: Bool, color: Int, pts: [SIMD3<Float>], path: CGPath, box: CGRect
    static let inks: [NSColor] = [0x1B1D22, 0x1F4FD1, 0xD22F2F, 0x15803D].map(hex), markers: [NSColor] = [0xFFD84A, 0x7CC4FF, 0xFF9EC0, 0x93E08A].map(hex)
    private static func hex(_ v: Int) -> NSColor { NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1) }
    init(marker: Bool, color: Int, pts: [SIMD3<Float>]) { self.marker = marker; self.color = min(max(color, 0), 3); self.pts = pts; path = Self.outline(pts, marker); box = path.isEmpty ? .null : path.boundingBoxOfPath.insetBy(dx: -1, dy: -1) }
    enum Key: String, CodingKey { case m, c, p }
    convenience init(from d: Decoder) throws {
        let k = try d.container(keyedBy: Key.self), v = try k.decode([Int].self, forKey: .p)
        self.init(marker: try k.decodeIfPresent(Bool.self, forKey: .m) ?? false, color: try k.decode(Int.self, forKey: .c), pts: stride(from: 0, to: v.count - 2, by: 3).map { SIMD3(Float(v[$0]), Float(v[$0 + 1]), Float(v[$0 + 2])) / 20 })
    }
    func encode(to e: Encoder) throws { var k = e.container(keyedBy: Key.self); if marker { try k.encode(true, forKey: .m) }; try k.encode(color, forKey: .c); try k.encode(pts.flatMap { [Int(($0.x * 20).rounded()), Int(($0.y * 20).rounded()), Int(($0.z * 20).rounded())] }, forKey: .p) }

    /// The shape of the ink: a smooth curve through the points, as wide at each as the pen was pressed.
    private static func outline(_ p: [SIMD3<Float>], _ marker: Bool) -> CGPath {
        let out = CGMutablePath(); guard let first = p.first, let last = p.last else { return out }
        func pt(_ v: SIMD3<Float>) -> CGPoint { CGPoint(x: Double(v.x), y: Double(v.y)) }
        var s = [first]
        func add(_ v: SIMD3<Float>) { let d = v - s[s.count - 1]; if d.x * d.x + d.y * d.y > 0.0025 { s.append(v) } }
        if p.count > 2 {
            var a = (first + p[1]) / 2; add(a)
            for i in 1..<p.count - 1 {
                let b = (p[i] + p[i + 1]) / 2, d = b - a, n = max(1, min(10, Int((d.x * d.x + d.y * d.y).squareRoot() / 1.1) + 1))
                for k in 1...n { let t = Float(k) / Float(n), u = 1 - t; add(a * (u * u) + p[i] * (2 * u * t) + b * (t * t)) }
                a = b
            }
        }
        add(last)
        if marker { let line = CGMutablePath(); line.addLines(between: s.count > 1 ? s.map(pt) : [pt(first), CGPoint(x: Double(first.x) + 0.1, y: Double(first.y))]); return line.copy(strokingWithWidth: Double(first.z), lineCap: .round, lineJoin: .round, miterLimit: 2) }
        // every piece goes round the same way, so where pieces overlap the ink stays solid
        func dot(_ v: SIMD3<Float>) { let r = Double(v.z) / 2; out.move(to: CGPoint(x: Double(v.x) + r, y: Double(v.y))); out.addArc(center: pt(v), radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false); out.closeSubpath() }
        dot(first); guard s.count > 1 else { return out }; dot(last)
        func way(_ i: Int) -> SIMD2<Float> { let d = s[i + 1] - s[i], l = (d.x * d.x + d.y * d.y).squareRoot(); return SIMD2(d.x / l, d.y / l) }
        func side(_ i: Int) -> (CGPoint, CGPoint) {
            let a = way(max(0, i - 1)), b = way(min(s.count - 2, i)); var t = a + b; let l = (t.x * t.x + t.y * t.y).squareRoot(); t = l < 0.2 ? b : t / l; let r = s[i].z / 2
            return (CGPoint(x: Double(s[i].x - t.y * r), y: Double(s[i].y + t.x * r)), CGPoint(x: Double(s[i].x + t.y * r), y: Double(s[i].y - t.x * r)))
        }
        var q = side(0)
        for i in 1..<s.count {
            let n = side(i), c = [q.0, q.1, n.1, n.0], area = (0..<4).reduce(0.0) { $0 + c[$1].x * c[($1 + 1) % 4].y - c[($1 + 1) % 4].x * c[$1].y }
            out.addLines(between: area > 0 ? c : c.reversed()); out.closeSubpath()
            if i < s.count - 1 { let a = way(i - 1), b = way(i); if a.x * b.x + a.y * b.y < 0.75 { dot(s[i]) } }
            q = n
        }
        return out
    }
    func touches(_ p: CGPoint, _ r: Double) -> Bool {
        guard box.insetBy(dx: -r, dy: -r).contains(p) else { return false }; let x = Float(p.x), y = Float(p.y); var a = pts[0]
        for b in pts { let d = b - a, l = d.x * d.x + d.y * d.y, t = l > 0 ? min(1, max(0, ((x - a.x) * d.x + (y - a.y) * d.y) / l)) : 0, u = a.x + d.x * t - x, v = a.y + d.y * t - y, k = Float(r) + b.z / 2; if u * u + v * v < k * k { return true }; a = b }
        return false
    }
}

/// What's in your hand. Shared by every pad, and remembered.
@MainActor final class Pen: ObservableObject {
    enum Tool: String { case pen, marker, eraser }
    static let shared = Pen(); static let sizes = [1.1, 1.8, 3.0]
    @Published var tool = Tool.pen
    @Published var color: Int { didSet { UserDefaults.standard.set(color, forKey: "penColor") } }
    @Published var size: Int { didSet { UserDefaults.standard.set(size, forKey: "penSize") } }
    @Published private(set) var seen = false                 // a pen that reports its pressure
    private(set) var flipped = false                         // the eraser end of the pen is down
    private init() {
        color = UserDefaults.standard.integer(forKey: "penColor"); size = UserDefaults.standard.object(forKey: "penSize") as? Int ?? 1
        NSEvent.addLocalMonitorForEvents(matching: [.tabletProximity, .tabletPoint]) { [weak self] e in MainActor.assumeIsolated { self?.near(e) }; return e }
    }
    func near(_ e: NSEvent) { if e.type == .tabletProximity { flipped = e.isEnteringProximity && e.pointingDeviceType == .eraser; if !seen { seen = true } } }
    /// How hard the pen is pressed, 0 to 1, or nil for a mouse or trackpad.
    func pressure(_ e: NSEvent) -> Double? { guard e.type == .tabletPoint || e.subtype == .tabletPoint else { return nil }; if !seen { seen = true }; return Double(e.pressure) }
}

/// The pages of one handwritten note, with undo and saving.
@MainActor final class InkDoc: ObservableObject {
    struct File: Codable, Sendable { var version = 1, paper: String, pages: [[InkStroke]]; var under: [String: String]? }      // under: the words beneath the ink on each page
    nonisolated static let size = CGSize(width: 595, height: 842)
    let base: String; let lesson: String?                    // where it lives in the vault, without an ending
    var title: String { (base as NSString).lastPathComponent }
    let over: [CGSize]?                                      // marks on a PDF: the sizes of its pages
    private let place: URL?
    var under: [String: String] = [:]
    func keep() { save() }
    func size(_ i: Int) -> CGSize { over.map { $0.indices.contains(i) ? $0[i] : Self.size } ?? Self.size }
    @Published private(set) var pages: [[InkStroke]] = [[]]
    @Published private(set) var empty = true
    @Published var paper = UserDefaults.standard.string(forKey: "penPaper") ?? "Ruled" { didSet { if paper != oldValue, ready { UserDefaults.standard.set(paper, forKey: "penPaper"); sheet?.needsRedraw(); save() } } }
    @Published private(set) var problem: String?
    let undo = UndoManager(); weak var sheet: PadSheet?
    var redraw: ((Int) -> Void)?, inked: ((Int) -> Void)?
    var saved: (() -> Void)?                                 // the first ink on a new note gives it its page in the vault
    private var ready = false, dirty = false, late: Task<Void, Never>?
    nonisolated private static let disk = DispatchQueue(label: "ink", qos: .userInitiated)
    init(_ base: String, lesson: String?) {
        self.base = base; self.lesson = lesson; over = nil; place = nil; let u = file
        if let d = try? Data(contentsOf: u) { if let f = try? JSONDecoder().decode(File.self, from: d) { pages = f.pages.isEmpty ? [[]] : f.pages; paper = f.paper } else { problem = "This handwriting couldn't be opened, so the pad is read-only." } }
        if pages.last?.isEmpty == false { pages.append([]) }; empty = pages.allSatisfy(\.isEmpty); ready = true
    }
    /// Marks on a PDF. The PDF itself is never changed; the ink is kept in the vault.
    init(marks: URL, over sizes: [CGSize]) {
        base = ""; lesson = nil; over = sizes; place = marks; pages = Array(repeating: [], count: sizes.count)      // ink on pages the PDF no longer has is kept, out of sight
        if let d = try? Data(contentsOf: marks) { if let f = try? JSONDecoder().decode(File.self, from: d) { pages += Array(repeating: [], count: max(0, f.pages.count - pages.count)); for (i, p) in f.pages.enumerated() { pages[i] = p }; under = f.under ?? [:] } else { problem = "The marks on this PDF couldn't be opened, so you can't add more." } }
        empty = pages.allSatisfy(\.isEmpty); ready = true
    }
    private var file: URL { place ?? Vault.url(base + ".ink") }
    /// Replaces a page's strokes; undoing puts the old ones back.
    func change(_ i: Int, from old: [InkStroke], to new: [InkStroke]) {
        guard pages.indices.contains(i) else { return }; pages[i] = new; if over == nil, i == pages.count - 1, !new.isEmpty { pages.append([]) }
        undo.registerUndo(withTarget: self) { d in MainActor.assumeIsolated { d.change(i, from: new, to: old); d.sheet?.needsRedraw(); d.redraw?(i) } }
        inked?(i); let e = pages.allSatisfy(\.isEmpty); if e != empty { empty = e }; sheet?.arrange(); save()
    }
    /// Shows a page partway through rubbing out; the change is recorded when the pen lifts.
    func show(_ i: Int, _ s: [InkStroke]) { pages[i] = s }
    private func save() { dirty = true; late?.cancel(); late = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { write(false) } } }
    private func write(_ now: Bool) {
        late?.cancel(); guard dirty else { return }; dirty = false; var p = pages; while p.count > 1, p.last?.isEmpty == true { p.removeLast() }
        let f = File(paper: paper, pages: p, under: under.isEmpty ? nil : under), u = file, plain = over == nil, pdf = Vault.url(base + " (original).pdf"), fresh = !FileManager.default.fileExists(atPath: u.path)
        let work: @Sendable () -> Bool = { do { try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONEncoder().encode(f).write(to: u, options: .atomic); if plain { Self.pdf(f).map { try? $0.write(to: pdf, options: .atomic) } }; return true } catch { return false } }
        if now { if !Self.disk.sync(execute: work) { failed() }; if fresh { saved?() } } else { Self.disk.async { let ok = work(); Task { @MainActor [weak self] in if !ok { self?.failed() } else if fresh { self?.saved?() } } } }
    }
    private func failed() { dirty = true; problem = "Your handwriting couldn't be saved. Check that the disk isn't full." }
    func flush() { write(true) }
    /// Puts an empty pad on disk straight away, for a note made on purpose.
    func start() { dirty = true; write(true) }
    func drop() { late?.cancel(); dirty = false }            // the note was thrown away: don't bring it back

    nonisolated static func paint(_ strokes: [InkStroke], _ live: InkStroke?, paper: String?, clear: Bool = false, in c: CGContext, _ r: CGRect) {
        if !clear { c.setFillColor(.white); c.fill(r) }
        if let paper, paper != "Blank" {
            c.setFillColor(NSColor(srgbRed: 0.45, green: 0.58, blue: 0.8, alpha: paper == "Dots" ? 0.55 : 0.3).cgColor); let gap = paper == "Ruled" ? 26.0 : 17.0, top = paper == "Ruled" ? 64.0 : gap
            for y in stride(from: top, to: size.height - 8, by: gap) where y > r.minY - 2 && y < r.maxY + 2 { if paper == "Dots" { for x in stride(from: gap, to: size.width - 4, by: gap) where x > r.minX - 2 && x < r.maxX + 2 { c.fillEllipse(in: CGRect(x: x - 0.7, y: y - 0.7, width: 1.4, height: 1.4)) } } else { c.fill(CGRect(x: 0, y: y, width: size.width, height: 0.6)) } }
            if paper == "Grid" { for x in stride(from: gap, to: size.width - 4, by: gap) { c.fill(CGRect(x: x, y: 0, width: 0.6, height: size.height)) } }
        }
        c.setBlendMode(.multiply); for s in strokes + (live.map { [$0] } ?? []) where s.marker && s.box.intersects(r) { c.setFillColor(InkStroke.markers[s.color].withAlphaComponent(clear ? 0.42 : 0.55).cgColor); c.addPath(s.path); c.fillPath() }
        c.setBlendMode(.normal); for s in strokes + (live.map { [$0] } ?? []) where !s.marker && s.box.intersects(r) { c.setFillColor(InkStroke.inks[s.color].cgColor); c.addPath(s.path); c.fillPath() }
    }
    nonisolated private static func pdf(_ f: File) -> Data? {
        let d = NSMutableData(); var box = CGRect(origin: .zero, size: size); guard let to = CGDataConsumer(data: d), let c = CGContext(consumer: to, mediaBox: &box, nil) else { return nil }
        for p in f.pages { c.beginPDFPage(nil); c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1); paint(p, nil, paper: f.paper, in: c, box); c.endPDFPage() }; c.closePDF(); return d as Data
    }
    /// A picture of each written page for the reader: dark ink on white, without the lines of the paper or any highlighting.
    nonisolated static func pictures(_ pages: [[InkStroke]], _ dir: URL) -> [String] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let k = 2.8
        return pages.enumerated().compactMap { i, all in
            let p = all.filter { !$0.marker }; guard !p.isEmpty else { return nil }; let ink = p.reduce(CGRect.null) { $0.union($1.box) }, top = max(0, ink.minY - 30), h = min(size.height, ink.maxY + 30) - top
            guard let c = CGContext(data: nil, width: Int(size.width * k), height: Int(h * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.translateBy(x: 0, y: Double(c.height)); c.scaleBy(x: k, y: -k); c.translateBy(x: 0, y: -top); paint(p.map { InkStroke(marker: false, color: 0, pts: $0.pts) }, nil, paper: nil, in: c, CGRect(x: 0, y: top, width: size.width, height: h))
            let u = dir.appendingPathComponent(String(format: "%04d.png", i)); guard let m = c.makeImage(), let d = NSBitmapImageRep(cgImage: m).representation(using: .png, properties: [:]), (try? d.write(to: u)) != nil else { return nil }; return u.path
        }
    }
}

/// One page you can write on.
final class PadPage: NSView {
    let doc: InkDoc, index: Int
    private var live: [SIMD3<Float>] = [], wet: InkStroke?, before: [InkStroke]?, erasing = false, last = CGPoint.zero
    init(_ d: InkDoc, _ i: Int) { doc = d; index = i; super.init(frame: CGRect(origin: .zero, size: d.size(i))); wantsLayer = true; clipsToBounds = true; layerContentsRedrawPolicy = .onSetNeedsDisplay; setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("Handwriting, page \(i + 1)") }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { doc.over == nil }
    var idle = false                                         // markup is off: clicks go to the PDF underneath
    override func hitTest(_ p: NSPoint) -> NSView? { idle ? nil : super.hitTest(p) }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var undoManager: UndoManager? { doc.undo }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) { guard let c = NSGraphicsContext.current?.cgContext, doc.pages.indices.contains(index) else { return }; InkDoc.paint(doc.pages[index], wet, paper: doc.over == nil ? doc.paper : nil, clear: doc.over != nil, in: c, r.intersection(bounds)) }
    private var zoom: Double { abs(convert(NSSize(width: 1, height: 1), to: nil).width) }
    override func resetCursorRects() {
        guard !idle else { return }; let pen = Pen.shared, k = zoom, d = pen.tool == .eraser ? 14 * k : max(4, (pen.tool == .marker ? 13 : Pen.sizes[pen.size]) * k), s = NSSize(width: d + 4, height: d + 4)
        let ink = pen.tool == .marker ? InkStroke.markers[pen.color] : InkStroke.inks[pen.color]
        let i = NSImage(size: s, flipped: false) { r in let o = NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)); if pen.tool == .eraser { NSColor.white.withAlphaComponent(0.6).setFill(); o.fill(); NSColor.darkGray.setStroke() } else { ink.withAlphaComponent(0.85).setFill(); o.fill(); NSColor.white.withAlphaComponent(0.8).setStroke() }; o.lineWidth = 1; o.stroke(); return true }
        addCursorRect(visibleRect, cursor: NSCursor(image: i, hotSpot: NSPoint(x: s.width / 2, y: s.height / 2)))
    }
    private func spot(_ e: NSEvent) -> CGPoint { convert(e.window == nil ? window?.convertPoint(fromScreen: e.locationInWindow) ?? .zero : e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); NSEvent.isMouseCoalescingEnabled = false; start(spot(e), Pen.shared.pressure(e), erase: Pen.shared.tool == .eraser || Pen.shared.flipped) }
    override func mouseDragged(with e: NSEvent) { move(spot(e), Pen.shared.pressure(e)) }
    override func mouseUp(with e: NSEvent) { NSEvent.isMouseCoalescingEnabled = true; end() }
    // the pen's side button, or the right mouse button, rubs out
    override func rightMouseDown(with e: NSEvent) { window?.makeFirstResponder(self); start(spot(e), nil, erase: true) }
    override func rightMouseDragged(with e: NSEvent) { move(spot(e), nil) }
    override func rightMouseUp(with e: NSEvent) { end() }
    // the other button moves the page
    override func otherMouseDragged(with e: NSEvent) { guard let c = enclosingScrollView?.contentView else { return }; let k = c.convert(NSSize(width: 1, height: 1), to: nil).width; c.scroll(to: c.constrainBoundsRect(NSRect(origin: NSPoint(x: c.bounds.minX - e.deltaX / k, y: c.bounds.minY - (c.isFlipped ? 1 : -1) * e.deltaY / k), size: c.bounds.size)).origin); enclosingScrollView?.reflectScrolledClipView(c) }
    override func keyDown(with e: NSEvent) {
        let pen = Pen.shared; guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() { case "p", "b": pen.tool = .pen; case "h": pen.tool = .marker; case "e": pen.tool = .eraser; case "[": pen.size = max(0, pen.size - 1); case "]": pen.size = min(2, pen.size + 1); default: super.keyDown(with: e) }
    }

    func start(_ p: CGPoint, _ pressure: Double?, erase: Bool) { guard before == nil, doc.problem == nil, doc.pages.indices.contains(index) else { return }; before = doc.pages[index]; erasing = erase; last = p; live = []; erase ? rub(p) : add(p, pressure) }
    func move(_ p: CGPoint, _ pressure: Double?) { guard before != nil else { return }; erasing ? rub(p) : add(p, pressure) }
    func end() {
        guard let old = before else { return }; before = nil
        if erasing { let new = kept ?? old; kept = nil; if new.count != old.count { doc.change(index, from: old, to: new) } }
        else if let w = wet { wet = nil; live = []; doc.change(index, from: old, to: old + [w]); setNeedsDisplay(w.box) }
    }
    private func add(_ p: CGPoint, _ pressure: Double?) {
        if let q = pressure, q <= 0.002, !live.isEmpty { return }     // the pen is lifting off
        let pen = Pen.shared, b = bounds, x = Float(min(max(p.x, 1), b.width - 1)), y = Float(min(max(p.y, 1), b.height - 1))
        var w = pen.tool == .marker ? 13 : Float(Pen.sizes[pen.size] * (pressure.map { 0.4 + 1.15 * pow($0, 0.8) } ?? 1)), n = SIMD3(x, y, w)
        if let l = live.last { let k: Float = pressure == nil ? 0.55 : 0.72; w = l.z + (w - l.z) * 0.35; n = SIMD3(l.x + (x - l.x) * k, l.y + (y - l.y) * k, w); let d = n - l; if d.x * d.x + d.y * d.y < 0.09 { return } }     // takes out the shake
        live.append(n); let s = InkStroke(marker: pen.tool == .marker, color: pen.color, pts: live); wet = s
        // only the newest piece of the line needs drawing
        let tail = live.suffix(5), r = CGFloat(tail.map(\.z).max() ?? 2) + 3, xs = tail.map(\.x), ys = tail.map(\.y); setNeedsDisplay(CGRect(x: CGFloat(xs.min()!) - r, y: CGFloat(ys.min()!) - r, width: CGFloat(xs.max()! - xs.min()!) + 2 * r, height: CGFloat(ys.max()! - ys.min()!) + 2 * r))
    }
    private var kept: [InkStroke]?
    private func rub(_ p: CGPoint) {
        var now = kept ?? doc.pages[index]; let d = hypot(p.x - last.x, p.y - last.y), n = max(1, Int(d / 5)); var gone = CGRect.null
        for i in 1...n { let t = Double(i) / Double(n), q = CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t); now.removeAll { if $0.touches(q, 6) { gone = gone.union($0.box); return true }; return false } }
        last = p; if !gone.isNull { kept = now; doc.show(index, now); setNeedsDisplay(gone) }
    }
}

/// The stack of pages, one below the other.
final class PadSheet: NSView {
    let doc: InkDoc; private(set) var sheets: [PadPage] = []; static let edge = 14.0
    init(_ d: InkDoc) { doc = d; super.init(frame: .zero); wantsLayer = true; d.sheet = self; arrange() }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    func arrange() {
        let w = InkDoc.size.width, h = InkDoc.size.height, e = Self.edge
        while sheets.count > doc.pages.count { sheets.removeLast().removeFromSuperview() }
        while sheets.count < doc.pages.count { let p = PadPage(doc, sheets.count); p.frame.origin = NSPoint(x: e, y: e + Double(sheets.count) * (h + e)); addSubview(p); if !sheets.isEmpty, window != nil { p.alphaValue = 0; NSAnimationContext.runAnimationGroup { $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35; p.animator().alphaValue = 1 } }; sheets.append(p) }
        let s = NSSize(width: w + 2 * e, height: e + Double(sheets.count) * (h + e)); if frame.size != s { setFrameSize(s) }
    }
    func needsRedraw() { arrange(); for p in sheets { p.needsDisplay = true } }
}
/// Scrolls and zooms the pages, and fits them to the width until you zoom.
final class PadScroll: NSScrollView {
    var fitted = true
    override func layout() { super.layout(); if fitted { fit() } }
    func fit() { fitted = true; guard let d = documentView, d.frame.width > 0, contentSize.width > 50 else { return }; let k = min(1.9, contentSize.width / d.frame.width); if abs(magnification - k) > 0.002 { let c = contentView.bounds.origin; magnification = k; contentView.scroll(to: NSPoint(x: 0, y: c.y)); reflectScrolledClipView(contentView) } }
    override func magnify(with e: NSEvent) { fitted = false; super.magnify(with: e) }
}
private final class Middle: NSClipView { override func constrainBoundsRect(_ r: NSRect) -> NSRect { var b = super.constrainBoundsRect(r); if let d = documentView, d.frame.width < b.width { b.origin.x = (d.frame.width - b.width) / 2 }; return b } }

struct PadCanvas: NSViewRepresentable {
    let doc: InkDoc
    @ObservedObject var pen = Pen.shared
    func makeNSView(context: Context) -> PadScroll {
        let s = PadScroll(), c = Middle(); c.drawsBackground = false; s.contentView = c; s.drawsBackground = false; s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay; s.allowsMagnification = true; s.minMagnification = 0.4; s.maxMagnification = 6; s.documentView = PadSheet(doc); return s
    }
    func updateNSView(_ s: PadScroll, context: Context) { for p in (s.documentView as? PadSheet)?.sheets ?? [] { s.window?.invalidateCursorRects(for: p) } }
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
                HStack(spacing: 14) { tools; colors; sizes; undo; Spacer(minLength: 8); more; turn(true) }
                HStack(spacing: 10) { tools; colors; sizes; undo; Spacer(minLength: 2); more; turn(false) }
                VStack(alignment: .leading, spacing: 7) { HStack(spacing: 10) { tools; undo; Spacer(minLength: 2); more; turn(false) }; HStack(spacing: 14) { colors; sizes } }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if let p = doc.problem { Label(p, systemImage: "exclamationmark.triangle").font(.callout).padding(8) }
            Divider()
            PadCanvas(doc: doc).id(ObjectIdentifier(doc))
                .overlay(alignment: .center) { if doc.empty { Text("Write here with a pen tablet, trackpad or mouse").font(.callout).foregroundStyle(.black.opacity(0.4)).allowsHitTesting(false).transition(.opacity) } }.animation(Ease.swap, value: doc.empty)
        }
        .confirmationDialog("Turn this handwriting into text again?", isPresented: $asking) { Button("As Markdown") { paper.read(doc, latex: false) }; Button("As LaTeX") { paper.read(doc, latex: true) } } message: { Text("The text will be made again from your pages. Anything you changed in it by hand will be lost.") }
    }
    private var tools: some View { PenTools() }
    private var colors: some View { PenColors() }
    private var sizes: some View { PenSizes() }
    private var undo: some View { UndoButtons(doc: doc) }
    private var more: some View {
        Menu("Paper", systemImage: "ellipsis") {
            Picker("Paper", selection: $doc.paper) { ForEach(["Ruled", "Grid", "Dots", "Blank"], id: \.self) { Text($0) } }.pickerStyle(.inline)
            Button("Fit to Width") { (doc.sheet?.enclosingScrollView as? PadScroll)?.fit() }; if small { Button("Open in Notes") { paper.show(doc) } }
            Divider(); Text(pen.seen ? "Pen pressure is working" : "No pen tablet seen yet")
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }
    @ViewBuilder private func turn(_ words: Bool) -> some View {
        let busy = paper.job != nil
        if read { Button("Read Again", systemImage: "text.viewfinder") { asking = true }.labelStyle(words: words).disabled(doc.empty || busy).help("Make the text again from these pages") }
        else { Button("Turn into Text", systemImage: "text.viewfinder") { if Paper.installed { paper.read(doc) } else { paper.show(doc); paper.setUp() } }.labelStyle(words: words).buttonStyle(.glassProminent).disabled(doc.empty || busy).help(Paper.installed ? "Typeset these pages as \(UserDefaults.standard.bool(forKey: "readLatex") ? "LaTeX" : "Markdown"). You can change which in Reading Settings." : "Needs a one-time download of about 2.8 GB") }
    }
}
private extension View { @ViewBuilder func labelStyle(words: Bool) -> some View { if words { labelStyle(.titleAndIcon) } else { labelStyle(.iconOnly) } } }

/// The tools, shared by the writing pad and marking up PDFs.
struct PickButton: View {
    @Environment(\.theme) private var theme
    let icon, name: String, on: Bool, act: () -> Void
    init(_ i: String, _ n: String, _ on: Bool, _ act: @escaping () -> Void) { icon = i; name = n; self.on = on; self.act = act }
    var body: some View {
        Button(name, systemImage: icon, action: act).labelStyle(.iconOnly).buttonStyle(.plain).frame(width: 30, height: 26).contentShape(Rectangle()).background(theme.accent.opacity(on ? 0.3 : 0), in: RoundedRectangle(cornerRadius: 7)).animation(Ease.swap, value: on).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct PenTools: View { @ObservedObject private var pen = Pen.shared; var body: some View { HStack(spacing: 2) { PickButton("pencil.tip", "Pen", pen.tool == .pen) { pen.tool = .pen }.help("Pen (P)"); PickButton("highlighter", "Highlighter", pen.tool == .marker) { pen.tool = .marker }.help("Highlighter (H)"); PickButton("eraser", "Eraser", pen.tool == .eraser) { pen.tool = .eraser }.help("Eraser (E), or hold the pen's side button") } } }
struct PenColors: View { @ObservedObject private var pen = Pen.shared; @Environment(\.theme) private var theme; var body: some View { HStack(spacing: 4) { ForEach(0..<4) { i in let c = Color(nsColor: pen.tool == .marker ? InkStroke.markers[i] : InkStroke.inks[i]), name = pen.tool == .marker ? ["Yellow", "Blue", "Pink", "Green"][i] : ["Black", "Blue", "Red", "Green"][i]
            Button { pen.color = i; if pen.tool == .eraser { pen.tool = .pen } } label: { Circle().fill(c).overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1) }.frame(width: 16, height: 16).padding(3).overlay { Circle().strokeBorder(theme.glow ?? theme.accent, lineWidth: 2).opacity(pen.color == i ? 1 : 0) }.frame(width: 26, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(pen.color == i ? .isSelected : []) } }.animation(Ease.swap, value: pen.color) } }
struct PenSizes: View { @ObservedObject private var pen = Pen.shared; @Environment(\.theme) private var theme; var body: some View { HStack(spacing: 2) { ForEach(0..<3) { i in Button { pen.size = i } label: { Circle().fill(.primary).frame(width: [4.0, 7, 11][i], height: [4.0, 7, 11][i]).frame(width: 26, height: 26).contentShape(Rectangle()).background(theme.accent.opacity(pen.size == i ? 0.3 : 0), in: RoundedRectangle(cornerRadius: 7)) }.buttonStyle(.plain).help(["Fine", "Medium", "Thick"][i]).accessibilityLabel(["Fine", "Medium", "Thick"][i]) } }.disabled(pen.tool != .pen).opacity(pen.tool == .pen ? 1 : 0.35).animation(Ease.swap, value: pen.size) } }
struct UndoButtons: View { @ObservedObject var doc: InkDoc; var body: some View { HStack(spacing: 2) { PickButton("arrow.uturn.backward", "Undo", false) { doc.undo.undo() }.disabled(!doc.undo.canUndo).help("Undo (⌘Z)"); PickButton("arrow.uturn.forward", "Redo", false) { doc.undo.redo() }.disabled(!doc.undo.canRedo).help("Redo (⇧⌘Z)") } } }
