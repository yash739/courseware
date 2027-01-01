import SwiftUI

/// A look for the whole app. `System` follows the Mac's light or dark setting; the others bring their own.
struct Theme: Identifiable, Equatable {
    let id, name: String, dark: Bool?, accentHex: UInt32?, pageHex, sideHex, panelHex: UInt32?
    var glowHex: UInt32? = nil                               // the second colour of the neon themes: outlines, headings and links
    static let all = [
        Theme(id: "system", name: "System", dark: nil, accentHex: nil, pageHex: nil, sideHex: nil, panelHex: nil),
        Theme(id: "paper", name: "Paper", dark: false, accentHex: 0x9A4B1F, pageHex: 0xFBF7EF, sideHex: 0xF3EBDC, panelHex: 0xF1E8D8),
        Theme(id: "lavender", name: "Lavender", dark: false, accentHex: 0x6B4FC0, pageHex: 0xF9F7FD, sideHex: 0xEFEBF8, panelHex: 0xECE6F7),
        Theme(id: "midnight", name: "Midnight", dark: true, accentHex: 0x4A7BE0, pageHex: 0x10182B, sideHex: 0x0C1322, panelHex: 0x1B2743),
        Theme(id: "forest", name: "Forest", dark: true, accentHex: 0x2E8B60, pageHex: 0x121F19, sideHex: 0x0D1813, panelHex: 0x1D3027),
        Theme(id: "ember", name: "Ember", dark: true, accentHex: 0xC2592F, pageHex: 0x211916, sideHex: 0x191210, panelHex: 0x332620),
        Theme(id: "neon", name: "Neon City", dark: true, accentHex: 0xD91E8C, pageHex: 0x0A0716, sideHex: 0x060410, panelHex: 0x150F2A, glowHex: 0x22E4F2),
        Theme(id: "overdrive", name: "Overdrive", dark: true, accentHex: 0xD92A3F, pageHex: 0x0C0C0E, sideHex: 0x060607, panelHex: 0x191A1D, glowHex: 0xF8E71C),
        Theme(id: "synthwave", name: "Synthwave", dark: true, accentHex: 0x8442F0, pageHex: 0x170B2E, sideHex: 0x0F0720, panelHex: 0x251346, glowHex: 0xFF6FB5),
    ]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? all[0] }
    private static func color(_ h: UInt32) -> Color { Color(red: Double(h >> 16) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
    var accent: Color { accentHex.map(Self.color) ?? .accentColor }
    var page: Color { pageHex.map(Self.color) ?? Color(nsColor: .windowBackgroundColor) }
    var side: Color? { sideHex.map(Self.color) }
    var panel: AnyShapeStyle { panelHex.map { AnyShapeStyle(Self.color($0)) } ?? AnyShapeStyle(.quaternary.opacity(0.4)) }
    var glow: Color? { glowHex.map(Self.color) }
    var scheme: ColorScheme? { dark.map { $0 ? .dark : .light } }
    var cardCSS: String {
        guard let n = panelHex, let a = accentHex else { return "" }
        let hex = { (h: UInt32) in String(format: "#%06X", h) }
        return ":root{--panel:\(hex(n));--link:\(glowHex.map(hex) ?? (dark == true ? "color-mix(in srgb, \(hex(a)), white 45%)" : hex(a)));" + (glowHex.map { "--head:\(hex($0));--edge:color-mix(in srgb,\(hex($0)),transparent 45%);" } ?? "") + "}"
    }
    /// The same colours for the notes editor; empty for System, which has its own light and dark.
    var css: String {
        guard let p = pageHex, let n = panelHex, let a = accentHex else { return "" }
        let hex = { (h: UInt32) in String(format: "#%06X", h) }, link = glowHex.map(hex) ?? (dark == true ? "color-mix(in srgb, \(hex(a)), white 45%)" : hex(a)), heads = glowHex.map { ".milkdown .ProseMirror :is(h1,h2,h3){color:\(hex($0))}" } ?? ""
        return ":root{--page:\(hex(p))}.milkdown{--crepe-color-background:\(hex(p));--crepe-color-surface:\(hex(n));--crepe-color-surface-low:\(hex(n));--crepe-color-inline-area:\(hex(n));--crepe-color-hover:color-mix(in srgb,\(hex(n)),\(hex(a)) 14%);--crepe-color-selected:color-mix(in srgb,\(hex(n)),\(hex(a)) 28%);--crepe-color-secondary:color-mix(in srgb,\(hex(n)),\(hex(a)) 30%);--crepe-color-primary:\(link)}" + heads
    }
}
private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.all[0] }
extension EnvironmentValues { var theme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } } }

private struct Panel: ViewModifier { @Environment(\.theme) var theme; let radius: Double; func body(content: Content) -> some View {
        content.background(theme.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay { if let g = theme.glow { RoundedRectangle(cornerRadius: radius > 0 ? radius : 11).strokeBorder(g.opacity(0.55), lineWidth: 1).allowsHitTesting(false) } }
    } }
private struct Heading: ViewModifier { @Environment(\.theme) var theme; func body(content: Content) -> some View { if let g = theme.glow { content.foregroundStyle(g).shadow(color: g.opacity(0.6), radius: 7) } else { content } } }
extension View {
    /// A page's section titles, which glow in the neon themes.
    func heading() -> some View { modifier(Heading()) }
    /// The quiet box behind grouped things.
    func panel(_ radius: Double) -> some View { modifier(Panel(radius: radius)) }
}
/// What's behind every page: the theme's colour with a soft glow in it, which the glass sidebar and controls pick up.
struct Backdrop: View {
    @Environment(\.theme) private var theme
    var body: some View {
        theme.page.overlay {
            if theme.side != nil {
                let a = theme.dark == true ? 0.34 : 0.16
                ZStack {
                    RadialGradient(colors: [theme.accent.opacity(a), .clear], center: UnitPoint(x: 0.05, y: 0.1), startRadius: 0, endRadius: 620)
                    RadialGradient(colors: [(theme.glow ?? theme.accent).opacity(a * 0.5), .clear], center: UnitPoint(x: 0.02, y: 0.95), startRadius: 0, endRadius: 480)
                    RadialGradient(colors: [theme.accent.opacity(a * 0.45), .clear], center: UnitPoint(x: 1, y: 0), startRadius: 0, endRadius: 560)
                }
            }
        }.ignoresSafeArea()
    }
}
/// Puts the chosen theme on a window.
struct Themed: ViewModifier {
    @AppStorage("theme") private var id = "system"
    @EnvironmentObject var editor: Editor
    func body(content: Content) -> some View {
        let t = Theme.named(id)
        content.environment(\.theme, t).tint(t.accent).preferredColorScheme(t.scheme)
            .onAppear { editor.style(t.css) }.onChange(of: id) { editor.style(Theme.named(id).css) }
    }
}
/// The same backdrop over the strip under the top bar, lined up exactly, so scrolled content never shows through the title.
struct BarCover: View {
    var body: some View { Backdrop().mask(alignment: .top) { Rectangle().frame(height: 52).ignoresSafeArea() }.allowsHitTesting(false) }
}
/// In full screen macOS moves the top bar into a window of its own, with a grey background that ignores the theme. This clears
/// that background, so what's under the bar shows through just as it does in a normal window.
@MainActor enum FullBar {
    private static var tokens: [NSObjectProtocol] = []
    static func start() {
        guard tokens.isEmpty else { return }
        _ = FullState.shared
        for n in [NSWindow.didEnterFullScreenNotification, NSWindow.willEnterFullScreenNotification, NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { note in MainActor.assumeIsolated { if n == NSWindow.didUpdateNotification { if let w = note.object as? NSWindow, isBar(w) { clear(w) } } else { all(); Task { @MainActor in for _ in 0..<8 { all(); try? await Task.sleep(for: .milliseconds(120)) } } } } })
        }
    }
    static func isBar(_ w: NSWindow) -> Bool { w.className.contains("ToolbarFullScreen") }
    static func all() { for w in NSApp.windows where isBar(w) { clear(w) } }
    private static func clear(_ w: NSWindow) {
        if w.isOpaque || w.backgroundColor != .clear { w.isOpaque = false; w.backgroundColor = .clear }; w.contentView?.superview.map(strip)
        // macOS fades the close, minimise and full-screen buttons out in full screen, so these stand in the same place
        if let top = w.contentView?.superview, !top.subviews.contains(where: { $0 is Lights }) { let l = Lights(); l.frame = NSRect(x: 12, y: top.bounds.height - 38, width: 74, height: 24); l.autoresizingMask = [.minYMargin]; top.addSubview(l) }
    }
    private static func strip(_ v: NSView) {
        let n = v.className; if n == "NSToolbarView" { return }        // the buttons and search field keep their own glass
        if n.contains("ThemeCloseWidget") || n.contains("ThemeZoomWidget") || n == "_NSThemeWidget" { if v.isHidden { v.isHidden = false }; if v.alphaValue < 1 { v.alphaValue = 1 }; return }      // the window's buttons stay on show
        if v is NSVisualEffectView || n.contains("TitlebarBackground") || n.contains("ScrollPocket") || n.contains("BackdropView") || n.contains("TitlebarDecoration") { if !v.isHidden { v.isHidden = true }; return }
        if v.layer?.backgroundColor != nil { v.layer?.backgroundColor = nil }; for s in v.subviews { strip(s) }
    }
}
/// The theme's colour for windows outside the main one.
struct ThemeFill: View { @AppStorage("theme") private var id = "system"; var body: some View { Theme.named(id).page } }
struct ThemePicker: View {
    @AppStorage("theme") private var id = "system"
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 14)], spacing: 14) {
            ForEach(Theme.all) { t in
                Button { id = t.id } label: {
                    VStack(spacing: 7) {
                        HStack(spacing: 0) {
                            (t.side ?? Color(nsColor: .underPageBackgroundColor)).frame(width: 34)
                            VStack(alignment: .leading, spacing: 6) { Capsule().fill(t.accent).frame(width: 44, height: 9); RoundedRectangle(cornerRadius: 3).fill(t.panel).frame(height: 24); RoundedRectangle(cornerRadius: 3).fill(t.panel).frame(height: 10) }.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity).background(t.page)
                        }.frame(height: 76).clipShape(RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(id == t.id ? t.accent : Color(nsColor: .separatorColor), lineWidth: id == t.id ? 3 : 1) }
                        Text(t.name).fontWeight(id == t.id ? .semibold : .regular)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(id == t.id ? .isSelected : [])
            }
        }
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
                }.frame(minWidth: 120, maxWidth: 560, alignment: .leading).frame(height: 50).fixedSize(horizontal: true, vertical: false).padding(.leading, lib.sideHidden && full.on ? 84 : 10).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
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
        if let prompt, !lib.presenting { content.searchable(text: $lib.query, placement: .toolbar, prompt: prompt) } else { content }
    }
}
extension View {
    func pageBar(_ title: String, _ line: String, search: String? = nil) -> some View { modifier(PageBar(title: title, line: line, search: search, trailing: EmptyView())) }
    func pageBar<T: View>(_ title: String, _ line: String, search: String? = nil, @ViewBuilder _ trailing: () -> T) -> some View { modifier(PageBar(title: title, line: line, search: search, trailing: trailing())) }
}

/// A progress bar whose track can be seen on every theme.
struct Meter: View {
    let value: Double
    init(_ v: Double) { value = min(max(v, 0), 1) }
    var body: some View {
        GeometryReader { g in Capsule().fill(.primary.opacity(0.16)); if value > 0 { Capsule().fill(.tint).frame(width: max(6, g.size.width * value)) } }.frame(height: 6).animation(Ease.swap, value: value)
            .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}

/// The sidebar's list fades out before it reaches the window's buttons at the top or the focus timer at the bottom, so nothing is
/// ever drawn through them.
struct SideFade: ViewModifier {
    func body(content: Content) -> some View {
        content
            .mask {
                VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8); Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18) }.padding(.top, -8)      // fades just above the first row, still clear of the buttons
            }
    }
}

@MainActor final class FullState: ObservableObject {
    static let shared = FullState(); @Published private(set) var on = false
    private init() { for (n, v) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] { NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.on = v } } } }
}
/// The window's own buttons, for full screen: red closes, green leaves full screen. Yellow is off there, as macOS has it.
final class Lights: NSView {
    private var near = false
    private let dots: [(NSColor, String)] = [(NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), "xmark"), (NSColor(white: 0.55, alpha: 0.45), ""), (NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1), "arrow.down.right.and.arrow.up.left")]
    private func spot(_ i: Int) -> NSRect { NSRect(x: 7 + Double(i) * 23, y: bounds.midY - 7, width: 14, height: 14) }
    override func draw(_ r: NSRect) {
        for (i, d) in dots.enumerated() { d.0.setFill(); NSBezierPath(ovalIn: spot(i)).fill(); if near, !d.1.isEmpty, let m = NSImage(systemSymbolName: d.1, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 7.5, weight: .black).applying(.init(paletteColors: [NSColor.black.withAlphaComponent(0.6)]))) { let s = m.size, c = spot(i); m.draw(in: NSRect(x: c.midX - s.width / 2, y: c.midY - s.height / 2, width: s.width, height: s.height)) } }
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
    override func mouseEntered(with e: NSEvent) { near = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { near = false; needsDisplay = true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil), w = NSApp.windows.first { $0.styleMask.contains(.fullScreen) && $0.canBecomeMain }; if spot(0).insetBy(dx: -4, dy: -6).contains(p) { w?.performClose(nil) } else if spot(2).insetBy(dx: -4, dy: -6).contains(p) { w?.toggleFullScreen(nil) } }
}
