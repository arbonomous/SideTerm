import AppKit
import SwiftTerm

/// `LocalProcessTerminalView` subclass adding Finder file/folder drag-and-drop path insertion
/// and pane focus notifications for split-pane layouts.
@MainActor
final class SideTermTerminalView: LocalProcessTerminalView {
    var onFocus: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }

    // MARK: - Drag & Drop (Finder files/folders -> shell-escaped paths)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        layer?.borderWidth = 0
        layer?.borderColor = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        layer?.borderWidth = 0
        layer?.borderColor = nil

        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            return false
        }

        let escapedPaths = urls.map { Self.shellEscaped($0.path) }.joined(separator: " ")
        send(txt: escapedPaths + " ")
        window?.makeFirstResponder(self)
        return true
    }

    private static func shellEscaped(_ path: String) -> String {
        let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-:@+"))
        if path.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Represents a single terminal pane inside a tab (a tab can hold one or many split panes).
@MainActor
final class TerminalPane {
    let id = UUID()
    let wrapperView = NSView()
    let terminalView: SideTermTerminalView
    var currentDirectory: String?

    init(terminalView: SideTermTerminalView, initialDirectory: String?) {
        self.terminalView = terminalView
        self.currentDirectory = initialDirectory

        wrapperView.translatesAutoresizingMaskIntoConstraints = false
        wrapperView.wantsLayer = true
        wrapperView.layer?.cornerRadius = 6
        wrapperView.layer?.masksToBounds = true

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        wrapperView.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: wrapperView.leadingAnchor, constant: 2),
            terminalView.trailingAnchor.constraint(equalTo: wrapperView.trailingAnchor, constant: -2),
            terminalView.topAnchor.constraint(equalTo: wrapperView.topAnchor, constant: 2),
            terminalView.bottomAnchor.constraint(equalTo: wrapperView.bottomAnchor, constant: -2)
        ])
    }
}

/// Recursive binary tree representing split panes inside a `TerminalTab`.
@MainActor
final class SplitNode {
    enum Content {
        case leaf(TerminalPane)
        case split(isVertical: Bool, first: SplitNode, second: SplitNode, splitView: NSSplitView)
    }

    var content: Content

    init(pane: TerminalPane) {
        self.content = .leaf(pane)
    }

    init(isVertical: Bool, first: SplitNode, second: SplitNode, splitView: NSSplitView) {
        self.content = .split(isVertical: isVertical, first: first, second: second, splitView: splitView)
    }

    var view: NSView {
        switch content {
        case .leaf(let pane):
            return pane.wrapperView
        case .split(_, _, _, let splitView):
            return splitView
        }
    }

    var allPanes: [TerminalPane] {
        switch content {
        case .leaf(let pane):
            return [pane]
        case .split(_, let first, let second, _):
            return first.allPanes + second.allPanes
        }
    }
}

/// Represents a single tab containing one or more split terminal panes.
@MainActor
final class TerminalTab {
    let id = UUID()
    var title: String
    let rootView = NSView()
    var rootNode: SplitNode
    var focusedPaneID: UUID

    init(title: String, initialPane: TerminalPane) {
        self.title = title
        self.rootNode = SplitNode(pane: initialPane)
        self.focusedPaneID = initialPane.id
        rootView.translatesAutoresizingMaskIntoConstraints = false
        mountRootNode()
    }

    var allPanes: [TerminalPane] {
        rootNode.allPanes
    }

    var focusedPane: TerminalPane? {
        allPanes.first { $0.id == focusedPaneID } ?? allPanes.first
    }

    func mountRootNode() {
        for subview in rootView.subviews {
            subview.removeFromSuperview()
        }
        let contentView = rootNode.view
        contentView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: rootView.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
    }
}

/// Manages multi-tab & split-pane shell sessions, the top header bar, and the 4px inner-edge resize handle.
@MainActor
final class TerminalTabManager: NSObject {
    let containerView = NSView()

    private let headerView = NSView()
    private let headerSeparator = NSView()
    private let tabScrollView = NSScrollView()
    private let tabStackView = NSStackView()
    private let updateButton = HeaderIconButton(symbolName: "arrow.down.circle.fill", accessibilityDescription: "Update Available")
    private let paletteButton = HeaderIconButton(symbolName: "command", accessibilityDescription: "Command Palette")
    private let newTabButton = HeaderIconButton(symbolName: "plus", accessibilityDescription: "New Tab")
    private let pinButton = HeaderIconButton(symbolName: "pin", accessibilityDescription: "Pin Panel")
    private let settingsButton = HeaderIconButton(symbolName: "gearshape", accessibilityDescription: "Settings")
    private let terminalHostView = NSView()
    private let resizeHandle = EdgeResizeHandleView()

    private var updateButtonWidthConstraint: NSLayoutConstraint?
    private var resizeHandleLeadingConstraint: NSLayoutConstraint?
    private var resizeHandleTrailingConstraint: NSLayoutConstraint?
    private var contentLeadingConstraint: NSLayoutConstraint?
    private var contentTrailingConstraint: NSLayoutConstraint?

    private var tabs: [TerminalTab] = []
    private(set) var activeTabID: UUID?
    private var dockEdge: DockEdge = .left
    private var isPinned: Bool = false
    private var currentTheme: TerminalTheme = .ghosttyDark
    private var currentBackgroundColor: NSColor = TerminalTheme.ghosttyDark.background
    private var currentGradient: BackgroundGradientID = .none
    private var currentFontFamily: String = SideTermDefaults.defaultFontFamily
    private var currentFontSize: Double = SideTermDefaults.defaultFontSize
    private var currentCursorStyle: TerminalCursorStyle = .blinkBlock
    private var useVibrancy: Bool = true
    private var panelOpacity: Double = SideTermDefaults.defaultPanelOpacity

    var onPinToggle: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenPalette: (() -> Void)?
    var onUpdateRequested: (() -> Void)?
    var onLiveResize: ((CGFloat) -> Void)?
    var onResizeBegan: (() -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?
    var onAllTabsClosed: (() -> Void)?

    var activeTab: TerminalTab? {
        guard let activeTabID else { return tabs.first }
        return tabs.first { $0.id == activeTabID }
    }

    var activePane: TerminalPane? {
        activeTab?.focusedPane
    }

    private var isLightSurface: Bool {
        (currentGradient != .none) ? currentGradient.isLight : currentBackgroundColor.isLightColor
    }

    init(
        dockEdge: DockEdge,
        isPinned: Bool,
        theme: TerminalTheme,
        backgroundColor: NSColor,
        gradient: BackgroundGradientID,
        fontFamily: String,
        fontSize: Double,
        cursorStyle: TerminalCursorStyle,
        useVibrancy: Bool,
        opacity: Double
    ) {
        self.dockEdge = dockEdge
        self.isPinned = isPinned
        self.currentTheme = theme
        self.currentBackgroundColor = backgroundColor
        self.currentGradient = gradient
        self.currentFontFamily = fontFamily
        self.currentFontSize = fontSize
        self.currentCursorStyle = cursorStyle
        self.useVibrancy = useVibrancy
        self.panelOpacity = opacity
        super.init()
        setupViewHierarchy()
        resizeHandle.accentColor = theme.accent
        updateChromeContrast()
        updateEdgeConstraints()
    }

    // MARK: - Public API

    func setDockEdge(_ edge: DockEdge) {
        guard dockEdge != edge else { return }
        dockEdge = edge
        resizeHandle.dockEdge = edge
        updateEdgeConstraints()
    }

    func setPinned(_ pinned: Bool) {
        isPinned = pinned
        updatePinButtonAppearance()
    }

    func setUpdateAvailable(_ available: Bool, tooltip: String?) {
        updateButton.isHidden = !available
        updateButtonWidthConstraint?.constant = available ? 26 : 0
        updateButton.toolTip = tooltip ?? "Update SideTerm"
        let accentTint = isLightSurface ? NSColor.controlAccentColor : currentTheme.accent
        updateButton.setSymbol(
            "arrow.down.circle.fill",
            accessibilityDescription: "Update Available",
            tintColor: accentTint
        )
        headerView.needsLayout = true
    }

    func applyAppearance(
        theme: TerminalTheme,
        backgroundColor: NSColor,
        gradient: BackgroundGradientID,
        fontFamily: String,
        fontSize: Double,
        cursorStyle: TerminalCursorStyle,
        useVibrancy: Bool,
        opacity: Double
    ) {
        self.currentTheme = theme
        self.currentBackgroundColor = backgroundColor
        self.currentGradient = gradient
        self.currentFontFamily = fontFamily
        self.currentFontSize = fontSize
        self.currentCursorStyle = cursorStyle
        self.useVibrancy = useVibrancy
        self.panelOpacity = opacity

        resizeHandle.accentColor = theme.accent
        updateChromeContrast()

        let font = resolvedTerminalFont()
        let bgColor = terminalBackgroundColor()
        let fgColor = terminalForegroundColor()
        let caret = terminalCursorColor()
        let palette = terminalAnsiPalette()

        for tab in tabs {
            for pane in tab.allPanes {
                pane.terminalView.font = font
                pane.terminalView.nativeForegroundColor = fgColor
                pane.terminalView.nativeBackgroundColor = bgColor
                pane.terminalView.caretColor = caret
                pane.terminalView.installColors(palette)
                pane.terminalView.setCursorStyle(cursorStyle.swiftTermStyle)
                pane.terminalView.needsDisplay = true
            }
            updatePaneFocusBorders(in: tab)
        }

        rebuildTabPills()
    }

    func ensureInitialTab() {
        if tabs.isEmpty {
            newTab()
        }
    }

    /// Creates a new tab starting cleanly in `directory` (defaults to the user's home directory `~`).
    @discardableResult
    func newTab(inDirectory directory: String? = nil) -> TerminalPane {
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        let startDir: String
        if let directory, !directory.isEmpty {
            let expanded = NSString(string: directory).expandingTildeInPath
            startDir = FileManager.default.fileExists(atPath: expanded) ? expanded : homeDirectory
        } else {
            startDir = homeDirectory
        }

        let shellPath = resolvedShellPath()
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent

        let pane = createPane(shellPath: shellPath, workingDirectory: startDir)
        let tab = TerminalTab(title: shellName, initialPane: pane)
        tabs.append(tab)

        terminalHostView.addSubview(tab.rootView)
        NSLayoutConstraint.activate([
            tab.rootView.leadingAnchor.constraint(equalTo: terminalHostView.leadingAnchor),
            tab.rootView.trailingAnchor.constraint(equalTo: terminalHostView.trailingAnchor),
            tab.rootView.topAnchor.constraint(equalTo: terminalHostView.topAnchor),
            tab.rootView.bottomAnchor.constraint(equalTo: terminalHostView.bottomAnchor)
        ])

        terminalHostView.layoutSubtreeIfNeeded()
        startShellProcess(in: pane, shellPath: shellPath, workingDirectory: startDir)
        selectTab(id: tab.id)
        return pane
    }

    /// Splits the currently focused pane horizontally (`isVertical == true`, side-by-side)
    /// or vertically (`isVertical == false`, top/bottom), starting cleanly in the user's home directory (`~`).
    func splitActivePane(isVertical: Bool) {
        guard let tab = activeTab, let currentPane = tab.focusedPane else {
            newTab()
            return
        }

        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        let shellPath = resolvedShellPath()
        let newPane = createPane(shellPath: shellPath, workingDirectory: homeDirectory)
        let newLeaf = SplitNode(pane: newPane)

        let splitView = NSSplitView()
        splitView.isVertical = isVertical
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false

        if splitNode(tab.rootNode, targetPaneID: currentPane.id, with: newLeaf, splitView: splitView, isVertical: isVertical) {
            tab.mountRootNode()
            tab.focusedPaneID = newPane.id
            terminalHostView.layoutSubtreeIfNeeded()
            startShellProcess(in: newPane, shellPath: shellPath, workingDirectory: homeDirectory)
            updatePaneFocusBorders(in: tab)
            focusActiveTerminal(in: containerView.window)
        }
    }

    /// Closes the focused pane; if it is the last pane in the tab, closes the tab.
    func closeActiveTabOrPane() {
        guard let tab = activeTab else { return }
        if tab.allPanes.count > 1, let focused = tab.focusedPane {
            closePane(id: focused.id, in: tab)
        } else {
            closeTab(id: tab.id)
        }
    }

    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: index)
        for pane in removed.allPanes {
            pane.terminalView.processDelegate = nil
            if pane.terminalView.process.running {
                pane.terminalView.terminate()
            }
        }
        removed.rootView.removeFromSuperview()

        if tabs.isEmpty {
            activeTabID = nil
            rebuildTabPills()
            onAllTabsClosed?()
            return
        }

        if activeTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            selectTab(id: tabs[nextIndex].id)
        } else {
            rebuildTabPills()
        }
    }

    func focusNextPane(reverse: Bool = false) {
        guard let tab = activeTab else { return }
        let panes = tab.allPanes
        guard panes.count > 1,
              let currentIdx = panes.firstIndex(where: { $0.id == tab.focusedPaneID }) else {
            return
        }
        let nextIdx = reverse
            ? (currentIdx - 1 + panes.count) % panes.count
            : (currentIdx + 1) % panes.count
        tab.focusedPaneID = panes[nextIdx].id
        updatePaneFocusBorders(in: tab)
        focusActiveTerminal(in: containerView.window)
    }

    func selectTab(at index: Int) {
        guard !tabs.isEmpty else { return }
        let clampedIndex = min(max(index, 0), tabs.count - 1)
        selectTab(id: tabs[clampedIndex].id)
    }

    func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        for tab in tabs {
            tab.rootView.isHidden = (tab.id != id)
            updatePaneFocusBorders(in: tab)
        }
        rebuildTabPills()
        focusActiveTerminal(in: containerView.window)
    }

    func focusActiveTerminal(in window: NSWindow?) {
        guard let activeTerminal = activePane?.terminalView else { return }
        window?.makeFirstResponder(activeTerminal)
    }

    func runCommandInActivePane(_ command: String) {
        ensureInitialTab()
        guard let terminal = activePane?.terminalView else { return }
        terminal.send(txt: command + "\n")
        focusActiveTerminal(in: containerView.window)
    }

    func performFindAction(_ action: NSFindPanelAction) {
        guard let terminal = activePane?.terminalView else { return }
        let menuItem = NSMenuItem()
        menuItem.tag = Int(action.rawValue)
        terminal.performFindPanelAction(menuItem)
    }

    // MARK: - MCP / API Control Helpers

    func listPaneSnapshots() -> [PaneSnapshot] {
        var result: [PaneSnapshot] = []
        for (index, tab) in tabs.enumerated() {
            let isActive = (tab.id == activeTabID)
            for pane in tab.allPanes {
                result.append(snapshot(for: pane, in: tab, tabIndex: index, isActiveTab: isActive))
            }
        }
        return result
    }

    func readOutput(paneID: UUID?, maxLines: Int) -> String? {
        guard let pane = resolvePane(paneID: paneID) else { return nil }
        let data = pane.terminalView.getBufferAsData(kind: .active, encoding: .utf8)
        guard let rawText = String(data: data, encoding: .utf8) else { return "" }

        var lines = rawText.components(separatedBy: .newlines)
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        let clampedCount = min(max(maxLines, 1), 2000)
        return lines.suffix(clampedCount).joined(separator: "\n")
    }

    func runCommand(_ command: String, paneID: UUID?, newTab shouldOpenNewTab: Bool) -> PaneSnapshot? {
        let targetPane: TerminalPane?
        if shouldOpenNewTab {
            targetPane = newTab(inDirectory: nil)
        } else {
            ensureInitialTab()
            targetPane = resolvePane(paneID: paneID)
        }

        guard let pane = targetPane else { return nil }
        pane.terminalView.send(txt: command + "\n")
        return snapshotForPane(pane)
    }

    func sendInput(_ text: String, paneID: UUID?) -> Bool {
        ensureInitialTab()
        guard let pane = resolvePane(paneID: paneID) else { return false }
        pane.terminalView.send(txt: text)
        return true
    }

    func newTabSnapshot(inDirectory directory: String?) -> PaneSnapshot? {
        let pane = newTab(inDirectory: directory)
        return snapshotForPane(pane)
    }

    func splitActivePaneSnapshot(isVertical: Bool) -> PaneSnapshot? {
        splitActivePane(isVertical: isVertical)
        guard let pane = activePane else { return nil }
        return snapshotForPane(pane)
    }

    func closePaneByID(_ paneID: UUID?) -> Bool {
        guard let paneID else {
            guard activeTab != nil else { return false }
            closeActiveTabOrPane()
            return true
        }
        guard let tab = tabs.first(where: { $0.allPanes.contains(where: { $0.id == paneID }) }) else {
            return false
        }
        if tab.allPanes.count > 1 {
            closePane(id: paneID, in: tab)
        } else {
            closeTab(id: tab.id)
        }
        return true
    }

    private func resolvePane(paneID: UUID?) -> TerminalPane? {
        if let paneID {
            for tab in tabs {
                if let match = tab.allPanes.first(where: { $0.id == paneID }) {
                    return match
                }
            }
            return nil
        }
        return activePane
    }

    private func snapshotForPane(_ pane: TerminalPane) -> PaneSnapshot? {
        for (index, tab) in tabs.enumerated() {
            if tab.allPanes.contains(where: { $0.id == pane.id }) {
                return snapshot(for: pane, in: tab, tabIndex: index, isActiveTab: tab.id == activeTabID)
            }
        }
        return nil
    }

    private func snapshot(for pane: TerminalPane, in tab: TerminalTab, tabIndex: Int, isActiveTab: Bool) -> PaneSnapshot {
        PaneSnapshot(
            tabId: tab.id.uuidString,
            paneId: pane.id.uuidString,
            tabIndex: tabIndex + 1,
            title: tab.title,
            workingDirectory: pane.currentDirectory ?? FileManager.default.homeDirectoryForCurrentUser.path,
            isActiveTab: isActiveTab,
            isFocusedPane: isActiveTab && (tab.focusedPaneID == pane.id)
        )
    }

    func terminateAll() {
        for tab in tabs {
            for pane in tab.allPanes {
                pane.terminalView.processDelegate = nil
                if pane.terminalView.process.running {
                    pane.terminalView.terminate()
                }
            }
            tab.rootView.removeFromSuperview()
        }
        tabs.removeAll()
        activeTabID = nil
        rebuildTabPills()
    }

    // MARK: - Split Tree Helpers

    private func createPane(shellPath: String, workingDirectory: String) -> TerminalPane {
        let terminalView = SideTermTerminalView(frame: terminalHostView.bounds)
        terminalView.font = resolvedTerminalFont()
        terminalView.optionAsMetaKey = true
        terminalView.scrollerStyle = .overlay
        terminalView.nativeForegroundColor = terminalForegroundColor()
        terminalView.nativeBackgroundColor = terminalBackgroundColor()
        terminalView.caretColor = terminalCursorColor()
        terminalView.installColors(terminalAnsiPalette())
        terminalView.setCursorStyle(currentCursorStyle.swiftTermStyle)
        terminalView.processDelegate = self

        let pane = TerminalPane(terminalView: terminalView, initialDirectory: workingDirectory)
        terminalView.onFocus = { [weak self, weak pane] in
            guard let self, let pane else { return }
            self.handlePaneFocused(pane)
        }
        return pane
    }

    private func startShellProcess(in pane: TerminalPane, shellPath: String, workingDirectory: String) {
        let dir = FileManager.default.fileExists(atPath: workingDirectory)
            ? workingDirectory
            : FileManager.default.homeDirectoryForCurrentUser.path
        let environment = buildShellEnvironment(workingDirectory: dir)
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent
        pane.terminalView.startProcess(
            executable: shellPath,
            args: ["-l"],
            environment: environment,
            execName: "-\(shellName)",
            currentDirectory: dir
        )
    }

    private func handlePaneFocused(_ pane: TerminalPane) {
        guard let tab = tabs.first(where: { $0.allPanes.contains(where: { $0.id == pane.id }) }) else {
            return
        }
        if tab.focusedPaneID != pane.id {
            tab.focusedPaneID = pane.id
            updatePaneFocusBorders(in: tab)
        }
    }

    private func updatePaneFocusBorders(in tab: TerminalTab) {
        let panes = tab.allPanes
        let showBorders = panes.count > 1
        let activeColor = isLightSurface ? NSColor.controlAccentColor : currentTheme.accent
        let inactiveColor = isLightSurface
            ? NSColor.black.withAlphaComponent(0.10)
            : NSColor.white.withAlphaComponent(0.08)

        for pane in panes {
            if showBorders {
                let isFocused = (pane.id == tab.focusedPaneID)
                pane.wrapperView.layer?.borderWidth = isFocused ? 1.5 : 0.5
                pane.wrapperView.layer?.borderColor = (isFocused ? activeColor.withAlphaComponent(0.75) : inactiveColor).cgColor
            } else {
                pane.wrapperView.layer?.borderWidth = 0
                pane.wrapperView.layer?.borderColor = nil
            }
        }
    }

    private func splitNode(
        _ node: SplitNode,
        targetPaneID: UUID,
        with newLeaf: SplitNode,
        splitView: NSSplitView,
        isVertical: Bool
    ) -> Bool {
        switch node.content {
        case .leaf(let pane):
            guard pane.id == targetPaneID else { return false }
            let existingLeaf = SplitNode(pane: pane)
            pane.wrapperView.removeFromSuperview()
            splitView.addArrangedSubview(existingLeaf.view)
            splitView.addArrangedSubview(newLeaf.view)
            node.content = .split(isVertical: isVertical, first: existingLeaf, second: newLeaf, splitView: splitView)
            return true

        case .split(_, let first, let second, _):
            if splitNode(first, targetPaneID: targetPaneID, with: newLeaf, splitView: splitView, isVertical: isVertical) {
                return true
            }
            return splitNode(second, targetPaneID: targetPaneID, with: newLeaf, splitView: splitView, isVertical: isVertical)
        }
    }

    private func closePane(id: UUID, in tab: TerminalTab) {
        guard let pane = tab.allPanes.first(where: { $0.id == id }) else { return }
        pane.terminalView.processDelegate = nil
        if pane.terminalView.process.running {
            pane.terminalView.terminate()
        }

        if let remaining = removePane(id: id, from: tab.rootNode) {
            tab.rootNode = remaining
            tab.mountRootNode()
            if tab.focusedPaneID == id, let nextPane = tab.allPanes.first {
                tab.focusedPaneID = nextPane.id
            }
            updatePaneFocusBorders(in: tab)
            terminalHostView.layoutSubtreeIfNeeded()
            focusActiveTerminal(in: containerView.window)
        } else {
            closeTab(id: tab.id)
        }
    }

    private func removePane(id: UUID, from node: SplitNode) -> SplitNode? {
        switch node.content {
        case .leaf(let pane):
            return pane.id == id ? nil : node

        case .split(let isVertical, let first, let second, let splitView):
            let newFirst = removePane(id: id, from: first)
            let newSecond = removePane(id: id, from: second)

            switch (newFirst, newSecond) {
            case (nil, nil):
                return nil
            case (let survivor?, nil):
                survivor.view.removeFromSuperview()
                return survivor
            case (nil, let survivor?):
                survivor.view.removeFromSuperview()
                return survivor
            case (let f?, let s?):
                for v in splitView.arrangedSubviews {
                    splitView.removeArrangedSubview(v)
                    v.removeFromSuperview()
                }
                splitView.addArrangedSubview(f.view)
                splitView.addArrangedSubview(s.view)
                node.content = .split(isVertical: isVertical, first: f, second: s, splitView: splitView)
                return node
            }
        }
    }

    // MARK: - View Hierarchy

    private func setupViewHierarchy() {
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.wantsLayer = true

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true

        headerSeparator.translatesAutoresizingMaskIntoConstraints = false
        headerSeparator.wantsLayer = true

        tabStackView.orientation = .horizontal
        tabStackView.alignment = .centerY
        tabStackView.spacing = 6
        tabStackView.translatesAutoresizingMaskIntoConstraints = false
        tabStackView.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)

        let clipView = NSClipView()
        clipView.drawsBackground = false
        clipView.documentView = tabStackView

        tabScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabScrollView.contentView = clipView
        tabScrollView.drawsBackground = false
        tabScrollView.hasHorizontalScroller = false
        tabScrollView.hasVerticalScroller = false
        tabScrollView.borderType = .noBorder

        updateButton.isHidden = true
        updateButton.toolTip = "Update Available"
        updateButton.onClick = { [weak self] in
            self?.onUpdateRequested?()
        }

        paletteButton.toolTip = "Command Palette & Snippets (⌘K)"
        paletteButton.onClick = { [weak self] in
            self?.onOpenPalette?()
        }

        newTabButton.toolTip = "New Tab (⌘T)"
        newTabButton.onClick = { [weak self] in
            self?.newTab()
        }

        pinButton.toolTip = "Pin Panel (keep open on focus loss)"
        pinButton.onClick = { [weak self] in
            self?.onPinToggle?()
        }

        settingsButton.toolTip = "Settings (⌘,)"
        settingsButton.onClick = { [weak self] in
            self?.onOpenSettings?()
        }

        terminalHostView.translatesAutoresizingMaskIntoConstraints = false
        terminalHostView.wantsLayer = true
        terminalHostView.layer?.masksToBounds = true

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.dockEdge = dockEdge
        resizeHandle.onResizeBegan = { [weak self] in
            self?.onResizeBegan?()
        }
        resizeHandle.onLiveResize = { [weak self] newWidth in
            self?.onLiveResize?(newWidth)
        }
        resizeHandle.onResizeEnded = { [weak self] finalWidth in
            self?.onResizeEnded?(finalWidth)
        }

        headerView.addSubview(tabScrollView)
        headerView.addSubview(updateButton)
        headerView.addSubview(paletteButton)
        headerView.addSubview(newTabButton)
        headerView.addSubview(pinButton)
        headerView.addSubview(settingsButton)

        containerView.addSubview(headerView)
        containerView.addSubview(headerSeparator)
        containerView.addSubview(terminalHostView)
        containerView.addSubview(resizeHandle)

        let updateWidth = updateButton.widthAnchor.constraint(equalToConstant: 0)
        updateButtonWidthConstraint = updateWidth

        NSLayoutConstraint.activate([
            tabStackView.topAnchor.constraint(equalTo: clipView.topAnchor),
            tabStackView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            tabStackView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            tabStackView.heightAnchor.constraint(equalTo: tabScrollView.heightAnchor),

            tabScrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            tabScrollView.trailingAnchor.constraint(equalTo: updateButton.leadingAnchor, constant: -6),
            tabScrollView.topAnchor.constraint(equalTo: headerView.topAnchor),
            tabScrollView.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            updateButton.trailingAnchor.constraint(equalTo: paletteButton.leadingAnchor, constant: -3),
            updateButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            updateWidth,
            updateButton.heightAnchor.constraint(equalToConstant: 26),

            paletteButton.trailingAnchor.constraint(equalTo: newTabButton.leadingAnchor, constant: -3),
            paletteButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            paletteButton.widthAnchor.constraint(equalToConstant: 26),
            paletteButton.heightAnchor.constraint(equalToConstant: 26),

            newTabButton.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -3),
            newTabButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            newTabButton.widthAnchor.constraint(equalToConstant: 26),
            newTabButton.heightAnchor.constraint(equalToConstant: 26),

            pinButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -3),
            pinButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 26),
            pinButton.heightAnchor.constraint(equalToConstant: 26),

            settingsButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            settingsButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 26),
            settingsButton.heightAnchor.constraint(equalToConstant: 26),

            headerView.topAnchor.constraint(equalTo: containerView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 38),

            headerSeparator.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),
            headerSeparator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),

            terminalHostView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor, constant: 10),
            terminalHostView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -10),
            terminalHostView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            terminalHostView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),

            resizeHandle.topAnchor.constraint(equalTo: containerView.topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 4)
        ])

        resizeHandleLeadingConstraint = resizeHandle.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
        resizeHandleTrailingConstraint = resizeHandle.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
        contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
    }

    private func updateEdgeConstraints() {
        resizeHandleLeadingConstraint?.isActive = false
        resizeHandleTrailingConstraint?.isActive = false
        contentLeadingConstraint?.isActive = false
        contentTrailingConstraint?.isActive = false

        switch dockEdge {
        case .right:
            resizeHandleLeadingConstraint = resizeHandle.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
            contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 4)
            contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
            resizeHandleLeadingConstraint?.isActive = true
        case .left:
            resizeHandleTrailingConstraint = resizeHandle.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
            contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
            contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -4)
            resizeHandleTrailingConstraint?.isActive = true
        }

        contentLeadingConstraint?.isActive = true
        contentTrailingConstraint?.isActive = true
        containerView.needsLayout = true
    }

    private func updateChromeContrast() {
        let isLight = isLightSurface
        let iconTint = isLight
            ? NSColor.black.withAlphaComponent(0.75)
            : NSColor.white.withAlphaComponent(0.85)
        let accentTint = isLight ? NSColor.controlAccentColor : currentTheme.accent

        headerSeparator.layer?.backgroundColor = isLight
            ? NSColor.black.withAlphaComponent(0.10).cgColor
            : NSColor.white.withAlphaComponent(0.10).cgColor

        updateButton.isLightBackground = isLight
        updateButton.setSymbol("arrow.down.circle.fill", accessibilityDescription: "Update Available", tintColor: accentTint)

        paletteButton.isLightBackground = isLight
        paletteButton.setSymbol("command", accessibilityDescription: "Command Palette", tintColor: iconTint)

        newTabButton.isLightBackground = isLight
        newTabButton.setSymbol("plus", accessibilityDescription: "New Tab", tintColor: iconTint)

        settingsButton.isLightBackground = isLight
        settingsButton.setSymbol("gearshape", accessibilityDescription: "Settings", tintColor: iconTint)

        pinButton.isLightBackground = isLight
        updatePinButtonAppearance()
    }

    private func updatePinButtonAppearance() {
        let isLight = isLightSurface
        let symbol = isPinned ? "pin.fill" : "pin"
        let defaultTint = isLight
            ? NSColor.black.withAlphaComponent(0.75)
            : NSColor.white.withAlphaComponent(0.85)
        let activeTint = isLight ? NSColor.controlAccentColor : currentTheme.accent
        pinButton.activeAccentColor = activeTint
        pinButton.isActive = isPinned
        pinButton.setSymbol(
            symbol,
            accessibilityDescription: isPinned ? "Unpin Panel" : "Pin Panel",
            tintColor: isPinned ? activeTint : defaultTint
        )
        pinButton.toolTip = isPinned ? "Unpin Panel (enable auto-hide)" : "Pin Panel (keep open on focus loss)"
    }

    private func rebuildTabPills() {
        for view in tabStackView.arrangedSubviews {
            tabStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let isLight = isLightSurface
        let pillAccent = isLight ? NSColor.controlAccentColor : currentTheme.accent

        for (index, tab) in tabs.enumerated() {
            let pill = TabPillView(
                title: tab.title,
                shortcutIndex: index + 1,
                isActive: tab.id == activeTabID,
                allowClose: tabs.count > 1,
                isLightBackground: isLight,
                accentColor: pillAccent,
                onSelect: { [weak self] in
                    self?.selectTab(id: tab.id)
                },
                onClose: { [weak self] in
                    self?.closeTab(id: tab.id)
                }
            )
            tabStackView.addArrangedSubview(pill)
        }
    }

    // MARK: - Shell & Appearance Helpers

    private func resolvedShellPath() -> String {
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           !envShell.isEmpty,
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        return "/bin/zsh"
    }

    private func buildShellEnvironment(workingDirectory: String) -> [String] {
        var env = ProcessInfo.processInfo.environment
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path

        env["HOME"] = homeDir
        env["PWD"] = workingDirectory
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "SideTerm"
        env["SHELL_SESSIONS_DISABLE"] = "1"

        for key in [
            "TERM_PROGRAM_VERSION",
            "TERM_SESSION_ID",
            "SHELL_SESSION_DID_INIT",
            "SHELL_SESSION_DID_HISTORY_CHECK",
            "ITERM_SESSION_ID",
            "OLDPWD",
            "SHLVL"
        ] {
            env.removeValue(forKey: key)
        }

        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env.map { "\($0.key)=\($0.value)" }
    }

    private func resolvedTerminalFont() -> NSFont {
        let size = CGFloat(min(max(currentFontSize, SideTermDefaults.minFontSize), SideTermDefaults.maxFontSize))
        if currentFontFamily == "SF Mono" {
            return NSFont(name: "SFMono-Regular", size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        if let custom = NSFont(name: currentFontFamily, size: size) {
            return custom
        }
        let descriptor = NSFontDescriptor(fontAttributes: [.family: currentFontFamily])
        if let matched = NSFont(descriptor: descriptor, size: size) {
            return matched
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func terminalBackgroundColor() -> NSColor {
        if useVibrancy {
            return .clear
        }
        if currentGradient != .none {
            return .clear
        }
        return currentBackgroundColor.withAlphaComponent(CGFloat(panelOpacity))
    }

    private func terminalForegroundColor() -> NSColor {
        if isLightSurface {
            return TerminalTheme.nsColor(hex: 0x1A1D24)
        }
        return currentTheme.foreground
    }

    private func terminalCursorColor() -> NSColor {
        if isLightSurface {
            return TerminalTheme.nsColor(hex: 0x1D4ED8)
        }
        return currentTheme.cursor
    }

    private func terminalAnsiPalette() -> [SwiftTerm.Color] {
        if isLightSurface {
            return TerminalTheme.lightBackgroundPalette
        }
        return currentTheme.swiftTermPalette
    }
}

// MARK: - LocalProcessTerminalViewDelegate

extension TerminalTabManager: LocalProcessTerminalViewDelegate {
    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        // SwiftTerm automatically delivers SIGWINCH via PseudoTerminalHelpers.setWinSize.
    }

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.allPanes.contains(where: { $0.terminalView === source }) }) else {
                return
            }
            if tab.title != trimmed {
                tab.title = trimmed
                self.rebuildTabPills()
            }
        }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, !directory.isEmpty else { return }
        let localPath: String
        if let url = URL(string: directory), url.isFileURL {
            localPath = url.path
        } else {
            localPath = directory
        }
        let folderName = URL(fileURLWithPath: localPath).lastPathComponent

        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.allPanes.contains(where: { $0.terminalView === source }) }),
                  let pane = tab.allPanes.first(where: { $0.terminalView === source }) else {
                return
            }
            pane.currentDirectory = localPath
            if !folderName.isEmpty, tab.focusedPaneID == pane.id, tab.title != folderName {
                tab.title = folderName
                self.rebuildTabPills()
            }
        }
    }

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.allPanes.contains(where: { $0.terminalView === source }) }),
                  let pane = tab.allPanes.first(where: { $0.terminalView === source }) else {
                return
            }
            if tab.allPanes.count > 1 {
                self.closePane(id: pane.id, in: tab)
            } else {
                self.closeTab(id: tab.id)
            }
        }
    }
}

// MARK: - HeaderIconButton

/// Crisp SF Symbol header button with instant 1-click response, active pill highlight, and hover feedback.
@MainActor
private final class HeaderIconButton: NSView {
    private let imageView = NSImageView()
    private var trackingArea: NSTrackingArea?
    var isLightBackground: Bool = false {
        didSet { updateBackground() }
    }
    var isActive: Bool = false {
        didSet { updateBackground() }
    }
    var activeAccentColor: NSColor = .controlAccentColor {
        didSet { updateBackground() }
    }
    private var isHovered = false {
        didSet { updateBackground() }
    }

    var onClick: (() -> Void)?

    init(symbolName: String, accessibilityDescription: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 14),
            imageView.heightAnchor.constraint(equalToConstant: 14)
        ])

        setSymbol(
            symbolName,
            accessibilityDescription: accessibilityDescription,
            tintColor: NSColor.white.withAlphaComponent(0.85)
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    func setSymbol(_ name: String, accessibilityDescription: String, tintColor: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(config)
        imageView.image = image
        imageView.contentTintColor = tintColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func updateBackground() {
        if isActive {
            layer?.backgroundColor = activeAccentColor.withAlphaComponent(isHovered ? 0.30 : 0.22).cgColor
            layer?.borderWidth = 0.75
            layer?.borderColor = activeAccentColor.withAlphaComponent(0.55).cgColor
            return
        }

        layer?.borderWidth = 0
        layer?.borderColor = nil
        let hoverColor = isLightBackground
            ? NSColor.black.withAlphaComponent(0.08)
            : NSColor.white.withAlphaComponent(0.13)
        layer?.backgroundColor = isHovered ? hoverColor.cgColor : NSColor.clear.cgColor
    }
}

// MARK: - TabPillView

/// Compact tab pill with subtle active accent indicator and hover-to-reveal close button.
@MainActor
private final class TabPillView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let accentBar = NSView()
    private var trackingArea: NSTrackingArea?

    private let isActive: Bool
    private let allowClose: Bool
    private let isLightBackground: Bool
    private let onSelect: () -> Void
    private let onClose: () -> Void
    private var isHovered = false {
        didSet { updateHoverAppearance() }
    }

    init(
        title: String,
        shortcutIndex: Int,
        isActive: Bool,
        allowClose: Bool,
        isLightBackground: Bool,
        accentColor: NSColor,
        onSelect: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.isActive = isActive
        self.allowClose = allowClose
        self.isLightBackground = isLightBackground
        self.onSelect = onSelect
        self.onClose = onClose
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        layer?.borderWidth = isActive ? 0.5 : 0
        layer?.borderColor = isLightBackground
            ? NSColor.black.withAlphaComponent(0.14).cgColor
            : NSColor.white.withAlphaComponent(0.18).cgColor

        let displayTitle = shortcutIndex <= 9 ? "\(shortcutIndex) · \(title)" : title
        titleLabel.stringValue = displayTitle
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isActive ? .semibold : .regular)
        if isLightBackground {
            titleLabel.textColor = isActive
                ? NSColor.black.withAlphaComponent(0.90)
                : NSColor.black.withAlphaComponent(0.60)
        } else {
            titleLabel.textColor = isActive
                ? NSColor.white.withAlphaComponent(0.95)
                : NSColor.white.withAlphaComponent(0.65)
        }
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(titleLabel)

        accentBar.translatesAutoresizingMaskIntoConstraints = false
        accentBar.wantsLayer = true
        accentBar.layer?.cornerRadius = 1
        accentBar.layer?.backgroundColor = accentColor.cgColor
        accentBar.isHidden = !isActive
        addSubview(accentBar)

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 26),
            widthAnchor.constraint(lessThanOrEqualToConstant: 170),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            accentBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            accentBar.heightAnchor.constraint(equalToConstant: 2)
        ]

        if allowClose {
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            closeButton.bezelStyle = .texturedRounded
            closeButton.isBordered = false
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
                .withSymbolConfiguration(symbolConfig)
            closeButton.contentTintColor = isLightBackground
                ? NSColor.black.withAlphaComponent(0.70)
                : NSColor.white.withAlphaComponent(0.80)
            closeButton.alphaValue = 0.0
            closeButton.target = self
            closeButton.action = #selector(handleClose)
            addSubview(closeButton)

            constraints.append(contentsOf: [
                titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
                closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
                closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeButton.widthAnchor.constraint(equalToConstant: 14),
                closeButton.heightAnchor.constraint(equalToConstant: 14)
            ])
        } else {
            constraints.append(
                titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
            )
        }

        NSLayoutConstraint.activate(constraints)
        updateHoverAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    @objc private func handleClose() {
        onClose()
    }

    private func updateHoverAppearance() {
        if isLightBackground {
            if isActive {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(isHovered ? 0.12 : 0.09).cgColor
            } else {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(isHovered ? 0.07 : 0.03).cgColor
            }
        } else {
            if isActive {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(isHovered ? 0.19 : 0.15).cgColor
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(isHovered ? 0.11 : 0.05).cgColor
            }
        }

        if allowClose {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                closeButton.animator().alphaValue = isHovered ? 1.0 : 0.0
            }
        }
    }
}

// MARK: - EdgeResizeHandleView

/// 4px inner-edge drag handle for smooth live resizing of the docked SideTerm panel.
@MainActor
private final class EdgeResizeHandleView: NSView {
    var dockEdge: DockEdge = .left
    var accentColor: NSColor = .controlAccentColor {
        didSet { updateHighlight() }
    }
    var onResizeBegan: (() -> Void)?
    var onLiveResize: ((CGFloat) -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isDragging = false
    private var isHovered = false {
        didSet { updateHighlight() }
    }
    private var latestWidth: CGFloat = SideTermDefaults.panelWidth

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateHighlight()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.resizeLeftRight.push()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging {
            NSCursor.pop()
        }
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        latestWidth = window?.frame.width ?? SideTermDefaults.panelWidth
        updateHighlight()
        onResizeBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let screen = window?.screen ?? SidePanel.activeScreen()
        let visible = screen.visibleFrame
        let margin = SidePanel.floatingMargin
        let mouseX = NSEvent.mouseLocation.x

        let rawWidth: CGFloat
        switch dockEdge {
        case .right:
            rawWidth = (visible.maxX - margin) - mouseX
        case .left:
            rawWidth = mouseX - (visible.minX + margin)
        }

        let clamped = SidePanel.clampedWidth(rawWidth, for: screen)
        latestWidth = clamped
        onLiveResize?(clamped)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        updateHighlight()
        if !isHovered {
            NSCursor.pop()
        }
        onResizeEnded?(latestWidth)
    }

    private func updateHighlight() {
        if isDragging {
            layer?.backgroundColor = accentColor.withAlphaComponent(0.8).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
