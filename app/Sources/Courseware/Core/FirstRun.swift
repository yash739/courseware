import Foundation
import PDFKit

// Getting started on a Mac that has never had Courseware: an empty library, and the tools, which travel inside the app.

enum FirstRun {
    /// Makes the library if there isn't one, and brings the tools up to date. A working copy of the code is left alone.
    nonisolated static func prepare(_ root: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("library"), withIntermediateDirectories: true)
        for f in ["catalog.json", "search.json"] where !fm.fileExists(atPath: root.appendingPathComponent(f).path) {
            try? Data("[]".utf8).write(to: root.appendingPathComponent(f))
        }
        guard !fm.fileExists(atPath: root.appendingPathComponent(".git").path),
            let from = Bundle.main.resourceURL?.appendingPathComponent("tools"),
            let files = fm.enumerator(atPath: from.path)?.compactMap({ $0 as? String })
        else { return }
        let to = root.appendingPathComponent("tools")
        if (try? fm.attributesOfItem(atPath: to.path)[.type] as? FileAttributeType) == .typeSymbolicLink { return }
        for f in files where f.hasSuffix(".py") || f.hasSuffix(".sh") {
            let a = from.appendingPathComponent(f), b = to.appendingPathComponent(f)
            guard !fm.contentsEqual(atPath: a.path, andPath: b.path) else { continue }
            try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: b)
            try? fm.copyItem(at: a, to: b)
        }
    }

    /// Python comes with Apple's command line tools, which a new Mac may not have yet.
    nonisolated static var hasPython: Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
    /// Shows macOS's own window for installing them.
    nonisolated static func offerPython() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["--install"]
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// `Courseware --pdf-text <file>`: a PDF's text, a form feed after each page. The tools use it where pdftotext isn't installed.
    static func pdfText(_ path: String) -> Never {
        if let d = PDFDocument(url: URL(fileURLWithPath: path)) {
            for i in 0..<d.pageCount { FileHandle.standardOutput.write(Data(((d.page(at: i)?.string ?? "") + "\u{0C}").utf8)) }
        }
        exit(0)
    }
}
