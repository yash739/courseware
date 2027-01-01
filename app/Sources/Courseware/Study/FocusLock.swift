import SwiftUI

// How other courses look and answer while you focus on one.

/// How a locked course looks: faded, with a padlock.
struct Shut: ViewModifier {
    let on, corner: Bool
    func body(content: Content) -> some View {
        content.saturation(on ? 0.15 : 1).opacity(on ? 0.45 : 1).overlay(alignment: corner ? .topTrailing : .trailing) {
            if on {
                Image(systemName: "lock.fill").font(corner ? .body : .callout).padding(corner ? 9 : 6).glassEffect(
                    .regular, in: .circle
                ).padding(corner ? 10 : 2).transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(Ease.swap, value: on).accessibilityHint(on ? "Locked while you focus" : "")
    }
}
/// Says why something didn't open, and offers the way out.
struct LockNotice: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var focus: Focus
    var body: some View {
        ZStack {
            if let k = lib.knock, lib.locked != nil {
                HStack(spacing: 14) {
                    Image(systemName: "lock.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(k) is locked while you focus").fontWeight(.semibold).lineLimit(1)
                        Text(
                            focus.ends.map { "Opens at \($0.formatted(date: .omitted, time: .shortened)), or when you stop." }
                                ?? "Your focus is paused. It opens when you finish or stop."
                        ).font(.callout).foregroundStyle(.secondary)
                    }
                    Button("Stop Focusing") { focus.stop() }
                }.padding(.horizontal, 18).padding(.vertical, 12).glassEffect(.regular, in: .capsule).transition(
                    .move(edge: .bottom).combined(with: .opacity)
                )
                .task(id: k) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { lib.knock = nil }
                }
            }
        }.animation(Ease.swap, value: lib.knock)
    }
}
