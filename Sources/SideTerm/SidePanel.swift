import AppKit
import QuartzCore

/// Borderless, floating `NSPanel` with true frosted `NSVisualEffectView`, rounded corners,
/// floating edge margin, CoreAnimation slide-in/out transitions, active-monitor detection,
/// and `visibleFrame` snapping so it never overlaps the macOS menu bar or Dock.
@MainActor
final class SidePanel: NSPanel {
    static let floatingMargin: CGFloat = 8.0
    static let panelCornerRadius: CGFloat = 12.0

    private let visualEffectView = NSVisualEffectView()
    private let tintOverlayView = GradientTintView()

    private(set) var dockEdge: DockEdge
    private(set) var preferredWidth: CGFloat
    private(set) var isShown: Bool = false
    private(set) var dockedScreen: NSScreen?
    private var transitionGeneration: UInt64 = 0

    var isResizing: Bool = false
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var onResignKey: (() -> Void)?

    init(
        dockEdge: DockEdge,
        width: CGFloat,
        theme: TerminalTheme,
        backgroundColor: NSColor,
        gradient: BackgroundGradientID,
        glassMaterial: GlassMaterialStyle,
        useVibrancy: Bool,
        opacity: Double
    ) {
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
        applyAppearance(
            theme: theme,
            backgroundColor: backgroundColor,
            gradient: gradient,
            glassMaterial: glassMaterial,
            useVibrancy: useVibrancy,
            opacity: opacity
        )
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
        visualEffectView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            view.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            view.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor)
        ])
    }

    func applyAppearance(
        theme: TerminalTheme,
        backgroundColor: NSColor,
        gradient: BackgroundGradientID,
        glassMaterial: GlassMaterialStyle,
        useVibrancy: Bool,
        opacity: Double
    ) {
        let clampedOpacity = min(max(opacity, SideTermDefaults.minOpacity), SideTermDefaults.maxOpacity)
        let isLightBg = (gradient != .none) ? gradient.isLight : backgroundColor.isLightColor

        appearance = NSAppearance(named: isLightBg ? .aqua : .darkAqua)

        let effectiveAlpha: CGFloat
        if useVibrancy {
            visualEffectView.material = glassMaterial.nsMaterial
            visualEffectView.blendingMode = .behindWindow
            visualEffectView.state = .active
            effectiveAlpha = CGFloat(min(max((clampedOpacity - 0.08) * 0.82, 0.25), 0.88))
        } else {
            visualEffectView.state = .inactive
            effectiveAlpha = CGFloat(clampedOpacity)
        }

        if gradient != .none {
            tintOverlayView.setGradient(colors: gradient.colors, alpha: effectiveAlpha)
        } else {
            tintOverlayView.setSolid(color: backgroundColor, alpha: effectiveAlpha)
        }

        if isLightBg {
            visualEffectView.layer?.borderColor = NSColor.black.withAlphaComponent(0.14).cgColor
        } else {
            visualEffectView.layer?.borderColor = theme.isVibrant
                ? theme.accent.withAlphaComponent(0.35).cgColor
                : NSColor.white.withAlphaComponent(0.15).cgColor
        }
    }

    func updateEdge(_ newEdge: DockEdge) {
        guard dockEdge != newEdge else { return }
        dockEdge = newEdge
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

    func slideOut(duration: TimeInterval = 0.15, completion: (() -> Void)? = nil) {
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
            context.duration = duration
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
        let maxForScreen = max(SideTermDefaults.minPanelWidth, screen.visibleFrame.width - 40 - floatingMargin)
        return min(max(width, SideTermDefaults.minPanelWidth), min(SideTermDefaults.maxPanelWidth, maxForScreen))
    }

    /// Floating rounded frame strictly inside `screen.visibleFrame` with an 8pt outer margin
    /// so it never overlaps the macOS menu bar or Dock.
    static func onScreenFrame(for screen: NSScreen, edge: DockEdge, width: CGFloat) -> NSRect {
        let visible = screen.visibleFrame
        let clamped = clampedWidth(width, for: screen)
        let margin = floatingMargin

        let originX: CGFloat
        switch edge {
        case .right:
            originX = visible.maxX - clamped - margin
        case .left:
            originX = visible.minX + margin
        }

        return NSRect(
            x: originX,
            y: visible.minY + margin,
            width: clamped,
            height: max(200, visible.height - (margin * 2))
        )
    }

    /// Off-screen starting/ending frame tucked just outside the docked edge of `screen.visibleFrame`.
    static func offScreenFrame(for screen: NSScreen, edge: DockEdge, width: CGFloat) -> NSRect {
        let visible = screen.visibleFrame
        let clamped = clampedWidth(width, for: screen)
        let margin = floatingMargin

        let originX: CGFloat
        switch edge {
        case .right:
            originX = visible.maxX + margin
        case .left:
            originX = visible.minX - clamped - margin
        }

        return NSRect(
            x: originX,
            y: visible.minY + margin,
            width: clamped,
            height: max(200, visible.height - (margin * 2))
        )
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
        visualEffectView.layer?.cornerRadius = SidePanel.panelCornerRadius
        visualEffectView.layer?.masksToBounds = true
        visualEffectView.layer?.borderWidth = 1.0
        visualEffectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        visualEffectView.translatesAutoresizingMaskIntoConstraints = true
        visualEffectView.autoresizingMask = [.width, .height]

        tintOverlayView.translatesAutoresizingMaskIntoConstraints = false
        tintOverlayView.wantsLayer = true

        visualEffectView.addSubview(tintOverlayView)

        NSLayoutConstraint.activate([
            tintOverlayView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            tintOverlayView.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            tintOverlayView.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            tintOverlayView.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor)
        ])

        contentView = visualEffectView
    }

    private func activateApplication() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// Hardware-accelerated solid/gradient tint overlay layered over `NSVisualEffectView`.
@MainActor
private final class GradientTintView: NSView {
    private let gradientLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.startPoint = CGPoint(x: 0.0, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
        gradientLayer.isHidden = true
        layer?.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    func setSolid(color: NSColor, alpha: CGFloat) {
        gradientLayer.isHidden = true
        layer?.backgroundColor = color.withAlphaComponent(alpha).cgColor
    }

    func setGradient(colors: [NSColor], alpha: CGFloat) {
        layer?.backgroundColor = NSColor.clear.cgColor
        gradientLayer.isHidden = false
        gradientLayer.colors = colors.map { $0.withAlphaComponent(alpha).cgColor }
        gradientLayer.frame = bounds
    }
}
