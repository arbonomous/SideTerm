import AppKit
import SwiftUI
import KeyboardShortcuts

/// Screen edge to which the SideTerm panel docks.
enum DockEdge: String, CaseIterable, Identifiable {
    case left
    case right

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        }
    }

    var statusBarSymbolName: String {
        switch self {
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        }
    }
}

/// Centralized `UserDefaults` keys, bounds, and defaults shared by AppKit and SwiftUI components.
enum SideTermDefaults {
    static let dockEdgeKey = "sideTerm.dockEdge"
    static let panelWidthKey = "sideTerm.panelWidth"
    static let isPinnedKey = "sideTerm.isPinned"
    static let useVibrancyKey = "sideTerm.useVibrancy"
    static let panelOpacityKey = "sideTerm.panelOpacity"
    static let hoverToPeekKey = "sideTerm.hoverToPeek"
    static let autoHideOnBlurKey = "sideTerm.autoHideOnBlur"
    static let themeIDKey = "sideTerm.themeID"
    static let fontFamilyKey = "sideTerm.fontFamily"
    static let fontSizeKey = "sideTerm.fontSize"
    static let cursorStyleKey = "sideTerm.cursorStyle"

    static let minPanelWidth: CGFloat = 300
    static let maxPanelWidth: CGFloat = 900
    static let defaultPanelWidth: Double = 520
    static let minOpacity: Double = 0.35
    static let maxOpacity: Double = 1.0
    static let defaultPanelOpacity: Double = 0.78
    static let minFontSize: Double = 10
    static let maxFontSize: Double = 24
    static let defaultFontSize: Double = 13
    static let defaultFontFamily: String = "SF Mono"

    static let candidateFontFamilies: [String] = [
        "SF Mono",
        "Menlo",
        "Monaco",
        "JetBrains Mono",
        "Fira Code",
        "MesloLGS NF",
        "Hack",
        "Cascadia Code",
        "Source Code Pro"
    ]

    static var availableFontFamilies: [String] {
        let installed = Set(NSFontManager.shared.availableFontFamilies)
        let filtered = candidateFontFamilies.filter { family in
            family == "SF Mono" || installed.contains(family)
        }
        return filtered.isEmpty ? ["SF Mono", "Menlo", "Monaco"] : filtered
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            dockEdgeKey: DockEdge.left.rawValue,
            panelWidthKey: defaultPanelWidth,
            isPinnedKey: false,
            useVibrancyKey: true,
            panelOpacityKey: defaultPanelOpacity,
            hoverToPeekKey: true,
            autoHideOnBlurKey: true,
            themeIDKey: TerminalThemeID.ghosttyDark.rawValue,
            fontFamilyKey: defaultFontFamily,
            fontSizeKey: defaultFontSize,
            cursorStyleKey: TerminalCursorStyle.blinkBlock.rawValue
        ])
    }

    static var dockEdge: DockEdge {
        get {
            guard let raw = UserDefaults.standard.string(forKey: dockEdgeKey),
                  let edge = DockEdge(rawValue: raw) else {
                return .left
            }
            return edge
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: dockEdgeKey)
        }
    }

    static var panelWidth: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: panelWidthKey)
            let value = stored > 0 ? CGFloat(stored) : CGFloat(defaultPanelWidth)
            return min(max(value, minPanelWidth), maxPanelWidth)
        }
        set {
            let clamped = min(max(newValue, minPanelWidth), maxPanelWidth)
            UserDefaults.standard.set(Double(clamped), forKey: panelWidthKey)
        }
    }

    static var isPinned: Bool {
        get { UserDefaults.standard.bool(forKey: isPinnedKey) }
        set { UserDefaults.standard.set(newValue, forKey: isPinnedKey) }
    }

    static var useVibrancy: Bool {
        get { UserDefaults.standard.bool(forKey: useVibrancyKey) }
        set { UserDefaults.standard.set(newValue, forKey: useVibrancyKey) }
    }

    static var panelOpacity: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: panelOpacityKey)
            guard stored > 0 else { return defaultPanelOpacity }
            return min(max(stored, minOpacity), maxOpacity)
        }
        set {
            let clamped = min(max(newValue, minOpacity), maxOpacity)
            UserDefaults.standard.set(clamped, forKey: panelOpacityKey)
        }
    }

    static var hoverToPeek: Bool {
        get { UserDefaults.standard.bool(forKey: hoverToPeekKey) }
        set { UserDefaults.standard.set(newValue, forKey: hoverToPeekKey) }
    }

    static var autoHideOnBlur: Bool {
        get { UserDefaults.standard.bool(forKey: autoHideOnBlurKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoHideOnBlurKey) }
    }

    static var themeID: TerminalThemeID {
        get {
            guard let raw = UserDefaults.standard.string(forKey: themeIDKey),
                  let id = TerminalThemeID(rawValue: raw) else {
                return .ghosttyDark
            }
            return id
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: themeIDKey)
        }
    }

    static var fontFamily: String {
        get {
            let stored = UserDefaults.standard.string(forKey: fontFamilyKey)
            return (stored?.isEmpty == false) ? stored! : defaultFontFamily
        }
        set {
            UserDefaults.standard.set(newValue, forKey: fontFamilyKey)
        }
    }

    static var fontSize: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: fontSizeKey)
            guard stored > 0 else { return defaultFontSize }
            return min(max(stored, minFontSize), maxFontSize)
        }
        set {
            let clamped = min(max(newValue, minFontSize), maxFontSize)
            UserDefaults.standard.set(clamped, forKey: fontSizeKey)
        }
    }

    static var cursorStyle: TerminalCursorStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: cursorStyleKey),
                  let style = TerminalCursorStyle(rawValue: raw) else {
                return .blinkBlock
            }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: cursorStyleKey)
        }
    }
}

/// Native macOS Settings window content backed by `@AppStorage`.
struct SettingsView: View {
    @AppStorage(SideTermDefaults.dockEdgeKey) private var dockEdgeRaw: String = DockEdge.left.rawValue
    @AppStorage(SideTermDefaults.panelWidthKey) private var panelWidth: Double = SideTermDefaults.defaultPanelWidth
    @AppStorage(SideTermDefaults.useVibrancyKey) private var useVibrancy: Bool = true
    @AppStorage(SideTermDefaults.panelOpacityKey) private var panelOpacity: Double = SideTermDefaults.defaultPanelOpacity
    @AppStorage(SideTermDefaults.hoverToPeekKey) private var hoverToPeek: Bool = true
    @AppStorage(SideTermDefaults.autoHideOnBlurKey) private var autoHideOnBlur: Bool = true
    @AppStorage(SideTermDefaults.themeIDKey) private var themeIDRaw: String = TerminalThemeID.ghosttyDark.rawValue
    @AppStorage(SideTermDefaults.fontFamilyKey) private var fontFamily: String = SideTermDefaults.defaultFontFamily
    @AppStorage(SideTermDefaults.fontSizeKey) private var fontSize: Double = SideTermDefaults.defaultFontSize
    @AppStorage(SideTermDefaults.cursorStyleKey) private var cursorStyleRaw: String = TerminalCursorStyle.blinkBlock.rawValue

    private let fontFamilies = SideTermDefaults.availableFontFamilies

    private var dockEdgeBinding: Binding<DockEdge> {
        Binding(
            get: { DockEdge(rawValue: dockEdgeRaw) ?? .left },
            set: { dockEdgeRaw = $0.rawValue }
        )
    }

    private var themeBinding: Binding<TerminalThemeID> {
        Binding(
            get: { TerminalThemeID(rawValue: themeIDRaw) ?? .ghosttyDark },
            set: { themeIDRaw = $0.rawValue }
        )
    }

    private var cursorStyleBinding: Binding<TerminalCursorStyle> {
        Binding(
            get: { TerminalCursorStyle(rawValue: cursorStyleRaw) ?? .blinkBlock },
            set: { cursorStyleRaw = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section("Shortcut") {
                KeyboardShortcuts.Recorder("Toggle SideTerm:", name: .toggleSideTerm)
            }

            Section("Layout") {
                Picker("Docked Edge", selection: dockEdgeBinding) {
                    ForEach(DockEdge.allCases) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Default Panel Width")
                        Spacer()
                        Text("\(Int(panelWidth.rounded())) px")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $panelWidth,
                        in: Double(SideTermDefaults.minPanelWidth)...Double(SideTermDefaults.maxPanelWidth),
                        step: 10
                    )
                }
            }

            Section("Theme & Typography") {
                Picker("Color Theme", selection: themeBinding) {
                    ForEach(TerminalThemeID.allCases) { themeID in
                        HStack(spacing: 8) {
                            ThemeSwatchView(theme: themeID.theme)
                            Text(themeID.displayName)
                        }
                        .tag(themeID)
                    }
                }

                Picker("Font Family", selection: $fontFamily) {
                    ForEach(fontFamilies, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Font Size")
                        Spacer()
                        Text("\(Int(fontSize.rounded())) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $fontSize,
                        in: SideTermDefaults.minFontSize...SideTermDefaults.maxFontSize,
                        step: 1
                    )
                }

                Picker("Cursor Style", selection: cursorStyleBinding) {
                    ForEach(TerminalCursorStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
            }

            Section("Frosted Glass") {
                Toggle("Frosted Glass Vibrancy", isOn: $useVibrancy)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(useVibrancy ? "Glass Tint Density" : "Background Opacity")
                        Spacer()
                        Text("\(Int((panelOpacity * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $panelOpacity,
                        in: SideTermDefaults.minOpacity...SideTermDefaults.maxOpacity,
                        step: 0.01
                    )
                }
            }

            Section("Behavior") {
                Toggle("Hover Screen Edge to Peek (250ms)", isOn: $hoverToPeek)
                Toggle("Auto-Hide on Focus Loss (when unpinned)", isOn: $autoHideOnBlur)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 575)
    }
}

private struct ThemeSwatchView: View {
    let theme: TerminalTheme

    var body: some View {
        HStack(spacing: 2) {
            Circle()
                .fill(Color(nsColor: theme.background))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                .frame(width: 10, height: 10)
            Circle()
                .fill(Color(nsColor: theme.accent))
                .frame(width: 10, height: 10)
        }
    }
}
