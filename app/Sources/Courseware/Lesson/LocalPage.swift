import AVKit
import SwiftUI
import WebKit

// MIT's own web pages, read from disk.

/// MIT's own pages from the package, offline. Links that leave the package open in the browser.
struct LocalPage: NSViewRepresentable {
    let url: URL, scope: URL
    weak var lib: Library?
    func makeCoordinator() -> C { C() }
    func makeNSView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.followZoom()
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        w.loadFileURL(url, allowingReadAccessTo: scope)
        context.coordinator.url = url
        DispatchQueue.main.async { [weak w] in
            lib?.web = { n in
                guard let w, n < 0 ? w.canGoBack : w.canGoForward else { return false }
                n < 0 ? w.goBack() : w.goForward()
                return true
            }
        }
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            w.loadFileURL(url, allowingReadAccessTo: scope)
        }
    }
    final class C: NSObject, WKNavigationDelegate, WKUIDelegate {
        var url: URL?
        func webView(
            _ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let u = a.request.url, !u.isFileURL, a.navigationType == .linkActivated {
                NSWorkspace.shared.open(u)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
        func webView(
            _ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let u = a.request.url { if u.isFileURL { w.load(a.request) } else { NSWorkspace.shared.open(u) } }
            return nil
        }
    }
}
