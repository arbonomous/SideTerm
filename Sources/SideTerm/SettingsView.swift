import AppKit
import ServiceManagement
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
    static let autoHideOnMouseLeaveKey = "sideTerm.autoHideOnMouseLeave"
    static let themeIDKey = "sideTerm.themeID"
    static let fontFamilyKey = "sideTerm.fontFamily"
    static let fontSizeKey = "sideTerm.fontSize"
    static let cursorStyleKey = "sideTerm.cursorStyle"
    static let useCustomBackgroundKey = "sideTerm.useCustomBackground"
    static let customBackgroundHexKey = "sideTerm.customBackgroundHex"
    static let backgroundGradientKey = "sideTerm.backgroundGradient"
    static let glassMaterialKey = "sideTerm.glassMaterial"
    static let autoCheckUpdatesKey = "sideTerm.autoCheckUpdates"
    static let mcpEnabledKey = "sideTerm.mcpEnabled"
    static let mcpPortKey = "sideTerm.mcpPort"
    static let mcpTokenKey = "sideTerm.mcpToken"
    static let mcpRequireApprovalKey = "sideTerm.mcpRequireApproval"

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
    static let defaultCustomBackgroundHex: String = "#1B1538"
    static let defaultMCPPort: Int = 47821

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
            autoHideOnMouseLeaveKey: true,
            themeIDKey: TerminalThemeID.ghosttyDark.rawValue,
            fontFamilyKey: defaultFontFamily,
            fontSizeKey: defaultFontSize,
            cursorStyleKey: TerminalCursorStyle.blinkBlock.rawValue,
            useCustomBackgroundKey: false,
            customBackgroundHexKey: defaultCustomBackgroundHex,
            backgroundGradientKey: BackgroundGradientID.none.rawValue,
            glassMaterialKey: GlassMaterialStyle.hudWindow.rawValue,
            autoCheckUpdatesKey: true,
            mcpEnabledKey: true,
            mcpPortKey: defaultMCPPort,
            mcpRequireApprovalKey: true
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

    static var autoHideOnMouseLeave: Bool {
        get { UserDefaults.standard.bool(forKey: autoHideOnMouseLeaveKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoHideOnMouseLeaveKey) }
    }

    static var autoCheckUpdates: Bool {
        get { UserDefaults.standard.bool(forKey: autoCheckUpdatesKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoCheckUpdatesKey) }
    }

    static var mcpEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: mcpEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: mcpEnabledKey) }
    }

    static var mcpPort: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: mcpPortKey)
            return (1024...65535).contains(stored) ? stored : defaultMCPPort
        }
        set {
            let clamped = min(max(newValue, 1024), 65535)
            UserDefaults.standard.set(clamped, forKey: mcpPortKey)
        }
    }

    static var mcpToken: String {
        get {
            if let existing = UserDefaults.standard.string(forKey: mcpTokenKey), !existing.isEmpty {
                return existing
            }
            let generated = MCPServer.generateToken()
            UserDefaults.standard.set(generated, forKey: mcpTokenKey)
            return generated
        }
        set {
            UserDefaults.standard.set(newValue, forKey: mcpTokenKey)
        }
    }

    static var mcpRequireApproval: Bool {
        get { UserDefaults.standard.bool(forKey: mcpRequireApprovalKey) }
        set { UserDefaults.standard.set(newValue, forKey: mcpRequireApprovalKey) }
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

    static var useCustomBackground: Bool {
        get { UserDefaults.standard.bool(forKey: useCustomBackgroundKey) }
        set { UserDefaults.standard.set(newValue, forKey: useCustomBackgroundKey) }
    }

    static var customBackgroundHex: String {
        get {
            let stored = UserDefaults.standard.string(forKey: customBackgroundHexKey)
            return (stored?.isEmpty == false) ? stored! : defaultCustomBackgroundHex
        }
        set {
            UserDefaults.standard.set(newValue, forKey: customBackgroundHexKey)
        }
    }

    static var effectiveBackgroundColor: NSColor {
        if useCustomBackground {
            return colorFromHex(customBackgroundHex)
        }
        return themeID.theme.background
    }

    static func colorFromHex(_ hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return TerminalTheme.nsColor(hex: 0x1B1538)
        }
        return TerminalTheme.nsColor(hex: value)
    }

    static var backgroundGradient: BackgroundGradientID {
        get {
            guard let raw = UserDefaults.standard.string(forKey: backgroundGradientKey),
                  let id = BackgroundGradientID(rawValue: raw) else {
                return .none
            }
            return id
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: backgroundGradientKey)
        }
    }

    static var glassMaterial: GlassMaterialStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: glassMaterialKey),
                  let style = GlassMaterialStyle(rawValue: raw) else {
                return .hudWindow
            }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: glassMaterialKey)
        }
    }

    static func hexFromColor(_ color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else {
            return defaultCustomBackgroundHex
        }
        let r = Int(round(min(max(srgb.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(srgb.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(srgb.blueComponent, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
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
    @AppStorage(SideTermDefaults.autoHideOnMouseLeaveKey) private var autoHideOnMouseLeave: Bool = true
    @AppStorage(SideTermDefaults.themeIDKey) private var themeIDRaw: String = TerminalThemeID.ghosttyDark.rawValue
    @AppStorage(SideTermDefaults.fontFamilyKey) private var fontFamily: String = SideTermDefaults.defaultFontFamily
    @AppStorage(SideTermDefaults.fontSizeKey) private var fontSize: Double = SideTermDefaults.defaultFontSize
    @AppStorage(SideTermDefaults.cursorStyleKey) private var cursorStyleRaw: String = TerminalCursorStyle.blinkBlock.rawValue
    @AppStorage(SideTermDefaults.useCustomBackgroundKey) private var useCustomBackground: Bool = false
    @AppStorage(SideTermDefaults.customBackgroundHexKey) private var customBackgroundHex: String = SideTermDefaults.defaultCustomBackgroundHex
    @AppStorage(SideTermDefaults.backgroundGradientKey) private var backgroundGradientRaw: String = BackgroundGradientID.none.rawValue
    @AppStorage(SideTermDefaults.glassMaterialKey) private var glassMaterialRaw: String = GlassMaterialStyle.hudWindow.rawValue
    @AppStorage(SideTermDefaults.autoCheckUpdatesKey) private var autoCheckUpdates: Bool = true
    @AppStorage(SideTermDefaults.mcpEnabledKey) private var mcpEnabled: Bool = true
    @AppStorage(SideTermDefaults.mcpPortKey) private var mcpPort: Int = SideTermDefaults.defaultMCPPort
    @AppStorage(SideTermDefaults.mcpRequireApprovalKey) private var mcpRequireApproval: Bool = true
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var mcpServer = MCPServer.shared
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var copiedFeedback: String?

    private let fontFamilies = SideTermDefaults.availableFontFamilies
    private let quickBackgroundSwatches: [(name: String, hex: String)] = [
        ("White", "#F5F7FA"),
        ("Warm Cream", "#FDF6E3"),
        ("Sky Blue", "#D6ECFF"),
        ("Mint Green", "#D4F7E6"),
        ("Soft Rose", "#FFE0E6"),
        ("Coral Red", "#D93848"),
        ("Royal Blue", "#1D4ED8"),
        ("Emerald Green", "#0F766E"),
        ("Deep Indigo", "#1D1645")
    ]

    private var dockEdgeBinding: Binding<DockEdge> {
        Binding(
            get: { DockEdge(rawValue: dockEdgeRaw) ?? .left },
            set: { dockEdgeRaw = $0.rawValue }
        )
    }

    private var selectedThemeID: TerminalThemeID {
        TerminalThemeID(rawValue: themeIDRaw) ?? .ghosttyDark
    }

    private var selectedGradient: BackgroundGradientID {
        BackgroundGradientID(rawValue: backgroundGradientRaw) ?? .none
    }

    private var glassMaterialBinding: Binding<GlassMaterialStyle> {
        Binding(
            get: { GlassMaterialStyle(rawValue: glassMaterialRaw) ?? .hudWindow },
            set: { glassMaterialRaw = $0.rawValue }
        )
    }

    private var cursorStyleBinding: Binding<TerminalCursorStyle> {
        Binding(
            get: { TerminalCursorStyle(rawValue: cursorStyleRaw) ?? .blinkBlock },
            set: { cursorStyleRaw = $0.rawValue }
        )
    }

    private var customBackgroundColorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: SideTermDefaults.colorFromHex(customBackgroundHex)) },
            set: { newColor in
                customBackgroundHex = SideTermDefaults.hexFromColor(NSColor(newColor))
                useCustomBackground = true
                backgroundGradientRaw = BackgroundGradientID.none.rawValue
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    launchAtLogin = (SMAppService.mainApp.status == .enabled)
                } catch {
                    launchAtLogin = (SMAppService.mainApp.status == .enabled)
                }
            }
        )
    }

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            SettingsBrandHeader(updater: updater)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 8)

            Form {
                Section("Shortcut") {
                    KeyboardShortcuts.Recorder("Toggle SideTerm:", name: .toggleSideTerm)
                }

                Section("Updates") {
                    UpdateStatusRow(updater: updater)

                    HStack(spacing: 10) {
                        Button("Check for Updates") {
                            updater.checkForUpdates(userInitiated: true)
                        }
                        .disabled(updater.isBusy)

                        Spacer()

                        if updater.availableUpdate != nil {
                            Button("Update & Relaunch") {
                                updater.installUpdate()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(updater.isBusy)
                        } else {
                            Button("Update & Relaunch") {
                                updater.installUpdate()
                            }
                            .buttonStyle(.bordered)
                            .disabled(updater.isBusy)
                        }
                    }

                    Toggle("Automatically Check for Updates", isOn: $autoCheckUpdates)
                }

                Section("Color Themes") {
                    LazyVGrid(columns: themeColumns, spacing: 10) {
                        ForEach(TerminalThemeID.allCases) { id in
                            ThemeCardButton(
                                themeID: id,
                                isSelected: selectedThemeID == id,
                                action: { themeIDRaw = id.rawValue }
                            )
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle("Custom Background Color", isOn: $useCustomBackground)

                    HStack(spacing: 10) {
                        ColorPicker(
                            "Background Color",
                            selection: customBackgroundColorBinding,
                            supportsOpacity: false
                        )

                        Spacer()

                        HStack(spacing: 6) {
                            ForEach(quickBackgroundSwatches, id: \.hex) { swatch in
                                Button {
                                    customBackgroundHex = swatch.hex
                                    useCustomBackground = true
                                    backgroundGradientRaw = BackgroundGradientID.none.rawValue
                                } label: {
                                    Circle()
                                        .fill(Color(nsColor: SideTermDefaults.colorFromHex(swatch.hex)))
                                        .frame(width: 18, height: 18)
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    useCustomBackground && selectedGradient == .none && customBackgroundHex.uppercased() == swatch.hex.uppercased()
                                                        ? Color.accentColor
                                                        : Color.white.opacity(0.35),
                                                    lineWidth: useCustomBackground && selectedGradient == .none && customBackgroundHex.uppercased() == swatch.hex.uppercased() ? 2 : 1
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(swatch.name)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Background Gradient")
                            .font(.system(size: 12.5))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(BackgroundGradientID.allCases) { gradient in
                                    Button {
                                        backgroundGradientRaw = gradient.rawValue
                                    } label: {
                                        HStack(spacing: 6) {
                                            if gradient == .none {
                                                Circle()
                                                    .fill(Color.secondary.opacity(0.35))
                                                    .frame(width: 14, height: 14)
                                            } else {
                                                Circle()
                                                    .fill(
                                                        LinearGradient(
                                                            colors: gradient.colors.map { Color(nsColor: $0) },
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )
                                                    .frame(width: 14, height: 14)
                                            }
                                            Text(gradient.displayName)
                                                .font(.system(size: 11.5, weight: selectedGradient == gradient ? .semibold : .regular))
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(selectedGradient == gradient ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                                        )
                                        .overlay(
                                            Capsule()
                                                .stroke(selectedGradient == gradient ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section("Typography & Cursor") {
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

                Section("Layout & Frosted Glass") {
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

                    Toggle("Frosted Glass Vibrancy", isOn: $useVibrancy)

                    if useVibrancy {
                        Picker("Blur Style", selection: glassMaterialBinding) {
                            ForEach(GlassMaterialStyle.allCases) { material in
                                Text(material.displayName).tag(material)
                            }
                        }
                    }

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
                    Toggle("Start SideTerm at Login", isOn: launchAtLoginBinding)
                    Toggle("Hover Screen Edge to Peek (250ms)", isOn: $hoverToPeek)
                    Toggle("Auto-Hide When Mouse Leaves (when unpinned)", isOn: $autoHideOnMouseLeave)
                    Toggle("Auto-Hide on Focus Loss (when unpinned)", isOn: $autoHideOnBlur)
                }

                Section("AI Integration (MCP / API)") {
                    MCPStatusRow(server: mcpServer)

                    Toggle("Enable Local MCP & HTTP API Server", isOn: $mcpEnabled)
                    Toggle("Ask Before AI Runs Commands", isOn: $mcpRequireApproval)

                    HStack {
                        Text("Localhost Port")
                        Spacer()
                        TextField("Port", value: $mcpPort, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 84)
                    }

                    HStack(spacing: 8) {
                        Button("Copy MCP Config (Any AI)") {
                            copyUniversalMCPConfig()
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Copy HTTP / Token") {
                            copyHTTPEndpointInfo()
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        Button("Reset Token") {
                            SideTermDefaults.mcpToken = MCPServer.generateToken()
                            showCopiedFeedback("Token regenerated")
                        }
                        .buttonStyle(.bordered)
                    }

                    if let feedback = copiedFeedback {
                        Text(feedback)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.green)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 740)
    }

    private func copyUniversalMCPConfig() {
        let executablePath = Bundle.main.executablePath ?? "/Applications/SideTerm.app/Contents/MacOS/SideTerm"
        let json = """
        {
          "mcpServers": {
            "sideterm": {
              "command": "\(executablePath)",
              "args": ["--mcp"]
            }
          }
        }
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        showCopiedFeedback("Copied universal MCP JSON config to clipboard!")
    }

    private func copyHTTPEndpointInfo() {
        let port = SideTermDefaults.mcpPort
        let token = SideTermDefaults.mcpToken
        let info = """
        MCP Endpoint: http://127.0.0.1:\(port)/mcp
        REST Health:  http://127.0.0.1:\(port)/health
        Header:       Authorization: Bearer \(token)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(info, forType: .string)
        showCopiedFeedback("Copied HTTP endpoint & Bearer token to clipboard!")
    }

    private func showCopiedFeedback(_ message: String) {
        copiedFeedback = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if copiedFeedback == message {
                copiedFeedback = nil
            }
        }
    }
}

private struct MCPStatusRow: View {
    @ObservedObject var server: MCPServer

    var body: some View {
        HStack(spacing: 8) {
            switch server.status {
            case .listening(let port):
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                Text("Listening on 127.0.0.1:\(String(port))")
                    .font(.system(size: 12.5))
            case .stopped:
                Circle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                Text("Server stopped")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            Spacer()
        }
    }
}

private struct SettingsBrandHeader: View {
    @ObservedObject var updater: AppUpdater

    private var appIconImage: NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }

    private var versionSubtitle: String {
        if let short = updater.installedCommitShort {
            return "v\(updater.installedVersion) · \(short)"
        }
        return "v\(updater.installedVersion)"
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon = appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
            } else {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 48, height: 48)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("SideTerm")
                        .font(.system(size: 18, weight: .bold))
                    Text(versionSubtitle)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text("Floating Frosted-Glass Terminal")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if updater.availableUpdate != nil {
                Text("Update Available")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor))
            }
        }
    }
}

private struct UpdateStatusRow: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        switch updater.state {
        case .idle:
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                if let short = updater.installedCommitShort {
                    Text("Installed: Version \(updater.installedVersion) (\(short))")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Installed: Version \(updater.installedVersion)")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12.5))

        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub for updates…")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5))

        case .upToDate(let commitShort):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Up to date (\(commitShort))")
            }
            .font(.system(size: 12.5))

        case .updateAvailable(let info):
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Update available (\(info.shortSHA))")
                        .fontWeight(.medium)
                }
                Text(info.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .font(.system(size: 12.5))

        case .updating(let stage):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(stage)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5))

        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
            .font(.system(size: 12))
        }
    }
}

private struct ThemeCardButton: View {
    let themeID: TerminalThemeID
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let theme = themeID.theme
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(">_")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(nsColor: theme.accent))
                    Text("zsh")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(nsColor: theme.foreground).opacity(0.85))
                    Spacer()
                }

                HStack(spacing: 4) {
                    ForEach(Array(theme.previewDotColors.enumerated()), id: \.offset) { _, color in
                        Circle()
                            .fill(Color(nsColor: color))
                            .frame(width: 8, height: 8)
                    }
                    Spacer()
                }

                Text(themeID.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Color(nsColor: theme.foreground))
                    .lineLimit(1)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: theme.background))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        isSelected
                            ? Color(nsColor: theme.accent)
                            : Color.white.opacity(0.14),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
