using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Courseware.App;

/// A look for the whole app, with the same colours as the Mac's. "System" follows Windows' light or dark setting.
public sealed record Theme(string Id, string Name, bool? Dark, uint Accent, uint Page, uint Side, uint Panel, uint? Glow)
{
    public static readonly Theme[] All =
    [
        new("system", "System", null, 0, 0, 0, 0, null),
        new("paper", "Paper", false, 0x9A4B1F, 0xFBF7EF, 0xF3EBDC, 0xF1E8D8, null),
        new("lavender", "Lavender", false, 0x6B4FC0, 0xF9F7FD, 0xEFEBF8, 0xECE6F7, null),
        new("midnight", "Midnight", true, 0x4A7BE0, 0x10182B, 0x0C1322, 0x1B2743, null),
        new("forest", "Forest", true, 0x2E8B60, 0x121F19, 0x0D1813, 0x1D3027, null),
        new("ember", "Ember", true, 0xC2592F, 0x211916, 0x191210, 0x332620, null),
        new("neon", "Neon City", true, 0xD91E8C, 0x0A0716, 0x060410, 0x150F2A, 0x22E4F2),
        new("overdrive", "Overdrive", true, 0xD92A3F, 0x0C0C0E, 0x060607, 0x191A1D, 0xF8E71C),
        new("synthwave", "Synthwave", true, 0x8442F0, 0x170B2E, 0x0F0720, 0x251346, 0xFF6FB5),
    ];
    public static Theme Named(string id) => All.FirstOrDefault(t => t.Id == id) ?? All[0];
    public static Theme Current { get; private set; } = All[0];

    public static Color Rgb(uint h, byte a = 255) => Color.FromArgb(a, (byte)(h >> 16), (byte)(h >> 8), (byte)h);
    private static Color Mix(Color a, Color b, double t) => Color.FromArgb(255, (byte)(a.R + (b.R - a.R) * t), (byte)(a.G + (b.G - a.G) * t), (byte)(a.B + (b.B - a.B) * t));
    private static string Hex(uint h) => $"#{h:X6}";

    /// The same colours for the notes editor, and for the cards page.
    public string EditorCss
    {
        get
        {
            if (Id == "system") return "";
            var link = Glow is { } g ? Hex(g) : Dark == true ? $"color-mix(in srgb, {Hex(Accent)}, white 45%)" : Hex(Accent);
            var heads = Glow is { } h ? $".milkdown .ProseMirror :is(h1,h2,h3){{color:{Hex(h)}}}" : "";
            return $":root{{--page:{Hex(Page)}}}.milkdown{{--crepe-color-background:{Hex(Page)};--crepe-color-surface:{Hex(Panel)};--crepe-color-surface-low:{Hex(Panel)};--crepe-color-inline-area:{Hex(Panel)};--crepe-color-hover:color-mix(in srgb,{Hex(Panel)},{Hex(Accent)} 14%);--crepe-color-selected:color-mix(in srgb,{Hex(Panel)},{Hex(Accent)} 28%);--crepe-color-secondary:color-mix(in srgb,{Hex(Panel)},{Hex(Accent)} 30%);--crepe-color-primary:{link}}}" + heads;
        }
    }
    public string CardCss
    {
        get
        {
            if (Id == "system") return "";
            var link = Glow is { } g ? Hex(g) : Dark == true ? $"color-mix(in srgb, {Hex(Accent)}, white 45%)" : Hex(Accent);
            var glow = Glow is { } h ? $"--head:{Hex(h)};--edge:color-mix(in srgb,{Hex(h)},transparent 45%);" : "";
            return $":root{{--panel:{Hex(Panel)};--link:{link};{glow}}}body{{background:{Hex(Page)}}}";
        }
    }

    private static readonly string[] Keys =
    [
        "CardBackgroundFillColorDefaultBrush", "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrush", "ButtonBorderBrushPointerOver",
        "AccentFillColorDefaultBrush", "AccentFillColorSecondaryBrush", "AccentFillColorTertiaryBrush", "AccentTextFillColorPrimaryBrush",
        "SystemAccentColor", "SystemAccentColorLight1", "SystemAccentColorLight2", "SystemAccentColorLight3", "SystemAccentColorDark1", "SystemAccentColorDark2", "SystemAccentColorDark3",
        "NavigationViewDefaultPaneBackground", "NavigationViewExpandedPaneBackground", "NavigationViewContentBackground", "NavigationViewContentGridBorderBrush",
        "AccentButtonBackground", "AccentButtonBackgroundPointerOver", "AccentButtonBackgroundPressed", "AccentButtonForeground", "AccentButtonForegroundPointerOver", "AccentButtonForegroundPressed",
        "CheckBoxCheckBackgroundFillChecked", "CheckBoxCheckBackgroundFillCheckedPointerOver", "CheckBoxCheckBackgroundFillCheckedPressed", "CheckBoxCheckBackgroundStrokeChecked", "CheckBoxCheckBackgroundStrokeCheckedPointerOver",
        "ProgressBarForeground", "ProgressRingForegroundThemeBrush", "SliderTrackValueFill", "SliderThumbBackground", "SelectorBarItemSelectionIndicatorFill", "NavigationViewSelectionIndicatorForeground", "ToggleButtonBackgroundChecked", "ToggleButtonBackgroundCheckedPointerOver",
        "TextControlBackground", "TextControlBackgroundPointerOver", "TextControlBackgroundFocused", "ComboBoxBackground", "ContentDialogBackground", "FlyoutPresenterBackground", "MenuFlyoutPresenterBackground",
    ];

    /// Puts a theme on the window. Pages made before this keep their old colours, so the caller makes the page again.
    public static void Apply(Theme t, MainWindow main)
    {
        Current = t;
        var r = Application.Current.Resources;
        foreach (var k in Keys) r.Remove(k);
        var root = main.Root;
        if (t.Id != "system")
        {
            Color accent = Rgb(t.Accent), page = Rgb(t.Page), side = Rgb(t.Side), panel = Rgb(t.Panel);
            static SolidColorBrush B(Color c) => new(c);
            r["CardBackgroundFillColorDefaultBrush"] = B(panel);
            r["ButtonBackground"] = B(panel);
            r["ButtonBackgroundPointerOver"] = B(Mix(panel, accent, 0.16));
            r["ButtonBackgroundPressed"] = B(Mix(panel, accent, 0.3));
            var edge = t.Glow is { } g ? Rgb(g, 130) : Mix(panel, accent, 0.18);
            r["ButtonBorderBrush"] = B(edge);
            r["ButtonBorderBrushPointerOver"] = B(t.Glow is { } g2 ? Rgb(g2) : Mix(panel, accent, 0.5));
            r["AccentFillColorDefaultBrush"] = B(accent);
            r["AccentFillColorSecondaryBrush"] = B(Mix(accent, page, 0.1));
            r["AccentFillColorTertiaryBrush"] = B(Mix(accent, page, 0.2));
            r["AccentTextFillColorPrimaryBrush"] = B(t.Dark == true ? Mix(accent, Colors.White, 0.45) : accent);
            foreach (var k in new[] { "AccentButtonBackground", "CheckBoxCheckBackgroundFillChecked", "CheckBoxCheckBackgroundStrokeChecked", "ProgressBarForeground", "ProgressRingForegroundThemeBrush", "SliderTrackValueFill", "SliderThumbBackground", "SelectorBarItemSelectionIndicatorFill", "NavigationViewSelectionIndicatorForeground", "ToggleButtonBackgroundChecked" }) r[k] = B(accent);
            foreach (var k in new[] { "AccentButtonBackgroundPointerOver", "CheckBoxCheckBackgroundFillCheckedPointerOver", "CheckBoxCheckBackgroundStrokeCheckedPointerOver", "ToggleButtonBackgroundCheckedPointerOver" }) r[k] = B(Mix(accent, Colors.White, 0.12));
            foreach (var k in new[] { "AccentButtonBackgroundPressed", "CheckBoxCheckBackgroundFillCheckedPressed" }) r[k] = B(Mix(accent, Colors.Black, 0.15));
            foreach (var k in new[] { "AccentButtonForeground", "AccentButtonForegroundPointerOver", "AccentButtonForegroundPressed" }) r[k] = B(Colors.White);
            r["SystemAccentColor"] = accent;
            r["SystemAccentColorLight1"] = Mix(accent, Colors.White, 0.15);
            r["SystemAccentColorLight2"] = Mix(accent, Colors.White, 0.35);
            r["SystemAccentColorLight3"] = Mix(accent, Colors.White, 0.55);
            r["SystemAccentColorDark1"] = Mix(accent, Colors.Black, 0.15);
            r["SystemAccentColorDark2"] = Mix(accent, Colors.Black, 0.3);
            r["SystemAccentColorDark3"] = Mix(accent, Colors.Black, 0.45);
            r["NavigationViewDefaultPaneBackground"] = B(side);
            r["NavigationViewExpandedPaneBackground"] = B(side);
            r["NavigationViewContentBackground"] = B(page);
            r["NavigationViewContentGridBorderBrush"] = B(Colors.Transparent);
            foreach (var k in new[] { "TextControlBackground", "TextControlBackgroundPointerOver", "TextControlBackgroundFocused", "ComboBoxBackground" }) r[k] = B(panel);
            foreach (var k in new[] { "ContentDialogBackground", "FlyoutPresenterBackground", "MenuFlyoutPresenterBackground" }) r[k] = B(panel);
            main.SystemBackdrop = null;
            root.Background = B(side);
        }
        else
        {
            main.SystemBackdrop = new MicaBackdrop();
            root.Background = null;
        }
        // Asking for the other theme and back makes every control look its colours up again.
        var want = t.Dark is { } d ? d ? ElementTheme.Dark : ElementTheme.Light : ElementTheme.Default;
        root.RequestedTheme = want == ElementTheme.Dark ? ElementTheme.Light : ElementTheme.Dark;
        root.RequestedTheme = want;
        main.TitleColours(t);
    }
}
