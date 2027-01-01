import SwiftUI

// Colours. Each theme is a handful of hex values; everything else follows from them.

/// A look for the whole app. `System` follows the Mac's light or dark setting; the others bring their own.
struct Theme: Identifiable, Equatable {
    let id, name: String, dark: Bool?, accentHex: UInt32?, pageHex, sideHex, panelHex: UInt32?
    var glowHex: UInt32? = nil  // the second colour of the neon themes: outlines, headings and links
    static let all = [
        Theme(id: "system", name: "System", dark: nil, accentHex: nil, pageHex: nil, sideHex: nil, panelHex: nil),
        Theme(
            id: "paper", name: "Paper", dark: false, accentHex: 0x9A4B1F, pageHex: 0xFBF7EF, sideHex: 0xF3EBDC, panelHex: 0xF1E8D8
        ),
        Theme(
            id: "lavender", name: "Lavender", dark: false, accentHex: 0x6B4FC0, pageHex: 0xF9F7FD, sideHex: 0xEFEBF8,
            panelHex: 0xECE6F7),
        Theme(
            id: "midnight", name: "Midnight", dark: true, accentHex: 0x4A7BE0, pageHex: 0x10182B, sideHex: 0x0C1322,
            panelHex: 0x1B2743),
        Theme(
            id: "forest", name: "Forest", dark: true, accentHex: 0x2E8B60, pageHex: 0x121F19, sideHex: 0x0D1813,
            panelHex: 0x1D3027),
        Theme(
            id: "ember", name: "Ember", dark: true, accentHex: 0xC2592F, pageHex: 0x211916, sideHex: 0x191210, panelHex: 0x332620),
        Theme(
            id: "neon", name: "Neon City", dark: true, accentHex: 0xD91E8C, pageHex: 0x0A0716, sideHex: 0x060410,
            panelHex: 0x150F2A, glowHex: 0x22E4F2),
        Theme(
            id: "overdrive", name: "Overdrive", dark: true, accentHex: 0xD92A3F, pageHex: 0x0C0C0E, sideHex: 0x060607,
            panelHex: 0x191A1D, glowHex: 0xF8E71C),
        Theme(
            id: "synthwave", name: "Synthwave", dark: true, accentHex: 0x8442F0, pageHex: 0x170B2E, sideHex: 0x0F0720,
            panelHex: 0x251346, glowHex: 0xFF6FB5),
    ]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? all[0] }
    private static func color(_ h: UInt32) -> Color {
        Color(red: Double(h >> 16) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
    }
    var accent: Color { accentHex.map(Self.color) ?? .accentColor }
    var page: Color { pageHex.map(Self.color) ?? Color(nsColor: .windowBackgroundColor) }
    var side: Color? { sideHex.map(Self.color) }
    var panel: AnyShapeStyle { panelHex.map { AnyShapeStyle(Self.color($0)) } ?? AnyShapeStyle(.quaternary.opacity(0.4)) }
    var glow: Color? { glowHex.map(Self.color) }
    var scheme: ColorScheme? { dark.map { $0 ? .dark : .light } }
    var cardCSS: String {
        guard let n = panelHex, let a = accentHex else { return "" }
        let hex = { (h: UInt32) in String(format: "#%06X", h) }
        return
            ":root{--panel:\(hex(n));--link:\(glowHex.map(hex) ?? (dark == true ? "color-mix(in srgb, \(hex(a)), white 45%)" : hex(a)));"
            + (glowHex.map { "--head:\(hex($0));--edge:color-mix(in srgb,\(hex($0)),transparent 45%);" } ?? "") + "}"
    }
    /// The same colours for the notes editor; empty for System, which has its own light and dark.
    var css: String {
        guard let p = pageHex, let n = panelHex, let a = accentHex else { return "" }
        let hex = { (h: UInt32) in String(format: "#%06X", h) },
            link = glowHex.map(hex) ?? (dark == true ? "color-mix(in srgb, \(hex(a)), white 45%)" : hex(a)),
            heads = glowHex.map { ".milkdown .ProseMirror :is(h1,h2,h3){color:\(hex($0))}" } ?? ""
        return
            ":root{--page:\(hex(p))}.milkdown{--crepe-color-background:\(hex(p));--crepe-color-surface:\(hex(n));--crepe-color-surface-low:\(hex(n));--crepe-color-inline-area:\(hex(n));--crepe-color-hover:color-mix(in srgb,\(hex(n)),\(hex(a)) 14%);--crepe-color-selected:color-mix(in srgb,\(hex(n)),\(hex(a)) 28%);--crepe-color-secondary:color-mix(in srgb,\(hex(n)),\(hex(a)) 30%);--crepe-color-primary:\(link)}"
            + heads
    }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.all[0] }

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

private struct Panel: ViewModifier {
    @Environment(\.theme) var theme
    let radius: Double
    func body(content: Content) -> some View {
        content.background(theme.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                if let g = theme.glow {
                    RoundedRectangle(cornerRadius: radius > 0 ? radius : 11).strokeBorder(g.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct Heading: ViewModifier {
    @Environment(\.theme) var theme
    func body(content: Content) -> some View {
        if let g = theme.glow { content.foregroundStyle(g).shadow(color: g.opacity(0.6), radius: 7) } else { content }
    }
}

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
                    RadialGradient(
                        colors: [theme.accent.opacity(a), .clear], center: UnitPoint(x: 0.05, y: 0.1), startRadius: 0,
                        endRadius: 620)
                    RadialGradient(
                        colors: [(theme.glow ?? theme.accent).opacity(a * 0.5), .clear], center: UnitPoint(x: 0.02, y: 0.95),
                        startRadius: 0, endRadius: 480)
                    RadialGradient(
                        colors: [theme.accent.opacity(a * 0.45), .clear], center: UnitPoint(x: 1, y: 0), startRadius: 0,
                        endRadius: 560)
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

/// The theme's colour for windows outside the main one.
struct ThemeFill: View {
    @AppStorage("theme") private var id = "system"
    var body: some View { Theme.named(id).page }
}

struct ThemePicker: View {
    @AppStorage("theme") private var id = "system"
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 14)], spacing: 14) {
            ForEach(Theme.all) { t in
                Button {
                    id = t.id
                } label: {
                    VStack(spacing: 7) {
                        HStack(spacing: 0) {
                            (t.side ?? Color(nsColor: .underPageBackgroundColor)).frame(width: 34)
                            VStack(alignment: .leading, spacing: 6) {
                                Capsule().fill(t.accent).frame(width: 44, height: 9)
                                RoundedRectangle(cornerRadius: 3).fill(t.panel).frame(height: 24)
                                RoundedRectangle(cornerRadius: 3).fill(t.panel).frame(height: 10)
                            }.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity).background(t.page)
                        }.frame(height: 76).clipShape(RoundedRectangle(cornerRadius: 8)).overlay {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(
                                id == t.id ? t.accent : Color(nsColor: .separatorColor), lineWidth: id == t.id ? 3 : 1)
                        }
                        Text(t.name).fontWeight(id == t.id ? .semibold : .regular)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(id == t.id ? .isSelected : [])
            }
        }
    }
}

/// A progress bar whose track can be seen on every theme.
struct Meter: View {
    let value: Double
    init(_ v: Double) { value = min(max(v, 0), 1) }
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.primary.opacity(0.16))
            if value > 0 { Capsule().fill(.tint).frame(width: max(6, g.size.width * value)) }
        }.frame(height: 6).animation(Ease.swap, value: value)
            .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}
