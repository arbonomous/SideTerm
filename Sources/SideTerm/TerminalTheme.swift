import AppKit
import SwiftTerm

/// Curated dark terminal color themes tuned for frosted-glass HUD readability.
enum TerminalThemeID: String, CaseIterable, Identifiable {
    case ghosttyDark
    case tokyoNight
    case catppuccinMocha
    case dracula
    case nord

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ghosttyDark: return "Ghostty Dark"
        case .tokyoNight: return "Tokyo Night"
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .dracula: return "Dracula"
        case .nord: return "Nord"
        }
    }

    var theme: TerminalTheme {
        switch self {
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
    let ansiHexColors: [UInt32]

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

    // MARK: - Curated Palettes

    static let ghosttyDark = TerminalTheme(
        background: nsColor(hex: 0x16181D),
        foreground: nsColor(hex: 0xECEFF4),
        cursor: nsColor(hex: 0x7AA2F7),
        accent: nsColor(hex: 0x7AA2F7),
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
        ansiHexColors: [
            0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
            0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4
        ]
    )
}
