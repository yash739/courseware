import SwiftUI

// One rule for the whole app: anything that appears for the first time eases in, once. It never delays the content itself,
// never replays when a list is scrolled back, and does nothing when Reduce Motion is on.

enum Ease {
    static let arrive = Animation.easeOut(duration: 0.34)
    static let leave = Animation.easeIn(duration: 0.15)
    static let swap = Animation.easeInOut(duration: 0.22)
    @MainActor static var seen = Set<String>()  // things that have already made their entrance
    /// Each item in a group follows the one before it, but the last is never far behind.
    static func step(_ i: Int) -> Double { Double(min(i, 9)) * 0.035 }
}
private struct Gentle: ViewModifier {
    let delay, rise: Double, key: String?
    @State private var on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    init(_ delay: Double, _ rise: Double, _ key: String?) {
        self.delay = delay
        self.rise = rise
        self.key = key
        _on = State(initialValue: key.map { Ease.seen.contains($0) } ?? false)
    }
    func body(content: Content) -> some View {
        content.opacity(on || still ? 1 : 0).offset(y: on || still ? 0 : rise).onAppear {
            if let key { Ease.seen.insert(key) }
            if !on { withAnimation(Ease.arrive.delay(delay)) { on = true } }
        }
    }
}
extension View {
    /// The way out: up and away, a touch quicker than the way in.
    func leaving(_ gone: Bool) -> some View { opacity(gone ? 0 : 1).offset(y: gone ? -7 : 0) }
    /// Fades in, rising slightly. Give a `key` in lists, so a row only does it the first time it's seen.
    func gentle(_ index: Int = 0, rise: Double = 8, key: String? = nil) -> some View {
        modifier(Gentle(Ease.step(index), rise, key))
    }
}
/// A picture from the web that fades in over its placeholder.
struct WebPicture: View {
    let url: URL?
    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: Ease.arrive)) { p in
            ZStack {
                Color(nsColor: .quaternaryLabelColor)
                if let i = p.image { i.resizable().scaledToFill().transition(.opacity) }
            }
        }
    }
}
