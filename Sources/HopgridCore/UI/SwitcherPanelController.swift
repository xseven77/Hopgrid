import AppKit
import SwiftUI

public final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    public var interactiveCardRect: CGRect = .zero

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactiveCardRect.width > 0, interactiveCardRect.height > 0 else {
            return super.hitTest(point)
        }
        // Convert point from superview coordinates to self coordinates
        let localPoint = convert(point, from: superview)
        guard interactiveCardRect.insetBy(dx: -6, dy: -6).contains(localPoint) else {
            return nil
        }
        return super.hitTest(point)
    }
}

private final class SwitcherPanel: NSPanel {
    var allowKeyFocus: Bool = false
    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }

    // Allow unrestricted dragging across multiple monitors and screen edges without system tiling snap
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class SwitcherPanelController {
    private let panel: SwitcherPanel
    private let hostingView: PassThroughHostingView<SwitcherView>
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?
    private let store: SwitcherStore

    private static let horizontalMargin: CGFloat = 36
    private static let verticalMargin: CGFloat = 34
    private static let compactHeight: CGFloat = 514
    private var expandedHeight: CGFloat { Self.compactHeight + store.extensionStripExtraHeight }

    init(store: SwitcherStore) {
        self.store = store
        var hostingRef: PassThroughHostingView<SwitcherView>?
        let contentView = SwitcherView(store: store) { cardFrameInSwiftUI in
            guard let hv = hostingRef else { return }
            hv.interactiveCardRect = cardFrameInSwiftUI
        }
        let hostingView = PassThroughHostingView(rootView: contentView)
        hostingView.sizingOptions = []
        hostingRef = hostingView
        self.hostingView = hostingView

        let panel = SwitcherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: Self.compactHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .popUpMenu
        panel.appearance = AppSettings.shared.theme.nsAppearance
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle
        ]
        panel.contentView = hostingView
        self.panel = panel
    }

    private func startDismissMonitoring() {
        stopDismissMonitoring()
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel {
                self.dismissUnlessPinned()
            } else {
                let point = self.hostingView.convert(event.locationInWindow, from: nil)
                let card = self.hostingView.interactiveCardRect
                if !card.isEmpty && !card.insetBy(dx: -6, dy: -6).contains(point) {
                    self.dismissUnlessPinned()
                }
            }
            return event
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
            self?.dismissUnlessPinned()
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.dismissUnlessPinned() }
        }
    }

    private func dismissUnlessPinned() {
        guard store.isVisible, !store.isPinned else { return }
        store.hide()
    }

    private func stopDismissMonitoring() {
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        localMouseMonitor = nil
        globalMouseMonitor = nil
        resignKeyObserver = nil
    }

    func show() {
        startDismissMonitoring()
        store.isTopDownLayout = (AppSettings.shared.panelPosition == .top)
        applyWindowLevel(pinned: store.isPinned)
        let frame = targetFrame(for: AppSettings.shared.panelPosition, on: activeScreen())
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func updateHeight(hasExtension: Bool) {
        guard panel.isVisible else { return }
        // Keep the native window and its content at the same height immediately.
        applyPanelHeight(hasExtension ? expandedHeight : Self.compactHeight, hasExtension: hasExtension)
    }

    private func applyPanelHeight(_ desiredHeight: CGFloat, hasExtension: Bool) {
        var frame = panel.frame
        let heightDiff = desiredHeight - frame.height
        guard abs(heightDiff) > 0.5 else { return }

        if store.isTopDownLayout {
            // Anchor top edge strictly (maxY stays fixed, grows/shrinks downward)
            frame.origin.y -= heightDiff
        }
        // In bottom-up mode, origin.y stays fixed (bottom edge anchored, grows/shrinks upward)
        frame.size.height = desiredHeight

        // Keep strictly inside visible screen bounds when expanding
        if hasExtension, let screen = panel.screen ?? NSScreen.main {
            let vf = screen.visibleFrame
            let margin: CGFloat = 14
            let visMaxY = frame.maxY - Self.verticalMargin
            let visMinY = frame.minY + Self.verticalMargin
            if visMaxY > vf.maxY - margin {
                frame.origin.y -= (visMaxY - (vf.maxY - margin))
            } else if visMinY < vf.minY + margin {
                frame.origin.y += ((vf.minY + margin) - visMinY)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: true)
        CATransaction.commit()
    }

    func updatePosition(_ position: PanelPosition) {
        store.isTopDownLayout = (position == .top)
        guard panel.isVisible else { return }
        let screen = panel.screen ?? activeScreen()
        let frame = targetFrame(for: position, on: screen)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func targetFrame(for position: PanelPosition, on screen: NSScreen) -> NSRect {
        let visibleFrame = screen.visibleFrame
        // Generous shadow bleed margins matching SwitcherView (left/right: 36, top/bottom: 34)
        let horizontalMargin: CGFloat = Self.horizontalMargin
        let verticalMargin: CGFloat = Self.verticalMargin
        let edgeInset: CGFloat = 18
        let panelHeight: CGFloat = store.shouldShowExtensionStrip ? expandedHeight : Self.compactHeight

        switch position {
        case .center:
            let cardWidth = min(max(760, visibleFrame.width * 0.76), 1200)
            let targetWidth = cardWidth + horizontalMargin * 2
            let originX = visibleFrame.midX - targetWidth / 2
            let originY = visibleFrame.midY - panelHeight / 2
            return NSRect(x: originX, y: originY, width: targetWidth, height: panelHeight)

        case .top:
            let cardWidth = max(680, visibleFrame.width - edgeInset * 2)
            let targetWidth = cardWidth + horizontalMargin * 2
            let originX = visibleFrame.minX + edgeInset - horizontalMargin
            let panelTopY = visibleFrame.maxY - edgeInset + verticalMargin
            let originY = panelTopY - panelHeight
            return NSRect(x: originX, y: originY, width: targetWidth, height: panelHeight)

        case .bottom:
            let cardWidth = max(680, visibleFrame.width - edgeInset * 2)
            let targetWidth = cardWidth + horizontalMargin * 2
            let originX = visibleFrame.minX + edgeInset - horizontalMargin
            let originY = visibleFrame.minY + edgeInset - verticalMargin
            return NSRect(x: originX, y: originY, width: targetWidth, height: panelHeight)
        }
    }

    func setPinned(_ pinned: Bool) {
        panel.allowKeyFocus = pinned
        applyWindowLevel(pinned: pinned)
        if pinned && panel.isVisible {
            focusPanel()
        }
    }

    private func applyWindowLevel(pinned: Bool) {
        panel.isFloatingPanel = !pinned
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.level = pinned ? .normal : .popUpMenu
        if pinned {
            panel.collectionBehavior = [
                .canJoinAllSpaces,
                .fullScreenAuxiliary,
                .ignoresCycle
            ]
        } else {
            panel.collectionBehavior = [
                .canJoinAllSpaces,
                .fullScreenAuxiliary,
                .transient,
                .ignoresCycle
            ]
        }
    }

    func focusPanel() {
        guard panel.isVisible else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func syncPanelPositionToMouseZone() {
        let mouseScreen = activeScreen()
        let inferred = Self.inferredPanelPosition(for: NSEvent.mouseLocation, on: mouseScreen)
        AppSettings.shared.setPanelPositionWithoutRelayout(inferred)
    }

    func repositionToMouseIfOutsidePanel() -> Bool {
        guard panel.isVisible else { return false }
        let mouseLocation = NSEvent.mouseLocation

        // Only close when the pointer is inside the visible, unoccluded panel card
        if isMouseInsidePanelCard(mouseLocation) {
            let topWindowNumber = NSWindow.windowNumber(at: mouseLocation, belowWindowWithWindowNumber: 0)
            if topWindowNumber == panel.windowNumber {
                return false
            }
            // Panel is covered by another window at this position: bring it to front instead of closing
            focusPanel()
            return true
        }

        let mouseScreen = activeScreen()
        let panelCenter = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let currentScreen = panel.screen
            ?? NSScreen.screens.first { $0.frame.contains(panelCenter) }
        let isSameScreen = (displayID(for: mouseScreen) != nil)
            && (displayID(for: mouseScreen) == displayID(for: currentScreen))

        let position = Self.inferredPanelPosition(for: mouseLocation, on: mouseScreen)
        AppSettings.shared.setPanelPositionWithoutRelayout(position)
        store.isTopDownLayout = (position == .top)
        let frame = targetFrame(for: position, on: mouseScreen)

        if isSameScreen {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        focusPanel()
        return true
    }

    private func isMouseInsidePanelCard(_ mouseLocation: NSPoint) -> Bool {
        let pointInWindow = panel.convertPoint(fromScreen: mouseLocation)
        let pointInView = hostingView.convert(pointInWindow, from: nil)
        let cardRect = hostingView.interactiveCardRect
        if cardRect.width > 0, cardRect.height > 0 {
            return cardRect.insetBy(dx: -6, dy: -6).contains(pointInView)
        }
        return panel.frame.contains(mouseLocation)
    }

    private static func inferredPanelPosition(for mouseLocation: NSPoint, on screen: NSScreen) -> PanelPosition {
        let vf = screen.visibleFrame
        guard vf.height > 0 else { return .center }
        let relativeY = (mouseLocation.y - vf.minY) / vf.height
        if relativeY >= (2.0 / 3.0) {
            return .top
        } else if relativeY <= (1.0 / 3.0) {
            return .bottom
        } else {
            return .center
        }
    }

    private func displayID(for screen: NSScreen?) -> CGDirectDisplayID? {
        guard let num = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }

    func hide() {
        stopDismissMonitoring()
        panel.allowKeyFocus = false
        applyWindowLevel(pinned: false)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.store.isVisible else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func activeScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }
}
