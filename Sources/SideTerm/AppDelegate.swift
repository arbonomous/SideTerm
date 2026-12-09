import AppKit
import SwiftUI
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleSideTerm = Self(
        "toggleSideTerm",
        default: .init(.backslash, modifiers: [.command, .shift])
    )
}

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var toggleMenuItem: NSMenuItem!
    private var pinMenuItem: NSMenuItem!
    private var edgeLeftMenuItem: NSMenuItem!
    private var edgeRightMenuItem: NSMenuItem!
    private var checkForUpdatesMenuItem: NSMenuItem!
    private var appMenuUpdateItem: NSMenuItem!
    private var themeMenuItems: [TerminalThemeID: NSMenuItem] = [:]

    private var sidePanel: SidePanel!
    private var tabManager: TerminalTabManager!
    private var edgeHoverMonitor: EdgeHoverMonitor!
    private var settingsWindow: NSWindow?
    private var commandPalettePanel: CommandPalettePanel?

    private var previousApplication: NSRunningApplication?
    private var defaultsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            MCPStdioBridge.run()
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        SideTermDefaults.registerDefaults()

        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }

        setupMainMenu()
        setupStatusBarItem()
        setupPanelAndTerminal()
        setupEdgeHoverMonitor()
        setupGlobalShortcut()
        setupObservers()

        MCPServer.shared.controlDelegate = self
        MCPServer.shared.syncConfiguration(
            enabled: SideTermDefaults.mcpEnabled,
            port: SideTermDefaults.mcpPort
        )

        AppUpdater.shared.onUpdateStateChanged = { [weak self] in
            self?.syncUpdateIndicator()
        }
        syncUpdateIndicator()

        if SideTermDefaults.autoCheckUpdates {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if SideTermDefaults.autoCheckUpdates {
                    AppUpdater.shared.checkForUpdates(userInitiated: false)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !sidePanel.isShown {
            showPanel(on: nil)
        } else {
            sidePanel.makeKeyAndOrderFront(nil)
            tabManager.focusActiveTerminal(in: sidePanel)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        MCPServer.shared.stop()
        edgeHoverMonitor?.stop()
        tabManager?.terminateAll()
    }

    // MARK: - Setup

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "SideTerm")
        appMenuUpdateItem = appMenu.addItem(
            withTitle: "Check for Updates…",
            action: #selector(handleUpdateMenuAction),
            keyEquivalent: ""
        )
        appMenuUpdateItem.target = self
        let appSettingsItem = appMenu.addItem(
            withTitle: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        appSettingsItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit SideTerm",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Shell / Tab menu
        let shellMenuItem = NSMenuItem()
        let shellMenu = NSMenu(title: "Shell")
        let newTabItem = shellMenu.addItem(
            withTitle: "New Tab",
            action: #selector(handleNewTab),
            keyEquivalent: "t"
        )
        newTabItem.target = self
        let closeTabItem = shellMenu.addItem(
            withTitle: "Close Tab",
            action: #selector(handleCloseTab),
            keyEquivalent: "w"
        )
        closeTabItem.target = self
        shellMenuItem.submenu = shellMenu
        mainMenu.addItem(shellMenuItem)

        // Edit menu (enables standard Cmd+C / Cmd+V / Cmd+A in terminal & Settings)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusBarIcon()

        statusMenu = NSMenu()
        statusMenu.delegate = self

        toggleMenuItem = NSMenuItem(
            title: "Show SideTerm",
            action: #selector(handleToggleMenu),
            keyEquivalent: ""
        )
        toggleMenuItem.target = self

        pinMenuItem = NSMenuItem(
            title: "Pin Panel",
            action: #selector(handleTogglePin),
            keyEquivalent: ""
        )
        pinMenuItem.target = self

        edgeLeftMenuItem = NSMenuItem(
            title: "Dock Left",
            action: #selector(handleDockLeft),
            keyEquivalent: ""
        )
        edgeLeftMenuItem.target = self

        edgeRightMenuItem = NSMenuItem(
            title: "Dock Right",
            action: #selector(handleDockRight),
            keyEquivalent: ""
        )
        edgeRightMenuItem.target = self

        let themeSubmenu = NSMenu(title: "Theme")
        for themeID in TerminalThemeID.vibrantThemes {
            let item = NSMenuItem(
                title: themeID.displayName,
                action: #selector(handleSelectTheme(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = themeID.rawValue
            themeSubmenu.addItem(item)
            themeMenuItems[themeID] = item
        }
        themeSubmenu.addItem(.separator())
        for themeID in TerminalThemeID.classicThemes {
            let item = NSMenuItem(
                title: themeID.displayName,
                action: #selector(handleSelectTheme(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = themeID.rawValue
            themeSubmenu.addItem(item)
            themeMenuItems[themeID] = item
        }
        let themeMenuItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        themeMenuItem.submenu = themeSubmenu

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self

        checkForUpdatesMenuItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(handleUpdateMenuAction),
            keyEquivalent: ""
        )
        checkForUpdatesMenuItem.target = self

        let quitItem = NSMenuItem(
            title: "Quit SideTerm",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self

        statusMenu.addItem(toggleMenuItem)
        statusMenu.addItem(pinMenuItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(edgeLeftMenuItem)
        statusMenu.addItem(edgeRightMenuItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(themeMenuItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(settingsItem)
        statusMenu.addItem(checkForUpdatesMenuItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(quitItem)

        statusItem.menu = statusMenu
    }

    private func setupPanelAndTerminal() {
        let edge = SideTermDefaults.dockEdge
        let width = SideTermDefaults.panelWidth
        let isPinned = SideTermDefaults.isPinned
        let theme = SideTermDefaults.themeID.theme
        let backgroundColor = SideTermDefaults.effectiveBackgroundColor
        let gradient = SideTermDefaults.backgroundGradient
        let glassMaterial = SideTermDefaults.glassMaterial
        let fontFamily = SideTermDefaults.fontFamily
        let fontSize = SideTermDefaults.fontSize
        let cursorStyle = SideTermDefaults.cursorStyle
        let useVibrancy = SideTermDefaults.useVibrancy
        let opacity = SideTermDefaults.panelOpacity

        sidePanel = SidePanel(
            dockEdge: edge,
            width: width,
            theme: theme,
            backgroundColor: backgroundColor,
            gradient: gradient,
            glassMaterial: glassMaterial,
            useVibrancy: useVibrancy,
            opacity: opacity
        )

        tabManager = TerminalTabManager(
            dockEdge: edge,
            isPinned: isPinned,
            theme: theme,
            backgroundColor: backgroundColor,
            gradient: gradient,
            fontFamily: fontFamily,
            fontSize: fontSize,
            cursorStyle: cursorStyle,
            useVibrancy: useVibrancy,
            opacity: opacity
        )

        sidePanel.setMainContentView(tabManager.containerView)

        tabManager.onPinToggle = { [weak self] in
            self?.togglePin()
        }
        tabManager.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        tabManager.onOpenPalette = { [weak self] in
            self?.toggleCommandPalette()
        }
        tabManager.onUpdateRequested = { [weak self] in
            self?.openSettings()
        }
        tabManager.onResizeBegan = { [weak self] in
            self?.sidePanel.isResizing = true
        }
        tabManager.onLiveResize = { [weak self] newWidth in
            self?.sidePanel.updateWidthLive(newWidth)
        }
        tabManager.onResizeEnded = { [weak self] finalWidth in
            guard let self else { return }
            self.sidePanel.isResizing = false
            SideTermDefaults.panelWidth = finalWidth
        }
        tabManager.onAllTabsClosed = { [weak self] in
            self?.hidePanel(restoreFocus: true)
        }

        sidePanel.onKeyEquivalent = { [weak self] event in
            self?.handlePanelKeyEquivalent(event) ?? false
        }
        sidePanel.onResignKey = { [weak self] in
            guard let self else { return }
            let isOwnWindowKey = (self.settingsWindow?.isKeyWindow ?? false)
                || (self.commandPalettePanel?.isKeyWindow ?? false)
            self.edgeHoverMonitor.handlePanelResignKey(
                isPinned: SideTermDefaults.isPinned,
                isAutoHideEnabled: SideTermDefaults.autoHideOnBlur,
                isResizing: self.sidePanel.isResizing,
                isOwnWindowKey: isOwnWindowKey,
                hideAction: { [weak self] in
                    self?.hidePanel(restoreFocus: false)
                }
            )
        }
    }

    private func setupEdgeHoverMonitor() {
        edgeHoverMonitor = EdgeHoverMonitor()
        edgeHoverMonitor.isEnabled = SideTermDefaults.hoverToPeek
        edgeHoverMonitor.isAutoHideOnMouseLeaveEnabled = SideTermDefaults.autoHideOnMouseLeave
        edgeHoverMonitor.dockEdge = SideTermDefaults.dockEdge
        edgeHoverMonitor.shouldTriggerPeek = { [weak self] in
            guard let self else { return false }
            return !self.sidePanel.isShown
        }
        edgeHoverMonitor.shouldTriggerMouseLeaveHide = { [weak self] in
            guard let self else { return false }
            guard self.sidePanel.isShown,
                  !SideTermDefaults.isPinned,
                  !self.sidePanel.isResizing else {
                return false
            }
            let hasAuxiliaryWindow = (self.settingsWindow?.isVisible ?? false)
                || (self.commandPalettePanel?.isVisible ?? false)
            return !hasAuxiliaryWindow
        }
        edgeHoverMonitor.panelFrameProvider = { [weak self] in
            self?.sidePanel.frame ?? .zero
        }
        edgeHoverMonitor.onEdgePeek = { [weak self] screen in
            self?.showPanel(on: screen)
        }
        edgeHoverMonitor.onMouseLeaveHide = { [weak self] in
            self?.hidePanel(restoreFocus: true, duration: 0.10)
        }
        edgeHoverMonitor.start()
    }

    private func setupGlobalShortcut() {
        KeyboardShortcuts.onKeyUp(for: .toggleSideTerm) { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanel()
            }
        }
    }

    private func setupObservers() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncPreferences()
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sidePanel.snapToCurrentScreen()
            }
        }
    }

    // MARK: - Panel Visibility & Focus Management

    func togglePanel() {
        if sidePanel.isShown {
            hidePanel(restoreFocus: true)
        } else {
            showPanel(on: nil)
        }
    }

    func showPanel(on screen: NSScreen?) {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost != NSRunningApplication.current {
            previousApplication = frontmost
        }

        edgeHoverMonitor.recordShowGracePeriod()
        tabManager.ensureInitialTab()
        sidePanel.slideIn(on: screen) { [weak self] in
            guard let self else { return }
            self.tabManager.focusActiveTerminal(in: self.sidePanel)
        }
    }

    func hidePanel(restoreFocus: Bool, duration: TimeInterval = 0.15) {
        guard sidePanel.isShown else { return }
        edgeHoverMonitor.recordHideCooldown()

        sidePanel.slideOut(duration: duration) { [weak self] in
            guard let self, restoreFocus else { return }
            self.restorePreviousApplicationFocus()
        }
    }

    private func restorePreviousApplicationFocus() {
        if let previous = previousApplication, !previous.isTerminated {
            previous.activate(options: [])
            previousApplication = nil
        } else {
            NSApp.hide(nil)
        }
    }

    // MARK: - Preferences Sync

    private func syncPreferences() {
        let edge = SideTermDefaults.dockEdge
        let width = SideTermDefaults.panelWidth
        let isPinned = SideTermDefaults.isPinned
        let theme = SideTermDefaults.themeID.theme
        let backgroundColor = SideTermDefaults.effectiveBackgroundColor
        let gradient = SideTermDefaults.backgroundGradient
        let glassMaterial = SideTermDefaults.glassMaterial
        let fontFamily = SideTermDefaults.fontFamily
        let fontSize = SideTermDefaults.fontSize
        let cursorStyle = SideTermDefaults.cursorStyle
        let useVibrancy = SideTermDefaults.useVibrancy
        let opacity = SideTermDefaults.panelOpacity
        let hoverToPeek = SideTermDefaults.hoverToPeek
        let autoHideOnMouseLeave = SideTermDefaults.autoHideOnMouseLeave

        updateStatusBarIcon()

        sidePanel.updateEdge(edge)
        if !sidePanel.isResizing {
            sidePanel.updatePreferredWidth(width)
        }
        sidePanel.applyAppearance(
            theme: theme,
            backgroundColor: backgroundColor,
            gradient: gradient,
            glassMaterial: glassMaterial,
            useVibrancy: useVibrancy,
            opacity: opacity
        )

        tabManager.setDockEdge(edge)
        tabManager.setPinned(isPinned)
        tabManager.applyAppearance(
            theme: theme,
            backgroundColor: backgroundColor,
            gradient: gradient,
            fontFamily: fontFamily,
            fontSize: fontSize,
            cursorStyle: cursorStyle,
            useVibrancy: useVibrancy,
            opacity: opacity
        )

        edgeHoverMonitor.dockEdge = edge
        edgeHoverMonitor.isEnabled = hoverToPeek
        edgeHoverMonitor.isAutoHideOnMouseLeaveEnabled = autoHideOnMouseLeave

        MCPServer.shared.syncConfiguration(
            enabled: SideTermDefaults.mcpEnabled,
            port: SideTermDefaults.mcpPort
        )
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem.button else { return }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let appIcon = NSImage(contentsOf: url) {
            let menuBarImage = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .high
                appIcon.draw(
                    in: rect,
                    from: NSRect(origin: .zero, size: appIcon.size),
                    operation: .sourceOver,
                    fraction: 1.0
                )
                return true
            }
            menuBarImage.isTemplate = false
            button.image = menuBarImage
            return
        }

        let symbolName = SideTermDefaults.dockEdge.statusBarSymbolName
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SideTerm")
        image?.isTemplate = true
        button.image = image
    }

    private func togglePin() {
        SideTermDefaults.isPinned.toggle()
        syncPreferences()
    }

    // MARK: - Command Palette (Cmd+K)

    func toggleCommandPalette() {
        if let palette = commandPalettePanel, palette.isVisible {
            dismissCommandPalette()
            return
        }

        if !sidePanel.isShown {
            showPanel(on: nil)
        }

        let paletteView = CommandPaletteView(
            onRunSnippet: { [weak self] command in
                self?.tabManager.runCommandInActivePane(command)
            },
            onAction: { [weak self] action in
                self?.performPaletteAction(action)
            },
            onSelectTheme: { [weak self] themeID in
                SideTermDefaults.themeID = themeID
                SideTermDefaults.useCustomBackground = false
                SideTermDefaults.backgroundGradient = .none
                self?.syncPreferences()
            },
            onDismiss: { [weak self] in
                self?.dismissCommandPalette()
            }
        )

        let hosting = NSHostingView(rootView: paletteView)
        let panel = CommandPalettePanel(contentView: hosting)
        panel.onDismissed = { [weak self] in
            guard let self else { return }
            self.commandPalettePanel = nil
            if self.sidePanel.isShown {
                self.sidePanel.makeKeyAndOrderFront(nil)
                self.tabManager.focusActiveTerminal(in: self.sidePanel)
            }
        }

        let parentFrame = sidePanel.frame
        let paletteSize = NSSize(width: 420, height: 380)
        let x = parentFrame.midX - (paletteSize.width / 2)
        let y = parentFrame.maxY - paletteSize.height - 64
        panel.setFrame(NSRect(x: x, y: max(parentFrame.minY + 20, y), width: paletteSize.width, height: paletteSize.height), display: true)

        commandPalettePanel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func dismissCommandPalette() {
        commandPalettePanel?.orderOut(nil)
        commandPalettePanel = nil
        if sidePanel.isShown {
            sidePanel.makeKeyAndOrderFront(nil)
            tabManager.focusActiveTerminal(in: sidePanel)
        }
    }

    private func performPaletteAction(_ action: PaletteAction) {
        switch action {
        case .newTab:
            tabManager.newTab()
        case .splitHorizontal:
            tabManager.splitActivePane(isVertical: true)
        case .splitVertical:
            tabManager.splitActivePane(isVertical: false)
        case .findInTerminal:
            tabManager.performFindAction(.showFindPanel)
        case .togglePin:
            togglePin()
        case .dockLeft:
            SideTermDefaults.dockEdge = .left
            syncPreferences()
        case .dockRight:
            SideTermDefaults.dockEdge = .right
            syncPreferences()
        case .checkForUpdates:
            openSettings()
            AppUpdater.shared.checkForUpdates(userInitiated: true)
        case .updateSideTerm:
            openSettings()
            AppUpdater.shared.installUpdate()
        case .openSettings:
            openSettings()
        }
    }

    // MARK: - Key Equivalents

    private func handlePanelKeyEquivalent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Cmd+Option+Arrows to navigate between split panes
        if modifiers == [.command, .option] {
            switch event.keyCode {
            case 123, 126: // Left / Up
                tabManager.focusNextPane(reverse: true)
                return true
            case 124, 125: // Right / Down
                tabManager.focusNextPane(reverse: false)
                return true
            default:
                break
            }
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        // Cmd+Shift shortcuts
        if modifiers == [.command, .shift] {
            switch chars {
            case "d":
                tabManager.splitActivePane(isVertical: false)
                return true
            case "g":
                tabManager.performFindAction(.previous)
                return true
            case "+", "=":
                SideTermDefaults.fontSize = min(SideTermDefaults.fontSize + 1, SideTermDefaults.maxFontSize)
                syncPreferences()
                return true
            default:
                return false
            }
        }

        guard modifiers == .command else {
            return false
        }

        switch chars {
        case "t":
            tabManager.newTab()
            return true
        case "w":
            tabManager.closeActiveTabOrPane()
            return true
        case "d":
            tabManager.splitActivePane(isVertical: true)
            return true
        case "]":
            tabManager.focusNextPane(reverse: false)
            return true
        case "[":
            tabManager.focusNextPane(reverse: true)
            return true
        case "k":
            toggleCommandPalette()
            return true
        case "f":
            tabManager.performFindAction(.showFindPanel)
            return true
        case "g":
            tabManager.performFindAction(.next)
            return true
        case ",":
            openSettings()
            return true
        case "+", "=":
            SideTermDefaults.fontSize = min(SideTermDefaults.fontSize + 1, SideTermDefaults.maxFontSize)
            syncPreferences()
            return true
        case "-":
            SideTermDefaults.fontSize = max(SideTermDefaults.fontSize - 1, SideTermDefaults.minFontSize)
            syncPreferences()
            return true
        case "0":
            SideTermDefaults.fontSize = SideTermDefaults.defaultFontSize
            syncPreferences()
            return true
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            if let number = Int(chars) {
                tabManager.selectTab(at: number - 1)
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - Updates Indicator

    private func syncUpdateIndicator() {
        switch AppUpdater.shared.state {
        case .updateAvailable(let info):
            tabManager?.setUpdateAvailable(true, tooltip: "Update available (\(info.shortSHA)): \(info.message)")
            let title = "Update SideTerm Now (\(info.shortSHA))"
            checkForUpdatesMenuItem?.title = title
            checkForUpdatesMenuItem?.isEnabled = true
            appMenuUpdateItem?.title = title
            appMenuUpdateItem?.isEnabled = true

        case .updating(let stage):
            tabManager?.setUpdateAvailable(false, tooltip: nil)
            checkForUpdatesMenuItem?.title = stage
            checkForUpdatesMenuItem?.isEnabled = false
            appMenuUpdateItem?.title = stage
            appMenuUpdateItem?.isEnabled = false

        case .checking:
            tabManager?.setUpdateAvailable(false, tooltip: nil)
            checkForUpdatesMenuItem?.title = "Checking for Updates…"
            checkForUpdatesMenuItem?.isEnabled = false
            appMenuUpdateItem?.title = "Checking for Updates…"
            appMenuUpdateItem?.isEnabled = false

        case .idle, .upToDate, .failed:
            tabManager?.setUpdateAvailable(false, tooltip: nil)
            checkForUpdatesMenuItem?.title = "Check for Updates…"
            checkForUpdatesMenuItem?.isEnabled = true
            appMenuUpdateItem?.title = "Check for Updates…"
            appMenuUpdateItem?.isEnabled = true
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggleMenuItem.title = sidePanel.isShown ? "Hide SideTerm" : "Show SideTerm"

        let pinned = SideTermDefaults.isPinned
        pinMenuItem.title = pinned ? "Unpin Panel" : "Pin Panel"
        pinMenuItem.state = pinned ? .on : .off

        let edge = SideTermDefaults.dockEdge
        edgeLeftMenuItem.state = (edge == .left) ? .on : .off
        edgeRightMenuItem.state = (edge == .right) ? .on : .off

        let currentThemeID = SideTermDefaults.themeID
        for (themeID, item) in themeMenuItems {
            item.state = (themeID == currentThemeID) ? .on : .off
        }

        syncUpdateIndicator()
    }

    // MARK: - Menu Actions

    @objc private func handleUpdateMenuAction() {
        openSettings()
        if AppUpdater.shared.availableUpdate != nil {
            AppUpdater.shared.installUpdate()
        } else if !AppUpdater.shared.isBusy {
            AppUpdater.shared.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func handleSelectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let themeID = TerminalThemeID(rawValue: raw) else {
            return
        }
        SideTermDefaults.themeID = themeID
        SideTermDefaults.useCustomBackground = false
        SideTermDefaults.backgroundGradient = .none
        syncPreferences()
    }

    @objc private func handleToggleMenu() {
        togglePanel()
    }

    @objc private func handleTogglePin() {
        togglePin()
    }

    @objc private func handleDockLeft() {
        SideTermDefaults.dockEdge = .left
        syncPreferences()
    }

    @objc private func handleDockRight() {
        SideTermDefaults.dockEdge = .right
        syncPreferences()
    }

    @objc private func handleNewTab() {
        let hadTabs = tabManager.activeTab != nil
        if !sidePanel.isShown {
            showPanel(on: nil)
        }
        if hadTabs {
            tabManager.newTab()
        }
    }

    @objc private func handleCloseTab() {
        tabManager.closeActiveTabOrPane()
    }

    @objc private func openSettings() {
        if let existing = settingsWindow {
            activateApp()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hostingController = NSHostingController(rootView: SettingsView())
        let window = NSWindow(contentViewController: hostingController)
        window.title = "SideTerm Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window

        activateApp()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

// MARK: - SideTermControlDelegate (Universal MCP / HTTP API)

extension AppDelegate: SideTermControlDelegate {
    func mcpListPanes() -> [PaneSnapshot] {
        tabManager.listPaneSnapshots()
    }

    func mcpReadOutput(paneID: UUID?, maxLines: Int) -> String? {
        tabManager.readOutput(paneID: paneID, maxLines: maxLines)
    }

    func mcpRunCommand(_ command: String, paneID: UUID?, newTab: Bool, showPanel shouldShow: Bool) -> PaneSnapshot? {
        if shouldShow, !sidePanel.isShown {
            showPanel(on: nil)
        }
        return tabManager.runCommand(command, paneID: paneID, newTab: newTab)
    }

    func mcpSendKeys(text: String?, controlKey: String?, paneID: UUID?) -> Bool {
        if let controlKey {
            let sequence: String
            switch controlKey.lowercased() {
            case "ctrl+c", "c-c", "^c": sequence = "\u{03}"
            case "ctrl+d", "c-d", "^d": sequence = "\u{04}"
            case "ctrl+z", "c-z", "^z": sequence = "\u{1A}"
            case "ctrl+l", "c-l", "^l": sequence = "\u{0C}"
            case "enter", "return": sequence = "\r"
            case "escape", "esc": sequence = "\u{1B}"
            default: sequence = text ?? ""
            }
            guard !sequence.isEmpty else { return false }
            return tabManager.sendInput(sequence, paneID: paneID)
        }
        guard let text else { return false }
        return tabManager.sendInput(text, paneID: paneID)
    }

    func mcpNewTab(directory: String?) -> PaneSnapshot? {
        if !sidePanel.isShown {
            showPanel(on: nil)
        }
        return tabManager.newTabSnapshot(inDirectory: directory)
    }

    func mcpSplitPane(isVertical: Bool) -> PaneSnapshot? {
        if !sidePanel.isShown {
            showPanel(on: nil)
        }
        return tabManager.splitActivePaneSnapshot(isVertical: isVertical)
    }

    func mcpClosePane(paneID: UUID?) -> Bool {
        tabManager.closePaneByID(paneID)
    }

    func mcpSetPanelVisibility(show: Bool) {
        if show {
            if !sidePanel.isShown {
                showPanel(on: nil)
            }
        } else {
            hidePanel(restoreFocus: true)
        }
    }

    func mcpSetPinned(_ pinned: Bool) {
        SideTermDefaults.isPinned = pinned
        syncPreferences()
    }

    func mcpRequestCommandApproval(command: String) -> Bool {
        activateApp()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Allow AI to run command in SideTerm?"
        alert.informativeText = command
        alert.addButton(withTitle: "Run Command")
        alert.addButton(withTitle: "Deny")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
