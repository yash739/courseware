import Contacts
import ContactsUI
import SwiftUI
import WebKit

// Study rooms. Everyone's player follows the same lecture: whoever plays, pauses or skips moves the group. The apps talk
// straight to each other (WebRTC); PeerJS's public server only introduces them. Nothing but the lecture position, names and the call link is sent.

struct Feed: Equatable {
    var lesson, title, youtube: String
    var t: Double
    var playing: Bool
    var rate: Double
}

@MainActor final class Room: NSObject, ObservableObject, WKScriptMessageHandler {
    enum Phase: Equatable { case idle, connecting, live, ended(String) }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var code = ""
    @Published private(set) var host = false
    @Published private(set) var people: [String] = []  // everyone else
    @Published private(set) var feed: Feed?
    @Published private(set) var following = true
    @Published private(set) var call: URL?
    @Published var joining = ""  // a code that came in by link
    static weak var shared: Room?
    override init() {
        super.init()
        Self.shared = self
    }
    weak var lib: Library?
    weak var player: Player?
    private var at = Date(), settle = Date.distantPast, check = false, last = (t: 0.0, at: Date()), beat = Date.distantPast,
        timer: Timer?, web: WKWebView?

    nonisolated static func tidy(_ s: String) -> String {
        let a = s.lowercased().filter { "abcdefghjkmnpqrstuvwxyz23456789".contains($0) }
        return a.count == 8 ? a.prefix(4) + "-" + a.suffix(4) : ""
    }
    func start(_ name: String) {
        let a = Array("abcdefghjkmnpqrstuvwxyz23456789")
        open(Self.tidy(String((0..<8).map { _ in a.randomElement()! })), name, true)
    }
    func join(_ s: String, _ name: String) {
        let c = Self.tidy(s)
        if c.isEmpty { phase = .ended("That isn't a room code. Codes look like k7mx-p3qa.") } else { open(c, name, false) }
    }
    private func open(_ c: String, _ name: String, _ h: Bool) {
        leave()
        code = c
        host = h
        phase = .connecting
        following = true
        let f = WKWebViewConfiguration()
        f.userContentController.add(self, name: "room")
        f.preferences.inactiveSchedulingPolicy = .none
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), configuration: f)
        web = w
        let js =
            Bundle.main.url(forResource: "room", withExtension: "js", subdirectory: "room").flatMap {
                try? String(contentsOf: $0, encoding: .utf8)
            } ?? ""
        let who = String(name.trimmingCharacters(in: .whitespaces).prefix(40)),
            arg = String(data: (try? JSONEncoder().encode([c, who.isEmpty ? "Guest" : who])) ?? Data(), encoding: .utf8) ?? "[]"
        w.loadHTMLString(
            "<!doctype html><meta charset=utf-8><script>\(js.replacingOccurrences(of: "</script", with: "<\\/script"))</script><script>room.open(...\(arg),\(h))</script>",
            baseURL: URL(string: "https://courseware.invalid"))
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }
    func leave() {
        timer?.invalidate()
        timer = nil
        if let w = web {
            w.evaluateJavaScript("room.close()") { _, _ in w.configuration.userContentController.removeAllScriptMessageHandlers()
            }
        }
        web = nil
        phase = .idle
        people = []
        feed = nil
        call = nil
        code = ""
    }
    private func send(_ m: [String: Any]) {
        if let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) {
            web?.evaluateJavaScript("room.send(\(s))") { _, _ in }
        }
    }

    /// Only links to call services are shared or opened.
    nonisolated static func callLink(_ s: String) -> URL? {
        guard let m = s.firstMatch(of: #/https://[^\s<>"]+/#), let u = URL(string: String(m.0)), let h = u.host?.lowercased(),
            ["meet.google.com", "facetime.apple.com", "zoom.us", "teams.microsoft.com", "teams.live.com"].contains(where: {
                h == $0 || h.hasSuffix("." + $0)
            })
        else { return nil }
        return u
    }
    func share(call u: URL?) {
        call = u
        send(["call": u?.absoluteString ?? ""])
    }
    var invite: String {
        var s =
            "Let's study together" + (feed.map { ": \($0.title)" } ?? "")
            + ".\nRoom code: \(code)\nIn Courseware: \(Library.scheme)://join/\(code)"
        if let c = call { s += "\nVideo call: \(c.absoluteString)" }
        return s
    }

    // MARK: keeping in step

    private func expected(_ f: Feed) -> Double { f.playing ? f.t + Date().timeIntervalSince(at) * f.rate : f.t }
    private func tell() {
        guard let p = player, let v = p.video, let l = lib?.lessons[p.owner] else { return }
        let f = Feed(lesson: l.id, title: l.title, youtube: v.youtube, t: p.time, playing: p.playing, rate: p.rate)
        feed = f
        at = Date()
        beat = Date()
        send([
            "feed": ["lesson": f.lesson, "title": f.title, "youtube": f.youtube, "t": f.t, "playing": f.playing, "rate": f.rate]
        ])
    }
    func tick() {
        guard phase == .live, let p = player else { return }
        let now = Date(), moved = p.time - last.t, gone = now.timeIntervalSince(last.at)
        last = (p.time, now)
        guard let f = feed else {
            if p.playing { tell() }
            return
        }
        if p.owner != f.lesson {
            if now < settle { return }
            if p.playing {
                following = true
                tell()
            } else if following {
                following = false
            }  // starting another lecture takes the group along; just looking around doesn't
            return
        }
        if !following || now < settle { return }
        if check {
            check = false
            last = (p.time, now)
            put(f)
            return
        }
        if p.playing != f.playing || abs(p.rate - f.rate) > 0.01 || abs(moved - (p.playing ? gone * p.rate : 0)) > 1.6 {
            tell()
        } else if p.playing, abs(p.time - expected(f)) > 2 {
            p.seek(min(expected(f), p.video?.end ?? .infinity))
            wait(1.5)
        }  // fell behind while loading: catch up quietly
        else if host, now.timeIntervalSince(beat) > 5 {
            tell()
        }
    }
    private func wait(_ s: Double) {
        settle = Date().addingTimeInterval(s)
        last = (player?.time ?? 0, Date())
    }
    /// Make our player match the group.
    private func put(_ f: Feed) {
        guard let p = player else { return }
        if p.rate != f.rate { p.setRate(f.rate) }
        if abs(p.time - expected(f)) > 0.8 { p.seek(expected(f), play: f.playing) }
        if f.playing != p.playing { f.playing ? p.play() : p.stop() }
        wait(p.source == .youtube ? 2 : 1)
    }
    func rejoin() {
        guard let f = feed, let lib, lib.lessons[f.lesson] != nil else { return }
        following = true
        if player?.owner == f.lesson {
            put(f)
        } else {
            lib.open(f.lesson, Target(time: expected(f)))
            wait(3)
            check = true
        }
    }
    private func got(_ f: Feed) {
        let moved = feed?.lesson != f.lesson,
            same =
                feed?.lesson == f.lesson && feed?.playing == f.playing && feed?.rate == f.rate
                && abs(feed.map(expected)! - f.t) < 1.5
        feed = f
        at = Date()
        guard following else { return }
        if player?.owner == f.lesson {
            if !same { rejoin() }
        } else if moved {
            rejoin()
        }  // the group went to another lecture
        else if !check {
            following = false
        }  // you left this one: news from the group doesn't pull you back
    }
    nonisolated func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let b = m.body as? [String: Any], m.webView === web else { return }
            if let s = b["status"] as? String {
                switch s {
                case "open": phase = .live
                default:
                    let was = code
                    leave()
                    code = was
                    phase = .ended(s)
                }
            }
            if let p = b["people"] as? [String] {
                let more = p.count > people.count
                people = p.prefix(12).map { String($0.prefix(40)) }
                if more, host {
                    if feed != nil { tell() }
                    if call != nil { share(call: call) }
                }
            }
            if let u = b["call"] as? String { call = Self.callLink(u) }
            // what others send is checked before it's used
            if let f = b["feed"] as? [String: Any], let l = f["lesson"] as? String, let t = f["t"] as? Double, t.isFinite, t >= 0,
                let p = f["playing"] as? Bool, let y = f["youtube"] as? String, y.wholeMatch(of: #/[\w-]{11}/#) != nil
            {
                got(
                    Feed(
                        lesson: l, title: String((f["title"] as? String ?? "").prefix(200)), youtube: y, t: t, playing: p,
                        rate: min(max(f["rate"] as? Double ?? 1, 0.25), 2)))
            }
        }
    }
}
