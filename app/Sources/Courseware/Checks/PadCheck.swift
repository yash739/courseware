import AppKit
import PDFKit

// Writes on the pad and on PDFs with real tablet events, and checks every step.

/// Part of `--check-notes` when given `-pen strokes.json`: writes with real tablet events, as a pen tablet's driver sends them.
@MainActor func padCheck(
    _ lib: Library, _ vault: Vault, _ l: Lesson, _ strokes: String, _ ok: (String, Bool, String) -> Void,
    _ wait: (Double) async -> Void
) async {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: strokes)),
        let ink = try? JSONDecoder().decode([[[Double]]].self, from: d)
    else { return ok("strokes to write with", false, strokes) }
    let fm = FileManager.default, paper = Paper(vault)
    paper.lib = lib
    await wait(0.3)
    let pen = Pen.shared
    pen.tool = .pen
    pen.color = 1
    pen.size = 1
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    func event(_ t: CGEventType, _ p: NSPoint, _ v: PadPage, _ pressure: Double?) -> NSEvent {
        let at = w.convertPoint(toScreen: v.convert(p, to: nil)),
            e = CGEvent(
                mouseEventSource: nil, mouseType: t,
                mouseCursorPosition: CGPoint(x: at.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - at.y),
                mouseButton: t == .rightMouseDown || t == .rightMouseDragged || t == .rightMouseUp ? .right : .left)!
        if let pressure {
            e.setIntegerValueField(.mouseEventSubtype, value: 1)
            e.setDoubleValueField(.mouseEventPressure, value: pressure)
            e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        }
        return NSEvent(cgEvent: e)!
    }
    func write(_ s: [[Double]], _ v: PadPage, tablet: Bool = true) {
        let pt = { (q: [Double]) in NSPoint(x: q[0], y: q[1]) }
        v.mouseDown(with: event(.leftMouseDown, pt(s[0]), v, tablet ? s[0][2] : nil))
        for q in s.dropFirst() { v.mouseDragged(with: event(.leftMouseDragged, pt(q), v, tablet ? q[2] : nil)) }
        v.mouseUp(with: event(.leftMouseUp, pt(s.last!), v, tablet ? 0 : nil))
    }
    let doc = paper.ink(lesson: l), sheet = PadSheet(doc), scroll = PadScroll(frame: w.contentView!.bounds)
    scroll.allowsMagnification = true
    scroll.documentView = sheet
    w.contentView!.addSubview(scroll)
    scroll.layoutSubtreeIfNeeded()
    let page = sheet.sheets[0]
    ok("nothing is kept until there's ink", !fm.fileExists(atPath: Vault.url(doc.base + ".ink").path), "")
    let e = event(.leftMouseDown, NSPoint(x: 100, y: 100), page, 0.42)
    ok(
        "a tablet's pressure arrives", e.subtype == .tabletPoint && abs(Double(e.pressure) - 0.42) < 0.01,
        "\(e.subtype) \(e.pressure)")
    let t0 = CFAbsoluteTimeGetCurrent()
    for s in ink { write(s, page) }
    let per = (CFAbsoluteTimeGetCurrent() - t0) / Double(ink.reduce(0) { $0 + $1.count }) * 1000
    ok("every stroke lands", doc.pages[0].count == ink.count && pen.seen, "\(doc.pages[0].count) of \(ink.count)")
    ok("it keeps up with the pen", per < 1.5, "")
    print(String(format: "       %.2f ms for each pen report, with %d strokes on the page", per, ink.count))
    let near = doc.pages[0][0].pts[0], want = ink[0][0]
    ok(
        "ink appears under the pen", abs(Double(near.x) - want[0]) < 0.6 && abs(Double(near.y) - want[1]) < 0.6,
        "\(near) for \(want)")
    write((0..<30).map { [300 + Double($0) * 4, 600, 0.08] }, page)
    write((0..<30).map { [300 + Double($0) * 4, 640, 0.95] }, page)
    let all = doc.pages[0], soft = all[all.count - 2], hard = all[all.count - 1]
    ok("pressing harder makes a thicker line", hard.pts[20].z > soft.pts[20].z * 2, "\(soft.pts[20].z) \(hard.pts[20].z)")
    write((0..<20).map { [300 + Double($0) * 4, 680, 0] }, page, tablet: false)
    ok("a mouse or trackpad writes too", doc.pages[0].count == all.count + 1 && doc.pages[0].last!.pts.count > 5, "")
    ok("a fresh page waits below", doc.pages.count == 2 && doc.pages[1].isEmpty && sheet.sheets.count == 2, "")
    doc.undo.undo()
    ok("undo takes back the last stroke", doc.pages[0].count <= all.count, "\(doc.pages[0].count)")
    while doc.pages[0].count > ink.count, doc.undo.canUndo { doc.undo.undo() }
    doc.undo.redo()
    let n = doc.pages[0].count
    ok("redo brings it back", n > ink.count || n == ink.count + 3, "\(n)")
    while doc.undo.canRedo { doc.undo.redo() }
    let before = doc.pages[0].count
    page.rightMouseDown(with: event(.rightMouseDown, NSPoint(x: 350, y: 590), page, nil))
    page.rightMouseDragged(with: event(.rightMouseDragged, NSPoint(x: 350, y: 690), page, nil))
    page.rightMouseUp(with: event(.rightMouseUp, NSPoint(x: 350, y: 690), page, nil))
    ok(
        "the side button rubs out what it crosses, and only that",
        before - doc.pages[0].count == 3 && doc.pages[0].count == ink.count, "\(before) to \(doc.pages[0].count)")
    pen.tool = .marker
    write([[60, 145, 0.5], [180, 145, 0.5], [320, 145, 0.5]], page)
    pen.tool = .pen
    doc.flush()
    await wait(0.6)
    vault.reindex()
    await wait(0.6)
    let again = InkDoc(doc.base, lesson: l.id)
    ok(
        "it's all there when reopened",
        again.pages[0].count == ink.count + 1 && again.pages[0].last?.marker == true
            && abs(again.pages[0][5].pts[0].x - doc.pages[0][5].pts[0].x) < 0.06, "\(again.pages[0].count)")
    let found = { vault.notes.first { $0.path == doc.base + ".md" } }, note = found()
    ok(
        "it's a note like any other, with its course, a PDF and a page for Obsidian",
        note?.written == true && note?.unread == true && note?.own == true && note?.lesson == l.id
            && note?.course == lib.courseOf[l.id]?.title && PDFDocument(url: note!.pages)?.pageCount == 1
            && vault.note(for: l.id)?.path != note?.path, "\(String(describing: note))")
    if let p = PDFDocument(url: note!.pages)?.page(at: 0),
        let t = p.thumbnail(of: NSSize(width: 1190, height: 1684), for: .mediaBox).tiffRepresentation
    {
        try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: strokes + ".png"))
    }
    paper.read(doc, latex: true)
    await wait(0.9)
    paper.stop()
    for _ in 0..<100 where paper.job != nil { await wait(0.1) }
    ok("stopping a reading never loses the handwriting", fm.fileExists(atPath: note!.ink.path), "")
    paper.read(doc, latex: true)
    for _ in 0..<500 where paper.job != nil { await wait(0.1) }
    await wait(0.6)
    let tex = (try? String(contentsOf: note!.tex, encoding: .utf8)) ?? ""
    let flat = tex.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "S_{0}", with: "S_0")
    ok(
        "pen writing becomes LaTeX",
        flat.contains("C-P=S_0-Ke^{-rT}") && tex.contains("arbitrage") && found()?.latex == true
            && PDFDocument(url: found()!.pdf)?.string?.contains("$") == false, tex + (paper.problem ?? ""))
    // a page so full it's unlikely, drawn whole
    var full: [InkStroke] = []
    for k in 0..<12 {
        for s in ink {
            full.append(
                InkStroke(marker: false, color: k % 4, pts: s.map { SIMD3(Float($0[0]), Float($0[1]) + Float(k) * 41, 1.6) }))
        }
    }
    let c = CGContext(
        data: nil, width: 2380, height: 3368, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: 4, y: 4)
    let t1 = CFAbsoluteTimeGetCurrent()
    InkDoc.paint(full, nil, paper: "Grid", in: c, CGRect(origin: .zero, size: InkDoc.size))
    let whole = (CFAbsoluteTimeGetCurrent() - t1) * 1000
    ok("a very full page draws quickly", whole < 400, "\(whole)")
    print(String(format: "       %.0f ms for %d strokes at double size", whole, full.count))

    // writing on a PDF
    guard let pd = l.docs.first(where: { $0.kind == "pdf" }), let pdf = PDFDocument(url: Library.file(pd.file)) else {
        return ok("a PDF to mark", false, "")
    }
    let source = Library.file(pd.file), was = try? Data(contentsOf: source), v = PDFView(frame: w.contentView!.bounds),
        mark = Markup()
    scroll.removeFromSuperview()
    w.contentView!.addSubview(v)
    v.autoScales = true
    mark.attach(v, pdf, file: pd.file, name: pd.title)
    v.document = pdf
    v.layoutDocumentView()
    await wait(0.8)
    guard let p0 = pdf.page(at: 0), let over = mark.pdfView(v, overlayViewFor: p0) as? PadPage else {
        return ok("ink lies over the page", false, "")
    }
    ok("ink lies over the page", over.superview != nil && over.window != nil, "no window")
    ok(
        "until you mark up, clicks reach the PDF",
        over.hitTest(over.superview!.convert(NSPoint(x: 50, y: 50), from: over)) == nil, "")
    mark.on = true
    ok("then they reach the ink", over.hitTest(over.superview!.convert(NSPoint(x: 50, y: 50), from: over)) === over, "")
    let wave = (0..<40).map { (i: Int) -> [Double] in
        let t = Double(i)
        return [100 + t * 5, 120 + 12 * sin(t / 3), 0.6]
    }
    write(wave, over)
    let m = mark.doc!
    let got = m.pages[0].last?.pts.first ?? .zero
    ok("marks land where the pen is", m.pages[0].count == 1 && abs(got.x - 100) < 1 && abs(got.y - 120) < 1, "\(got)")
    mark.close()
    let back = InkDoc(marks: Markup.place(pd.file, pd.title), over: m.over!)
    ok(
        "marks are kept, and the PDF itself isn't touched", back.pages[0].count == 1 && (try? Data(contentsOf: source)) == was,
        "\(back.pages[0].count)")
    // the ink's page and the PDF's page must agree, sideways pages included, both on screen and in a saved copy
    for (doc, turn) in [
        (l.docs.first { $0.kind == "pdf" }!, "turned"),
        (
            lib.courses.flatMap(\.lessons).flatMap(\.docs).first {
                $0.kind == "pdf" && PDFDocument(url: Library.file($0.file))?.page(at: 0)?.rotation == 0
            }!, "upright"
        ),
    ] {
        let q = PDFDocument(url: Library.file(doc.file))!, mk = Markup()
        mk.on = true
        v.document = nil
        mk.attach(v, q, file: "check/" + doc.file, name: "check " + turn)
        v.document = q
        v.layoutDocumentView()
        await wait(0.6)
        let pg = q.page(at: 0)!, b = pg.bounds(for: .cropBox), o = mk.pdfView(v, overlayViewFor: pg)!
        var worst = 0.0
        for (x, y) in [(0.1, 0.2), (0.8, 0.3), (0.5, 0.9)] {
            let a = v.convert(NSPoint(x: b.minX + b.width * x, y: b.maxY - b.height * y), from: pg),
                c = o.convert(NSPoint(x: b.width * x, y: b.height * y), to: v)
            worst = max(worst, hypot(a.x - c.x, a.y - c.y))
        }
        ok(
            "ink and page agree on a page stored \(turn)", worst < 1,
            "off by \(worst), rotation \(pg.rotation), ink view \(o.frame) \(o.bounds)")
        let spot = CGPoint(x: b.width * 0.3, y: b.height * 0.25),
            dot = InkStroke(
                marker: false, color: 2, pts: (0..<12).map { SIMD3(Float(spot.x) + Float($0) / 2, Float(spot.y), 9) }),
            f = fm.temporaryDirectory.appendingPathComponent("turn-\(UUID().uuidString).pdf")
        _ = Markup.burn(Library.file(doc.file), [[dot]], f)
        let shown = pg.bounds(for: .cropBox).applying(pg.transform(for: .cropBox)).size, k = 2.0,
            c = CGContext(
                data: nil, width: Int(shown.width * k), height: Int(shown.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: k, y: k)
        PDFDocument(url: f)?.page(at: 0)?.draw(with: .mediaBox, to: c)
        try? fm.removeItem(at: f)
        let at = CGPoint(x: b.minX + spot.x + 3, y: b.maxY - spot.y).applying(pg.transform(for: .cropBox)),
            px = c.data!.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * c.height),
            i = (c.height - 1 - Int(at.y * k)) * c.bytesPerRow + Int(at.x * k) * 4
        ok(
            "the saved copy has it in the same place", px[i] > 180 && px[i + 1] < 90 && px[i + 2] < 90,
            "\(px[i]) \(px[i + 1]) \(px[i + 2]) at \(at)")
        mk.close()
    }
    let out = fm.temporaryDirectory.appendingPathComponent("marked-\(UUID().uuidString).pdf")
    let burnt = Markup.burn(source, m.pages, out), copy = PDFDocument(url: out)
    ok(
        "a marked copy has every page, its text and the ink",
        burnt && copy?.pageCount == pdf.pageCount && (copy?.string?.count ?? 0) > (pdf.string?.count ?? 1) * 9 / 10,
        "\(copy?.pageCount ?? 0) pages")
    if let t = copy?.page(at: 0)?.thumbnail(of: NSSize(width: 1200, height: 1200), for: .mediaBox).tiffRepresentation {
        try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: strokes + ".marked.png"))
    }
    try? fm.removeItem(at: out)
    paper.read(doc, latex: false)
    for _ in 0..<500 where paper.job != nil { await wait(0.1) }
    await wait(0.6)
    let asMd = found(), mdText = (try? String(contentsOf: asMd!.md, encoding: .utf8)) ?? ""
    ok(
        "or Markdown, as you prefer",
        asMd?.latex == false && asMd?.unread == false && asMd?.written == true && mdText.contains("arbitrage")
            && mdText.contains("$") && !fm.fileExists(atPath: asMd!.tex.path)
            && Vault.property("lesson", Vault.split(mdText).0) == l.id, mdText)
    if let n = found() {
        let d2 = paper.ink(n)
        d2.paper = "Grid"
        paper.trash(n)
        await wait(1.6)
        ok("a note in the Trash stays there", !fm.fileExists(atPath: Vault.url(n.folder).path), "")
    }
    w.close()
}
