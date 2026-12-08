import AppKit

/// Monitors global and local mouse movement to:
/// 1. Detect a 250ms dwell against the 2px docked screen edge to peek/open SideTerm.
/// 2. Auto-hide SideTerm immediately (~80ms anti-flicker grace) when the cursor leaves the panel while unpinned.
/// 3. Coordinate auto-hide when the panel resigns key focus while unpinned.
@MainActor
final class EdgeHoverMonitor {
    private let edgeThreshold: CGFloat = 2.0
    private let dwellDuration: TimeInterval = 0.25
    private let leaveGraceDuration: TimeInterval = 0.08
    private let hideCooldownDuration: TimeInterval = 0.35
    private let showGraceDuration: TimeInterval = 0.25

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var dwellTimer: Timer?
    private var leaveTimer: Timer?
    private var pendingScreen: NSScreen?
    private var lastHideTimestamp: Date = .distantPast
    private var lastShowTimestamp: Date = .distantPast

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                cancelDwell()
            }
        }
    }

    var isAutoHideOnMouseLeaveEnabled: Bool = true {
        didSet {
            if !isAutoHideOnMouseLeaveEnabled {
                cancelLeave()
            }
        }
    }

    var dockEdge: DockEdge = .left {
        didSet {
            if dockEdge != oldValue {
                cancelDwell()
                cancelLeave()
            }
        }
    }

    /// Returns `true` only when the panel is currently hidden and eligible to peek open.
    var shouldTriggerPeek: (() -> Bool)?

    /// Returns `true` when the panel is shown, unpinned, not resizing, and no auxiliary SideTerm window is open.
    var shouldTriggerMouseLeaveHide: (() -> Bool)?

    /// Returns the current on-screen frame of `SidePanel`.
    var panelFrameProvider: (() -> NSRect)?

    /// Invoked on the main actor after the cursor dwells against the docked screen edge for 250ms.
    var onEdgePeek: ((NSScreen) -> Void)?

    /// Invoked on the main actor ~80ms after the cursor exits the panel bounds while unpinned.
    var onMouseLeaveHide: (() -> Void)?

    deinit {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        dwellTimer?.invalidate()
        leaveTimer?.invalidate()
    }

    func start() {
        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluateCursorPosition()
                }
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.evaluateCursorPosition()
                }
                return event
            }
        }
    }

    func stop() {
        cancelDwell()
        cancelLeave()
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    /// Brief cooldown after hiding so the cursor leaving the panel does not immediately re-open it.
    func recordHideCooldown() {
        lastHideTimestamp = Date()
        cancelDwell()
        cancelLeave()
    }

    /// Brief grace window right after sliding in so mouse-leave does not fire mid-animation.
    func recordShowGracePeriod() {
        lastShowTimestamp = Date()
        cancelLeave()
    }

    /// Evaluates whether the panel should auto-hide upon losing key window focus (`resignKey`).
    func handlePanelResignKey(
        isPinned: Bool,
        isAutoHideEnabled: Bool,
        isResizing: Bool,
        isOwnWindowKey: Bool,
        hideAction: @escaping () -> Void
    ) {
        guard !isPinned, isAutoHideEnabled, !isResizing, !isOwnWindowKey else {
            return
        }
        hideAction()
    }

    // MARK: - Private

    private func evaluateCursorPosition() {
        // 1. Check mouse-leave auto-hide when panel is shown & unpinned.
        if isAutoHideOnMouseLeaveEnabled, shouldTriggerMouseLeaveHide?() ?? false {
            cancelDwell()
            evaluateMouseLeave()
            return
        } else {
            cancelLeave()
        }

        // 2. Check docked-edge hover-to-peek when panel is hidden.
        guard isEnabled else {
            cancelDwell()
            return
        }

        guard Date().timeIntervalSince(lastHideTimestamp) >= hideCooldownDuration else {
            cancelDwell()
            return
        }

        guard shouldTriggerPeek?() ?? false else {
            cancelDwell()
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        guard let screen = screenContaining(point: mouseLocation),
              isPointOnDockedEdge(mouseLocation, in: screen) else {
            cancelDwell()
            return
        }

        if dwellTimer != nil, pendingScreen == screen {
            return
        }

        cancelDwell()
        pendingScreen = screen
        dwellTimer = Timer.scheduledTimer(withTimeInterval: dwellDuration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.fireDwellIfStillAtEdge()
            }
        }
    }

    private func evaluateMouseLeave() {
        guard Date().timeIntervalSince(lastShowTimestamp) >= showGraceDuration else {
            cancelLeave()
            return
        }

        guard let frame = panelFrameProvider?() else {
            cancelLeave()
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        if isPointInsideInteractivePanelZone(mouseLocation, panelFrame: frame) {
            cancelLeave()
            return
        }

        // Already counting down the 80ms grace timer.
        if leaveTimer != nil {
            return
        }

        leaveTimer = Timer.scheduledTimer(withTimeInterval: leaveGraceDuration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.fireLeaveHideIfStillOutside()
            }
        }
    }

    private func fireLeaveHideIfStillOutside() {
        cancelLeave()
        guard isAutoHideOnMouseLeaveEnabled,
              shouldTriggerMouseLeaveHide?() ?? false,
              let frame = panelFrameProvider?() else {
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        guard !isPointInsideInteractivePanelZone(mouseLocation, panelFrame: frame) else {
            return
        }

        onMouseLeaveHide?()
    }

    /// Treats the panel frame plus the small floating margin between the panel and the docked screen edge
    /// as "inside" so resting near the screen edge never false-triggers a hide.
    private func isPointInsideInteractivePanelZone(_ point: NSPoint, panelFrame: NSRect) -> Bool {
        var expanded = panelFrame
        let margin = SidePanel.floatingMargin + 2.0
        switch dockEdge {
        case .left:
            expanded.origin.x -= margin
            expanded.size.width += margin
        case .right:
            expanded.size.width += margin
        }
        return expanded.contains(point)
    }

    private func fireDwellIfStillAtEdge() {
        let targetScreen = pendingScreen
        cancelDwell()

        guard isEnabled,
              shouldTriggerPeek?() ?? false,
              let screen = targetScreen else {
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        guard isPointOnDockedEdge(mouseLocation, in: screen) else {
            return
        }

        onEdgePeek?(screen)
    }

    private func cancelDwell() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        pendingScreen = nil
    }

    private func cancelLeave() {
        leaveTimer?.invalidate()
        leaveTimer = nil
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { screen in
            let frame = screen.frame
            return point.x >= frame.minX && point.x <= frame.maxX
                && point.y >= frame.minY && point.y <= frame.maxY
        }
    }

    private func isPointOnDockedEdge(_ point: NSPoint, in screen: NSScreen) -> Bool {
        let frame = screen.frame
        let visible = screen.visibleFrame

        guard point.y >= visible.minY && point.y <= visible.maxY else {
            return false
        }

        switch dockEdge {
        case .right:
            return point.x >= frame.maxX - edgeThreshold
        case .left:
            return point.x <= frame.minX + edgeThreshold
        }
    }
}
