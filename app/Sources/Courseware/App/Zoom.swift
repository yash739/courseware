import SwiftUI
import WebKit

// Text size for the whole app (Command + and -). macOS doesn't scale an app's text by itself, so the text styles used everywhere
// are given sizes of our own here, and the web pages and editors follow along.

@MainActor enum Zoom {
    nonisolated(unsafe) private(set) static var k = clamp(UserDefaults.standard.object(forKey: "textSize") as? Double ?? 1)
    static let steps = [0.85, 0.92, 1, 1.1, 1.22, 1.36, 1.5], changed = Notification.Name("TextSizeChanged")
    nonisolated private static func clamp(_ v: Double) -> Double { min(1.5, max(0.85, v)) }
    static var refresh: () -> Void = {}  // everything on show draws itself again
    static func step(_ d: Int) {
        let i = steps.enumerated().min { abs($0.element - k) < abs($1.element - k) }!.offset
        set(steps[min(max(i + d, 0), steps.count - 1)])
    }
    static func set(_ v: Double) {
        guard v != k else { return }
        k = clamp(v)
        UserDefaults.standard.set(k, forKey: "textSize")
        withAnimation(Ease.swap) { refresh() }
        NotificationCenter.default.post(name: changed, object: nil)
    }
    private static var monitor: Any?
    /// Command and = makes text larger without Shift, as people expect; the menu covers the rest.
    static func listen() {
        monitor =
            monitor
            ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                MainActor.assumeIsolated {
                    if e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                        e.charactersIgnoringModifiers == "="
                    {
                        step(1)
                        return nil
                    }
                    return e
                }
            }
    }
}
extension Font {
    private static func at(_ s: Double, _ w: Font.Weight = .regular) -> Font {
        .system(size: (s * Zoom.k * 2).rounded() / 2, weight: w)
    }
    static var largeTitle: Font { at(26) }
    static var title: Font { at(22) }
    static var title2: Font { at(17) }
    static var title3: Font { at(15) }
    static var headline: Font { at(13, .bold) }
    static var body: Font { at(13) }
    static var callout: Font { at(12) }
    static var subheadline: Font { at(11) }
    static var footnote: Font { at(10) }
    static var caption: Font { at(10) }
    static func sized(_ s: Double, _ w: Font.Weight = .regular) -> Font { at(s, w) }
}
/// Text without a style of its own, and the controls, follow the size too.
struct Zoomed: ViewModifier {
    @AppStorage("textSize") private var size = 1.0
    func body(content: Content) -> some View {
        let _ = size
        content.font(.body).controlSize(Zoom.k >= 1.36 ? .extraLarge : Zoom.k >= 1.2 ? .large : .regular)
    }
}
extension WKWebView {
    /// Keeps a page's text at the app's size from now on.
    func followZoom() {
        pageZoom = Zoom.k
        NotificationCenter.default.addObserver(forName: Zoom.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageZoom = Zoom.k }
        }
    }
}
