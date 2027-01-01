import AppKit
import SwiftUI

// Two-finger swipes, back and forward.

/// Two fingers sideways go back and forward, as in a browser. An arrow follows your fingers, and lets go unless you mean it.
@MainActor final class Swipe: ObservableObject {
    static let shared = Swipe()
    static let far = 110.0
    @Published private(set) var pull = 0.0  // right is back, left is forward; 1 or -1 is far enough
    weak var lib: Library?
    private var x = 0.0, y = 0.0, state = State.none, monitor: Any?
    private enum State { case none, deciding, ours, theirs }
    func listen(_ l: Library) {
        lib = l
        monitor =
            monitor
            ?? NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                MainActor.assumeIsolated { self?.take(e) == true ? nil : e }
            }
    }
    /// Whether this scroll belongs to the swipe, and so goes no further.
    func take(_ e: NSEvent) -> Bool {
        if !e.momentumPhase.isEmpty { return state == .ours }
        if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
            x = 0
            y = 0
            state = .deciding
            if pull != 0 { pull = 0 }
        }
        guard state == .deciding || state == .ours else { return false }
        x += e.scrollingDeltaX
        y += e.scrollingDeltaY
        if state == .deciding {
            guard abs(x) + abs(y) > 7 else { return false }
            guard abs(x) > abs(y) * 1.9, let lib, e.window?.attachedSheet == nil, x > 0 ? !lib.past.isEmpty : !lib.ahead.isEmpty,
                !scrolls(e, left: x > 0)
            else {
                state = .theirs
                return false
            }
            state = .ours
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            let go = e.phase.contains(.ended) ? pull : 0
            withAnimation(Ease.swap) { pull = 0 }
            if go >= 1 { lib?.back() } else if go <= -1 { lib?.forward() }
            return true
        }
        pull = min(1.25, max(-1.25, x / Self.far))
        if pull > 0 ? lib?.past.isEmpty != false : lib?.ahead.isEmpty != false { pull = 0 }
        return true
    }
    /// Something under the pointer that can itself still scroll that way keeps the gesture.
    private func scrolls(_ e: NSEvent, left: Bool) -> Bool {
        guard let w = e.window, let root = w.contentView?.superview else { return false }
        var v = root.hitTest(root.convert(e.locationInWindow, from: nil))
        while let u = v {
            if let s = u as? NSScrollView, let d = s.documentView {
                let r = s.contentView.bounds, all = d.frame
                if left ? r.minX > all.minX + 1 : r.maxX < all.maxX - 1, all.width > r.width + 1 { return true }
            }
            v = u.superview
        }
        return false
    }
}
struct SwipeArrow: View {
    @ObservedObject private var swipe = Swipe.shared
    @Environment(\.theme) private var theme
    var body: some View {
        let p = swipe.pull, far = abs(p) >= 1
        ZStack(alignment: p >= 0 ? .leading : .trailing) {
            Color.clear
            if p != 0 {
                Image(systemName: p > 0 ? "chevron.left" : "chevron.right").font(.system(size: 19, weight: .bold))
                    .foregroundStyle(far ? AnyShapeStyle(theme.glow ?? theme.accent) : AnyShapeStyle(.secondary)).frame(
                        width: 46, height: 46
                    ).glassEffect(.regular, in: .circle).scaleEffect(far ? 1.12 : 0.75 + 0.25 * abs(p)).opacity(
                        min(1, abs(p) * 1.6)
                    ).offset(x: (p > 0 ? 1 : -1) * (-30 + 52 * min(1, abs(p)))).animation(Ease.swap, value: far).transition(
                        .opacity)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
