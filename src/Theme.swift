import SwiftUI

// One row of ActivityWatch's theme table — `aw-qtui/src/theme.h`'s `kThemes[]`,
// field for field with the Android shell's `Theme.kt` and the desktop's
// `ThemePalette`. A theme picked on the phone is the theme the desktop opens in:
// both read the same `theme` row out of the same `quire.db`.

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

struct RGB {
    let r: Double
    let g: Double
    let b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    var color: Color {
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    func lerp(_ other: RGB, _ t: Double) -> RGB {
        return RGB(
            r + (other.r - r) * t,
            g + (other.g - g) * t,
            b + (other.b - b) * t
        )
    }

    var luminance: Double {
        func channel(_ v: Double) -> Double {
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    func contrast(_ other: RGB) -> Double {
        let a = luminance
        let b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

struct ThemePalette: Identifiable {
    let id: String
    let name: String
    let emoji: String
    let light: Bool
    let bg: RGB
    let bgElev: RGB
    let bgElev2: RGB
    let border: RGB
    let fg: RGB
    let fgMuted: RGB
    let accent: RGB
    let danger: RGB
    let ok: RGB
    /// The second stop of the page ramp. Equal to `bg` for the nine flat themes.
    let grad2: RGB
}

/// AW's twelve themes, in `kThemes[]` order. `midnight` is AW's default and ours.
let quireThemeCatalog: [ThemePalette] = [
    ThemePalette(id: "midnight", name: "暗夜蓝", emoji: "🌙", light: false,
                 bg: RGB(hex: 0x1A1D21), bgElev: RGB(hex: 0x22262C), bgElev2: RGB(hex: 0x2A2F37),
                 border: RGB(hex: 0x343A44), fg: RGB(hex: 0xE6E6E6), fgMuted: RGB(hex: 0x9AA4B0),
                 accent: RGB(hex: 0x4C8BF5), danger: RGB(hex: 0xE5534B), ok: RGB(hex: 0x3FB950),
                 grad2: RGB(hex: 0x1A1D21)),
    ThemePalette(id: "graphite", name: "石墨灰", emoji: "🪨", light: false,
                 bg: RGB(hex: 0x161B22), bgElev: RGB(hex: 0x1F242C), bgElev2: RGB(hex: 0x282E36),
                 border: RGB(hex: 0x363D46), fg: RGB(hex: 0xE6EDF3), fgMuted: RGB(hex: 0x8B949E),
                 accent: RGB(hex: 0x2F81F7), danger: RGB(hex: 0xF85149), ok: RGB(hex: 0x3FB950),
                 grad2: RGB(hex: 0x161B22)),
    ThemePalette(id: "violet", name: "紫罗兰", emoji: "💜", light: false,
                 bg: RGB(hex: 0x17151F), bgElev: RGB(hex: 0x211E2D), bgElev2: RGB(hex: 0x2B2738),
                 border: RGB(hex: 0x3A3550), fg: RGB(hex: 0xE8E6F0), fgMuted: RGB(hex: 0x9D97B5),
                 accent: RGB(hex: 0xA78BFA), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x17151F)),
    ThemePalette(id: "emerald", name: "森林绿", emoji: "🌲", light: false,
                 bg: RGB(hex: 0x0F1A16), bgElev: RGB(hex: 0x16241E), bgElev2: RGB(hex: 0x1D2F27),
                 border: RGB(hex: 0x2A4238), fg: RGB(hex: 0xE2EFE7), fgMuted: RGB(hex: 0x93B3A4),
                 accent: RGB(hex: 0x34D399), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x22C55E),
                 grad2: RGB(hex: 0x0F1A16)),
    ThemePalette(id: "amber", name: "琥珀暖", emoji: "🔥", light: false,
                 bg: RGB(hex: 0x1C1712), bgElev: RGB(hex: 0x241D16), bgElev2: RGB(hex: 0x2E251B),
                 border: RGB(hex: 0x45392A), fg: RGB(hex: 0xF0E6D6), fgMuted: RGB(hex: 0xB8A68A),
                 accent: RGB(hex: 0xF59E0B), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x1C1712)),
    ThemePalette(id: "ocean", name: "海洋青", emoji: "🌊", light: false,
                 bg: RGB(hex: 0x0B1A22), bgElev: RGB(hex: 0x10222C), bgElev2: RGB(hex: 0x16303C),
                 border: RGB(hex: 0x20404F), fg: RGB(hex: 0xD8EEF7), fgMuted: RGB(hex: 0x86B3C4),
                 accent: RGB(hex: 0x22D3EE), danger: RGB(hex: 0xFB7185), ok: RGB(hex: 0x2DD4BF),
                 grad2: RGB(hex: 0x0B1A22)),
    ThemePalette(id: "rose", name: "珊瑚红", emoji: "🌹", light: false,
                 bg: RGB(hex: 0x1A1216), bgElev: RGB(hex: 0x221820), bgElev2: RGB(hex: 0x2C2029),
                 border: RGB(hex: 0x43313A), fg: RGB(hex: 0xF0E4E9), fgMuted: RGB(hex: 0xBB9FA9),
                 accent: RGB(hex: 0xFB7185), danger: RGB(hex: 0xF43F5E), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x1A1216)),
    ThemePalette(id: "light", name: "明亮", emoji: "☀️", light: true,
                 bg: RGB(hex: 0xF5F6F8), bgElev: RGB(hex: 0xFFFFFF), bgElev2: RGB(hex: 0xECEFF3),
                 border: RGB(hex: 0xD9DEE5), fg: RGB(hex: 0x24292F), fgMuted: RGB(hex: 0x6B7280),
                 accent: RGB(hex: 0x2F6FED), danger: RGB(hex: 0xD13438), ok: RGB(hex: 0x1A7F37),
                 grad2: RGB(hex: 0xF5F6F8)),
    // ---- the four gradient themes: `bg` is the top stop, `grad2` the bottom ----
    ThemePalette(id: "jade", name: "翡翠绿", emoji: "💎", light: false,
                 bg: RGB(hex: 0x0F4938), bgElev: RGB(hex: 0x143F35), bgElev2: RGB(hex: 0x1B4F43),
                 border: RGB(hex: 0x2A4F46), fg: RGB(hex: 0xE6EEF0), fgMuted: RGB(hex: 0x8FA8A6),
                 accent: RGB(hex: 0x34D399), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x22C55E),
                 grad2: RGB(hex: 0x0A2442)),
    ThemePalette(id: "deepblue", name: "深空蓝", emoji: "🌌", light: false,
                 bg: RGB(hex: 0x0D2A49), bgElev: RGB(hex: 0x112F4E), bgElev2: RGB(hex: 0x173B5F),
                 border: RGB(hex: 0x1E3A57), fg: RGB(hex: 0xE3ECF5), fgMuted: RGB(hex: 0x8AA3BD),
                 accent: RGB(hex: 0x38BDF8), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x060F1E)),
    ThemePalette(id: "twilight", name: "暮光紫", emoji: "🌆", light: false,
                 bg: RGB(hex: 0x2B1D45), bgElev: RGB(hex: 0x312250), bgElev2: RGB(hex: 0x3A2A63),
                 border: RGB(hex: 0x413566), fg: RGB(hex: 0xECE8F5), fgMuted: RGB(hex: 0xA395C4),
                 accent: RGB(hex: 0xC084FC), danger: RGB(hex: 0xF87171), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x120A24)),
    ThemePalette(id: "crimson", name: "荣艳红", emoji: "🌺", light: false,
                 bg: RGB(hex: 0x471524), bgElev: RGB(hex: 0x4C1A2A), bgElev2: RGB(hex: 0x5C2235),
                 border: RGB(hex: 0x5C2E3E), fg: RGB(hex: 0xF5E8EC), fgMuted: RGB(hex: 0xC09AA6),
                 accent: RGB(hex: 0xF87171), danger: RGB(hex: 0xE11D48), ok: RGB(hex: 0x34D399),
                 grad2: RGB(hex: 0x1C0B14))
]

private let themeIndex: [String: ThemePalette] = {
    var map: [String: ThemePalette] = [:]
    for theme in quireThemeCatalog { map[theme.id] = theme }
    return map
}()

func themeById(_ id: String) -> ThemePalette {
    return themeIndex[id] ?? themeIndex["midnight"]!
}

/// The row a stored id resolves to. `system` follows the device; `dark` is the
/// pre-catalog spelling of midnight, still written by older shells.
func resolveTheme(_ id: String, systemDark: Bool) -> ThemePalette {
    switch id {
    case "system", "":
        return themeById(systemDark ? "midnight" : "light")
    case "dark":
        return themeById("midnight")
    default:
        return themeById(id)
    }
}

/// The lightest `bg → fg` blend whose line clears `minRatio`:1 against **both**
/// stops of the page ramp, found by bisection.
private func plateBorderFor(_ p: ThemePalette, _ minRatio: Double = 2.2) -> RGB {
    func clears(_ fraction: Double) -> Bool {
        let c = p.bg.lerp(p.fg, fraction)
        return c.contrast(p.bg) >= minRatio && c.contrast(p.grad2) >= minRatio
    }
    var lo = 0.0
    var hi = 1.0
    if !clears(hi) { return p.fg }
    while hi - lo > 0.001 {
        let mid = (lo + hi) / 2.0
        if clears(mid) { hi = mid } else { lo = mid }
    }
    return p.bg.lerp(p.fg, hi)
}

/// The muted ink, solved the way the plate edge is: the catalog's raw `fg-muted`
/// where it already clears 4.5:1 against both stops, else the lightest blend that does.
private func mutedFor(_ p: ThemePalette, _ minRatio: Double = 4.5) -> RGB {
    func clears(_ fraction: Double) -> Bool {
        let c = p.fgMuted.lerp(p.fg, fraction)
        return c.contrast(p.bg) >= minRatio && c.contrast(p.grad2) >= minRatio
    }
    if clears(0) { return p.fgMuted }
    var lo = 0.0
    var hi = 1.0
    if !clears(hi) { return p.fg }
    while hi - lo > 0.001 {
        let mid = (lo + hi) / 2.0
        if clears(mid) { hi = mid } else { lo = mid }
    }
    return p.fgMuted.lerp(p.fg, hi)
}

struct QuireColors {
    let background: Color
    let sidebar: Color
    let surface: Color
    let surfaceHover: Color
    let surfaceSelected: Color
    let card: Color
    let cardBorder: Color
    let plateBorder: Color
    let codeBackground: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let border: Color
    let borderStrong: Color
    let divider: Color
    let accent: Color
    let accentSoft: Color
    let accentText: Color
    let danger: Color
    let calloutBackground: Color
    let scrim: Color
    let isDark: Bool
}

/// The semantic palette the whole UI reads, derived from one catalog row. Ported
/// token for token from the Android shell's `colorsFor`.
func colorsFor(_ p: ThemePalette) -> QuireColors {
    let black = RGB(0, 0, 0)
    let white = RGB(1, 1, 1)
    let accentSoft = p.accent.lerp(p.bg, 0.84)
    return QuireColors(
        background: p.bg.color,
        sidebar: p.bgElev.color,
        surface: p.bgElev.color,
        surfaceHover: p.bgElev2.color,
        surfaceSelected: p.bgElev2.lerp(p.accent, 0.22).color,
        card: (p.light ? black : white).color.opacity(p.light ? 0.06 : 0.08),
        cardBorder: (p.light ? black : white).color.opacity(p.light ? 0.08 : 0.12),
        plateBorder: plateBorderFor(p).color,
        codeBackground: p.bg.lerp(black, p.light ? 0.03 : 0.35).color,
        textPrimary: p.fg.color,
        textSecondary: p.fg.lerp(p.fgMuted, 0.55).color,
        textMuted: mutedFor(p).color,
        border: p.border.color,
        borderStrong: p.border.lerp(p.fg, 0.14).color,
        divider: p.border.color,
        accent: p.accent.color,
        accentSoft: accentSoft.color,
        accentText: (p.light ? p.accent.lerp(black, 0.25) : p.accent.lerp(white, 0.30)).color,
        danger: p.danger.color,
        calloutBackground: accentSoft.color,
        scrim: Color.black.opacity(p.light ? 0.35 : 0.55),
        isDark: !p.light
    )
}

private struct QuireColorsKey: EnvironmentKey {
    static let defaultValue = colorsFor(themeById("midnight"))
}

private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = themeById("midnight")
}

extension EnvironmentValues {
    var quireColors: QuireColors {
        get { self[QuireColorsKey.self] }
        set { self[QuireColorsKey.self] = newValue }
    }

    var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

/// Spacing ladder — the only allowed steps, same numbers as `Theme.kt`.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    static let xs: CGFloat = 3
    static let sm: CGFloat = 5
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
}

/// The type scale: the document tier is the desktop's numbers; the chrome tier
/// is sized for a finger.
enum QuireType {
    static let pageTitle = Font.system(size: 30, weight: .semibold)
    static let h1 = Font.system(size: 28, weight: .semibold)
    static let h2 = Font.system(size: 22, weight: .semibold)
    static let h3 = Font.system(size: 18, weight: .semibold)
    static let body = Font.system(size: 16)
    static let code = Font.system(size: 14, design: .monospaced)
    static let ui = Font.system(size: 14)
    static let caption = Font.system(size: 12)
}

/// Notion-style block swatches, slot 0 = inherit, 1..9 = gray..red.
func blockTextColor(_ slot: Int, _ dark: Bool) -> Color {
    switch slot {
    case 0: return Color(hex: dark ? 0xE7E7EA : 0x1F2328)
    case 1: return Color(hex: dark ? 0x9B9A97 : 0x787774)
    case 2: return Color(hex: dark ? 0xC3996B : 0x9F6B53)
    case 3: return Color(hex: dark ? 0xE28D50 : 0xBD6408)
    case 4: return Color(hex: dark ? 0xDCAE3F : 0xA87718)
    case 5: return Color(hex: dark ? 0x6BA584 : 0x448361)
    case 6: return Color(hex: dark ? 0x5B9BC4 : 0x337EA9)
    case 7: return Color(hex: dark ? 0xAD7FB8 : 0x9065B0)
    case 8: return Color(hex: dark ? 0xD3709F : 0xC14C8A)
    default: return Color(hex: dark ? 0xE06D66 : 0xD44C47)
    }
}

func blockBackgroundColor(_ slot: Int, _ dark: Bool) -> Color {
    switch slot {
    case 0: return Color.clear
    case 1: return Color(hex: dark ? 0x2F2F2F : 0xF1F1EF)
    case 2: return Color(hex: dark ? 0x2E2420 : 0xF4EEEE)
    case 3: return Color(hex: dark ? 0x38291C : 0xFAEBDD)
    case 4: return Color(hex: dark ? 0x372C14 : 0xFBF3DB)
    case 5: return Color(hex: dark ? 0x1E2C21 : 0xEDF3EC)
    case 6: return Color(hex: dark ? 0x1D272E : 0xE7F3F8)
    case 7: return Color(hex: dark ? 0x2A2233 : 0xF6F3F9)
    case 8: return Color(hex: dark ? 0x322028 : 0xFAF1F5)
    default: return Color(hex: dark ? 0x37201F : 0xFDEBEC)
    }
}

/// The page ramp: gradient themes paint `bg` into `grad2`; flat ones hand back
/// two equal stops. One surface for the whole window so the ramp is continuous.
struct PageBackground: View {
    let palette: ThemePalette

    var body: some View {
        LinearGradient(
            colors: [palette.bg.color, palette.grad2.color],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}
