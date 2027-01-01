import AVKit
import SwiftUI
import WebKit

/// The caption line being spoken. Only the caption and the transcript watch this, so the rest of the window stays still.
@MainActor final class Spoken: ObservableObject { @Published var cue: Cue? }

/// One lesson's video, from the downloaded file or from YouTube. Both report time and accept seeks the same way.
@MainActor final class Player: ObservableObject {
    enum Source: String { case file, youtube }
    private(set) var time = 0.0 { didSet { follow() } }
    let spoken = Spoken()
    var cues: [Cue] = [] { didSet { spoken.cue = nil; follow() } }
    @Published var loading = false                           // waiting for YouTube
    private(set) var owner = ""                              // the lesson on screen
    private let muted = UserDefaults.standard.bool(forKey: "mute")
    @Published var source: Source = .file
    @Published var note: String?
    let av = AVPlayer()
    private(set) lazy var web: WKWebView = makeWeb()
    private var webUsed = false, webPlaying = false
    /// How long the lesson runs, once known.
    private var length: Double?
    var duration: Double? { guard let v = video else { return nil }; return (v.end ?? length ?? av.currentItem.map(\.duration.seconds).flatMap { $0.isFinite ? $0 : nil }).map { $0 - v.start } }
    private(set) var video: Video?
    private var observer: Any?, bridge: Bridge!
    var onTime: ((Double) -> Void)?, onEnd: (() -> Void)?
    var onLeave: ((Double) -> Void)?                         // told where the lesson was left, before another one loads
    var onWatch: ((Double) -> Void)?                         // seconds actually played
    private var seeking = 0                                  // jumps in flight; ticks from before they land are stale
    private(set) var finished = false
    static weak var shared: Player?

    private func makeWeb() -> WKWebView {
        webUsed = true
        let c = WKWebViewConfiguration(); c.preferences.isElementFullscreenEnabled = true; c.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: c)
        web.underPageBackgroundColor = .black; web.setValue(false, forKey: "drawsBackground")     // no white flash while loading
        bridge = Bridge { [weak self] m in self?.fromYouTube(m) }
        c.userContentController.add(bridge, name: "yt")
        web.navigationDelegate = bridge; web.uiDelegate = bridge
        return web
    }
    init() {
        av.isMuted = muted; Self.shared = self
        let r = UserDefaults.standard.float(forKey: "speed"); if r > 0 { av.defaultRate = r }
        observer = av.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if let s = self, s.source == .file, s.seeking == 0, s.av.rate > 0 || abs(t.seconds - s.time) > 0.3 { s.moved(t.seconds) } }
        }
    }

    /// Binary search for the last line that has started.
    private func follow() {
        var a = 0, b = cues.count
        while a < b { let m = (a + b) / 2; if cues[m].time <= time + 0.25 { a = m + 1 } else { b = m } }
        let c = a > 0 ? cues[a - 1] : nil
        if c?.id != spoken.cue?.id { spoken.cue = c }
    }
    func load(_ v: Video, for id: String, at t: Double, from s: Source, play: Bool = false) {
        if owner != id { leave(); cues = [] }
        stop(); finished = false; owner = id; loading = s == .youtube; webPlaying = false; length = nil; video = v; source = s; time = max(t, v.start); note = nil
        if s == .file, let f = v.file {
            av.replaceCurrentItem(with: AVPlayerItem(url: Library.file(f)))
            jump(time)
            if play { av.play() }
        } else {
            av.replaceCurrentItem(with: nil)
            // YouTube wants embedding apps to identify themselves by bundle id in the referrer.
            web.loadHTMLString(Self.page(v, at: time, play: play, muted: muted), baseURL: URL(string: "https://\(Bundle.main.bundleIdentifier ?? "local.courseware")"))
        }
    }
    func seek(_ t: Double, play: Bool = true) {
        time = t
        finished = false
        if source == .file { jump(t); if play { av.play() } }
        else { web.evaluateJavaScript("go(\(t),\(play))") }
    }
    private func jump(_ t: Double) {
        seeking += 1
        av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.seeking -= 1 } } }
    }
    private func leave() {
        guard !owner.isEmpty, let v = video else { return }
        onLeave?(finished ? v.start : time); onLeave = nil; onTime = nil; onEnd = nil
        UserDefaults.standard.set(av.defaultRate, forKey: "speed")
    }
    func nudge(_ d: Double) { if let v = video { seek(min(max(time + d, v.start), v.end ?? .infinity), play: false) } }
    func toggle() {
        guard video != nil else { return }
        if source == .file { av.rate > 0 ? av.pause() : av.play() } else { web.evaluateJavaScript("window.p&&p.getPlayerState&&(p.getPlayerState()===1?p.pauseVideo():p.playVideo())") }
    }
    var playing: Bool { source == .file ? av.rate > 0 : webPlaying }
    var rate: Double { Double(av.defaultRate) }
    func play() { guard video != nil else { return }; if source == .file { av.play() } else { web.evaluateJavaScript("window.p&&p.playVideo&&p.playVideo()") } }
    func setRate(_ r: Double) { av.defaultRate = Float(r); if source == .file { if av.rate > 0 { av.rate = Float(r) } } else { web.evaluateJavaScript("window.p&&p.setPlaybackRate&&p.setPlaybackRate(\(r))") } }
    func stop() { av.pause(); if webUsed { web.evaluateJavaScript("window.p && p.pauseVideo && p.pauseVideo()") } }
    /// Called by the lesson that's leaving; ignored if the next one has already taken over.
    func close(_ id: String) {
        guard owner == id else { return }
        leave(); stop(); owner = ""; video = nil; cues = []; loading = false; note = nil; av.replaceCurrentItem(with: nil)
        if webUsed { web.loadHTMLString("<body style='background:#000'>", baseURL: nil) }
    }

    private func moved(_ t: Double) {
        guard t.isFinite, let v = video else { return }
        let before = time, playing = source == .youtube ? webPlaying : av.rate > 0
        time = t; onTime?(t)
        if playing, t > before, t - before < 5 { onWatch?(t - before) }
        let end = v.end ?? av.currentItem.map(\.duration.seconds).flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        // Only when playback runs into the end, and only once, so pressing play again carries on and skipping around doesn't count.
        if t >= end - 1, playing, before < end - 1, t - before < 5 { finished = true; onEnd?(); if v.end != nil { stop() } } else if t < end - 1 { finished = false }
    }
    private func fromYouTube(_ m: [String: Any]) {
        guard source == .youtube else { return }
        if m["ready"] != nil { loading = false; web.evaluateJavaScript("p.setPlaybackRate(\(av.defaultRate))") }
        if let r = m["rate"] as? Double { av.defaultRate = Float(r) }
        if let s = m["state"] as? Int { webPlaying = s == 1 }
        if let d = m["length"] as? Double, d > 0 { length = d }
        if let t = m["t"] as? Double { moved(t) }
        if m["ended"] != nil, !finished { finished = true; onEnd?() }
        if let e = m["error"] as? Int { loading = false; note = e == 0 ? "YouTube can't be reached. Check your connection, or use the downloaded copy." : "YouTube couldn't play this video (error \(e)). Try the downloaded copy, or open it on youtube.com." }
    }

    private static func page(_ v: Video, at t: Double, play: Bool, muted: Bool) -> String {
        """
        <!doctype html><meta charset="utf-8"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,#p{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style><div id="p"></div>
        <script>
        var p, want=null, last=-1, say=m=>webkit.messageHandlers.yt.postMessage(m);
        function onYouTubeIframeAPIReady(){ p=new YT.Player('p',{width:'100%',height:'100%',videoId:'\(v.youtube)',
          playerVars:{playsinline:1,rel:0,start:\(Int(t)),autoplay:\(play ? 1 : 0),mute:\(muted ? 1 : 0),iv_load_policy:3,origin:location.origin},
          events:{onReady:()=>{ say({ready:1}); if(want) go(want[0],want[1]); nocc() },onApiChange:nocc,onStateChange:e=>{ if(e.data<=2&&e.data>=0) say({state:e.data}); if(e.data===0) say({ended:1}) },onPlaybackRateChange:e=>say({rate:e.data}),onError:e=>say({error:e.data})}});
          setInterval(()=>{ if(!p.getPlayerState) return; const s=p.getPlayerState(), t=p.getCurrentTime(); if(s===1||(s===2&&Math.abs(t-last)>0.3)){ last=t; say({t,state:s,length:p.getDuration()}) } },500); }
        function nocc(){ try{ p.setOption('captions','track',{}); p.unloadModule('captions') }catch(e){} }      // the app shows its own captions
        function go(t,play){ if(!p||!p.seekTo){ want=[t,play]; return } p.seekTo(t,true); if(play) p.playVideo() }
        </script><script src="https://www.youtube.com/iframe_api" onerror="say({error:0})"></script>
        """
    }

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let got: ([String: Any]) -> Void
        init(_ f: @escaping ([String: Any]) -> Void) { got = f }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { if let b = m.body as? [String: Any] { got(b) } }
        // "Watch on YouTube" and similar links open in the normal browser
        func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let u = a.request.url, u.scheme == "https" { NSWorkspace.shared.open(u) }; return nil
        }
    }
}

struct FileVideo: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.player = player; v.controlsStyle = .floating; v.showsFullScreenToggleButton = true; v.allowsPictureInPicturePlayback = true
        v.speeds = [0.75, 1, 1.25, 1.5, 1.75, 2].map { AVPlaybackSpeed(rate: $0, localizedName: "\($0.formatted())×") }
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {}
}
struct WebVideo: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

/// MIT's own pages from the package, offline. Links that leave the package open in the browser.
struct LocalPage: NSViewRepresentable {
    let url: URL, scope: URL
    weak var lib: Library?
    func makeCoordinator() -> C { C() }
    func makeNSView(context: Context) -> WKWebView {
        let w = WKWebView(); w.followZoom(); w.navigationDelegate = context.coordinator; w.uiDelegate = context.coordinator
        w.loadFileURL(url, allowingReadAccessTo: scope); context.coordinator.url = url
        DispatchQueue.main.async { [weak w] in lib?.web = { n in guard let w, n < 0 ? w.canGoBack : w.canGoForward else { return false }; n < 0 ? w.goBack() : w.goForward(); return true } }
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) { if context.coordinator.url != url { context.coordinator.url = url; w.loadFileURL(url, allowingReadAccessTo: scope) } }
    final class C: NSObject, WKNavigationDelegate, WKUIDelegate {
        var url: URL?
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = a.request.url, !u.isFileURL, a.navigationType == .linkActivated { NSWorkspace.shared.open(u); decisionHandler(.cancel) } else { decisionHandler(.allow) }
        }
        func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let u = a.request.url { if u.isFileURL { w.load(a.request) } else { NSWorkspace.shared.open(u) } }; return nil
        }
    }
}
