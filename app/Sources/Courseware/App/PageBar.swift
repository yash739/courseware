import SwiftUI

// The top row every page shares: title, switches, buttons and the page's own search.

/// The same backdrop over the strip under the top bar, lined up exactly, so scrolled content never shows through the title.
struct BarCover: View {
    var body: some View {
        Backdrop().mask(alignment: .top) { Rectangle().frame(height: 52).ignoresSafeArea() }.allowsHitTesting(false)
    }
}

/// The same top row on every page, in a window or full screen: the title and what it's about, then the page's switches, its buttons,
/// and a search of that page. Only Home searches everything.
private struct PageBar<Trailing: View>: ViewModifier {
    @EnvironmentObject var lib: Library
    @ObservedObject private var full = FullState.shared
    let title, line: String, search: String?, trailing: Trailing
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, lib.presenting ? 0 : 6)
            .navigationTitle(title).toolbar(removing: .title).toolbar {
                ToolbarItem(placement: .navigation) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1).truncationMode(.tail)
                        if !line.isEmpty { Text(line).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1) }
                    }.frame(minWidth: 120, maxWidth: 560, alignment: .leading).frame(height: 50).fixedSize(
                        horizontal: true, vertical: false
                    ).padding(.leading, lib.sideHidden && full.on ? 84 : 10).accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                }.sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .primaryAction) { trailing }.sharedBackgroundVisibility(.hidden)
            }
            .modifier(PageSearch(prompt: search))
    }
}

private struct PageSearch: ViewModifier {
    @EnvironmentObject var lib: Library
    let prompt: String?
    func body(content: Content) -> some View {
        if let prompt, !lib.presenting {
            content.searchable(text: $lib.query, placement: .toolbar, prompt: prompt)
        } else {
            content
        }
    }
}

extension View {
    func pageBar(_ title: String, _ line: String, search: String? = nil) -> some View {
        modifier(PageBar(title: title, line: line, search: search, trailing: EmptyView()))
    }
    func pageBar<T: View>(_ title: String, _ line: String, search: String? = nil, @ViewBuilder _ trailing: () -> T) -> some View {
        modifier(PageBar(title: title, line: line, search: search, trailing: trailing()))
    }
}

/// The sidebar's list fades out before it reaches the window's buttons at the top or the focus timer at the bottom, so nothing is
/// ever drawn through them.
struct SideFade: ViewModifier {
    func body(content: Content) -> some View {
        content
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                }.padding(.top, -8)  // fades just above the first row, still clear of the buttons
            }
    }
}
