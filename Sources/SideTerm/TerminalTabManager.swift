import AppKit
import SwiftTerm

/// Represents a single terminal tab backed by a `LocalProcessTerminalView`.
@MainActor
final class TerminalTab {
    let id = UUID()
    var title: String
    let terminalView: LocalProcessTerminalView

    init(title: String, terminalView: LocalProcessTerminalView) {
        self.title = title
        self.terminalView = terminalView
    }
}

/// Manages multi-tab shell sessions, the top tab-pill header bar, and the 4px inner-edge resize handle.
@MainActor
final class TerminalTabManager: NSObject {
    let containerView = NSView()

    private let headerView = NSView()
    private let headerSeparator = NSView()
    private let tabScrollView = NSScrollView()
    private let tabStackView = NSStackView()
    private let newTabButton = NSButton()
    private let pinButton = NSButton()
    private let terminalHostView = NSView()
    private let resizeHandle = EdgeResizeHandleView()

    private var resizeHandleLeadingConstraint: NSLayoutConstraint?
    private var resizeHandleTrailingConstraint: NSLayoutConstraint?
    private var contentLeadingConstraint: NSLayoutConstraint?
    private var contentTrailingConstraint: NSLayoutConstraint?

    private var tabs: [TerminalTab] = []
    private(set) var activeTabID: UUID?
    private var dockEdge: DockEdge = .right
    private var isPinned: Bool = false
    private var useVibrancy: Bool = true
    private var panelOpacity: Double = SideTermDefaults.defaultPanelOpacity

    var onPinToggle: (() -> Void)?
    var onLiveResize: ((CGFloat) -> Void)?
    var onResizeBegan: (() -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?
    var onAllTabsClosed: (() -> Void)?

    var activeTab: TerminalTab? {
        guard let activeTabID else { return tabs.first }
        return tabs.first { $0.id == activeTabID }
    }

    init(dockEdge: DockEdge, isPinned: Bool, useVibrancy: Bool, opacity: Double) {
        self.dockEdge = dockEdge
        self.isPinned = isPinned
        self.useVibrancy = useVibrancy
        self.panelOpacity = opacity
        super.init()
        setupViewHierarchy()
        updatePinButtonAppearance()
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

    func applyAppearance(useVibrancy: Bool, opacity: Double) {
        self.useVibrancy = useVibrancy
        self.panelOpacity = opacity
        let bgColor = terminalBackgroundColor()
        for tab in tabs {
            tab.terminalView.nativeBackgroundColor = bgColor
            tab.terminalView.needsDisplay = true
        }
    }

    func ensureInitialTab() {
        if tabs.isEmpty {
            newTab()
        }
    }

    func newTab() {
        let shellPath = resolvedShellPath()
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent

        let terminalView = LocalProcessTerminalView(frame: terminalHostView.bounds)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.font = resolvedTerminalFont()
        terminalView.optionAsMetaKey = true
        terminalView.nativeForegroundColor = NSColor(calibratedWhite: 0.93, alpha: 1.0)
        terminalView.nativeBackgroundColor = terminalBackgroundColor()
        terminalView.caretColor = NSColor.controlAccentColor
        terminalView.processDelegate = self

        let tab = TerminalTab(title: shellName, terminalView: terminalView)
        tabs.append(tab)

        terminalHostView.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: terminalHostView.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: terminalHostView.trailingAnchor),
            terminalView.topAnchor.constraint(equalTo: terminalHostView.topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: terminalHostView.bottomAnchor)
        ])

        terminalHostView.layoutSubtreeIfNeeded()

        let environment = buildShellEnvironment()
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        terminalView.startProcess(
            executable: shellPath,
            args: ["-l"],
            environment: environment,
            currentDirectory: homeDirectory
        )

        selectTab(id: tab.id)
    }

    func closeActiveTab() {
        guard let id = activeTabID else { return }
        closeTab(id: id)
    }

    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: index)
        removed.terminalView.processDelegate = nil
        if removed.terminalView.process.running {
            removed.terminalView.terminate()
        }
        removed.terminalView.removeFromSuperview()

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

    func selectTab(at index: Int) {
        guard !tabs.isEmpty else { return }
        let clampedIndex = min(max(index, 0), tabs.count - 1)
        selectTab(id: tabs[clampedIndex].id)
    }

    func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        for tab in tabs {
            tab.terminalView.isHidden = (tab.id != id)
        }
        rebuildTabPills()
        focusActiveTerminal(in: containerView.window)
    }

    func focusActiveTerminal(in window: NSWindow?) {
        guard let activeTerminal = activeTab?.terminalView else { return }
        window?.makeFirstResponder(activeTerminal)
    }

    func terminateAll() {
        for tab in tabs {
            tab.terminalView.processDelegate = nil
            if tab.terminalView.process.running {
                tab.terminalView.terminate()
            }
            tab.terminalView.removeFromSuperview()
        }
        tabs.removeAll()
        activeTabID = nil
        rebuildTabPills()
    }

    // MARK: - View Hierarchy

    private func setupViewHierarchy() {
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.wantsLayer = true

        // Header bar
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true

        headerSeparator.translatesAutoresizingMaskIntoConstraints = false
        headerSeparator.wantsLayer = true
        headerSeparator.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor

        // Tab scroll view + horizontal stack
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

        // New tab button (+)
        newTabButton.translatesAutoresizingMaskIntoConstraints = false
        newTabButton.bezelStyle = .texturedRounded
        newTabButton.isBordered = false
        newTabButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab")
        newTabButton.contentTintColor = NSColor.labelColor.withAlphaComponent(0.8)
        newTabButton.toolTip = "New Tab (⌘T)"
        newTabButton.target = self
        newTabButton.action = #selector(handleNewTabClick)

        // Pin button
        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.bezelStyle = .texturedRounded
        pinButton.isBordered = false
        pinButton.toolTip = "Pin Panel (disable auto-hide)"
        pinButton.target = self
        pinButton.action = #selector(handlePinClick)

        // Terminal container
        terminalHostView.translatesAutoresizingMaskIntoConstraints = false
        terminalHostView.wantsLayer = true
        terminalHostView.layer?.masksToBounds = true

        // 4px inner-edge resize handle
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
        headerView.addSubview(newTabButton)
        headerView.addSubview(pinButton)

        containerView.addSubview(headerView)
        containerView.addSubview(headerSeparator)
        containerView.addSubview(terminalHostView)
        containerView.addSubview(resizeHandle)

        // Constraints for tab stack inside scroll view
        NSLayoutConstraint.activate([
            tabStackView.topAnchor.constraint(equalTo: clipView.topAnchor),
            tabStackView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            tabStackView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            tabStackView.heightAnchor.constraint(equalTo: tabScrollView.heightAnchor),

            tabScrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            tabScrollView.trailingAnchor.constraint(equalTo: newTabButton.leadingAnchor, constant: -6),
            tabScrollView.topAnchor.constraint(equalTo: headerView.topAnchor),
            tabScrollView.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            newTabButton.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -4),
            newTabButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            newTabButton.widthAnchor.constraint(equalToConstant: 24),
            newTabButton.heightAnchor.constraint(equalToConstant: 24),

            pinButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            pinButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 24),
            pinButton.heightAnchor.constraint(equalToConstant: 24),

            headerView.topAnchor.constraint(equalTo: containerView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 36),

            headerSeparator.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),
            headerSeparator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),

            terminalHostView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor, constant: 6),
            terminalHostView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -6),

            resizeHandle.topAnchor.constraint(equalTo: containerView.topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 4)
        ])

        // Edge-dependent constraints (reconfigured whenever dockEdge changes)
        resizeHandleLeadingConstraint = resizeHandle.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
        resizeHandleTrailingConstraint = resizeHandle.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 4)
        contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)

        NSLayoutConstraint.activate([
            terminalHostView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 8),
            terminalHostView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8)
        ])
    }

    private func updateEdgeConstraints() {
        resizeHandleLeadingConstraint?.isActive = false
        resizeHandleTrailingConstraint?.isActive = false
        contentLeadingConstraint?.isActive = false
        contentTrailingConstraint?.isActive = false

        switch dockEdge {
        case .right:
            // Inner edge is the LEFT side of the panel.
            resizeHandleLeadingConstraint = resizeHandle.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
            contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 4)
            contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
            resizeHandleLeadingConstraint?.isActive = true
        case .left:
            // Inner edge is the RIGHT side of the panel.
            resizeHandleTrailingConstraint = resizeHandle.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
            contentLeadingConstraint = headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
            contentTrailingConstraint = headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -4)
            resizeHandleTrailingConstraint?.isActive = true
        }

        contentLeadingConstraint?.isActive = true
        contentTrailingConstraint?.isActive = true
        containerView.needsLayout = true
    }

    private func updatePinButtonAppearance() {
        let symbol = isPinned ? "pin.fill" : "pin"
        pinButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: isPinned ? "Unpin Panel" : "Pin Panel")
        pinButton.contentTintColor = isPinned
            ? NSColor.controlAccentColor
            : NSColor.labelColor.withAlphaComponent(0.75)
        pinButton.toolTip = isPinned ? "Unpin Panel (enable auto-hide)" : "Pin Panel (keep open on focus loss)"
    }

    private func rebuildTabPills() {
        for view in tabStackView.arrangedSubviews {
            tabStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, tab) in tabs.enumerated() {
            let pill = TabPillView(
                title: tab.title,
                shortcutIndex: index + 1,
                isActive: tab.id == activeTabID,
                showClose: tabs.count > 1,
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

    @objc private func handleNewTabClick() {
        newTab()
    }

    @objc private func handlePinClick() {
        onPinToggle?()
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

    private func buildShellEnvironment() -> [String] {
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env.map { "\($0.key)=\($0.value)" }
    }

    private func resolvedTerminalFont() -> NSFont {
        if let sfMono = NSFont(name: "SFMono-Regular", size: 13) {
            return sfMono
        }
        return NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    }

    private func terminalBackgroundColor() -> NSColor {
        if useVibrancy {
            return .clear
        }
        return NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: CGFloat(panelOpacity))
    }
}

// MARK: - LocalProcessTerminalViewDelegate

extension TerminalTabManager: LocalProcessTerminalViewDelegate {
    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        // SwiftTerm's LocalProcessTerminalView automatically invokes PseudoTerminalHelpers.setWinSize
        // on the master PTY descriptor to deliver SIGWINCH to the child shell process.
    }

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.terminalView === source }) else { return }
            if tab.title != trimmed {
                tab.title = trimmed
                self.rebuildTabPills()
            }
        }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, !directory.isEmpty else { return }
        let folderName: String
        if let url = URL(string: directory), url.isFileURL {
            folderName = url.lastPathComponent
        } else {
            folderName = URL(fileURLWithPath: directory).lastPathComponent
        }
        guard !folderName.isEmpty else { return }

        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.terminalView === source }) else { return }
            if tab.title != folderName {
                tab.title = folderName
                self.rebuildTabPills()
            }
        }
    }

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor [weak self] in
            guard let self,
                  let tab = self.tabs.first(where: { $0.terminalView === source }) else { return }
            self.closeTab(id: tab.id)
        }
    }
}

// MARK: - TabPillView

/// Compact pill button displayed in the header bar for each open terminal tab.
@MainActor
private final class TabPillView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let onSelect: () -> Void
    private let onClose: () -> Void

    init(
        title: String,
        shortcutIndex: Int,
        isActive: Bool,
        showClose: Bool,
        onSelect: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.onSelect = onSelect
        self.onClose = onClose
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = isActive
            ? NSColor.white.withAlphaComponent(0.16).cgColor
            : NSColor.white.withAlphaComponent(0.05).cgColor
        layer?.borderWidth = isActive ? 0.5 : 0
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        let displayTitle = shortcutIndex <= 9 ? "\(shortcutIndex) · \(title)" : title
        titleLabel.stringValue = displayTitle
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isActive ? .medium : .regular)
        titleLabel.textColor = isActive
            ? NSColor.labelColor
            : NSColor.labelColor.withAlphaComponent(0.65)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(titleLabel)

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 24),
            widthAnchor.constraint(lessThanOrEqualToConstant: 160),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ]

        if showClose {
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            closeButton.bezelStyle = .texturedRounded
            closeButton.isBordered = false
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
                .withSymbolConfiguration(symbolConfig)
            closeButton.contentTintColor = NSColor.labelColor.withAlphaComponent(isActive ? 0.75 : 0.45)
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
                titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
            )
        }

        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    @objc private func handleClose() {
        onClose()
    }
}

// MARK: - EdgeResizeHandleView

/// 4px inner-edge drag handle for smooth live resizing of the docked SideTerm panel.
@MainActor
private final class EdgeResizeHandleView: NSView {
    var dockEdge: DockEdge = .right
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
        let mouseX = NSEvent.mouseLocation.x

        let rawWidth: CGFloat
        switch dockEdge {
        case .right:
            rawWidth = visible.maxX - mouseX
        case .left:
            rawWidth = mouseX - visible.minX
        }

        let maxAllowed = min(SideTermDefaults.maxPanelWidth, visible.width - 40)
        let clamped = min(max(rawWidth, SideTermDefaults.minPanelWidth), maxAllowed)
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
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
