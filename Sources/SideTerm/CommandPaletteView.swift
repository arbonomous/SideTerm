import AppKit
import SwiftUI

struct CommandSnippet: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var command: String

    init(id: UUID = UUID(), title: String, command: String) {
        self.id = id
        self.title = title
        self.command = command
    }
}

enum SnippetStore {
    private static let key = "sideTerm.commandSnippets"

    static let defaultSnippets: [CommandSnippet] = [
        CommandSnippet(title: "Git Status", command: "git status"),
        CommandSnippet(title: "Git Log (Compact)", command: "git log --oneline -n 15"),
        CommandSnippet(title: "List All Files", command: "ls -la"),
        CommandSnippet(title: "Listening Ports", command: "lsof -iTCP -sTCP:LISTEN -n -P"),
        CommandSnippet(title: "Disk Usage", command: "df -h"),
        CommandSnippet(title: "Clear Terminal", command: "clear")
    ]

    static func load() -> [CommandSnippet] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([CommandSnippet].self, from: data),
              !decoded.isEmpty else {
            return defaultSnippets
        }
        return decoded
    }

    static func save(_ snippets: [CommandSnippet]) {
        if let data = try? JSONEncoder().encode(snippets) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum PaletteAction: String, CaseIterable {
    case newTab
    case splitHorizontal
    case splitVertical
    case findInTerminal
    case togglePin
    case dockLeft
    case dockRight
    case checkForUpdates
    case updateSideTerm
    case openSettings

    var title: String {
        switch self {
        case .newTab: return "New Tab"
        case .splitHorizontal: return "Split Pane Side-by-Side"
        case .splitVertical: return "Split Pane Top / Bottom"
        case .findInTerminal: return "Find in Terminal"
        case .togglePin: return "Toggle Pin Panel"
        case .dockLeft: return "Dock to Left Edge"
        case .dockRight: return "Dock to Right Edge"
        case .checkForUpdates: return "Check for Updates"
        case .updateSideTerm: return "Update SideTerm & Relaunch"
        case .openSettings: return "Open Settings"
        }
    }

    var shortcutHint: String {
        switch self {
        case .newTab: return "⌘T"
        case .splitHorizontal: return "⌘D"
        case .splitVertical: return "⇧⌘D"
        case .findInTerminal: return "⌘F"
        case .togglePin: return ""
        case .dockLeft: return ""
        case .dockRight: return ""
        case .checkForUpdates: return ""
        case .updateSideTerm: return ""
        case .openSettings: return "⌘,"
        }
    }

    var symbolName: String {
        switch self {
        case .newTab: return "plus.square"
        case .splitHorizontal: return "rectangle.split.2x1"
        case .splitVertical: return "rectangle.split.1x2"
        case .findInTerminal: return "magnifyingglass"
        case .togglePin: return "pin"
        case .dockLeft: return "sidebar.left"
        case .dockRight: return "sidebar.right"
        case .checkForUpdates: return "arrow.clockwise.circle"
        case .updateSideTerm: return "arrow.down.circle.fill"
        case .openSettings: return "gearshape"
        }
    }
}

private enum PaletteItem: Identifiable {
    case snippet(CommandSnippet)
    case action(PaletteAction)
    case theme(TerminalThemeID)

    var id: String {
        switch self {
        case .snippet(let s): return "snippet-\(s.id.uuidString)"
        case .action(let a): return "action-\(a.rawValue)"
        case .theme(let t): return "theme-\(t.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .snippet(let s): return s.title
        case .action(let a): return a.title
        case .theme(let t): return "Theme: \(t.displayName)"
        }
    }

    var subtitle: String {
        switch self {
        case .snippet(let s): return s.command
        case .action(let a): return a.shortcutHint
        case .theme(let t): return t.isVibrant ? "Vibrant Theme" : "Classic Theme"
        }
    }

    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let q = query.lowercased()
        return title.lowercased().contains(q) || subtitle.lowercased().contains(q)
    }
}

struct CommandPaletteView: View {
    let onRunSnippet: (String) -> Void
    let onAction: (PaletteAction) -> Void
    let onSelectTheme: (TerminalThemeID) -> Void
    let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var snippets: [CommandSnippet] = SnippetStore.load()
    @State private var selectedIndex: Int = 0
    @State private var isAddingSnippet: Bool = false
    @State private var newSnippetTitle: String = ""
    @State private var newSnippetCommand: String = ""
    @FocusState private var searchFocused: Bool

    private var filteredItems: [PaletteItem] {
        var all: [PaletteItem] = []
        all.append(contentsOf: snippets.map { .snippet($0) })
        all.append(contentsOf: PaletteAction.allCases.map { .action($0) })
        all.append(contentsOf: TerminalThemeID.allCases.map { .theme($0) })
        return all.filter { $0.matches(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search header
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Run snippet, action, or switch theme…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($searchFocused)
                    .onSubmit {
                        executeSelected()
                    }

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isAddingSnippet.toggle()
                    }
                } label: {
                    Image(systemName: isAddingSnippet ? "xmark.circle.fill" : "plus.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Add Custom Snippet")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            if isAddingSnippet {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New Quick Snippet")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    TextField("Label (e.g. Start Dev Server)", text: $newSnippetTitle)
                        .textFieldStyle(.roundedBorder)

                    TextField("Command (e.g. npm run dev)", text: $newSnippetCommand)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))

                    HStack {
                        Spacer()
                        Button("Cancel") {
                            isAddingSnippet = false
                        }
                        Button("Save Snippet") {
                            saveNewSnippet()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(newSnippetTitle.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newSnippetCommand.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.04))

                Divider()
            }

            // Results list
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                            PaletteRowView(
                                item: item,
                                isSelected: index == clampedSelection,
                                onSelect: { execute(item) },
                                onDeleteSnippet: { snippet in
                                    deleteSnippet(snippet)
                                }
                            )
                            .id(item.id)
                        }

                        if filteredItems.isEmpty {
                            Text("No matching commands or themes")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 24)
                        }
                    }
                    .padding(6)
                }
                .onChangeCompat(of: selectedIndex) {
                    let items = filteredItems
                    if !items.isEmpty {
                        proxy.scrollTo(items[clampedSelection].id, anchor: .center)
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                Text("↑↓ Navigate")
                Text("↵ Run")
                Text("Esc Close")
                Spacer()
                Text("⌘K")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: 420, height: 380)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .onAppear {
            searchFocused = true
        }
        .background(
            KeyCaptureView(
                onMoveUp: {
                    let count = filteredItems.count
                    guard count > 0 else { return }
                    selectedIndex = (clampedSelection - 1 + count) % count
                },
                onMoveDown: {
                    let count = filteredItems.count
                    guard count > 0 else { return }
                    selectedIndex = (clampedSelection + 1) % count
                },
                onEscape: {
                    onDismiss()
                }
            )
        )
    }

    private var clampedSelection: Int {
        let count = filteredItems.count
        guard count > 0 else { return 0 }
        return min(max(selectedIndex, 0), count - 1)
    }

    private func executeSelected() {
        let items = filteredItems
        guard !items.isEmpty else { return }
        execute(items[clampedSelection])
    }

    private func execute(_ item: PaletteItem) {
        onDismiss()
        switch item {
        case .snippet(let snippet):
            onRunSnippet(snippet.command)
        case .action(let action):
            onAction(action)
        case .theme(let themeID):
            onSelectTheme(themeID)
        }
    }

    private func saveNewSnippet() {
        let title = newSnippetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = newSnippetCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !command.isEmpty else { return }
        snippets.insert(CommandSnippet(title: title, command: command), at: 0)
        SnippetStore.save(snippets)
        newSnippetTitle = ""
        newSnippetCommand = ""
        isAddingSnippet = false
        selectedIndex = 0
    }

    private func deleteSnippet(_ snippet: CommandSnippet) {
        snippets.removeAll { $0.id == snippet.id }
        SnippetStore.save(snippets)
    }
}

private struct PaletteRowView: View {
    let item: PaletteItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDeleteSnippet: (CommandSnippet) -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                leadingIcon
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    if case .snippet(let s) = item {
                        Text(s.command)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                switch item {
                case .snippet(let snippet):
                    Button {
                        onDeleteSnippet(snippet)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete Snippet")
                case .action(let action):
                    if !action.shortcutHint.isEmpty {
                        Text(action.shortcutHint)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                case .theme(let themeID):
                    HStack(spacing: 3) {
                        ForEach(Array(themeID.theme.previewDotColors.prefix(3).enumerated()), id: \.offset) { _, color in
                            Circle()
                                .fill(Color(nsColor: color))
                                .frame(width: 7, height: 7)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.24) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var leadingIcon: some View {
        switch item {
        case .snippet:
            Image(systemName: "terminal")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
        case .action(let action):
            Image(systemName: action.symbolName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
        case .theme(let themeID):
            Circle()
                .fill(Color(nsColor: themeID.theme.background))
                .overlay(
                    Circle().stroke(Color(nsColor: themeID.theme.accent), lineWidth: 1.5)
                )
                .frame(width: 14, height: 14)
        }
    }
}

/// Lightweight local key monitor for Up/Down/Escape inside the Command Palette.
private struct KeyCaptureView: NSViewRepresentable {
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onEscape: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onMoveUp = onMoveUp
        context.coordinator.onMoveDown = onMoveDown
        context.coordinator.onEscape = onEscape
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onMoveUp: onMoveUp, onMoveDown: onMoveDown, onEscape: onEscape)
    }

    final class Coordinator {
        var onMoveUp: () -> Void
        var onMoveDown: () -> Void
        var onEscape: () -> Void
        private var monitor: Any?

        init(onMoveUp: @escaping () -> Void, onMoveDown: @escaping () -> Void, onEscape: @escaping () -> Void) {
            self.onMoveUp = onMoveUp
            self.onMoveDown = onMoveDown
            self.onEscape = onEscape
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                switch event.keyCode {
                case 126: // Up arrow
                    self.onMoveUp()
                    return nil
                case 125: // Down arrow
                    self.onMoveDown()
                    return nil
                case 53: // Escape
                    self.onEscape()
                    return nil
                default:
                    return event
                }
            }
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            stopMonitoring()
        }
    }
}

/// Floating borderless `NSPanel` that presents the Command Palette centered over SideTerm.
@MainActor
final class CommandPalettePanel: NSPanel {
    var onDismissed: (() -> Void)?

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 380),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
        onDismissed?()
    }
}

private extension View {
    @ViewBuilder
    func onChangeCompat<V: Equatable>(of value: V, action: @escaping () -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, _ in action() }
        } else {
            self.onChange(of: value) { _ in action() }
        }
    }
}
