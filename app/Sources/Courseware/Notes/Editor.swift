import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// The rich-text editor: one web page, kept running and moved to whichever screen needs it.

/// The rich text editor: one web view, kept warm and shared by the lesson and Notes screens.
@MainActor final class Editor: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    private struct Open {
        var path: String
        var front: String
        var known: String
    }  // `known` is the text last seen on disk
    @Published private(set) var problem: String?
    @Published private(set) var key: String?
    func shows(_ path: String) -> Bool { key.flatMap { docs[$0]?.path } == path }
    weak var holder: NSView?  // the page showing the editor now
    private var docs: [String: Open] = [:], loaded = false, waiting: [String] = []
    private var look = ""
    let vault: Vault
    weak var lib: Library?
    static weak var shared: Editor?
    private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(Files(), forURLScheme: "courseware-note")
        c.userContentController.add(self, name: "note")
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 500), configuration: c)
        w.navigationDelegate = self
        w.followZoom()
        w.underPageBackgroundColor = .textBackgroundColor
        w.setValue(false, forKey: "drawsBackground")
        w.load(URLRequest(url: URL(string: "courseware-note://app/index.html")!))
        return w
    }()

    init(_ v: Vault) {
        vault = v
        super.init()
        Self.shared = self
        v.onChange.append { [weak self] in self?.refresh() }
    }

    private func js(_ s: String) {
        if loaded {
            web.evaluateJavaScript(s) { _, _ in }
        } else {
            _ = web
            waiting.append(s)
        }
    }
    private func q(_ s: String) -> String {
        String(data: (try? JSONEncoder().encode([s])) ?? Data("[\"\"]".utf8), encoding: .utf8)! + "[0]"
    }

    /// The note for a lesson; its file is made when something is first written.
    func open(lesson l: Lesson, _ c: Course?) {
        let k = "lesson:" + l.id,
            path =
                vault.note(for: l.id)?.path ?? docs[k]?.path
                ?? Vault.free(Vault.safe(c?.title ?? "Notes"), Vault.safe(l.title), "md")
        var front = "---\nlesson: \"\(l.id)\"\ncourse: \"\((c?.title ?? "").replacingOccurrences(of: "\"", with: "'"))\"\n"
        if !l.by.isEmpty { front += "lecturer: \"\(l.by)\"\n" }
        front += "source: \"\(Library.link(l.id, nil))\"\ntags:\n  - courseware\n---\n"
        show(k, path, front)
    }
    func open(path: String) {
        let n = vault.notes.first { $0.path == path }
        show(
            n.flatMap { n in n.lesson.flatMap { vault.note(for: $0)?.path == n.path ? "lesson:" + $0 : nil } } ?? "file:" + path,
            path, "")
    }
    private func show(_ k: String, _ path: String, _ front: String) {
        if key == k, docs[k]?.path == path { return }
        let (f, b) = Self.read(path) ?? (front, "")
        docs[k] = Open(path: path, front: f, known: b)
        key = k
        js("note.open(\(q(k)),\(q(b)),\(q((path as NSString).deletingLastPathComponent)))")
    }
    private static func read(_ path: String) -> (String, String)? {
        (try? String(contentsOf: Vault.url(path), encoding: .utf8)).map(Vault.split)
    }

    private func save(_ k: String, _ text: String) {
        guard var d = docs[k] else { return }
        if text == d.known { return }
        let disk = Self.read(d.path)
        if disk == nil, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        // Changed in Obsidian since we last looked: keep both rather than overwrite either.
        if let disk, disk.1 != d.known {
            let n = (d.path as NSString).deletingPathExtension as NSString
            d.path = Vault.free(n.deletingLastPathComponent, n.lastPathComponent + " (edited in Courseware)", "md")
            d.front = ""
        } else if let disk {
            d.front = disk.0
        }
        let u = Vault.url(d.path)
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (d.front + text).write(to: u, atomically: true, encoding: .utf8)
            d.known = text
            docs[k] = d
            if problem != nil { problem = nil }
        } catch { problem = "This note couldn't be saved: \(error.localizedDescription)" }
    }
    /// Something changed on disk: reload the open note if it was changed elsewhere, and follow it if it was renamed.
    func refresh() {
        guard let k = key, var d = docs[k] else { return }
        if k.hasPrefix("lesson:"), let p = vault.note(for: String(k.dropFirst(7)))?.path, p != d.path,
            !FileManager.default.fileExists(atPath: Vault.url(d.path).path)
        {
            d.path = p
            docs[k] = d
        }
        let (f, b) = Self.read(d.path) ?? (d.front, "")
        if b != d.known {
            d.known = b
            d.front = f
            docs[k] = d
            js("note.open(\(q(k)),\(q(b)),\(q((d.path as NSString).deletingLastPathComponent)))")
        }
    }
    /// Saves what was typed in the last moment, then calls back.
    func flush(_ done: @escaping () -> Void) {
        guard loaded, let k = key else { return done() }
        var once: (() -> Void)? = done
        let end = {
            let f = once
            once = nil
            f?()
        }
        web.evaluateJavaScript("note.save()") { [weak self] r, _ in
            if let s = r as? String { self?.save(k, s) }
            end()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: end)
    }

    func addTime(_ lesson: String, _ t: Double) { js("note.stamp(\(q(clock(t))),\(q(Library.link(lesson, t))))") }
    func addQuote(_ lesson: String, _ c: Cue) {
        js("note.add('\\n',false)")
        js("note.stamp(\(q(clock(c.time))),\(q(Library.link(lesson, c.time))),\(q(" " + c.text)))")
    }
    func addPicture(_ d: Data, _ name: String, _ caption: String) {
        if let p = Vault.attach(d, name) {
            js("note.add(\(q("![\(caption)](\(p))\n")),false)")
        } else {
            problem = "The slide couldn't be saved to the vault."
        }
    }
    /// For the self-check: save over a file that has just changed.
    func collide(_ text: String) { if let k = key { save(k, text) } }
    /// For the self-check: open some text, type into it, and hand back what the editor would save.
    func trial(_ text: String) async -> (Bool, String) {
        for _ in 0..<100 {
            _ = web
            if loaded { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard loaded else {
            return (
                false,
                (try? await web.evaluateJavaScript("document.readyState + ' ' + location.href + ' ' + typeof note")) as? String
                    ?? "no page"
            )
        }
        let r =
            try? await web.callAsyncJavaScript(
                "await note.open('trial', text); const a = note.text(); await note.stamp('1:02', link); return [a, note.text()]",
                arguments: ["text": text, "link": Library.link("15.401/x", 62)], contentWorld: .page) as? [String]
        return (r?.first == text, r?.last ?? "no answer")
    }
    func style(_ css: String) {
        look = css
        js("note.theme(\(q(css)))")
    }
    func focus() { js("document.querySelector('.ProseMirror')?.focus()") }

    nonisolated func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let b = m.body as? [String: Any] else { return }
            if b["loaded"] != nil {
                loaded = true
                let w = waiting
                waiting = []
                w.forEach(js)
            }
            if let k = b["id"] as? String, let t = b["text"] as? String { save(k, t) }
            if let h = b["link"] as? String, let u = URL(string: h) {
                if u.scheme?.hasPrefix("courseware") == true {
                    lib?.follow(u)
                } else if ["http", "https", "mailto", "obsidian"].contains(u.scheme) {
                    NSWorkspace.shared.open(u)
                }
            }
            if let k = b["image"] as? Int {
                let p = (b["data"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap {
                    Vault.attach($0, b["name"] as? String ?? "Image.png")
                }
                js("note.image(\(k),\(p.map(q) ?? "null"))")
            }
        }
    }
    // The editor page never leaves itself.
    nonisolated func webView(
        _ w: WKWebView, decidePolicyFor a: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        MainActor.assumeIsolated {
            decisionHandler(a.request.url?.scheme == "courseware-note" && a.request.url?.host == "app" ? .allow : .cancel)
        }
    }
    nonisolated func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        MainActor.assumeIsolated {
            loaded = false
            if let k = key, let d = docs[k] {
                waiting = [
                    "note.theme(\(q(look)))",
                    "note.open(\(q(k)),\(q(d.known)),\(q((d.path as NSString).deletingLastPathComponent)))",
                ]
            }
            web.reload()
        }
    }

}

/// Serves the app's own pages and the vault's pictures, and nothing outside those folders.
final class Files: NSObject, WKURLSchemeHandler {
    func webView(_ w: WKWebView, start t: WKURLSchemeTask) {
        let u = t.request.url!,
            base =
                (u.host == "app"
                ? Bundle.main.resourceURL!.appendingPathComponent("editor")
                : u.host == "cards" ? Bundle.main.resourceURL!.appendingPathComponent("cards") : Vault.root)
                .resolvingSymlinksInPath(), f = base.appendingPathComponent(u.path).resolvingSymlinksInPath()
        let alt = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "alt" }?.value.map {
            base.appendingPathComponent($0).resolvingSymlinksInPath()
        }
        guard
            let g = [f, alt].compactMap({ $0 }).first(where: {
                $0.path.hasPrefix(base.path + "/") && FileManager.default.fileExists(atPath: $0.path)
            }), let d = try? Data(contentsOf: g)
        else { return t.didFailWithError(URLError(.fileDoesNotExist)) }
        t.didReceive(
            URLResponse(
                url: u, mimeType: UTType(filenameExtension: g.pathExtension)?.preferredMIMEType, expectedContentLength: d.count,
                textEncodingName: "utf-8"))
        t.didReceive(d)
        t.didFinish()
    }
    func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
}

struct EditorPane: NSViewRepresentable {
    let editor: Editor
    /// A holder, so the one shared web view can move between screens without either screen pulling it from the other.
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        take(v)
        return v
    }
    /// A page on its way out still gets updates, so only the newest holder may take the editor back.
    func updateNSView(_ v: NSView, context: Context) { if editor.holder === v, v.subviews.isEmpty { take(v) } }
    private func take(_ v: NSView) {
        editor.holder = v
        let w = editor.web
        w.removeFromSuperview()
        w.frame = v.bounds
        w.autoresizingMask = [.width, .height]
        v.addSubview(w)
    }
}
