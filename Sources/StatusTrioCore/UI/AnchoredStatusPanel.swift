import AppKit
import Combine
import QuartzCore
import SwiftUI

/// The status panel window.
///
/// Issue #186 removes the arrow that `NSPopover` draws. AppKit has no public API
/// to hide it, so the panel is now a borderless `NSPanel` that reproduces the
/// popover's behaviour itself:
///
/// - a user-selectable background with glass modules on macOS 26+, classic
///   material, or an opaque fill. Reduce Transparency uses the opaque fill;
/// - anchored placement with the same edge semantics, gap, screen clamping and
///   flip-to-the-other-side fallback as `NSPopover`;
/// - outside-click dismissal, app deactivation and the status item toggle.
///   Escape returns from a detail page or closes the summary.
///
/// The panel keeps `NSWindow.contentViewController` as its content owner so the
/// controller's five-second retention contract still applies unchanged.
@MainActor
final class AnchoredStatusPanel: NSPanel {
    static let didCloseNotification = Notification.Name(
        "StatusTrioAnchoredStatusPanelDidClose"
    )
    /// Called once for every close, on the main actor, after the panel is off
    /// screen. Replaces `NSPopoverDelegate.popoverDidClose(_:)`.
    var onClose: (() -> Void)?
    var onDismissRequest: (() -> Void)?

    /// Consulted before Escape closes this panel. Returning `true` means the
    /// handler consumed the key, for example to close an attached detail first.
    var onUnhandledEscape: (() -> Bool)?

    /// Called once when the panel's fade-in begins. The controller uses it to
    /// start an attached detail's fade at the same moment, so a restored group
    /// appears as one surface.
    var onRevealBegin: (() -> Void)?

    /// Called for a mouse-down delivered inside this panel. The controller uses
    /// it to turn a hover-opened group into the normal click presentation.
    var onPointerDown: (() -> Void)?

    /// Set for the Debug background-testing route so the panel stays visible
    /// while another application remains active. The controller owns this
    /// value and leaves it false for normal interaction.
    var disablesDismissOnResignForTesting: Bool = false

    /// Consulted by the focus-loss observers (`didResignActive` and another app
    /// activating). Returning `true` defers the close for this notification so
    /// a click on the status item is left to the item's own toggle instead of
    /// closing on mouse-down and reopening on mouse-up (issue #224 follow-up).
    /// The controller wires it to the current pointer and mouse-button state;
    /// `nil` keeps the native "always dismiss on focus loss" behaviour.
    var shouldDeferDismissalOnFocusLoss: (() -> Bool)?

    /// Set only for the Debug background-testing route. A visible nonactivating
    /// panel can still become key when AppKit orders it in; refusing key status
    /// keeps application activation and keyboard focus with the user's app.
    var disablesKeyWindowForTesting: Bool = false {
        didSet {
            becomesKeyOnlyIfNeeded = disablesKeyWindowForTesting
        }
    }

    /// The normal status panel orders itself in regardless of the active app.
    /// Background tests use a normal front order so an active app's windows can
    /// remain above it.
    var avoidsOrderFrontRegardlessForTesting: Bool = false

    /// Height budget shared with the SwiftUI content. The window and the
    /// content must agree on it so overflowing content scrolls instead of
    /// growing the window past the screen (#237).
    let layoutMetrics = StatusPanelLayoutMetrics()

    private var anchor: StatusPanelAnchor?
    private var anchorView: NSView?
    private var anchorRectInView: NSRect = .zero
    private var preferredEdge: NSRectEdge = .minY
    /// Clearance reserved for an auto-hidden Dock on the anchored edge (#229).
    private var dockInset = DockReveal.noInset

    /// The Dock clearance the main panel was placed with. The attached detail
    /// window reuses the same screen budget.
    var currentDockInset: NSEdgeInsets { dockInset }
    private var showCancellables: Set<AnyCancellable> = []

    enum RevealStyle {
        case fade
        case hoverFade

        var duration: TimeInterval {
            switch self {
            case .fade: 0.19
            case .hoverFade: 0.14
            }
        }
    }

    /// Set by `show` between ordering the window in transparent and revealing it
    /// once the first layout has settled, so a size correction never flashes.
    private var pendingReveal = false
    private var pendingRevealStyle: RevealStyle = .fade
    private var hasNotifiedReveal = false
    private var visibilityGeneration: UInt64 = 0
    private var isDismissing = false
    private var minimumTransitionHeight: CGFloat = 0
    private var routeResizeTask: Task<Void, Never>?
    /// Lock the actual selected side for this presentation. Intermediate layout
    /// heights cannot flip it; only a placement-environment change renews it.
    private var lockedResizeAnchor: StatusPanelAnchor?
    private var lockedResizeFrame: NSRect?
    private var lockedResizeEdge: NSRectEdge?
    /// The clamped vertical travel bounds for the current placement, refreshed
    /// by `lockResizePlacement` so an animated resize can translate the panel
    /// instead of growing off screen (#321).
    private var verticalPlacementBounds: ClosedRange<CGFloat>?
#if DEBUG
    /// Number of window frame writes since the last reset. Issue #259 uses it in
    /// the convergence regression and in the live diagnostic; release builds
    /// omit it.
    private(set) var frameWriteCount = 0

    func resetFrameWriteCount() {
        frameWriteCount = 0
    }

    /// The window follows measured layout; it has no separate animation or pin.
    var resizeDiagnostics: StatusPanelResizeDiagnostics {
        StatusPanelResizeDiagnostics(
            windowHeight: frame.height,
            anchoredEdgeY: lockedResizeEdge == .maxY ? frame.minY : frame.maxY,
            targetHeight: layoutMetrics.contentHeight ?? frame.height,
            presentedHeight: frame.height,
            frameWriteCount: frameWriteCount
        )
    }
#endif
    /// Coalesces the three things that can change the window's frame: a content
    /// measurement, the window's own resize, and a screen / Dock / Space change
    /// (issue #259). Each one is applied once, on a later main-actor turn.
    private let layoutUpdateScheduler: StatusPanelLayoutUpdateScheduler
    private lazy var layoutCoordinator = StatusPanelLayoutCoordinator(
        scheduler: layoutUpdateScheduler,
        applyContentSize: { [weak self] size in self?.applyContentSize(size) },
        reposition: { [weak self] in self?.repositionPlacementOnly() },
        remeasure: { [weak self] in self?.remeasureContent() }
    )
    private lazy var glassOpticalController = StatusPanelGlassOpticalController(window: self)
#if DEBUG
    var glassOpticalControllerForTesting: StatusPanelGlassOpticalController { glassOpticalController }
#endif
    /// Set while content is installed; asks the hosting controller to report its
    /// size again after the height budget changed.
    private var invalidateContentMeasurement: (() -> Void)?
    /// The hosting controller currently installed as the panel's content.
    private weak var contentHost: NSViewController?

    /// Non-nil while this panel hosts the attached detail page. The frame then
    /// follows the side placement instead of an anchor rectangle.
    private var detailPlacement: StatusPanelDetailPlacement.Placement?

    /// Whether `host` is the content currently installed.
    func isCurrentContentHost(_ host: NSViewController) -> Bool {
        contentHost === host
    }

    init(layoutUpdateScheduler: StatusPanelLayoutUpdateScheduler? = nil) {
        self.layoutUpdateScheduler = layoutUpdateScheduler
            ?? StatusPanelLayoutUpdateScheduler { operation in
                Task { @MainActor in operation() }
            }
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        isMovable = false
        isMovableByWindowBackground = false
    }

    /// A borderless, non-activating panel is only key when it says so.
    override var canBecomeKey: Bool { !disablesKeyWindowForTesting }
    override var canBecomeMain: Bool { false }

    var isShown: Bool { isVisible }

    // MARK: - Content

    /// Wraps the SwiftUI hosting controller in the panel's glass background and
    /// keeps the window sized to the content's intrinsic size.
    ///
    /// Sizing is driven by `StatusPanelHostingController.viewDidLayout`, not by
    /// the wrapper's own layout pass: the hosting view is the thing whose
    /// intrinsic size changes when a row expands.
    func installContent<Content: View>(
        _ hostingController: StatusPanelHostingController<Content>,
        backgroundStyle: PanelBackgroundStyle,
        measurementID: UUID? = nil
    ) {
        layoutMetrics.attachWindow(measurementID: measurementID) { [weak self] height in
            guard let self else { return }
            self.requestContentSize(NSSize(width: StatusPanelDetailPlacement.width, height: height))
        }
        contentHost = hostingController
        hostingController.onLayout = { [weak self, weak hostingController] size in
            guard let self, let hostingController else { return }
            // A replaced host can still finish a delayed layout pass. Only the
            // content that is installed now may drive the window (issue #259).
            guard self.isCurrentContentHost(hostingController) else { return }
            self.requestContentSize(NSSize(width: size.width, height: self.layoutMetrics.contentHeight ?? size.height))
            self.glassOpticalController.scheduleUpdate(reason: .layout)
        }
        invalidateContentMeasurement = { [weak hostingController] in
            guard let hostingController else { return }
            hostingController.invalidateSizeMeasurement()
            // Clearing the cache alone does not schedule a layout pass, so the
            // host would never report again. Drive the pass here: the re-measure
            // must produce a fresh measurement, not silently do nothing.
            hostingController.view.needsLayout = true
            hostingController.view.layoutSubtreeIfNeeded()
        }
        layoutCoordinator.invalidate()
        let controller = StatusPanelContentViewController(
            hostingController: hostingController,
            backgroundStyle: backgroundStyle
        )
        controller.onEffectiveAppearanceChange = { [weak self] in
            self?.glassOpticalController.scheduleUpdate(reason: .appearanceChanged)
        }
        contentViewController = controller
        glassOpticalController.attach(
            hostingView: hostingController.view,
            isGlassStyleActive: controller.effectiveBackgroundStyle == .liquidGlass
        )
    }

    /// Swaps the panel background in place when the setting changes. No-op when
    /// no content is installed yet; the next `installContent` uses the current
    /// style.
    func applyBackgroundStyle(_ style: PanelBackgroundStyle) {
        guard let controller = contentViewController as? StatusPanelContentViewController else { return }
        controller.applyBackgroundStyle(style)
        glassOpticalController.setGlassStyleActive(
            controller.effectiveBackgroundStyle == .liquidGlass,
            reason: .backgroundStyleChanged
        )
    }

    /// Rebuilds the background for a Reduce Transparency change without touching
    /// the window or its SwiftUI content.
    func refreshBackgroundForAccessibilityChange() {
        guard let controller = contentViewController as? StatusPanelContentViewController else { return }
        controller.refreshBackgroundForAccessibilityChange()
        glassOpticalController.setGlassStyleActive(
            controller.effectiveBackgroundStyle == .liquidGlass,
            reason: .accessibilityChanged
        )
    }

    // MARK: - Presentation

    func show(
        relativeTo rect: NSRect,
        of view: NSView,
        preferredEdge: NSRectEdge,
        dockInset: NSEdgeInsets = DockReveal.noInset,
        revealStyle: RevealStyle = .fade
    ) {
        anchorView = view
        anchorRectInView = rect
        self.preferredEdge = preferredEdge
        self.dockInset = dockInset
        anchor = StatusPanelAnchor(
            screenRect: Self.screenRect(for: rect, in: view),
            preferredEdge: preferredEdge
        )
        // Publish the height cap before the content loads so the first layout
        // already measures against it; otherwise the first frame would be the
        // full, off-screen height (#237).
        updateLayoutMetrics()
        installShowObservers()

        if let content = contentViewController as? StatusPanelContentViewController {
            // Touching `view` loads it; macOS 13 has no `loadViewIfNeeded`.
            _ = content.view
            content.view.layoutSubtreeIfNeeded()
            applyInitialContentSize()
        }
        // Order the window in already sized but fully transparent. The first
        // layout pass after this can still correct the content size; doing it
        // while invisible and then fading the panel in hides the jump that read
        // as a flash on open.
        alphaValue = 0
        layoutMetrics.setPresented(true)
        if avoidsOrderFrontRegardlessForTesting {
            orderFront(nil)
        } else {
            orderFrontRegardless()
        }
        glassOpticalController.scheduleUpdate(reason: .show)
        pendingReveal = true
        pendingRevealStyle = revealStyle
        hasNotifiedReveal = false
        DispatchQueue.main.async { [weak self] in
            self?.revealAfterSettling()
        }
    }

    /// Shows this panel as the attached detail window beside the summary.
    /// Placement comes from `StatusPanelDetailPlacement`; the window only
    /// sizes itself to its measured content and keeps its top edge.
    func showAsDetail(in placement: StatusPanelDetailPlacement.Placement) {
        let wasVisible = isVisible
        detailPlacement = placement
        anchor = nil
        anchorView = nil
        anchorRectInView = .zero
        updateLayoutMetrics()
        installShowObservers()
        if let content = contentViewController as? StatusPanelContentViewController {
            _ = content.view
            content.view.layoutSubtreeIfNeeded()
            applyInitialContentSize()
        }
        if !wasVisible { alphaValue = 0 }
        layoutMetrics.setPresented(true)
        if avoidsOrderFrontRegardlessForTesting {
            orderFront(nil)
        } else {
            orderFrontRegardless()
        }
        glassOpticalController.scheduleUpdate(reason: .show)
    }

    /// Fades the attached detail in with the same curve as the summary, so a
    /// restored group appears as one surface instead of one window after the
    /// other.
    func revealDetail(duration: TimeInterval = RevealStyle.fade.duration) {
        guard isVisible, alphaValue < 1 else { return }
        animateReveal(duration: duration)
    }

    /// Hides the attached detail without running the close callback. Used when
    /// the route changes or the setting turns the side panel off.
    func hideDetail() {
        guard isVisible else { return }
        detailPlacement = nil
        layoutMetrics.setPresented(false)
        visibilityGeneration &+= 1
        isDismissing = false
        glassOpticalController.handlePanelHidden()
        orderOut(nil)
    }

    /// Runs one runloop turn after `show`, lays the content out once more, applies
    /// any corrected size while still transparent, and reveals the panel
    /// from its anchor once the window has reached its final bounds.
    private func revealAfterSettling() {
        guard isVisible, pendingReveal else {
            pendingReveal = false
            return
        }
        pendingReveal = false
        let style = pendingRevealStyle
        pendingRevealStyle = .fade
        applyInitialContentSize()
        glassOpticalController.scheduleUpdate(reason: .reveal)
        notifyRevealBegin()
        animateReveal(duration: style.duration)
    }

    private func animateReveal(duration: TimeInterval) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = 1
            return
        }
        animateVisibility(to: 1, duration: duration)
    }

    private func animateVisibility(to opacity: CGFloat, duration: TimeInterval) {
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            animator().alphaValue = opacity
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.visibilityGeneration == generation, self.isDismissing else { return }
                self.close()
            }
        }
    }

    private func notifyRevealBegin() {
        guard !hasNotifiedReveal else { return }
        hasNotifiedReveal = true
        onRevealBegin?()
    }

    func dismissWithFade() {
        guard isVisible, !isDismissing else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !pendingReveal else {
            close()
            return
        }
        isDismissing = true
        animateVisibility(to: 0, duration: 0.14)
    }

    func reverseDismissal() {
        guard isVisible, isDismissing else { return }
        isDismissing = false
        animateVisibility(to: 1, duration: 0.16)
    }

    override func performClose(_ sender: Any?) {
        if let onDismissRequest {
            onDismissRequest()
        } else {
            dismissWithFade()
        }
    }

    override func close() {
        // A hidden window has nothing to tear down; callers rely on `isShown`
        // before they act on a close.
        guard isVisible else { return }
        layoutMetrics.setPresented(false)
        visibilityGeneration &+= 1
        isDismissing = false
        routeResizeTask?.cancel()
        routeResizeTask = nil
        minimumTransitionHeight = 0
        detailPlacement = nil
        pendingReveal = false
        pendingRevealStyle = .fade
        lockedResizeAnchor = nil
        lockedResizeFrame = nil
        lockedResizeEdge = nil
        layoutCoordinator.invalidate()
        glassOpticalController.handlePanelHidden()
        removeShowObservers()
        super.close()
        NotificationCenter.default.post(name: Self.didCloseNotification, object: self)
        onClose?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, attachedSheet == nil {
            cancelOperation(nil)
            return
        }
        if minimumTransitionHeight > 0,
           event.type == .leftMouseDown || event.type == .rightMouseDown,
           !visibleContentFrame.contains(convertPoint(toScreen: event.locationInWindow)) {
            performClose(nil)
            return
        }
        if event.type == .leftMouseDown {
            onPointerDown?()
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        if onUnhandledEscape?() == true { return }
        performClose(nil)
    }

    // MARK: - Placement

    // Keep the outgoing card inside the scroll viewport while the incoming
    // card establishes its height. The window still expands on measurement.
    func holdWindowForRouteTransition() {
        guard isVisible, !pendingReveal, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        minimumTransitionHeight = frame.height
        glassOpticalController.scheduleUpdate(reason: .routeTransition)
        routeResizeTask?.cancel()
        routeResizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: StatusPanelContentMotion.settlingTime)
            guard !Task.isCancelled, let self else { return }
            self.minimumTransitionHeight = 0
            self.routeResizeTask = nil
            self.applyInitialContentSize()
            self.glassOpticalController.scheduleUpdate(reason: .routeTransition)
        }
    }

    var visibleContentFrame: NSRect {
        guard minimumTransitionHeight > 0, let naturalHeight = layoutMetrics.contentHeight else { return frame }
        let height = min(frame.height, naturalHeight)
        return NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// Sizes the window from the content's current natural measurement, capped
    /// to the screen budget, without a display pass (#237).
    private func applyInitialContentSize() {
        guard let content = contentViewController as? StatusPanelContentViewController else {
            return
        }
        var size = content.intrinsicContentSize
        size.height = layoutMetrics.contentHeight ?? size.height
        guard size.width > 0, size.height > 0 else { return }
        applyContentFrame(cappedContentSize(size))
    }

    private func applyContentSize(_ size: NSSize) {
        guard size.width > 0, size.height > 0 else { return }
        let capped = cappedContentSize(size)
        let scale = max(backingScaleFactor, 1)
        let rounded = NSSize(width: ceil(capped.width * scale) / scale, height: ceil(capped.height * scale) / scale)
        applyContentFrame(rounded)
    }

    /// Writes the window frame for a measured content size, or does nothing when
    /// the window already sits at the frame that size produces. The write is not
    /// displayed synchronously: forcing a display here re-enters layout while a
    /// layout pass is still running (issue #259).
    private func applyContentFrame(_ contentSize: NSSize) {
        // Content already presents its intermediate disclosure height. Starting
        // another window animation here would put layout and chrome on different
        // clocks. Apply only the latest coalesced measurement, once per pixel.
        if detailPlacement == nil, isVisible, !pendingReveal, lockedResizeFrame == nil {
            lockResizePlacement()
        }
        var proposed = contentSize
        proposed.height = max(contentSize.height, minimumTransitionHeight)
        let capped = cappedContentSize(proposed)
        let scale = max(backingScaleFactor, 1)
        let size = NSSize(width: ceil(capped.width * scale) / scale,
                          height: ceil(capped.height * scale) / scale)
        let target = placementFrame(for: size)
        guard target != frame else { return }
        setFrame(target, display: false)
#if DEBUG
        frameWriteCount += 1
#endif
    }

    /// The placed frame for a presented height during an animated resize. The
    /// anchor is the one locked when the animation began, so intermediate
    /// heights cannot flip the panel to the other side of the menu bar / Dock.
    private func placementFrameForPresentedHeight(_ height: CGFloat) -> NSRect {
        if let locked = lockedResizeFrame {
            // Lock the edge of the actual selected placement, including flips
            // and screen clamping, rather than rerunning preferredEdge.
            let y: CGFloat
            switch lockedResizeEdge {
            case .maxY: y = locked.minY
            case .minX, .maxX: y = clampedVerticalOrigin(centered: locked.midY, for: height)
            default: y = locked.maxY - height
            }
            return NSRect(x: locked.minX, y: y,
                          width: locked.width, height: height)
        }
        let width = frame.width
        let size = NSSize(width: width, height: height)
        if let anchor = lockedResizeAnchor ?? currentAnchor() {
            return StatusPanelPlacement.frame(
                contentSize: size,
                anchor: anchor,
                screens: NSScreen.screens.map { StatusPanelScreen($0) },
                dockInset: dockInset
            )
        }
        return NSRect(origin: frame.origin, size: size)
    }

    /// The clamped y-origin that keeps a side-Dock panel vertically on screen
    /// for a given presented height. The panel grows from a fixed x-anchor and
    /// translates vertically instead of being compressed; the horizontal side
    /// and the upper/lower travel bounds come from `verticalPlacementBounds` so
    /// the panel never leaves the screen or overlaps the revealed Dock (#321).
    private func clampedVerticalOrigin(centered center: CGFloat, for height: CGFloat) -> CGFloat {
        guard let bounds = verticalPlacementBounds else {
            return center - height / 2
        }
        return StatusPanelPlacement.clampedVerticalOrigin(
            center: center,
            height: height,
            bounds: bounds
        )
    }

    /// Keep the side already visible to the user, including an initial flip.
    /// If the expanded page would need the other side's larger budget, scroll
    /// on the selected side instead of flipping or growing off screen.
    private func lockResizePlacement() {
        lockedResizeAnchor = currentAnchor()
        lockedResizeFrame = frame
        switch lockedResizeAnchor?.preferredEdge {
        case .minX, .maxX: lockedResizeEdge = .minX
        default:
            lockedResizeEdge = frame.midY > (lockedResizeAnchor?.screenRect.midY ?? frame.maxY) ? .maxY : .minY
        }
        guard let screen = screen else { return }
        // Re-derive the budget from the current geometry every time. Never
        // inherit an old, smaller value with `min`, which permanently stuck a
        // small budget once one resize happened to lock it small (#321).
        // The vertical travel bounds span the whole screen for side Docks so
        // the panel grows to its content height and translates instead of being
        // squeezed around the click point (#321).
        let bounds = StatusPanelPlacement.verticalTravelBounds(
            visibleFrame: screen.visibleFrame,
            dockInset: dockInset
        )
        let available: CGFloat
        switch lockedResizeEdge {
        case .maxY: available = bounds.upperBound - frame.minY
        case .minX, .maxX: available = bounds.upperBound - bounds.lowerBound
        default: available = frame.maxY - bounds.lowerBound
        }
        layoutMetrics.update(maximumPanelHeight: max(1, available))
        verticalPlacementBounds = bounds
    }

    // MARK: - Layout scheduling

    /// Receives the content's measured size. The coordinator applies the latest
    /// measurement on a later main-actor turn instead of resizing during the
    /// layout pass that produced it (issue #259).
    private func requestContentSize(_ size: NSSize) {
        guard isVisible, size.width > 0, size.height > 0 else { return }
        layoutCoordinator.requestContentSize(size)
    }

    private func handleWindowResize() {
        guard isVisible, lockedResizeFrame == nil else { return }
        layoutCoordinator.windowDidResize()
    }

    private func handlePlacementEnvironmentChange() {
        guard isVisible else { return }
        lockedResizeAnchor = nil
        lockedResizeFrame = nil
        lockedResizeEdge = nil
        updateLayoutMetrics()
        // Move to the new anchor before locking a side again. Otherwise the old
        // on-screen frame could be mistaken for a flipped placement at the new
        // anchor while a fresh content measurement is still queued.
        repositionPlacementOnly()
        lockResizePlacement()
        layoutCoordinator.placementEnvironmentChanged()
    }

    /// Asks the content to measure itself again after the height budget changed.
    /// Safe to call from a coordinator turn; never from inside `viewDidLayout`.
    private func remeasureContent() {
        guard isVisible else { return }
        invalidateContentMeasurement?()
        guard let content = contentViewController else { return }
        content.view.needsLayout = true
        content.view.layoutSubtreeIfNeeded()
    }

    /// Re-places the window for its current size. A resize notification only
    /// corrects the anchored edge; it must not replay an older content size
    /// (issue #259).
    private func repositionPlacementOnly() {
        guard isVisible else { return }
        let target = placementFrame(for: cappedContentSize(frame.size))
        guard target != frame else { return }
        setFrame(target, display: false)
#if DEBUG
        frameWriteCount += 1
#endif
    }

    /// Limits a measured content height to the current screen budget (#237).
    ///
    /// The SwiftUI page deliberately reports its natural height even when it
    /// is scrolling inside the capped window. Capping belongs here, at the
    /// window, so a short page can still be shorter than the budget and hug
    /// its content instead of growing to the cap.
    ///
    /// A Dock-presented detail is the exception: it reads as the second column
    /// of the summary, so it fills exactly the summary's height instead of
    /// hugging shorter content (which left it visibly short of the main panel).
    /// A menu bar detail keeps hugging its content and may grow past the
    /// summary up to the screen budget. The scroll area fills the window and
    /// top-aligns the page.
    private func cappedContentSize(_ size: NSSize) -> NSSize {
        if let detailPlacement {
            let height = detailPlacement.limitsToSummaryHeight
                ? detailPlacement.maximumHeight
                : min(size.height, detailPlacement.maximumHeight)
            return NSSize(width: size.width, height: height)
        }
        guard let maximumHeight = layoutMetrics.maximumPanelHeight else { return size }
        return NSSize(width: size.width, height: min(size.height, maximumHeight))
    }

    /// Recomputes how tall the panel may get and hands the number to the
    /// SwiftUI content. Called when the panel opens and whenever the screen,
    /// Dock, menu bar or Space geometry changes while it is open (#237).
    ///
    /// The published value only changes when the number actually changes, so
    /// a resize notification triggered by our own `setFrame` cannot start a
    /// layout/publish loop.
    private func updateLayoutMetrics() {
        if let detailPlacement {
            layoutMetrics.update(maximumPanelHeight: max(1, detailPlacement.maximumHeight))
            return
        }
        guard let currentAnchor = currentAnchor() else { return }
        layoutMetrics.update(
            maximumPanelHeight: StatusPanelPlacement.maximumPanelHeight(
                anchor: currentAnchor,
                screens: NSScreen.screens.map { StatusPanelScreen($0) },
                dockInset: dockInset
            )
        )
    }

    private func placementFrame(for contentSize: NSSize) -> NSRect {
        if let detailPlacement {
            let height = min(contentSize.height, detailPlacement.maximumHeight)
            return NSRect(
                x: detailPlacement.frame.minX,
                y: detailPlacement.frame.maxY - height,
                width: contentSize.width,
                height: height
            )
        }
        if let locked = lockedResizeFrame, locked.width == contentSize.width {
            return placementFrameForPresentedHeight(contentSize.height)
        }
        guard let currentAnchor = currentAnchor() else {
            return NSRect(origin: frame.origin, size: contentSize)
        }
        return StatusPanelPlacement.frame(
            contentSize: contentSize,
            anchor: currentAnchor,
            screens: NSScreen.screens.map { StatusPanelScreen($0) },
            dockInset: dockInset
        )
    }

    private func currentAnchor() -> StatusPanelAnchor? {
        if let anchorView, let window = anchorView.window {
            let rectInWindow = anchorView.convert(anchorRectInView, to: nil)
            return StatusPanelAnchor(
                screenRect: window.convertToScreen(rectInWindow),
                preferredEdge: preferredEdge
            )
        }
        return anchor
    }

    private static func screenRect(for rect: NSRect, in view: NSView) -> NSRect {
        guard let window = view.window else { return view.convert(rect, to: nil) }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    // MARK: - Lifecycle observers

    private func installShowObservers() {
        removeShowObservers()
        let center = NotificationCenter.default
        // Covers display changes, menu bar geometry and Dock show/hide (all of
        // which move the usable frame and therefore the height budget).
        center.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handlePlacementEnvironmentChange()
            }
            .store(in: &showCancellables)
        // A Space change can move the anchor to a screen with a different
        // usable frame even when the screen parameters themselves do not change.
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handlePlacementEnvironmentChange()
            }
            .store(in: &showCancellables)
        // The window's content view controller drives the window's height from
        // the hosting view's preferred size. When that size grows after
        // presentation AppKit resizes the window while keeping the top-left
        // corner fixed, so a Dock-anchored panel would grow *downwards* past
        // the screen edge and cover the Dock (issue #229). Re-run placement on
        // every resize so the anchored edge stays put and the panel grows away
        // from the Dock instead.
        center.publisher(for: NSWindow.didResizeNotification, object: self)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleWindowResize()
            }
            .store(in: &showCancellables)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.publisher(for: name, object: self)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.glassOpticalController.scheduleUpdate(reason: .keyStateChanged)
                }
                .store(in: &showCancellables)
        }
        // The panel is a non-activating NSPanel and usually owns keyboard
        // focus while the user stays in another app, so it dismisses itself
        // when the user switches away. The Debug background-test route stays
        // open while the user's foreground app is unchanged, so it omits the
        // focus-loss pair.
        if !disablesDismissOnResignForTesting {
            center.publisher(for: NSApplication.didResignActiveNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.dismissForFocusLossIfNeeded()
                }
                .store(in: &showCancellables)
            // A nonactivating panel can own keyboard focus while another app stays
            // active. Cmd-Tab then switches that app, without a Status Trio resign
            // notification. Observe the workspace as well while the panel is open.
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] notification in
                    guard
                        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                            as? NSRunningApplication,
                        app.processIdentifier != ProcessInfo.processInfo.processIdentifier
                    else { return }
                    self?.dismissForFocusLossIfNeeded()
                }
                .store(in: &showCancellables)
        }
    }

    /// Closes the panel for a focus-loss notification unless the controller says
    /// this loss is a click on the status item, which the item's own mouse-up
    /// toggle will handle (issue #224 follow-up).
    private func dismissForFocusLossIfNeeded() {
        guard isVisible else { return }
        if shouldDeferDismissalOnFocusLoss?() == true { return }
        performClose(nil)
    }

    private func removeShowObservers() {
        showCancellables.removeAll()
    }
}

// MARK: - Layout coordinator

/// Owns the three sources that can change the panel window's frame and merges
/// them into a single main-actor turn (issue #259): a content measurement, the
/// window's own resize, and a screen / Dock / Space change.
///
/// The distinction matters. A resize notification must only re-place the window
/// for the size it already has — replaying an older content measurement there
/// is what kept the window and the layout pass updating each other. A content
/// measurement may resize the window. A placement-environment change drops
/// measurements taken against the old budget and asks the content to measure
/// again.
@MainActor
final class StatusPanelLayoutCoordinator {
    private let scheduler: StatusPanelLayoutUpdateScheduler
    private let applyContentSize: (NSSize) -> Void
    private let reposition: () -> Void
    private let remeasure: () -> Void

    private var pendingContentSize: NSSize?
    private var needsRemeasure = false

    init(
        scheduler: StatusPanelLayoutUpdateScheduler,
        applyContentSize: @escaping (NSSize) -> Void,
        reposition: @escaping () -> Void,
        remeasure: @escaping () -> Void
    ) {
        self.scheduler = scheduler
        self.applyContentSize = applyContentSize
        self.reposition = reposition
        self.remeasure = remeasure
    }

    func requestContentSize(_ size: NSSize) {
        pendingContentSize = size
        enqueueFlush()
    }

    func windowDidResize() {
        enqueueFlush()
    }

    func placementEnvironmentChanged() {
        needsRemeasure = true
        enqueueFlush()
    }

    func invalidate() {
        pendingContentSize = nil
        needsRemeasure = false
        scheduler.invalidate()
    }

    /// Runs one merged pass. `internal` so the coalescing behaviour is testable
    /// without a window; production reaches it through the scheduler.
    func flush() {
        if needsRemeasure {
            needsRemeasure = false
            // A measurement taken before the budget changed no longer describes
            // the available space, so it must not decide the new frame.
            pendingContentSize = nil
            remeasure()
            // `remeasure` drives a layout pass, so the fresh measurement usually
            // arrives synchronously. Apply it in this turn: waiting for another
            // one would drop a real update whenever the environment change did
            // not actually alter the budget.
            if let size = pendingContentSize {
                pendingContentSize = nil
                applyContentSize(size)
                return
            }
            reposition()
            return
        }
        if let size = pendingContentSize {
            pendingContentSize = nil
            applyContentSize(size)
            return
        }
        // A bare resize only re-places the window; it never replays content.
        reposition()
    }

    private func enqueueFlush() {
        scheduler.enqueue { [weak self] in
            self?.flush()
        }
    }
}

// MARK: - Content view controller

/// A hosting controller that reports the SwiftUI content's ideal size whenever
/// it lays out. It is the panel's sizing signal for expanding rows and detail
/// pages, and it replaces the layout feedback `NSPopover` used to provide.
@MainActor
final class StatusPanelHostingController<Content: View>: NSHostingController<Content> {
    var onLayout: ((NSSize) -> Void)?
    private var lastReportedSize: NSSize = .zero

    /// Drops the remembered measurement so the next layout pass reports again,
    /// even when the content's own ideal size did not change. Used after the
    /// panel's height budget changed (issue #259).
    func invalidateSizeMeasurement() {
        lastReportedSize = .zero
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Ask for the ideal size at the panel width with an unbounded height.
        // `view.fittingSize` can echo the hosting view's current (possibly
        // stale) bounds while a route transition is still settling; a stale
        // report would leave the panel at the detail page's height after going
        // back, clipping the taller summary at the top.
        let width = view.bounds.width > 0 ? view.bounds.width : view.fittingSize.width
        let proposed = NSSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        let measured = sizeThatFits(in: proposed)
        let size = measured.width > 0 && measured.height > 0 ? measured : view.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        // Compare with a display-pixel tolerance: a re-layout that differs only
        // by a fraction of a physical pixel is the same presented size. Without
        // it a sub-point wobble republishes on every pass and fights the window
        // animation. A real change of a pixel still gets through.
        let scale = max(view.window?.backingScaleFactor ?? 1, 1)
        let tolerance = 1.0 / scale
        let unchanged = abs(size.width - lastReportedSize.width) < tolerance
            && abs(size.height - lastReportedSize.height) < tolerance
        guard !unchanged else { return }
        lastReportedSize = size
        onLayout?(size)
    }
}

/// Solid fill used when the panel renders opaque — either the user picked
/// `.solid`, or macOS "Reduce Transparency" is on (issues #233 / #234).
///
/// `NSColor.windowBackgroundColor` is a dynamic color. Resolving `.cgColor`
/// once, at `loadView()` time, freezes whatever appearance happened to be
/// current then (often a dark menu-bar/SwiftUI drawing context) and never
/// follows the panel's own `effectiveAppearance` afterwards — a light-mode
/// panel then paints a black background behind dark text. Resolving inside
/// `updateLayer()` under `effectiveAppearance` keeps it correct on first show,
/// and `viewDidChangeEffectiveAppearance()` repaints when the system or the
/// screen appearance changes, so the fill follows light / dark automatically.
@MainActor
final class SolidPanelBackgroundView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Hosts the SwiftUI content inside the panel's background.
@MainActor
final class StatusPanelContentViewController: NSViewController {
    private final class ContainerView: NSView {
        var onEffectiveAppearanceChange: (() -> Void)?

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            onEffectiveAppearanceChange?()
        }
    }

    private static let classicBackdropMask = makeBackdropMask()
    /// Opacity of the faint behind-window haze that blurs the gutters between
    /// cards in the Liquid Glass style. Low enough that the layer reads as
    /// "no sharp hole" rather than as a surface of its own.
    private static let liquidGlassBackdropOpacity: CGFloat = 0.45

    let hostingController: NSViewController
    var onEffectiveAppearanceChange: (() -> Void)?

    /// The user's chosen style. The effective style can differ when Reduce
    /// Transparency forces a solid fill.
    private(set) var backgroundStyle: PanelBackgroundStyle
    /// Injectable so tests can exercise the non-solid paths on a machine that
    /// has Reduce Transparency turned on.
    private let isReduceTransparencyEnabled: () -> Bool
    private var backgroundView: NSView?
    /// The style actually installed last, so a Reduce Transparency toggle only
    /// rebuilds the background when the effective style really changed.
    private var installedEffectiveStyle: PanelBackgroundStyle?

    init(
        hostingController: NSViewController,
        backgroundStyle: PanelBackgroundStyle,
        isReduceTransparencyEnabled: @escaping () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
    ) {
        self.hostingController = hostingController
        self.backgroundStyle = backgroundStyle
        self.isReduceTransparencyEnabled = isReduceTransparencyEnabled
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = ContainerView(frame: .zero)
        container.wantsLayer = true
        container.onEffectiveAppearanceChange = { [weak self] in
            self?.onEffectiveAppearanceChange?()
        }
        view = container

        addChild(hostingController)
        let content = hostingController.view
        content.wantsLayer = true
        content.frame = container.bounds
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        installBackground(in: container)
    }

    /// Swaps the background without rebuilding the window or re-creating the
    /// SwiftUI content. Called when the setting changes while the panel exists.
    func applyBackgroundStyle(_ style: PanelBackgroundStyle) {
        guard style != backgroundStyle else { return }
        backgroundStyle = style
        guard isViewLoaded else { return }
        installBackground(in: view)
    }

    /// Rebuilds the background when the effective style changes because the user
    /// toggled Reduce Transparency. Driven by the same system notification as the
    /// SwiftUI card layer so the window and its content never disagree.
    func refreshBackgroundForAccessibilityChange() {
        guard isViewLoaded else { return }
        guard effectiveBackgroundStyle != installedEffectiveStyle else { return }
        installBackground(in: view)
    }

    /// Reduce Transparency keeps the panel opaque for accessibility; it wins
    /// over the user's choice and forces the solid fill.
    var effectiveBackgroundStyle: PanelBackgroundStyle {
        PanelBackgroundStyle.renderStyle(
            for: backgroundStyle,
            reduceTransparency: isReduceTransparencyEnabled()
        )
    }

    private func installBackground(in container: NSView) {
        let style = effectiveBackgroundStyle
        guard installedEffectiveStyle != style else { return }
        installedEffectiveStyle = style
        container.appearance = style == .liquidGlass ? NSAppearance(named: .darkAqua) : nil
        backgroundView?.removeFromSuperview()
        backgroundView = nil

        let background: NSView
        switch style {
        case .liquidGlass:
            // The cards draw their own Liquid Glass, so the panel itself must
            // not add a visible surface — only the backdrop blur that fills
            // the gutters between cards, the way Control Center blurs the
            // desktop behind its whole sheet. The feathered mask fades the
            // material to nothing well before the window edge, so there is no
            // frame, rim or cutout: everything visible still comes from the
            // cards.
            let backdrop = NSVisualEffectView(frame: container.bounds)
            backdrop.material = .underWindowBackground
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            backdrop.isEmphasized = false
            // Keep the gutter haze deliberately faint: the card glass is the
            // subject, this layer only removes the sharp hole between cards.
            backdrop.alphaValue = Self.liquidGlassBackdropOpacity
            backdrop.maskImage = Self.classicBackdropMask
            backdrop.isHidden = Self.classicBackdropMask == nil
            background = backdrop
        case .classicMaterial:
            let material = NSVisualEffectView(frame: container.bounds)
            material.material = .popover
            material.blendingMode = .behindWindow
            material.state = .active
            material.maskImage = Self.classicBackdropMask
            material.isHidden = Self.classicBackdropMask == nil
            background = material
        case .solid:
            let solid = SolidPanelBackgroundView(frame: container.bounds)
            solid.wantsLayer = true
            solid.layer?.cornerRadius = 29
            solid.layer?.cornerCurve = .continuous
            background = solid
        }
        background.autoresizingMask = [.width, .height]
        container.addSubview(background, positioned: .below, relativeTo: hostingController.view)
        backgroundView = background
    }

    /// Stretch the center and keep the same feather as the window changes size.
    private static func makeBackdropMask() -> NSImage? {
        let feather: CGFloat = 36
        let side = feather * 2 + 2
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: Int(side * 2), height: Int(side * 2),
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let positions: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        let levels: [CGFloat] = [0, 0.16, 0.5, 0.84, 1]
        func drawFeather(toward end: CGPoint) {
            let locations = positions.map { $0 * feather / side }
            let stops = locations + locations.reversed().map { 1 - $0 }
            let colors = levels + levels.reversed()
            let components: [CGFloat] = colors.flatMap { level in
                [0, 0, 0, level]
            }
            guard let gradient = CGGradient(
                colorSpace: colorSpace, colorComponents: components,
                locations: stops, count: stops.count
            ) else { return }
            context.drawLinearGradient(gradient, start: .zero, end: end, options: [])
        }

        context.scaleBy(x: 2, y: 2)
        drawFeather(toward: CGPoint(x: side, y: 0))
        context.setBlendMode(.destinationIn)
        drawFeather(toward: CGPoint(x: 0, y: side))

        guard let bitmap = context.makeImage() else { return nil }
        let image = NSImage(cgImage: bitmap, size: NSSize(width: side, height: side))
        image.capInsets = NSEdgeInsets(top: feather, left: feather, bottom: feather, right: feather)
        image.resizingMode = .stretch
        return image
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        hostingController.view.frame = view.bounds
    }

    var intrinsicContentSize: NSSize {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        if fitting.width > 0, fitting.height > 0 {
            return fitting
        }
        return hostingController.preferredContentSize
    }
}
