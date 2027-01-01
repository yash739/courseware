import SwiftUI

// macOS puts the top row in a window of its own in full screen. This makes that window match the rest.

/// In full screen macOS moves the top bar into a window of its own, with a grey background that ignores the theme. This clears
/// that background, so what's under the bar shows through just as it does in a normal window.
@MainActor enum FullBar {
    private static var tokens: [NSObjectProtocol] = []
    static func start() {
        guard tokens.isEmpty else { return }
        _ = FullState.shared
        for n in [
            NSWindow.didEnterFullScreenNotification, NSWindow.willEnterFullScreenNotification, NSWindow.didUpdateNotification,
            NSWindow.didBecomeKeyNotification,
        ] {
            tokens.append(
                NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { note in
                    MainActor.assumeIsolated {
                        if n == NSWindow.didUpdateNotification {
                            if let w = note.object as? NSWindow, isBar(w) { clear(w) }
                        } else {
                            all()
                            Task { @MainActor in
                                for _ in 0..<8 {
                                    all()
                                    try? await Task.sleep(for: .milliseconds(120))
                                }
                            }
                        }
                    }
                })
        }
    }
    static func isBar(_ w: NSWindow) -> Bool { w.className.contains("ToolbarFullScreen") }
    static func all() { for w in NSApp.windows where isBar(w) { clear(w) } }
    private static func clear(_ w: NSWindow) {
        if w.isOpaque || w.backgroundColor != .clear {
            w.isOpaque = false
            w.backgroundColor = .clear
        }
        w.contentView?.superview.map(strip)
        // macOS fades the close, minimise and full-screen buttons out in full screen, so these stand in the same place
        if let top = w.contentView?.superview, !top.subviews.contains(where: { $0 is Lights }) {
            let l = Lights()
            l.frame = NSRect(x: 12, y: top.bounds.height - 38, width: 74, height: 24)
            l.autoresizingMask = [.minYMargin]
            top.addSubview(l)
        }
    }
    private static func strip(_ v: NSView) {
        let n = v.className
        if n == "NSToolbarView" { return }  // the buttons and search field keep their own glass
        if n.contains("ThemeCloseWidget") || n.contains("ThemeZoomWidget") || n == "_NSThemeWidget" {
            if v.isHidden { v.isHidden = false }
            if v.alphaValue < 1 { v.alphaValue = 1 }
            return
        }  // the window's buttons stay on show
        if v is NSVisualEffectView || n.contains("TitlebarBackground") || n.contains("ScrollPocket") || n.contains("BackdropView")
            || n.contains("TitlebarDecoration")
        {
            if !v.isHidden { v.isHidden = true }
            return
        }
        if v.layer?.backgroundColor != nil { v.layer?.backgroundColor = nil }
        for s in v.subviews { strip(s) }
    }
}

@MainActor final class FullState: ObservableObject {
    static let shared = FullState()
    @Published private(set) var on = false
    private init() {
        for (n, v) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.on = v }
            }
        }
    }
}

/// The window's own buttons, for full screen: red closes, green leaves full screen. Yellow is off there, as macOS has it.
final class Lights: NSView {
    private var near = false
    private let dots: [(NSColor, String)] = [
        (NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), "xmark"), (NSColor(white: 0.55, alpha: 0.45), ""),
        (NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1), "arrow.down.right.and.arrow.up.left"),
    ]
    private func spot(_ i: Int) -> NSRect { NSRect(x: 7 + Double(i) * 23, y: bounds.midY - 7, width: 14, height: 14) }
    override func draw(_ r: NSRect) {
        for (i, d) in dots.enumerated() {
            d.0.setFill()
            NSBezierPath(ovalIn: spot(i)).fill()
            if near, !d.1.isEmpty,
                let m = NSImage(systemSymbolName: d.1, accessibilityDescription: nil)?.withSymbolConfiguration(
                    .init(pointSize: 7.5, weight: .black).applying(.init(paletteColors: [NSColor.black.withAlphaComponent(0.6)])))
            {
                let s = m.size, c = spot(i)
                m.draw(in: NSRect(x: c.midX - s.width / 2, y: c.midY - s.height / 2, width: s.width, height: s.height))
            }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) {
        near = true
        needsDisplay = true
    }
    override func mouseExited(with e: NSEvent) {
        near = false
        needsDisplay = true
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil),
            w = NSApp.windows.first { $0.styleMask.contains(.fullScreen) && $0.canBecomeMain }
        if spot(0).insetBy(dx: -4, dy: -6).contains(p) {
            w?.performClose(nil)
        } else if spot(2).insetBy(dx: -4, dy: -6).contains(p) {
            w?.toggleFullScreen(nil)
        }
    }
}
