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

    static let minPanelWidth: CGFloat = 300
    static let maxPanelWidth: CGFloat = 900
    static let defaultPanelWidth: Double = 520
    static let minOpacity: Double = 0.55
    static let maxOpacity: Double = 1.0
    static let defaultPanelOpacity: Double = 0.94

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            dockEdgeKey: DockEdge.right.rawValue,
            panelWidthKey: defaultPanelWidth,
            isPinnedKey: false,
            useVibrancyKey: true,
            panelOpacityKey: defaultPanelOpacity,
            hoverToPeekKey: true,
            autoHideOnBlurKey: true
        ])
    }

    static var dockEdge: DockEdge {
        get {
            guard let raw = UserDefaults.standard.string(forKey: dockEdgeKey),
                  let edge = DockEdge(rawValue: raw) else {
                return .right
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
}

/// Native macOS Settings window content backed by `@AppStorage`.
struct SettingsView: View {
    @AppStorage(SideTermDefaults.dockEdgeKey) private var dockEdgeRaw: String = DockEdge.right.rawValue
    @AppStorage(SideTermDefaults.panelWidthKey) private var panelWidth: Double = SideTermDefaults.defaultPanelWidth
    @AppStorage(SideTermDefaults.useVibrancyKey) private var useVibrancy: Bool = true
    @AppStorage(SideTermDefaults.panelOpacityKey) private var panelOpacity: Double = SideTermDefaults.defaultPanelOpacity
    @AppStorage(SideTermDefaults.hoverToPeekKey) private var hoverToPeek: Bool = true
    @AppStorage(SideTermDefaults.autoHideOnBlurKey) private var autoHideOnBlur: Bool = true

    private var dockEdgeBinding: Binding<DockEdge> {
        Binding(
            get: { DockEdge(rawValue: dockEdgeRaw) ?? .right },
            set: { dockEdgeRaw = $0.rawValue }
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

            Section("Appearance") {
                Toggle("Frosted Glass Vibrancy", isOn: $useVibrancy)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Background Opacity")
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
        .frame(width: 440, height: 390)
    }
}
