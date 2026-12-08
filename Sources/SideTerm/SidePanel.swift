import AppKit
import QuartzCore

/// Borderless, floating `NSPanel` with frosted `NSVisualEffectView`, CoreAnimation slide-in/out transitions,
/// active-monitor detection, and `visibleFrame` snapping so it never overlaps the macOS menu bar or Dock.
@MainActor
final class SidePanel: NSPanel {
    private let visualEffectView = NSVisualEffectView()
    private let tintOverlayView = NSView()
    private let innerEdgeBorder = NSView()
    private var borderLeadingConstraint: NSLayoutConstraint?
    private var borderTrailingConstraint: NSLayoutConstraint?

    private(set) var dockEdge: DockEdge
    private(set) var preferredWidth: CGFloat
    private(set) var isShown: Bool = false
    private(set) var dockedScreen: NSScreen?
    private var transitionGeneration: UInt64 = 0

    var isResizing: Bool = false
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var onResignKey: (() -> Void)?

    init(dockEdge: DockEdge, width: CGFloat, useVibrancy: Bool, opacity: Double) {
        self.dockEdge = dockEdge
        self.preferredWidth = min(max(width, SideTermDefaults.minPanelWidth), SideTermDefaults.maxPanelWidth)

        let initialScreen = SidePanel.activeScreen()
        let initialFrame = SidePanel.offScreenFrame(
            for: initialScreen,
            edge: dockEdge,
            width: self.preferredWidth
        )

        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        self.dockedScreen = initialScreen
        configureWindowProperties()
        configureVisualBackdrop()
        applyAppearance(useVibrancy: useVibrancy, opacity: opacity)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onKeyEquivalent, onKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Content & Appearance

    func setMainContentView(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        visualEffectView.addSubview(view, positioned: .below, relativeTo: innerEdgeBorder)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            view.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            view.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor)
        ])
    }

    func applyAppearance(useVibrancy: Bool, opacity: Double) {
        let clampedOpacity = min(max(opacity, SideTermDefaults.minOpacity), SideTermDefaults.maxOpacity)

        if useVibrancy {
            visualEffectView.material = .hudWindow
            visualEffectView.blendingMode = .behindWindow
            visualEffectView.state = .active
            // Dark tint over darkAqua HUD vibrancy keeps terminal text high-contrast even over bright windows.
            let tintAlpha = CGFloat(max(0.32, (clampedOpacity - 0.35) * 0.9))
            tintOverlayView.layer?.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.08, alpha: tintAlpha).cgColor
        } else {
            visualEffectView.state = .inactive
            tintOverlayView.layer?.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: CGFloat(clampedOpacity)).cgColor
        }
    }

    func updateEdge(_ newEdge: DockEdge) {
        guard dockEdge != newEdge else { return }
        dockEdge = newEdge
        updateInnerBorderConstraints()
        snapToCurrentScreen()
    }

    func updatePreferredWidth(_ newWidth: CGFloat) {
        let clamped = min(max(newWidth, SideTermDefaults.minPanelWidth), SideTermDefaults.maxPanelWidth)
        guard abs(clamped - preferredWidth) > 0.5 else { return }
        preferredWidth = clamped
        if isShown {
            snapToCurrentScreen()
        }
    }

    /// Updates the panel frame immediately during live edge-drag resizing so SwiftTerm
    /// recalculates columns/rows and delivers `SIGWINCH` smoothly without clipping.
    func updateWidthLive(_ newWidth: CGFloat) {
        let screen = dockedScreen ?? self.screen ?? SidePanel.activeScreen()
        let clamped = SidePanel.clampedWidth(newWidth, for: screen)
        preferredWidth = clamped

        let targetFrame = SidePanel.onScreenFrame(for: screen, edge: dockEdge, width: clamped)
        setFrame(targetFrame, display: true)
        contentView?.layoutSubtreeIfNeeded()
    }

    func snapToCurrentScreen() {
        let screen = dockedScreen ?? self.screen ?? SidePanel.activeScreen()
        dockedScreen = screen
        let frame = isShown
            ? SidePanel.onScreenFrame(for: screen, edge: dockEdge, width: preferredWidth)
            : SidePanel.offScreenFrame(for: screen, edge: dockEdge, width: preferredWidth)
        setFrame(frame, display: true)
        contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: - Slide Transitions

    func slideIn(on screen: NSScreen? = nil, completion: (() -> Void)? = nil) {
        transitionGeneration &+= 1
        let generation = transitionGeneration

        let targetScreen = screen ?? SidePanel.activeScreen()
        dockedScreen = targetScreen

        let startFrame = SidePanel.offScreenFrame(for: targetScreen, edge: dockEdge, width: preferredWidth)
        let endFrame = SidePanel.onScreenFrame(for: targetScreen, edge: dockEdge, width: preferredWidth)

        if !isShown {
            setFrame(startFrame, display: false)
            alphaValue = 0.0
        }

        isShown = true
        orderFrontRegardless()
        activateApplication()
        makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            self.animator().setFrame(endFrame, display: true)
            self.animator().alphaValue = 1.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionGeneration == generation else { return }
                self.setFrame(endFrame, display: true)
                self.contentView?.layoutSubtreeIfNeeded()
                completion?()
            }
        })
    }

    func slideOut(completion: (() -> Void)? = nil) {
        guard isShown else {
            completion?()
            return
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        isShown = false

        let targetScreen = dockedScreen ?? self.screen ?? SidePanel.activeScreen()
        let endFrame = SidePanel.offScreenFrame(for: targetScreen, edge: dockEdge, width: preferredWidth)

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true
            self.animator().setFrame(endFrame, display: true)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.transitionGeneration == generation else { return }
                self.orderOut(nil)
                completion?()
            }
        })
    }

    // MARK: - Screen & Geometry Helpers

    /// Returns the display currently containing the mouse cursor, falling back to `NSScreen.main`.
    static func activeScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    static func clampedWidth(_ width: CGFloat, for screen: NSScreen) -> CGFloat {
        let maxForScreen = max(SideTermDefaults.minPanelWidth, screen.visibleFrame.width - 40)
        return min(max(width, SideTermDefaults.minPanelWidth), min(SideTermDefaults.maxPanelWidth, maxForScreen))
    }

    /// Snapped on-screen frame strictly within `screen.visibleFrame` (never overlaps menu bar or Dock).
    static func onScreenFrame(for screen: NSScreen, edge: DockEdge, width: CGFloat) -> NSRect {
        let visible = screen.visibleFrame
        let clamped = clampedWidth(width, for: screen)

        let originX: CGFloat
        switch edge {
        case .right:
            originX = visible.maxX - clamped
        case .left:
            originX = visible.minX
        }

        return NSRect(x: originX, y: visible.minY, width: clamped, height: visible.height)
    }

    /// Off-screen starting/ending frame tucked just outside the docked edge of `screen.visibleFrame`.
    static func offScreenFrame(for screen: NSScreen, edge: DockEdge, width: CGFloat) -> NSRect {
        let visible = screen.visibleFrame
        let clamped = clampedWidth(width, for: screen)

        let originX: CGFloat
        switch edge {
        case .right:
            originX = visible.maxX
        case .left:
            originX = visible.minX - clamped
        }

        return NSRect(x: originX, y: visible.minY, width: clamped, height: visible.height)
    }

    // MARK: - Private Setup

    private func configureWindowProperties() {
        appearance = NSAppearance(named: .darkAqua)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    private func configureVisualBackdrop() {
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.translatesAutoresizingMaskIntoConstraints = true
        visualEffectView.autoresizingMask = [.width, .height]

        tintOverlayView.translatesAutoresizingMaskIntoConstraints = false
        tintOverlayView.wantsLayer = true

        innerEdgeBorder.translatesAutoresizingMaskIntoConstraints = false
        innerEdgeBorder.wantsLayer = true
        innerEdgeBorder.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor

        visualEffectView.addSubview(tintOverlayView)
        visualEffectView.addSubview(innerEdgeBorder)

        NSLayoutConstraint.activate([
            tintOverlayView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            tintOverlayView.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            tintOverlayView.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            tintOverlayView.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),

            innerEdgeBorder.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            innerEdgeBorder.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),
            innerEdgeBorder.widthAnchor.constraint(equalToConstant: 1)
        ])

        updateInnerBorderConstraints()
        contentView = visualEffectView
    }

    private func updateInnerBorderConstraints() {
        borderLeadingConstraint?.isActive = false
        borderTrailingConstraint?.isActive = false

        switch dockEdge {
        case .right:
            borderLeadingConstraint = innerEdgeBorder.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor)
            borderLeadingConstraint?.isActive = true
        case .left:
            borderTrailingConstraint = innerEdgeBorder.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor)
            borderTrailingConstraint?.isActive = true
        }
    }

    private func activateApplication() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
