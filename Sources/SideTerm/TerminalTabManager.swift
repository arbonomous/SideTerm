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
    private let newTabButton = HeaderIconButton(symbolName: "plus", accessibilityDescription: "New Tab")
    private let pinButton = HeaderIconButton(symbolName: "pin", accessibilityDescription: "Pin Panel")
    private let settingsButton = HeaderIconButton(symbolName: "gearshape", accessibilityDescription: "Settings")
    private let terminalHostView = NSView()
    private let resizeHandle = EdgeResizeHandleView()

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
    private var currentFontFamily: String = SideTermDefaults.defaultFontFamily
    private var currentFontSize: Double = SideTermDefaults.defaultFontSize
    private var currentCursorStyle: TerminalCursorStyle = .blinkBlock
    private var useVibrancy: Bool = true
    private var panelOpacity: Double = SideTermDefaults.defaultPanelOpacity

    var onPinToggle: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onLiveResize: ((CGFloat) -> Void)?
    var onResizeBegan: (() -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?
    var onAllTabsClosed: (() -> Void)?

    var activeTab: TerminalTab? {
        guard let activeTabID else { return tabs.first }
        return tabs.first { $0.id == activeTabID }
    }

    init(
        dockEdge: DockEdge,
        isPinned: Bool,
        theme: TerminalTheme,
        backgroundColor: NSColor,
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

    func applyAppearance(
        theme: TerminalTheme,
        backgroundColor: NSColor,
        fontFamily: String,
        fontSize: Double,
        cursorStyle: TerminalCursorStyle,
        useVibrancy: Bool,
        opacity: Double
    ) {
        self.currentTheme = theme
        self.currentBackgroundColor = backgroundColor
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
            tab.terminalView.font = font
            tab.terminalView.nativeForegroundColor = fgColor
            tab.terminalView.nativeBackgroundColor = bgColor
            tab.terminalView.caretColor = caret
            tab.terminalView.installColors(palette)
            tab.terminalView.setCursorStyle(cursorStyle.swiftTermStyle)
            tab.terminalView.needsDisplay = true
        }

        rebuildTabPills()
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
        terminalView.scrollerStyle = .overlay
        terminalView.nativeForegroundColor = terminalForegroundColor()
        terminalView.nativeBackgroundColor = terminalBackgroundColor()
        terminalView.caretColor = terminalCursorColor()
        terminalView.installColors(terminalAnsiPalette())
        terminalView.setCursorStyle(currentCursorStyle.swiftTermStyle)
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

        // Header icon buttons (+, Pin, Settings)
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
        headerView.addSubview(settingsButton)

        containerView.addSubview(headerView)
        containerView.addSubview(headerSeparator)
        containerView.addSubview(terminalHostView)
        containerView.addSubview(resizeHandle)

        NSLayoutConstraint.activate([
            tabStackView.topAnchor.constraint(equalTo: clipView.topAnchor),
            tabStackView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            tabStackView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            tabStackView.heightAnchor.constraint(equalTo: tabScrollView.heightAnchor),

            tabScrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            tabScrollView.trailingAnchor.constraint(equalTo: newTabButton.leadingAnchor, constant: -8),
            tabScrollView.topAnchor.constraint(equalTo: headerView.topAnchor),
            tabScrollView.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            newTabButton.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -4),
            newTabButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            newTabButton.widthAnchor.constraint(equalToConstant: 26),
            newTabButton.heightAnchor.constraint(equalToConstant: 26),

            pinButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -4),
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

            // Generous 12px inner padding around the terminal view
            terminalHostView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor, constant: 12),
            terminalHostView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -12),
            terminalHostView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            terminalHostView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12),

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
        let isLight = currentBackgroundColor.isLightColor
        let iconTint = isLight
            ? NSColor.black.withAlphaComponent(0.75)
            : NSColor.white.withAlphaComponent(0.85)

        headerSeparator.layer?.backgroundColor = isLight
            ? NSColor.black.withAlphaComponent(0.10).cgColor
            : NSColor.white.withAlphaComponent(0.10).cgColor

        newTabButton.isLightBackground = isLight
        newTabButton.setSymbol("plus", accessibilityDescription: "New Tab", tintColor: iconTint)

        settingsButton.isLightBackground = isLight
        settingsButton.setSymbol("gearshape", accessibilityDescription: "Settings", tintColor: iconTint)

        pinButton.isLightBackground = isLight
        updatePinButtonAppearance()
    }

    private func updatePinButtonAppearance() {
        let isLight = currentBackgroundColor.isLightColor
        let symbol = isPinned ? "pin.fill" : "pin"
        let defaultTint = isLight
            ? NSColor.black.withAlphaComponent(0.75)
            : NSColor.white.withAlphaComponent(0.85)
        let activeTint = isLight ? NSColor.controlAccentColor : currentTheme.accent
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

        let isLight = currentBackgroundColor.isLightColor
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
        return currentBackgroundColor.withAlphaComponent(CGFloat(panelOpacity))
    }

    private func terminalForegroundColor() -> NSColor {
        if currentBackgroundColor.isLightColor {
            return TerminalTheme.nsColor(hex: 0x1A1D24)
        }
        return currentTheme.foreground
    }

    private func terminalCursorColor() -> NSColor {
        if currentBackgroundColor.isLightColor {
            return TerminalTheme.nsColor(hex: 0x1D4ED8)
        }
        return currentTheme.cursor
    }

    private func terminalAnsiPalette() -> [SwiftTerm.Color] {
        if currentBackgroundColor.isLightColor {
            return TerminalTheme.lightBackgroundPalette
        }
        return currentTheme.swiftTermPalette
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

// MARK: - HeaderIconButton

/// Crisp SF Symbol header button with a subtle rounded hover highlight pill.
@MainActor
private final class HeaderIconButton: NSView {
    private let imageView = NSImageView()
    private var trackingArea: NSTrackingArea?
    var isLightBackground: Bool = false {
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
        let pressedColor = isLightBackground
            ? NSColor.black.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.20)
        layer?.backgroundColor = pressedColor.cgColor
    }

    override func mouseUp(with event: NSEvent) {
        updateBackground()
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onClick?()
        }
    }

    private func updateBackground() {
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
