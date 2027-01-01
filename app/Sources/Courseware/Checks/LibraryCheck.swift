import AVFoundation
import PDFKit
import SwiftUI

// Opens every document and video in the library and reports what's broken or slow.

/// `Courseware --check`: open every document and video the catalog lists and report anything broken.
@MainActor func selfCheck() {
    Task { @MainActor in
        let lib = Library()
        var bad: [String] = [], pdfs = 0, others = 0, videos = Set<String>(), missing = Set<String>(), cues = 0
        for l in lib.courses.flatMap(\.lessons) {
            for d in l.docs {
                let u = Library.file(d.file)
                if d.kind == "pdf" {
                    if (PDFDocument(url: u)?.pageCount ?? 0) > 0 { pdfs += 1 } else { bad.append("pdf: \(d.file)") }
                } else if FileManager.default.fileExists(atPath: u.path) {
                    others += 1
                } else {
                    bad.append("missing: \(d.file)")
                }
            }
            guard let v = l.video else { continue }
            let c = Library.cues(v.captions, from: v.start, to: v.end)
            cues += c.count
            if c.isEmpty, v.captions != nil { bad.append("no captions: \(l.title)") }
            if let t = v.transcript, PDFDocument(url: Library.file(t)) == nil { bad.append("transcript: \(t)") }
            guard Downloads.has(v), let f = v.file else {
                missing.insert(v.file ?? l.title)
                continue
            }
            let a = AVURLAsset(url: Library.file(f)), s = (try? await a.load(.duration).seconds) ?? 0,
                ok = (try? await a.load(.isPlayable)) ?? false
            videos.insert(f)
            if !ok || s < 60 { bad.append("video: \(f)") }
            if let e = v.end, e > s + 5 { bad.append("clip ends at \(Int(e)) but \(f) is \(Int(s)) s") }
            if let last = c.last?.time, last > s + 5 { bad.append("captions run past \(f): \(Int(last)) vs \(Int(s))") }
        }
        func ms(_ n: String, _ limit: Double, _ f: () -> Void) {
            let t = CFAbsoluteTimeGetCurrent()
            f()
            let d = (CFAbsoluteTimeGetCurrent() - t) * 1000
            print(String(format: "  %6.1f ms  %@", d, n))
            if d > limit { bad.append("slow: \(n) took \(Int(d)) ms") }
        }
        print("timings:")
        ms("load catalog and progress", 150) { _ = Library() }
        let index = (try? Data(contentsOf: Library.root.appendingPathComponent("search.json"))) ?? Data()
        var ps: [Passage] = []
        ms("read search index (in background)", 1500) { ps = (try? JSONDecoder().decode([Passage].self, from: index)) ?? [] }
        for q in ["a", "capital asset pricing", "black-scholes", "zzzz nothing"] {
            ms("search \"\(q)\"", 250) { _ = Results.match(ps, q) }
        }
        let long = lib.courses.flatMap(\.lessons).compactMap(\.video).max {
            Library.cues($0.captions, from: $0.start, to: $0.end).count
                < Library.cues($1.captions, from: $1.start, to: $1.end).count
        }!
        ms("read longest transcript", 200) { _ = Library.cues(long.captions, from: long.start, to: long.end) }
        let slow = lib.courses.flatMap(\.lessons).flatMap(\.docs).filter { $0.kind == "pdf" }.map { d -> (Double, String) in
            let t = CFAbsoluteTimeGetCurrent()
            if let p = PDFDocument(url: Library.file(d.file))?.page(at: 0) {
                _ = p.thumbnail(of: NSSize(width: 800, height: 800), for: .cropBox)
            }
            return ((CFAbsoluteTimeGetCurrent() - t) * 1000, d.title)
        }.max { $0.0 < $1.0 }!
        print(String(format: "  %6.1f ms  slowest first page: %@", slow.0, slow.1))
        let sample = "See [[CAPM]] and ![[slide.png]], tag #finance.\n\n> [!note] Idea\n> $\\beta = 1$\n\n- [ ] redo",
            ed = Editor(Vault()), (same, out) = await ed.trial(sample)
        if !same || !out.contains("[1:02](\(Library.link("15.401/x", 62)))") || !out.contains("[[CAPM]]") {
            bad.append("notes editor changed the text: \(out)")
        }
        for c in lib.courses {
            for p in c.pages where !FileManager.default.fileExists(atPath: Library.file(p.path).path) {
                bad.append("page: \(p.path)")
            }
        }
        print(
            "courses \(lib.courses.count), lessons \(lib.lessons.count), PDFs \(pdfs), other files \(others), caption lines \(cues), videos on disk \(videos.count), not downloaded \(missing.count)"
        )
        print(bad.isEmpty ? "no problems" : "PROBLEMS:\n" + bad.joined(separator: "\n"))
        exit(bad.isEmpty ? 0 : 1)
    }
}
