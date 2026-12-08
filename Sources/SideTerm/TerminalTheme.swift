import AppKit
import SwiftTerm

/// Curated vibrant and classic dark terminal color themes tuned for frosted-glass HUD readability.
enum TerminalThemeID: String, CaseIterable, Identifiable {
    // Vibrant Originals
    case synthwave84
    case cyberMint
    case sunsetEmber
    case bioluminescentAbyss
    case sakuraNeon
    case acidLime

    // Classics
    case ghosttyDark
    case tokyoNight
    case catppuccinMocha
    case dracula
    case nord

    var id: String { rawValue }

    var isVibrant: Bool {
        switch self {
        case .synthwave84, .cyberMint, .sunsetEmber, .bioluminescentAbyss, .sakuraNeon, .acidLime:
            return true
        case .ghosttyDark, .tokyoNight, .catppuccinMocha, .dracula, .nord:
            return false
        }
    }

    static var vibrantThemes: [TerminalThemeID] {
        allCases.filter(\.isVibrant)
    }

    static var classicThemes: [TerminalThemeID] {
        allCases.filter { !$0.isVibrant }
    }

    var displayName: String {
        switch self {
        case .synthwave84: return "Synthwave '84"
        case .cyberMint: return "Cyber Mint"
        case .sunsetEmber: return "Sunset Ember"
        case .bioluminescentAbyss: return "Bioluminescent"
        case .sakuraNeon: return "Sakura Neon"
        case .acidLime: return "Acid Lime"
        case .ghosttyDark: return "Ghostty Dark"
        case .tokyoNight: return "Tokyo Night"
        case .catppuccinMocha: return "Catppuccin"
        case .dracula: return "Dracula"
        case .nord: return "Nord"
        }
    }

    var theme: TerminalTheme {
        switch self {
        case .synthwave84: return .synthwave84
        case .cyberMint: return .cyberMint
        case .sunsetEmber: return .sunsetEmber
        case .bioluminescentAbyss: return .bioluminescentAbyss
        case .sakuraNeon: return .sakuraNeon
        case .acidLime: return .acidLime
        case .ghosttyDark: return .ghosttyDark
        case .tokyoNight: return .tokyoNight
        case .catppuccinMocha: return .catppuccinMocha
        case .dracula: return .dracula
        case .nord: return .nord
        }
    }
}

/// Terminal cursor appearance options mapped to SwiftTerm's `CursorStyle`.
enum TerminalCursorStyle: String, CaseIterable, Identifiable {
    case blinkBlock
    case steadyBlock
    case blinkBar
    case steadyBar
    case blinkUnderline
    case steadyUnderline

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blinkBlock: return "Block (Blinking)"
        case .steadyBlock: return "Block (Steady)"
        case .blinkBar: return "Bar (Blinking)"
        case .steadyBar: return "Bar (Steady)"
        case .blinkUnderline: return "Underline (Blinking)"
        case .steadyUnderline: return "Underline (Steady)"
        }
    }

    var swiftTermStyle: CursorStyle {
        switch self {
        case .blinkBlock: return .blinkBlock
        case .steadyBlock: return .steadyBlock
        case .blinkBar: return .blinkBar
        case .steadyBar: return .steadyBar
        case .blinkUnderline: return .blinkUnderline
        case .steadyUnderline: return .steadyUnderline
        }
    }
}

struct TerminalTheme {
    let background: NSColor
    let foreground: NSColor
    let cursor: NSColor
    let accent: NSColor
    let isVibrant: Bool
    let ansiHexColors: [UInt32]

    /// Four signature palette colors shown on Settings mini-terminal cards.
    var previewDotColors: [NSColor] {
        [1, 2, 4, 5].map { TerminalTheme.nsColor(hex: ansiHexColors[$0]) }
    }

    var swiftTermPalette: [SwiftTerm.Color] {
        ansiHexColors.map { TerminalTheme.swiftTermColor(hex: $0) }
    }

    static func nsColor(hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func swiftTermColor(hex: UInt32) -> SwiftTerm.Color {
        let r = UInt16((hex >> 16) & 0xFF) * 257
        let g = UInt16((hex >> 8) & 0xFF) * 257
        let b = UInt16(hex & 0xFF) * 257
        return SwiftTerm.Color(red: r, green: g, blue: b)
    }

    /// High-contrast ANSI palette used automatically when the user picks a light background color
    /// (white, sky blue, mint, warm cream, etc.) so terminal syntax colors stay crisp and readable.
    static let lightBackgroundAnsiHexes: [UInt32] = [
        0x1E222A, 0xC81E4B, 0x157A3E, 0xA66300, 0x1D5FD6, 0x7B2CBF, 0x0A7E8C, 0x4A5568,
        0x3B4252, 0xE11D48, 0x15803D, 0xB45309, 0x2563EB, 0x9333EA, 0x0E7490, 0x111827
    ]

    static var lightBackgroundPalette: [SwiftTerm.Color] {
        lightBackgroundAnsiHexes.map { swiftTermColor(hex: $0) }
    }
}

extension NSColor {
    /// Returns `true` when the color's perceived sRGB luminance is light enough to require dark ink/text.
    var isLightColor: Bool {
        guard let srgb = usingColorSpace(.sRGB) else { return false }
        let luminance = (0.299 * srgb.redComponent)
            + (0.587 * srgb.greenComponent)
            + (0.114 * srgb.blueComponent)
        return luminance > 0.56
    }
}

/// Multi-stop frosted glass background gradients.
enum BackgroundGradientID: String, CaseIterable, Identifiable {
    case none
    case aurora
    case sunset
    case neonCyber
    case oceanGlow
    case cottonCandy
    case peachFrost

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "None (Solid)"
        case .aurora: return "Aurora"
        case .sunset: return "Sunset Dusk"
        case .neonCyber: return "Neon Cyber"
        case .oceanGlow: return "Ocean Glow"
        case .cottonCandy: return "Cotton Candy"
        case .peachFrost: return "Peach Frost"
        }
    }

    var isLight: Bool {
        switch self {
        case .cottonCandy, .peachFrost:
            return true
        default:
            return false
        }
    }

    var stopHexes: [UInt32] {
        switch self {
        case .none: return []
        case .aurora: return [0x0A2533, 0x0D3B38, 0x261845]
        case .sunset: return [0x2C132E, 0x5C1D2E, 0x4A2518]
        case .neonCyber: return [0x151038, 0x3A1148, 0x0B2B44]
        case .oceanGlow: return [0x061529, 0x0B2E59, 0x0A3D4D]
        case .cottonCandy: return [0xD6ECFF, 0xF7D9F2, 0xE6DDFF]
        case .peachFrost: return [0xFFF3E2, 0xFFE0D6, 0xFAD4E4]
        }
    }

    var colors: [NSColor] {
        stopHexes.map { TerminalTheme.nsColor(hex: $0) }
    }
}

/// Selectable macOS `NSVisualEffectView.Material` presets.
enum GlassMaterialStyle: String, CaseIterable, Identifiable {
    case hudWindow
    case underWindow
    case sidebar
    case popover

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hudWindow: return "HUD Glass"
        case .underWindow: return "Soft Frost"
        case .sidebar: return "Sidebar Blur"
        case .popover: return "Clear Popover"
        }
    }

    var nsMaterial: NSVisualEffectView.Material {
        switch self {
        case .hudWindow: return .hudWindow
        case .underWindow: return .underWindowBackground
        case .sidebar: return .sidebar
        case .popover: return .popover
        }
    }
}

extension TerminalTheme {

    // MARK: - Vibrant Original Palettes

    static let synthwave84 = TerminalTheme(
        background: nsColor(hex: 0x1E1236),
        foreground: nsColor(hex: 0xF8F2FF),
        cursor: nsColor(hex: 0xFF2E97),
        accent: nsColor(hex: 0xFF2E97),
        isVibrant: true,
        ansiHexColors: [
            0x2A1B4A, 0xFF2E97, 0x72F1B8, 0xFEDE5D, 0x36F9F6, 0xC77DFF, 0x00E5FF, 0xF3E8FF,
            0x5E478A, 0xFF5CAD, 0x99F8CF, 0xFFE98A, 0x73FBFA, 0xDFACFF, 0x66F0FF, 0xFFFFFF
        ]
    )

    static let cyberMint = TerminalTheme(
        background: nsColor(hex: 0x0A1F1D),
        foreground: nsColor(hex: 0xE6FFF9),
        cursor: nsColor(hex: 0x00F5B8),
        accent: nsColor(hex: 0x00F5B8),
        isVibrant: true,
        ansiHexColors: [
            0x13332F, 0xFF5C8A, 0x00F5B8, 0xFFE066, 0x38D9FF, 0xB892FF, 0x2EF2E0, 0xCCFBF1,
            0x2B5B55, 0xFF85A8, 0x5CFFD6, 0xFFEB99, 0x7BE6FF, 0xD4BDFF, 0x7CF9EE, 0xFFFFFF
        ]
    )

    static let sunsetEmber = TerminalTheme(
        background: nsColor(hex: 0x241215),
        foreground: nsColor(hex: 0xFFF2EB),
        cursor: nsColor(hex: 0xFF6B4A),
        accent: nsColor(hex: 0xFF6B4A),
        isVibrant: true,
        ansiHexColors: [
            0x3B1D22, 0xFF4D6D, 0xFFB84D, 0xFFE066, 0xFF7B54, 0xF765A3, 0xFF9F68, 0xFFE5D9,
            0x6E3B44, 0xFF758F, 0xFFCC80, 0xFFEC99, 0xFF9E80, 0xFF94C2, 0xFFBE98, 0xFFFFFF
        ]
    )

    static let bioluminescentAbyss = TerminalTheme(
        background: nsColor(hex: 0x081729),
        foreground: nsColor(hex: 0xE6F7FF),
        cursor: nsColor(hex: 0x00E5FF),
        accent: nsColor(hex: 0x00E5FF),
        isVibrant: true,
        ansiHexColors: [
            0x102945, 0xFF5E7E, 0x4DFFB8, 0xFFD166, 0x3A86FF, 0x9B5DE5, 0x00E5FF, 0xCBEBFF,
            0x274C77, 0xFF85A1, 0x8AFFCF, 0xFFE194, 0x70A9FF, 0xBA8FF0, 0x66F0FF, 0xFFFFFF
        ]
    )

    static let sakuraNeon = TerminalTheme(
        background: nsColor(hex: 0x231326),
        foreground: nsColor(hex: 0xFFF0FA),
        cursor: nsColor(hex: 0xFF6AC1),
        accent: nsColor(hex: 0xFF6AC1),
        isVibrant: true,
        ansiHexColors: [
            0x3A2040, 0xFF5C93, 0x7BF1A8, 0xFFD97D, 0x8ECAE6, 0xFF6AC1, 0xE0B0FF, 0xFCE4F5,
            0x6A3D73, 0xFF85B0, 0xA8F7C5, 0xFFE6A8, 0xB3DFF2, 0xFF99D6, 0xEECDFF, 0xFFFFFF
        ]
    )

    static let acidLime = TerminalTheme(
        background: nsColor(hex: 0x111B11),
        foreground: nsColor(hex: 0xF1FFE8),
        cursor: nsColor(hex: 0xB8FF00),
        accent: nsColor(hex: 0xB8FF00),
        isVibrant: true,
        ansiHexColors: [
            0x1E2F1E, 0xFF477E, 0xB8FF00, 0xF9F871, 0x00F0B5, 0xC77DFF, 0x38F9D7, 0xDCF5D3,
            0x3E5C3E, 0xFF709B, 0xD2FF5C, 0xFCFBA3, 0x66F7D3, 0xDEA8FF, 0x80FBE6, 0xFFFFFF
        ]
    )

    // MARK: - Classic Dark Palettes

    static let ghosttyDark = TerminalTheme(
        background: nsColor(hex: 0x16181D),
        foreground: nsColor(hex: 0xECEFF4),
        cursor: nsColor(hex: 0x7AA2F7),
        accent: nsColor(hex: 0x7AA2F7),
        isVibrant: false,
        ansiHexColors: [
            0x2E3440, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xD8DEE9,
            0x4C566A, 0xFF7A93, 0xB9F27C, 0xFF9E64, 0x7DA6FF, 0xD1A8FF, 0x9AE2FF, 0xFFFFFF
        ]
    )

    static let tokyoNight = TerminalTheme(
        background: nsColor(hex: 0x1A1B26),
        foreground: nsColor(hex: 0xC0CAF5),
        cursor: nsColor(hex: 0xC0CAF5),
        accent: nsColor(hex: 0x7AA2F7),
        isVibrant: false,
        ansiHexColors: [
            0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
            0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5
        ]
    )

    static let catppuccinMocha = TerminalTheme(
        background: nsColor(hex: 0x1E1E2E),
        foreground: nsColor(hex: 0xCDD6F4),
        cursor: nsColor(hex: 0xF5E0DC),
        accent: nsColor(hex: 0xCBA6F7),
        isVibrant: false,
        ansiHexColors: [
            0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
            0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8
        ]
    )

    static let dracula = TerminalTheme(
        background: nsColor(hex: 0x282A36),
        foreground: nsColor(hex: 0xF8F8F2),
        cursor: nsColor(hex: 0xFF79C6),
        accent: nsColor(hex: 0xBD93F9),
        isVibrant: false,
        ansiHexColors: [
            0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
            0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF
        ]
    )

    static let nord = TerminalTheme(
        background: nsColor(hex: 0x2E3440),
        foreground: nsColor(hex: 0xECEFF4),
        cursor: nsColor(hex: 0x88C0D0),
        accent: nsColor(hex: 0x88C0D0),
        isVibrant: false,
        ansiHexColors: [
            0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
            0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4
        ]
    )
}
