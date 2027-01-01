import AppKit
import SwiftUI

// The writing pad: ink from a drawing tablet (Huion, Wacom and so on, through the tablet's own driver), a trackpad or a mouse.
// Strokes are kept as lines, not pixels, so they stay sharp at any size. They live beside the note as `<Title>.ink`,
// with a PDF of the pages for Obsidian and for the reader that turns them into LaTeX.

/// One stroke. Each point is x, y and the width of the ink there, in page points. It never changes once made, so any thread can draw it.
final class InkStroke: Codable, @unchecked Sendable {
    let marker: Bool, color: Int, pts: [SIMD3<Float>], path: CGPath, box: CGRect
    static let inks: [NSColor] = [0x1B1D22, 0x1F4FD1, 0xD22F2F, 0x15803D].map(hex),
        markers: [NSColor] = [0xFFD84A, 0x7CC4FF, 0xFF9EC0, 0x93E08A].map(hex)
    private static func hex(_ v: Int) -> NSColor {
        NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
    }
    init(marker: Bool, color: Int, pts: [SIMD3<Float>]) {
        self.marker = marker
        self.color = min(max(color, 0), 3)
        self.pts = pts
        path = Self.outline(pts, marker)
        box = path.isEmpty ? .null : path.boundingBoxOfPath.insetBy(dx: -1, dy: -1)
    }
    enum Key: String, CodingKey { case m, c, p }
    convenience init(from d: Decoder) throws {
        let k = try d.container(keyedBy: Key.self), v = try k.decode([Int].self, forKey: .p)
        self.init(
            marker: try k.decodeIfPresent(Bool.self, forKey: .m) ?? false, color: try k.decode(Int.self, forKey: .c),
            pts: stride(from: 0, to: v.count - 2, by: 3).map { (i: Int) -> SIMD3<Float> in
                let x = Float(v[i]), y = Float(v[i + 1]), z = Float(v[i + 2])
                return SIMD3<Float>(x, y, z) / 20
            })
    }
    func encode(to e: Encoder) throws {
        var k = e.container(keyedBy: Key.self)
        if marker { try k.encode(true, forKey: .m) }
        try k.encode(color, forKey: .c)
        let flat: [Int] = pts.flatMap { (q: SIMD3<Float>) -> [Int] in
            let r = (q * 20).rounded(.toNearestOrAwayFromZero)
            return [Int(r.x), Int(r.y), Int(r.z)]
        }
        try k.encode(flat, forKey: .p)
    }

    /// The shape of the ink: a smooth curve through the points, as wide at each as the pen was pressed.
    private static func outline(_ p: [SIMD3<Float>], _ marker: Bool) -> CGPath {
        let out = CGMutablePath()
        guard let first = p.first, let last = p.last else { return out }
        func pt(_ v: SIMD3<Float>) -> CGPoint { CGPoint(x: Double(v.x), y: Double(v.y)) }
        var s = [first]
        func add(_ v: SIMD3<Float>) {
            let d = v - s[s.count - 1]
            if d.x * d.x + d.y * d.y > 0.0025 { s.append(v) }
        }
        if p.count > 2 {
            var a = (first + p[1]) / 2
            add(a)
            for i in 1..<p.count - 1 {
                let b = (p[i] + p[i + 1]) / 2, d = b - a, n = max(1, min(10, Int((d.x * d.x + d.y * d.y).squareRoot() / 1.1) + 1))
                for k in 1...n {
                    let t = Float(k) / Float(n), u = 1 - t
                    add(a * (u * u) + p[i] * (2 * u * t) + b * (t * t))
                }
                a = b
            }
        }
        add(last)
        if marker {
            let line = CGMutablePath()
            line.addLines(between: s.count > 1 ? s.map(pt) : [pt(first), CGPoint(x: Double(first.x) + 0.1, y: Double(first.y))])
            return line.copy(strokingWithWidth: Double(first.z), lineCap: .round, lineJoin: .round, miterLimit: 2)
        }
        // every piece goes round the same way, so where pieces overlap the ink stays solid
        func dot(_ v: SIMD3<Float>) {
            let r = Double(v.z) / 2
            out.move(to: CGPoint(x: Double(v.x) + r, y: Double(v.y)))
            out.addArc(center: pt(v), radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            out.closeSubpath()
        }
        dot(first)
        guard s.count > 1 else { return out }
        dot(last)
        func way(_ i: Int) -> SIMD2<Float> {
            let d = s[i + 1] - s[i], l = (d.x * d.x + d.y * d.y).squareRoot()
            return SIMD2(d.x / l, d.y / l)
        }
        func side(_ i: Int) -> (CGPoint, CGPoint) {
            let a = way(max(0, i - 1)), b = way(min(s.count - 2, i))
            var t = a + b
            let l = (t.x * t.x + t.y * t.y).squareRoot()
            t = l < 0.2 ? b : t / l
            let r = s[i].z / 2
            return (
                CGPoint(x: Double(s[i].x - t.y * r), y: Double(s[i].y + t.x * r)),
                CGPoint(x: Double(s[i].x + t.y * r), y: Double(s[i].y - t.x * r))
            )
        }
        var q = side(0)
        for i in 1..<s.count {
            let n = side(i), c = [q.0, q.1, n.1, n.0],
                area = (0..<4).reduce(0.0) { $0 + c[$1].x * c[($1 + 1) % 4].y - c[($1 + 1) % 4].x * c[$1].y }
            out.addLines(between: area > 0 ? c : c.reversed())
            out.closeSubpath()
            if i < s.count - 1 {
                let a = way(i - 1), b = way(i)
                if a.x * b.x + a.y * b.y < 0.75 { dot(s[i]) }
            }
            q = n
        }
        return out
    }
    func touches(_ p: CGPoint, _ r: Double) -> Bool {
        guard box.insetBy(dx: -r, dy: -r).contains(p) else { return false }
        let x = Float(p.x), y = Float(p.y)
        var a = pts[0]
        for b in pts {
            let d = b - a, l = d.x * d.x + d.y * d.y, t = l > 0 ? min(1, max(0, ((x - a.x) * d.x + (y - a.y) * d.y) / l)) : 0,
                u = a.x + d.x * t - x, v = a.y + d.y * t - y, k = Float(r) + b.z / 2
            if u * u + v * v < k * k { return true }
            a = b
        }
        return false
    }
}

/// What's in your hand. Shared by every pad, and remembered.
@MainActor final class Pen: ObservableObject {
    enum Tool: String { case pen, marker, eraser }
    static let shared = Pen()
    static let sizes = [1.1, 1.8, 3.0]
    @Published var tool = Tool.pen
    @Published var color: Int { didSet { UserDefaults.standard.set(color, forKey: "penColor") } }
    @Published var size: Int { didSet { UserDefaults.standard.set(size, forKey: "penSize") } }
    @Published private(set) var seen = false  // a pen that reports its pressure
    private(set) var flipped = false  // the eraser end of the pen is down
    private init() {
        color = UserDefaults.standard.integer(forKey: "penColor")
        size = UserDefaults.standard.object(forKey: "penSize") as? Int ?? 1
        NSEvent.addLocalMonitorForEvents(matching: [.tabletProximity, .tabletPoint]) { [weak self] e in
            MainActor.assumeIsolated { self?.near(e) }
            return e
        }
    }
    func near(_ e: NSEvent) {
        if e.type == .tabletProximity {
            flipped = e.isEnteringProximity && e.pointingDeviceType == .eraser
            if !seen { seen = true }
        }
    }
    /// How hard the pen is pressed, 0 to 1, or nil for a mouse or trackpad.
    func pressure(_ e: NSEvent) -> Double? {
        guard e.type == .tabletPoint || e.subtype == .tabletPoint else { return nil }
        if !seen { seen = true }
        return Double(e.pressure)
    }
}

/// The pages of one handwritten note, with undo and saving.
@MainActor final class InkDoc: ObservableObject {
    struct File: Codable, Sendable {
        var version = 1, paper: String, pages: [[InkStroke]]
        var under: [String: String]?
    }  // under: the words beneath the ink on each page
    nonisolated static let size = CGSize(width: 595, height: 842)
    let base: String
    let lesson: String?  // where it lives in the vault, without an ending
    var title: String { (base as NSString).lastPathComponent }
    let over: [CGSize]?  // marks on a PDF: the sizes of its pages
    private let place: URL?
    var under: [String: String] = [:]
    func keep() { save() }
    func size(_ i: Int) -> CGSize { over.map { $0.indices.contains(i) ? $0[i] : Self.size } ?? Self.size }
    @Published private(set) var pages: [[InkStroke]] = [[]]
    @Published private(set) var empty = true
    @Published var paper = UserDefaults.standard.string(forKey: "penPaper") ?? "Ruled" {
        didSet {
            if paper != oldValue, ready {
                UserDefaults.standard.set(paper, forKey: "penPaper")
                sheet?.needsRedraw()
                save()
            }
        }
    }
    @Published private(set) var problem: String?
    let undo = UndoManager()
    weak var sheet: PadSheet?
    var redraw: ((Int) -> Void)?, inked: ((Int) -> Void)?
    var saved: (() -> Void)?  // the first ink on a new note gives it its page in the vault
    private var ready = false, dirty = false, late: Task<Void, Never>?
    nonisolated private static let disk = DispatchQueue(label: "ink", qos: .userInitiated)
    init(_ base: String, lesson: String?) {
        self.base = base
        self.lesson = lesson
        over = nil
        place = nil
        let u = file
        if let d = try? Data(contentsOf: u) {
            if let f = try? JSONDecoder().decode(File.self, from: d) {
                pages = f.pages.isEmpty ? [[]] : f.pages
                paper = f.paper
            } else {
                problem = "This handwriting couldn't be opened, so the pad is read-only."
            }
        }
        if pages.last?.isEmpty == false { pages.append([]) }
        empty = pages.allSatisfy(\.isEmpty)
        ready = true
    }
    /// Marks on a PDF. The PDF itself is never changed; the ink is kept in the vault.
    init(marks: URL, over sizes: [CGSize]) {
        base = ""
        lesson = nil
        over = sizes
        place = marks
        pages = Array(repeating: [], count: sizes.count)  // ink on pages the PDF no longer has is kept, out of sight
        if let d = try? Data(contentsOf: marks) {
            if let f = try? JSONDecoder().decode(File.self, from: d) {
                pages += Array(repeating: [], count: max(0, f.pages.count - pages.count))
                for (i, p) in f.pages.enumerated() { pages[i] = p }
                under = f.under ?? [:]
            } else {
                problem = "The marks on this PDF couldn't be opened, so you can't add more."
            }
        }
        empty = pages.allSatisfy(\.isEmpty)
        ready = true
    }
    private var file: URL { place ?? Vault.url(base + ".ink") }
    /// Replaces a page's strokes; undoing puts the old ones back.
    func change(_ i: Int, from old: [InkStroke], to new: [InkStroke]) {
        guard pages.indices.contains(i) else { return }
        pages[i] = new
        if over == nil, i == pages.count - 1, !new.isEmpty { pages.append([]) }
        undo.registerUndo(withTarget: self) { d in
            MainActor.assumeIsolated {
                d.change(i, from: new, to: old)
                d.sheet?.needsRedraw()
                d.redraw?(i)
            }
        }
        inked?(i)
        let e = pages.allSatisfy(\.isEmpty)
        if e != empty { empty = e }
        sheet?.arrange()
        save()
    }
    /// Shows a page partway through rubbing out; the change is recorded when the pen lifts.
    func show(_ i: Int, _ s: [InkStroke]) { pages[i] = s }
    private func save() {
        dirty = true
        late?.cancel()
        late = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { write(false) }
        }
    }
    private func write(_ now: Bool) {
        late?.cancel()
        guard dirty else { return }
        dirty = false
        var p = pages
        while p.count > 1, p.last?.isEmpty == true { p.removeLast() }
        let f = File(paper: paper, pages: p, under: under.isEmpty ? nil : under), u = file, plain = over == nil,
            pdf = Vault.url(base + " (original).pdf"), fresh = !FileManager.default.fileExists(atPath: u.path)
        let work: @Sendable () -> Bool = {
            do {
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(f).write(to: u, options: .atomic)
                if plain { Self.pdf(f).map { try? $0.write(to: pdf, options: .atomic) } }
                return true
            } catch { return false }
        }
        if now {
            if !Self.disk.sync(execute: work) { failed() }
            if fresh { saved?() }
        } else {
            Self.disk.async {
                let ok = work()
                Task { @MainActor [weak self] in if !ok { self?.failed() } else if fresh { self?.saved?() } }
            }
        }
    }
    private func failed() {
        dirty = true
        problem = "Your handwriting couldn't be saved. Check that the disk isn't full."
    }
    func flush() { write(true) }
    /// Puts an empty pad on disk straight away, for a note made on purpose.
    func start() {
        dirty = true
        write(true)
    }
    func drop() {
        late?.cancel()
        dirty = false
    }  // the note was thrown away: don't bring it back

    nonisolated static func paint(
        _ strokes: [InkStroke], _ live: InkStroke?, paper: String?, clear: Bool = false, in c: CGContext, _ r: CGRect
    ) {
        if !clear {
            c.setFillColor(.white)
            c.fill(r)
        }
        if let paper, paper != "Blank" {
            c.setFillColor(NSColor(srgbRed: 0.45, green: 0.58, blue: 0.8, alpha: paper == "Dots" ? 0.55 : 0.3).cgColor)
            let gap = paper == "Ruled" ? 26.0 : 17.0, top = paper == "Ruled" ? 64.0 : gap
            for y in stride(from: top, to: size.height - 8, by: gap) where y > r.minY - 2 && y < r.maxY + 2 {
                if paper == "Dots" {
                    for x in stride(from: gap, to: size.width - 4, by: gap) where x > r.minX - 2 && x < r.maxX + 2 {
                        c.fillEllipse(in: CGRect(x: x - 0.7, y: y - 0.7, width: 1.4, height: 1.4))
                    }
                } else {
                    c.fill(CGRect(x: 0, y: y, width: size.width, height: 0.6))
                }
            }
            if paper == "Grid" {
                for x in stride(from: gap, to: size.width - 4, by: gap) {
                    c.fill(CGRect(x: x, y: 0, width: 0.6, height: size.height))
                }
            }
        }
        c.setBlendMode(.multiply)
        for s in strokes + (live.map { [$0] } ?? []) where s.marker && s.box.intersects(r) {
            c.setFillColor(InkStroke.markers[s.color].withAlphaComponent(clear ? 0.42 : 0.55).cgColor)
            c.addPath(s.path)
            c.fillPath()
        }
        c.setBlendMode(.normal)
        for s in strokes + (live.map { [$0] } ?? []) where !s.marker && s.box.intersects(r) {
            c.setFillColor(InkStroke.inks[s.color].cgColor)
            c.addPath(s.path)
            c.fillPath()
        }
    }
    nonisolated private static func pdf(_ f: File) -> Data? {
        let d = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let to = CGDataConsumer(data: d), let c = CGContext(consumer: to, mediaBox: &box, nil) else { return nil }
        for p in f.pages {
            c.beginPDFPage(nil)
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            paint(p, nil, paper: f.paper, in: c, box)
            c.endPDFPage()
        }
        c.closePDF()
        return d as Data
    }
    /// A picture of each written page for the reader: dark ink on white, without the lines of the paper or any highlighting.
    nonisolated static func pictures(_ pages: [[InkStroke]], _ dir: URL) -> [String] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let k = 2.8
        return pages.enumerated().compactMap { i, all in
            let p = all.filter { !$0.marker }
            guard !p.isEmpty else { return nil }
            let ink = p.reduce(CGRect.null) { $0.union($1.box) }, top = max(0, ink.minY - 30),
                h = min(size.height, ink.maxY + 30) - top
            guard
                let c = CGContext(
                    data: nil, width: Int(size.width * k), height: Int(h * k), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            c.translateBy(x: 0, y: Double(c.height))
            c.scaleBy(x: k, y: -k)
            c.translateBy(x: 0, y: -top)
            paint(
                p.map { InkStroke(marker: false, color: 0, pts: $0.pts) }, nil, paper: nil, in: c,
                CGRect(x: 0, y: top, width: size.width, height: h))
            let u = dir.appendingPathComponent(String(format: "%04d.png", i))
            guard let m = c.makeImage(), let d = NSBitmapImageRep(cgImage: m).representation(using: .png, properties: [:]),
                (try? d.write(to: u)) != nil
            else { return nil }
            return u.path
        }
    }
}
