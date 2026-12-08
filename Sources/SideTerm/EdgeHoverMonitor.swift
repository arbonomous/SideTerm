import AppKit

/// Monitors global mouse movement to detect a 250ms dwell against the 2px docked screen edge,
/// and coordinates auto-hide when the SideTerm panel resigns key focus while unpinned.
@MainActor
final class EdgeHoverMonitor {
    private let edgeThreshold: CGFloat = 2.0
    private let dwellDuration: TimeInterval = 0.25
    private let hideCooldownDuration: TimeInterval = 0.35

    private var globalMonitor: Any?
    private var dwellTimer: Timer?
    private var pendingScreen: NSScreen?
    private var lastHideTimestamp: Date = .distantPast

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                cancelDwell()
            }
        }
    }

    var dockEdge: DockEdge = .right {
        didSet {
            if dockEdge != oldValue {
                cancelDwell()
            }
        }
    }

    /// Closure queried before starting or firing a peek (returns `true` only when the panel is currently hidden).
    var shouldTriggerPeek: (() -> Bool)?

    /// Invoked on the main actor after the cursor dwells against the docked screen edge for 250ms.
    var onEdgePeek: ((NSScreen) -> Void)?

    deinit {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        dwellTimer?.invalidate()
    }

    func start() {
        guard globalMonitor == nil else { return }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateCursorPosition()
            }
        }
    }

    func stop() {
        cancelDwell()
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }

    /// Applies a brief cooldown after hiding so the cursor leaving the panel does not immediately re-open it.
    func recordHideCooldown() {
        lastHideTimestamp = Date()
        cancelDwell()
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

        // Already timing a dwell on this screen.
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

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { screen in
            let frame = screen.frame
            // Inclusive bounds check so the exact rightmost/bottommost pixel still matches.
            return point.x >= frame.minX && point.x <= frame.maxX
                && point.y >= frame.minY && point.y <= frame.maxY
        }
    }

    private func isPointOnDockedEdge(_ point: NSPoint, in screen: NSScreen) -> Bool {
        let frame = screen.frame
        let visible = screen.visibleFrame

        // Require cursor to be within the vertical span of visibleFrame so menu bar & corner hotzones don't false-trigger.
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
